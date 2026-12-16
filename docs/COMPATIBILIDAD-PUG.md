# Qué falta para cubrir Pug

Análisis del compilador en `d54cda1` (18 de noviembre de 2026). Describe el comportamiento del código actual y una forma de implementarlo que encaja en el pipeline que ya existe. No propone cambiar de motor: la evaluación sigue en mujs 1.3.9.

Pug publica una plantilla como una función JavaScript y la ejecuta. zig-pug no hace eso. Recorre el AST y evalúa cada expresión con `JsRuntime.eval`, que devuelve el `js_tostring` del resultado. Esa diferencia explica casi todos los huecos de semántica. El 100 % alcanzable aquí es el lenguaje Pug cuyas expresiones quepan en ES5.1. `let`, flechas, destructuring, template strings, spread y `for…of` no van a ejecutarse mientras el motor sea mujs, aunque el parser los acepte.

## Pipeline que hay que respetar

```
tokenizer (src/tokenizer/)
  → parser (src/parser/)
  → AST (src/ast/)
  → Compiler.compileNode (src/compiler/mod.zig)
  → mujs, a través de src/runtime.zig y src/mujs_wrapper.zig
```

No hay intérprete de plantillas ni bytecode. `Compiler.compile` camina el árbol. Cada `eval` es un script nuevo en el global de mujs: un `var` declarado ahí sobrevive a la llamada siguiente. Por eso los parámetros de un mixin y el iterador de `each` se quedan en el contexto compartido.

Dos hechos del código condicionan las propuestas:

- `mujs_wrapper.zig` declara `js_toboolean` y no lo llama. `finishCall` se queda con `js_tostring`. Un array vacío llega como `""`, el string `"false"` llega como `false` en texto, y `compileConditional` compara esos textos. La verdad de JavaScript hay que pedirla antes de convertir a string.
- Después del token `in`, el tokenizer ya emite un solo token `Iterable` con el resto de la línea tal cual (`src/tokenizer/mod.zig`). `parseLoop` lo copia. El comentario de “concatenar sin espacios” ya no aplica al iterable de `each`. Sí aplica a `if`, `while` y `case`, que rearman tokens y tiran los espacios.

No hace falta volver a meter `js_getindex`, `js_isarray` ni `js_getlength`. Clasificar un iterable y leer verdad o tipo se puede hacer con un script ES5 evaluado una vez, más `js_toboolean` para el resultado.

## Lo que ya coincide con Pug

| Forma | Dónde |
|---|---|
| Etiqueta, `div` implícito (`.clase`, `#id`, `()`), clases unidas con espacio | `parseTag`, `parseImplicitDiv` |
| Atributos estáticos, expresión, booleano sin valor, multilínea, comas opcionales | `parseAttributes`, `compileAttributes` |
| Texto en línea y `\|`, con `#{…}` y `!{…}` | `parseInlineText`, `parsePipeText`, `compileInterpolation` |
| `=`, `!=` y `-` de una línea. El `-` de una línea ya es un `JsStatement` con el fuente crudo | `scanSymbol`, `parseCode`, `compileCode` |
| `if` / `else` / `else if` / `unless` | `parseConditional`, `compileConditional` |
| `case` / `when` / `default` cuando el `when` es un literal | `parseCase`, `compileCase` |
| `each item in array` y `each item, i in array`. El iterable se evalúa una vez (`__zpug_a{depth}`) | `compileLoop` |
| Mixin con argumentos posicionales y `...rest`. El cuerpo del mixin sí se compila | `parseMixinDefinition`, `compileMixinCall` |
| `include` de otra plantilla, ruta relativa a `base_path`, caché opcional | `compileInclude` |
| `extends` + `block` / `append` / `prepend` de un nivel, si el `block` del layout está anidado dentro de una etiqueta | `compileDocument`, `compileBlock` |
| `doctype` literal (`doctype html` → `<!DOCTYPE html>`) | `Parser.parse`, `compileDocument` |
| Comentario de una línea: `//` se emite con `escapeComment`; `//-` no sale | `compileComment` |
| Elementos void HTML (`img`, `br`, `input`, …) | `isVoidElement` |
| `?.` reescrito a ES5 antes de evaluar | `optional_chaining.zig` |

`docs/PUG-SYNTAX.md` y `docs/archive/EXTENDS-BLOCK-STATUS.md` describen como cerrado comportamiento que este documento marca como hueco (`while`, bloque `p.`, `doctype xml`, `extends` de primer nivel en el layout). `docs/SUPPORTED-PUG-SYNTAX.md` documenta la salida real de `doctype xml` (`<!DOCTYPE xml>`), que no es la de Pug.

