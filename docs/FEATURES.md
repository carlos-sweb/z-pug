# Pug v3 Language Reference

`z-pug` implements full Pug v3 syntax with **26/26 byte-for-byte HTML parity** verified against official `pug@3.0.4`, backed by `z-interpreter` (ECMAScript 2025).

## Tags, Shorthands & Doctypes

```pug
doctype html
html(lang="en")
  body
    .container#main          //- implicit <div>
      h1.title.bold Hello
      input(type="text" required)
```

Supported doctype shortcuts and rendering modes:

| Directive | Output | Mode |
|---|---|---|
| `doctype html` | `<!DOCTYPE html>` | HTML5 terse (`<input checked>`, `<img ...>`) |
| `doctype strict` | XHTML 1.0 Strict | Non-terse (`<input checked="checked"/>`, `<img .../>`) |
| `doctype transitional` | XHTML 1.0 Transitional | Non-terse |
| `doctype frameset` | XHTML 1.0 Frameset | Non-terse |
| `doctype 1.1` / `basic` / `mobile` / `plist` | Standard W3C/Apple DOCTYPE | Non-terse |
| `doctype xml` | `<?xml version="1.0" encoding="utf-8" ?>` | XML mode (`<input disabled="disabled"></input>`) |

## Dot Text Blocks, Block Expansion & Inline Tags

### Dot Text Blocks (`tag.`)
Preserves relative indentation and newlines while supporting `#{...}`, `!{...}`, and `#[...]` interpolation:

```pug
- var who = 'World'
p.
  Hello #{who}
    indented line
script.
  if (a < b) {
    console.log("ok");
  }
```

### Block Expansion (`:`)
```pug
ul: li: a(href="/") Home
a(href="/"): img(src="logo.png" alt="Logo")
```

### Inline Tag Interpolation (`#[...]`)
Supports arbitrary nesting, shorthands, and attributes:

```pug
p This is #[strong very #[em important]] text.
p Visit #[a.ext(href="https://example.com") Example] now.
```

## Interpolation & JavaScript Code

`z-pug` embeds `z-interpreter` (ES2025), supporting optional chaining (`?.`), nullish coalescing (`??`), arrow functions, template literals, and `let`/`const`.

```pug
//- Single-line & multiline unbuffered code
- var greeting = 'Hello'
-
  const a = 10
  const b = 32
  const sum = a + b

//- Buffered (HTML-escaped) and unescaped output
p= sum
p Hello #{user?.name ?? 'Guest'}
div!= rawHtml
p Raw: !{rawHtml}
```

## Advanced Attributes

### `&attributes(obj)` Spread
```pug
- var extra = { 'data-id': '42', class: 'dyn', disabled: true }
div.base(title="hi")&attributes(extra)
```

### `class` Merging
Combines `.shorthand`, static strings, arrays, objects, and `&attributes`:

```pug
div.base(class="str" class=['a', 'b'] class={active: true, hidden: false})
//- <div class="base str a b active"></div>
```

### `style` Objects
```pug
div(style={color: 'red', background: 'green'})
//- <div style="color:red;background:green;"></div>
```

### Dynamic Boolean, `null`, and `undefined` Attributes
- `false`, `null`, `undefined` → attribute omitted.
- `true` → `checked` in HTML5 terse mode; `checked="checked"` in non-terse XHTML/XML modes.

```pug
doctype html
input(type="checkbox" checked=true disabled=false value=null title=undefined)
//- <!DOCTYPE html><input type="checkbox" checked>
```

## Control Flow

### Conditionals (`if` / `else if` / `else` / `unless`)
```pug
if user?.isAdmin
  p Admin panel
else if user
  p Member panel
else
  p Sign in

unless isMuted
  p Notifications on
```

### Loops (`each ... in ...` + `else`, and `while`)
Supports iterating arrays and plain objects (`each val, key in obj`):

```pug
ul
  each item, idx in items
    li #{idx}: #{item}
  else
    li No items

- var n = 0
ul
  while n < 3
    li= n++
```

### `case` / `when` (Fall-Through & Block Expansion)
```pug
case status
  when 'a'
  when 'b'
    p Matched A or B
  when 'c': p Matched C
  default: p Other
```

## Mixins

Supports arguments, default parameter values, caller `block` slots (`if block`), and `attributes` forwarding:

```pug
mixin pet(name='cat', sound='meow')
  p #{name} says #{sound}

mixin card(title)
  section.card&attributes(attributes)
    h2= title
    if block
      block
    else
      p Empty

+pet
+pet('dog', 'woof')
+card('Profile')(class='featured' data-id='7')
  p Body content
```

## Template Composition & Filters

### Inheritance (`extends` / `block` / `append` / `prepend`)
```pug
//- layout.pug
html
  head
    block head
      link(rel="stylesheet" href="/base.css")
  body
    block content

//- page.pug
extends layout.pug
append head
  script(src="/page.js")
block content
  h1 Welcome
```

### Includes (`.pug`/`.zpug` and Plain-Text)
- `.pug` and `.zpug` files are parsed and compiled as Pug templates.
- Non-Pug files (`.css`, `.js`, `.html`, `.txt`, etc.) are inserted verbatim:

```pug
style
  include styles.css
p
  include disclaimer.txt
```

### Filters (`:plain`, `:cdata`, `:escape`, and Custom Hooks)
```pug
:plain
  raw text
:cdata
  a < b && c > d
:escape
  <div>escaped</div>
```

Custom filters can be registered in Zig via `Compiler.filter_fn` (see [ZIG_API.md](ZIG_API.md)).