## Huecos, de la causa al cambio

### 1. Verdad de JavaScript

`compileConditional` envuelve la condición en un `try/catch` (una variable ausente queda en falso, igual que Pug) y luego trata como falso el string `"false"`, `"null"`, `"undefined"`, `"0"` o `""`.

Eso falla en cuanto `js_tostring` no conserva el tipo:

- el string `"false"` y el string `"0"` son verdaderos en JS;
- `[]` es verdadero y su `toString` es `""`;
- `if 0` acierta de casualidad porque el texto es `"0"`.

Forma correcta: después del `js_pcall`, leer `js_toboolean` en el valor que todavía está en la pila, y usar `js_tostring` solo cuando el resultado se va a imprimir. `unless` invierte ese booleano. El `try/catch` de variable ausente se queda. No hace falta una tabla de strings.

El mismo booleano sirve para atributos (`false` / `null` / `undefined` omiten el atributo; `true` lo deja sin valor) y para la condición de `while`.

### 2. `while`

`parseLoop` pone `is_while` y guarda la condición en `iterable`. `compileLoop` no mira el flag: ata la expresión una vez y lee `.length`. `while count < 3` no itera. Además la condición se reconstruye sin espacios, así que `typeof x` se convierte en `typeofx`.

Forma correcta, en dos capas:

1. Tokenizer: igual que el token `Iterable` después de `in`, capturar el resto de la línea de `while`, `if`, `unless` y `case` como un slice del fuente. El parser deja de pegar tokens. Los espacios, las cadenas y `!=` quedan como los escribió el usuario. El rearmado de `Class` / `Id` (hoy un `#` vuelve como `.`) desaparece de esas líneas.
2. `compileLoop`, si `is_while`: evaluar la condición con `js_toboolean` en cada vuelta, compilar `body`, y salir cuando sea falso. No cachear el resultado. No leer `.length`. Un `while` infinito es el mismo riesgo que en Pug; no añadir un tope silencioso.

`each` no necesita el paso 1: el token `Iterable` ya es el fuente.

### 3. `each` / `else` y objetos

El AST tiene `else_branch`. El parser lo deja en `null` y, a diferencia de `parseConditional`, no mira un `Else` después del `Dedent`. El compilador sí recorre `else_branch` cuando la longitud es 0 o cuando `.length` no parsea. Con el parser actual ese campo no llega lleno, y un `else` detrás de `each` cae en `parseStatement` como token inesperado.

`each val, key in obj` sobre un objeto plano tampoco itera: un objeto no tiene `.length` numérico, `parseInt` falla y se toma el camino del `else`. Un array de objetos sí funciona. El segundo nombre hoy es un índice numérico; en un objeto Pug lo llena con la clave.

Forma correcta:

- En `parseLoop`, después del cuerpo, repetir lo que ya hace `parseConditional`: si sigue `Else`, parsear ese bloque (incluido `else if`, que en un `each` no aplica; aquí el `else` es un bloque). Guardarlo en `else_branch`.
- Clasificar el valor ya ligado en `__zpug_a{depth}` con un script ES5, sin API C nueva:
  - `null` o `undefined` → cero vueltas → `else`;
  - `typeof length === "number"` (array, string, arguments) → el bucle actual por índice;
  - objeto → `Object.keys`, y el segundo nombre recibe la clave, no el índice.
- Disparar `else` solo cuando no hubo ninguna vuelta. El compilador ya tiene ese `if (length == 0)`.

`ErrorType.LoopIterableNotArray` existe y `compileLoop` no lo devuelve. Pug no trata un objeto como error. Ese error no debería usarse para este caso.

### 4. Bloque de texto `etiqueta.`

`p.` seguido de líneas indentadas es, en Pug, texto plano: se conservan saltos y la indentación relativa, y `#{…}` sigue interpolando. Esas líneas no son etiquetas.

Hoy un `.` suelto (no hay identificador detrás) es el token `Dot`. `parseTag` no tiene un caso para él. El punto entra en `parseInlineText` como texto, y lo indentado se parsea con `parseChildren` como sentencias. `scanText` solo vive hasta el fin de línea; lo dispara un espacio después de un nombre, o un `|`.

Forma correcta: en `parseTag` y `parseImplicitDiv`, si después de atributos el token es `Dot` y lo siguiente es fin de línea, entrar en texto sin tubería. El tokenizer, al ver ese `.` de bloque, debe emitir el cuerpo crudo hasta el `Dedent`, igual que `|` cambia a estado `Text`, pero atravesando líneas y parando en `#{` / `!{`. La indentación común se recorta; los saltos se conservan. No reutilizar `parseChildren`: un `span` dentro de ese bloque es texto, no una etiqueta.

El flag `Text.is_raw` no distingue nada útil. `compileText` vuelca `content` en los dos casos, y en Pug el texto literal tampoco se escapa. El escape vive en la interpolación y en `=`. Se puede dejar el flag o quitarlo cuando el bloque `p.` exista; no es la implementación del bloque.

### 5. Comentarios con cuerpo

`parseComment` guarda una línea y no consume el `Indent`. El bloque de abajo se compila como HTML normal. En Pug, `//` envuelve el HTML hijo en `<!-- … -->` y `//-` omite el hijo entero.

Forma correcta: si hay `Indent`, parsear los hijos con `parseChildren` y colgarlos del comentario. Al compilar, renderizar esos hijos a un buffer aparte (el `output` actual no sirve: hay que poder tirarlo o envolverlo). Si `is_buffered`, emitir `<!-- `, el HTML, ` -->`, pasando el conjunto por `escapeComment` para que un `--` interno no cierre el comentario. Si no, descartar el buffer. Los hijos se compilán igual en los dos casos; la diferencia es si el buffer se escribe.

### 6. Código `-` de varias líneas

Un `-` al inicio de línea ya captura el resto de esa línea como `JsStatement`, con espacios y comillas intactos. Esto no entra en ese token:

```pug
-
  var a = 1
  var b = 2
```

La línea del `-` está vacía. Las siguientes salen como sentencias. `var` se vuelve una etiqueta.

Forma correcta, en el tokenizer, dentro del caso `-` de `scanSymbol`: si la línea no tiene más código, o si la línea siguiente está más indentada, leer esas líneas como texto fuente hasta volver a la indentación anterior y emitir un solo `JsStatement`. No emitir `Indent` ni lexar esas líneas como Pug. El JavaScript tiene su propia gramática; rearmar tokens es lo que rompe `return x` y las cadenas. `parseCode` ya devuelve el `JsStatement` sin tocarlo, y `compileCode` ya lo evalúa sin imprimir.

### 7. Atributos como los emite Pug

`compileAttributes` escribe cada atributo por separado. Un valor expresión se escapa con `escapeHtml` salvo `is_unescaped`. Un valor `null` (booleano escrito sin `=`) sale como ` checked`, sin `=""`. Eso último sí coincide con Pug.

No coincide:

- `checked=false`, `checked=null` y `checked=undefined` deben omitir el atributo. Hoy se evalúan y se imprimen.
- `class` repetido, el atajo `.caja` y un `class` en paréntesis deben fundirse en un solo atributo, separados por espacio.
- `class=["a","b"]` es `a b`. `class={a: true, b: false}` es `a`. Hoy el `toString` de un array es `a,b`.
- `style={color:"red", background:"blue"}` es `color:red;background:blue`.
- `true` queda como atributo booleano, sin valor, igual que el `checked` literal.
- Dentro de `()`, `!=` es el token `NotEqual` porque `scanSymbol` solo emite `UnescapedCode` con `paren_depth == 0`. `parseAttributes` busca `UnescapedCode`. `div(html!=raw)` no marca `is_unescaped`.

Forma correcta: no decidir el atributo en el primer `eval` que devuelve texto.

1. En `parseAttributes`, un `NotEqual` pegado al nombre del atributo es la asignación sin escape. Un `!=` más adelante, dentro del valor, sigue siendo comparación. El contexto está en el parser; ampliar la regla global del tokenizer a “cualquier `!=` tras un `Ident`” rompe `ok=a != b`.
2. Añadir en el runtime una evaluación de atributo que deje el tipo el tiempo suficiente: omitir, booleano, string, lista, mapa. Implementable como un script ES5 que devuelve un discriminante y, si hace falta, `Object.keys` o un join, más `js_toboolean`. La salida de esa evaluación la consume un paso de normalización en `compileTag`, antes de escribir `<`:
   - juntar todas las clases (atajo y atributos) en un solo `class`;
   - si el valor es lista, unir con espacio;
   - si es mapa y el nombre es `class`, quedarse las claves verdaderas;
   - si es mapa y el nombre es `style`, serializar `clave:valor` separado por `;`;
   - omitir falso, null e indefinido;
   - escribir el resto como ahora, con `escapeHtml` salvo `is_unescaped`.

El orden de Pug es el orden de aparición: primero los `class` de los paréntesis, luego las clases del atajo `.nombre`. Varios `#id` se quedan en el último.

`&attributes(obj)` es otro origen de esa misma lista. El tokenizer no tiene `&` suelto (`&&` sí; un `&` cae en `UnexpectedCharacter`). Hace falta el token cuando sigue el identificador `attributes`, y en `parseTag` / `parseImplicitDiv`, después de los paréntesis, parsear `(` expresión `)` y guardar la expresión en el tag. En `compileTag`, evaluar esa expresión como objeto y pasar sus claves por la misma normalización. Dentro de un mixin esa expresión suele ser el objeto `attributes` del punto 8.

La interpolación dentro de una cadena de atributo (`href="/#{id}"`) hoy es un token `String` opaco: `scanString` no corta en `#{`. El corte pertenece al lexer de cadenas, y el trozo `#{…}` se evalúa y se concatena antes de escapar. Es el mismo mecanismo que `parseInlineText`, aplicado al valor estático.

### 8. Mixins: bloque, `attributes` y ámbito

`compileMixinCall` sí recorre `mixin_def.body`, ata `var param = arg` o `undefined`, y construye el array del `rest_param`. Eso ya está.

No está:

- `MixinCall.body` se parsea (`parseMixinCall` acepta el `Indent`) y no se compila.
- `MixinCall.attributes` se crea vacío. El comentario del parser dice que el primer `()` se trata siempre como argumentos. La forma Pug `+enlace(href)(class="nav")` no tiene segundo grupo.
- No existe la sentencia `block` sin nombre. `parseBlock` exige un identificador. Dentro de un mixin, `block` a secas es el hueco donde se vierte el cuerpo de la llamada.
- Cada `var` queda global. La llamada siguiente ve los parámetros de la anterior. `deleteGlobal` solo se usa para `__zpug_a` y `__zpug_i`.

Forma correcta, sin convertir el mixin en una función generada:

1. Parser de la llamada: después de los argumentos, si hay otro `(`, llamar a `parseAttributes` y llenar `MixinCall.attributes`. El bloque indentado sigue yendo a `body`.
2. Parser de `block`: si no hay nombre antes del salto, crear un nodo distinto (un `block` de herencia siempre tiene nombre). No reutilizar `BlockNode` con el nombre vacío: `compileBlock` lo buscaría en `child_blocks`.
3. Compilador: una pila de cuerpos de llamada. `compileMixinCall` apila `call.body`, construye el objeto `attributes` con la normalización del punto 7 (`var attributes = {…}`), evalúa los parámetros, compila el cuerpo, y desapila. El nodo `block` sin nombre compila la cima de la pila. Una llamada anidada apila otro cuerpo. Si se llama sin bloque, `block` no emite nada.
4. Ámbito: antes de pisar un nombre, leer si ya existía y cuál era su valor (`typeof` y, si existe, el valor). Al salir, borrar los nombres que no existían y restaurar los demás, parámetros y `attributes` incluidos. Cubre el caso habitual, que es el que Pug aísla con una función. No cubre un closure que guarde el parámetro y lo use después de volver del mixin: eso exige que el cuerpo entero sea una función JS, y el caminante evalúa el cuerpo en varios `eval`. Documentar ese límite. No intentar reescribir identificadores a mano.

El valor por defecto escrito como `- url = url || "#"` dentro del cuerpo ya es ES5 y funciona en cuanto el parámetro ausente llega como `undefined`, que es lo que el compilador hace. No hace falta sintaxis `param = valor` en la firma.

### 9. `when` con expresión

`compileCase` hace `String(resultado)` y compara con el texto guardado en `When.values`. `when "red"` acierta porque el tokenizer quitó las comillas y `String` tampoco las deja. `when 1` acierta por la misma razón. `when user.role` compara contra las letras `user.role`, no contra el valor.

Forma correcta: cada valor de `when` se guarda como expresión (el slice de fuente, con la misma captura cruda del punto 2) y se compara en JS: `String(caseValue) === String(whenExpr)`. El primer acierto gana y no hay fall-through; `compileCase` ya hace `return`. El `default` se queda como está.

### 10. `extends` de más de un nivel, y el `block` de primer nivel

`compileDocument` mete en `child_blocks` todo `Block` hijo directo del documento y, si no hay `extends`, no compila esos nodos. Eso encaja con el hijo, cuyo contenido útil son los `block`.

Al compilar el padre se vuelve a entrar en `compileDocument`. Sus `block` de primer nivel pisan el override del hijo en el mismo mapa, y luego se saltan. Un `block` anidado (`body` → `block content`) no pasa por ese bucle: lo compila `compileBlock`, que sí consulta el mapa. Por eso un layout típico de un nivel funciona, y un `block` suelto en la raíz del layout no.

Forma correcta:

- Llenar `child_blocks` una sola vez, con los `block` del archivo que tiene el `extends`, y no volver a escribir el mapa mientras se compila un padre. Un flag en el compilador basta para el caso de un nivel.
- En el padre, compilar los `Block` con `compileBlock` en vez de saltarlos. El mapa ya tiene el override; si no hay override, `compileBlock` emite el cuerpo por defecto.
- Para varios niveles, el mapa plano no alcanza. Pug apila los bloques de la cadena hijo → padre → abuelo. Un `Replace` gana el más cercano al hijo. `Append` y `Prepend` se acumulan desde el padre hacia el hijo. La estructura es una lista de mapas, uno por plantilla, no un `put` que pisa. Al resolver un nombre se recorre esa lista. El padre que también hace `extends` no debe mezclar sus bloques con los del hijo antes de caminar al abuelo.

Contenido del hijo que no es `block`, `mixin` ni `extends`: Pug lo rechaza. Hoy se ignora porque `compileExtends` vuelve sin compilar el resto. Rechazarlo es el comportamiento compatible.

### 11. `include`, filtros y archivos que no son Pug

`Include.filter` se parsea (`include:markdown ruta` llega como filtro `markdown` más la ruta; hay test de parser). `compileInclude` no lee el campo: lee el archivo, lo parsea como plantilla y, si hay caché, guarda el HTML.

Pug, además:

- si la ruta no termina en `.pug`, `.jade` (ni, aquí, `.zpug`), inserta el archivo como texto, sin parsearlo;
- `:nombre` al inicio de una línea es un filtro de bloque sobre el texto indentado;
- los filtros no vienen dentro del compilador. El llamador registra `filters.markdown = fn(texto) -> texto`.

Forma correcta: un mapa nombre → función en el compilador, vacío por defecto. No enlazar un markdown.

- `include` sin filtro y con extensión de plantilla: el camino actual.
- `include` sin filtro y con otra extensión: volcar el archivo como texto, escapando como HTML solo si se decide igual que Pug (Pug lo inserta crudo).
- `include:nombre`: leer como texto y pasar el filtro. Si el nombre no está registrado, error de compilación con el nombre, no un intento de parsear Markdown como Pug.
- Bloque `:nombre`: mismo estado de texto multilínea que `etiqueta.` (punto 4), luego el filtro. Hace falta aceptar `:` + identificador en `parseStatement`. Hoy `:` es `Colon` y cae en `UnexpectedToken`.

La caché de `compileInclude` tiene que formar la clave con el nombre del filtro y el contenido ya filtrado. Si no, un `include` y un `include:markdown` del mismo archivo comparten HTML.

### 12. Doctype con nombre, y la barra de autocierre

`doctype html` funciona porque el compilador escribe `<!DOCTYPE ` más el resto de la línea. `doctype xml` escribe `<!DOCTYPE xml>`. Pug escribe `<?xml version="1.0" encoding="utf-8" ?>`. `strict`, `transitional`, `frameset`, `1.1`, `basic`, `mobile` y `plist` tienen expansiones fijas.

Forma correcta: una tabla estática en `compileDocument`. Lo que no esté en la tabla se emite como `<!DOCTYPE valor>`, que es el caso `custom` y el `html`.

`is_self_closing` sale siempre en `false` desde `parseTag`. Solo la lista void cierra el tag sin hijos, y siempre con `>`. Pug acepta `componente/` y, con doctype XML, emite `/>`.

Forma correcta: reconocer `/` al final del tag (después de atributos, texto o código) y poner `is_self_closing`. Al escribir, si el doctype activo es XML, usar `/>`; si no, `>` en los void y en los marcados con `/`. Guardar el doctype en el compilador cuando se emite, porque un include puede aparecer después.

### 13. Nombre de etiqueta interpolado y etiqueta en línea

`#{tag}` al inicio de línea ya puede salir del lexer como interpolación, pero `parseStatement` no acepta ese token. `#[strong texto]` dentro de un texto no existe: `scanText` solo se detiene en `#{` y `!{`.

Forma correcta:

- Como sentencia, una interpolación inicial es el nombre de la etiqueta. Se evalúa, se valida que sea un nombre de tag (letras, dígitos, `-`, `:`), y el resto de la línea (clases, id, atributos, texto) se parsea como en `parseTag`.
- Dentro de texto, `#[` abre una etiqueta anidada que se parsea hasta el `]` equilibrado, con la misma gramática de tag. El nodo es un hijo `Tag`, no un `Text`. El estado `Text` tiene que ceder el control al volver, igual que ya lo hace con `#{`.

## Qué no va a llegar a 100 %

mujs 1.3.9 implementa ES5.1. Una plantilla que use `const`, flechas, `each {a, b} in items`, comillas invertidas o valores por defecto en la firma del mixin no tiene implementación posible en este motor. El reescritor de `?.` cubre un solo operador y parte cadenas por `?.`; no es un parser de ES6. Seguir añadiendo reescritores para cada sintaxis nueva no es la vía: se rompe en cuanto la expresión no es una cadena de propiedades.

Generar una función de render por plantilla, que es lo que hace Pug, sí resolvería de una vez el ámbito, el `while`, la verdad y los mixins, porque todo eso pasaría a ser JavaScript. También sustituye `compileConditional`, `compileLoop` y `compileMixinCall`, y sigue topando en ES5 en cuanto la función la ejecuta mujs. Es una sustitución del caminante, no un parche encima. Los puntos de arriba son la forma de acercarse sin esa sustitución. Tiene sentido hacerla solo si, después de los puntos 1 a 3 y 8, el límite del `eval` suelto se queda corto.

Pretty-print no forma parte de la compatibilidad del lenguaje. `formatter.prettyPrintHtml` reformatea el HTML ya emitido. El parámetro `include_comments` de `src/lib.zig` no llega al formatter.

## Orden

Cada paso deja la semántica de Pug en el sitio donde el código ya tiene el dato, y se puede probar solo.

1. `js_toboolean` en condiciones, y el slice de fuente para `if`, `while` y `case`. Desbloquea comparaciones con espacios y arregla `"false"`, `"0"` y `[]`.
2. `while` de verdad, `else` de `each`, y objetos con `Object.keys`. El AST y la mitad de `compileLoop` ya están.
3. Normalización de atributos, incluido el `!=` dentro de `()` leído desde el parser. Es lo que más se ve en plantillas reales después de los bucles.
4. Bloque `p.`, comentario con cuerpo, y `-` multilínea como fuente crudo. Los tres son “dejar de lexar una región como Pug”.
5. Pila de `block` de mixin, objeto `attributes`, y guardar/restaurar globales.
6. `extends` sin pisar `child_blocks`, y renderizar el `block` raíz del padre. La lista de mapas solo cuando haga falta el segundo nivel.
7. Tabla de doctypes, barra `/`, `#{tag}`, `#[…]`, `&attributes`.
8. Mapa de filtros e `include` de archivo crudo. Sin implementar ningún filtro concreto.

## Cómo comprobarlo

Un caso por comportamiento, compilado con el runtime actual, no solo parseado:

- `if "false"`, `if "0"`, `if []` emiten el ramo verdadero; `if 0` y `if ""` emiten el falso.
- `while count < 3` con `- count = count + 1` produce tres vueltas.
- `each val, key in obj` sobre `{a:1, b:2}` emite las dos claves; `each item in items` con lista vacía y `else` emite el `else`; con `null` también.
- `p.` conserva el salto de línea; un `span` indentado ahí sale como texto.
- `//` con un `p` hijo produce `<!-- <p></p> -->`; `//-` con el mismo hijo no produce nada.
- `-` seguido de dos líneas `var` deja ambas variables definidas.
- `div.a(class=["b"])` produce un solo `class="b a"`; `input(checked=false)` no lleva `checked`; `div(html!=raw)` no escapa.
- `+m` con bloque, y un `block` desnudo dentro del mixin, emite el bloque. Tras la llamada, el parámetro no sigue en el global.
- Un layout cuyo `block` está en la raíz del archivo usa el override del hijo.
- `doctype xml` produce la declaración XML. `include:noexiste x.md` falla con error de filtro y no intenta parsear el archivo.
