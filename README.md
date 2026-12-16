[Espanol](README.es.md) | English

# zig-pug

A high-performance template engine inspired by [Pug](https://pugjs.org/), implemented in Zig with full JavaScript support.

```zpug
doctype html
html(lang="en")
  head
    title #{pageTitle.toUpperCase()}
  body
    h1.greeting Hello #{name}!
    p Age next year: #{age + 1}
    if isActive
      p.status Active user
    each item in items
      li= item
```

## 🎯 Features

- ✅ **Full Pug v3 syntax & 100% HTML parity** - Verified **26/26 byte-for-byte** against official `pug@3.0.4`
- ✅ **100% Pure-Zig JavaScript (ES2025)** - Powered by [`z-interpreter`](https://github.com/carlos-sweb/z-interpreter) (zero C JS engine dependencies; native `?.`, `??`, arrow functions, template literals, `let`/`const`, destructuring)
- ✅ **Dot text blocks & inline tags** - `script.`, `style.`, `p.`, block expansion (`ul: li: a`), and nested inline tag interpolation (`#[strong very #[em important]]`)
- ✅ **Advanced attributes** - `&attributes(obj)`, `class` merging (shorthand + string + array + object), `style` objects, and dynamic boolean/`null`/`undefined` attributes (HTML5 terse, XHTML, and XML doctypes)
- ✅ **Complete control flow** - `if`/`else if`/`else`/`unless`, `each ... else`, `while`, `case`/`when` fall-through & block expansion, and multiline unbuffered `-` code blocks
- ✅ **Complete mixins** - `block` slot (`if block`), caller `attributes` object (`&attributes(attributes)`), and default parameter values (`mixin pet(name='cat')`)
- ✅ **Composition & filters** - `extends`/`block`, plain-text `include` (`.css`, `.js`, `.html`, `.txt`), built-in filters (`:plain`, `:cdata`, `:escape`), and extensible `Compiler.filter_fn` hook
- ✅ **Hardened security & memory safety** - Explicit anti-DoS limits ([`src/limits.zig`](src/limits.zig)), path traversal protection on `include`/`extends`, null-safe C-ABI v1 FFI boundary, HTML/comment XSS escaping, and **0 memory leaks** verified under `std.testing.allocator`
- ✅ **C / C++ / FFI & CLI** - Static/shared library (`libzig-pug.so`/`.a`) with C-ABI v1 + standalone `zpug` CLI
- ⚡ **High throughput** - **2.2x–175x faster** than `pug.render` (`pug@3.0.4`) with up to **210,000 renders/sec** in pure Zig
- ✅ **Verified test suite** - **83/83 Zig unit tests (0 leaks)** + **26/26 differential tests vs `pug@3.0.4`**

> **Platform Notes:**
> - **Termux/Android**: CLI binary works perfectly. Node.js addon compiles but cannot be loaded due to Android restrictions. See [docs/en/TERMUX.md](docs/en/TERMUX.md).
> - **Windows**: Pre-compiled binaries temporarily unavailable due to MinGW/MSVC toolchain incompatibility. Windows users can:
>   - Build locally with [MinGW-w64/MSYS2](https://www.msys2.org/)
>   - Use [WSL (Windows Subsystem for Linux)](https://learn.microsoft.com/windows/wsl/install)
>   - We're actively working on a solution. Track progress in [GitHub Issues](https://github.com/carlos-sweb/zig-pug/issues).

## 📦 Installation

### Requirements

- **Zig 0.17.0** ([download](https://ziglang.org/download/))

### Clone and build

```bash
git clone https://github.com/carlos-sweb/zig-pug
cd zig-pug
zig build
```

### Install (optional)

```bash
# Install system-wide
make install

# Uninstall
make uninstall
```

### Run

```bash
# Run the compiled binary
./zig-out/bin/zpug template.zpug

# Or if installed
zpug template.zpug
```

## CLI - Command Line Interface

zig-pug includes a powerful command line interface:

```bash
# Compile file to stdout
zpug template.zpug

# Compile with output file
zpug -i template.zpug -o output.html

# With variables (simple)
zpug template.zpug --var name=Alice --var age=25

# With arrays (CSV format)
zpug template.zpug --array items=apple,banana,orange

# With JSON (objects and complex structures)
zpug template.zpug --json user='{"name":"Alice","age":30}'

# With JSON file (arrays, objects, nested data)
zpug template.zpug --vars data.json

# Pretty-print with comments (development mode)
zpug -p template.zpug -o dev.html

# Pretty-print without comments (readable mode)
zpug -F template.zpug -o readable.html

# Minify output (production mode)
zpug -m template.zpug -o minified.html

# Default (production: no comments, minified)
zpug template.zpug -o output.html

# From stdin
cat template.zpug | zpug --stdin > output.html
```

**Example with inline arrays and objects:**
```bash
# CSV arrays (simple values)
zpug template.zpug --array fruits=apple,banana,orange --array scores=95,87,92

# JSON objects
zpug template.zpug --json user='{"name":"Alice","age":30,"email":"alice@example.com"}'

# JSON arrays (for complex data)
zpug template.zpug --json items='["apple","banana","orange"]'

# Mix all types
zpug template.zpug \
  --var title="Dashboard" \
  --array tags=prod,stable \
  --json user='{"name":"Alice","role":"admin"}' \
  --format
```

**Example JSON variables file:**
```json
{
  "user": {
    "name": "Alice",
    "age": 30,
    "email": "alice@example.com"
  },
  "items": ["apple", "banana", "orange"],
  "active": true
}
```

**[See complete CLI documentation](docs/en/CLI.md)**

## 🚀 Quick Start

### Example: Complete Page

**template.zpug:**
```zpug
doctype html
html(lang="en")
  head
    meta(charset="UTF-8")
    title #{pageTitle}
  body
    - var greeting = "Hello"
    h1.main-title= greeting + " " + userName

    if isLoggedIn
      p.status Welcome back, #{userName}!
      ul.menu
        each item in menuItems
          li
            a(href=item.url)= item.title
    else
      p Please log in

    mixin button(text, type)
      button(class=type)= text

    +button("Click me", "btn-primary")
```

**Compile with:**
```bash
zpug template.zpug --vars data.json -o output.html
```

**Output:**
```html
<!DOCTYPE html><html lang="en"><head><meta charset="UTF-8"><title>My Page</title></head><body><h1 class="main-title">Hello Alice</h1><p class="status">Welcome back, Alice!</p><ul class="menu"><li><a href="/home">Home</a></li><li><a href="/profile">Profile</a></li></ul><button class="btn-primary">Click me</button></body></html>
```

## Supported Pug Syntax

### Doctype

```zpug
doctype html
// Output: <!DOCTYPE html>

doctype xml
// Output: <?xml version="1.0" encoding="utf-8" ?>
```

### Tags and Attributes

```zpug
// Simple tags
div
p Hello
span World

// Multiple classes (concatenated)
div.box.highlight.active
// Output: <div class="box highlight active">

// Classes and IDs
div.container
p#main-text
button.btn.btn-primary#submit

// Implicit divs (NEW in v4.0.0!)
.wrapper                    // <div class="wrapper">
#header                     // <div id="header">
(data-role="main")          // <div data-role="main">
#app.container(data-v="2")  // <div id="app" class="container" data-v="2">

// Attributes (static)
a(href="https://example.com" target="_blank") Link
input(type="text" name="username" required)

// Attributes (dynamic expressions)
- var myClass = "active"
- var myUrl = "/home"
button(class=myClass) Click
a(href=myUrl) Link
// Output: <button class="active">Click</button>

// Complex expressions (v4.0.0+)
- var alertType = "success"
- var userId = 42
div(class="alert alert-"+alertType)
div(id="user-"+userId)
// Output: <div class="alert alert-success">
//         <div id="user-42">

// Operators: +, -, ., [], <, >
a(href=user.profile.url) Profile
div(data-first=items[0]) First Item

// Multiple lines
div(
  class="card"
  id="user-card"
  data-user-id="123"
)
```

### Buffered and Unbuffered Code

```zpug
// Unbuffered code (executes but doesn't output)
- var name = "Alice"
- var age = 30
- var doubled = age * 2

// Buffered code inline (tag= syntax)
p= name
// Output: <p>Alice</p>

h1= name.toUpperCase()
// Output: <h1>ALICE</h1>

// Unescaped buffered code (tag!=)
- var html = "<strong>Bold</strong>"
div= html
// Output: <div>&lt;strong&gt;Bold&lt;/strong&gt;</div>

div!= html
// Output: <div><strong>Bold</strong></div>
```

### JavaScript Interpolation

```zpug
// Simple variables
p Hello #{name}

// String methods
p #{name.toUpperCase()}
p #{email.toLowerCase()}

// Arithmetic
p Age: #{age}
p Next year: #{age + 1}
p Double: #{age * 2}

// Objects (from JSON)
p Name: #{user.name}
p Email: #{user.email}
p Age: #{user.age}

// Arrays (from JSON)
p First: #{items[0]}
p Count: #{items.length}

// Complex expressions
p Full: #{firstName + ' ' + lastName}
p Status: #{age >= 18 ? 'Adult' : 'Minor'}

// Math
p Max: #{Math.max(10, 20)}
p Random: #{Math.floor(Math.random() * 100)}
```

### HTML Escaping (XSS Security)

All interpolations are automatically escaped for security:

```zpug
// Escaped by default (safe)
p #{userInput}
// Input: <script>alert('xss')</script>
// Output: <p>&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;</p>

// Unescaped (for trusted HTML only)
p !{trustedHtml}
// Input: <strong>Bold</strong>
// Output: <p><strong>Bold</strong></p>
```

**Escaped characters:** `&` `<` `>` `"` `'`

**⚠️ Security:** Only use `!{}` with HTML you control. Never with user input.

### Conditionals

Full support for `if`, `else`, `else if`, and `unless` with complete JavaScript expressions:

```zpug
// Basic if/else
if isLoggedIn
  p Welcome back!
else
  p Please log in

// Multiple else if (unlimited chaining)
if score > 90
  p Grade A
else if score > 80
  p Grade B
else if score > 70
  p Grade C
else
  p Grade F

// unless (negation)
unless isAdmin
  p Access denied

// Property access
if user.isPremium
  p Premium features enabled
else
  p Upgrade to premium

// Comparison operators (>, <, >=, <=, ==)
if age >= 18
  p Adult content
else if age >= 13
  p Teen content
else
  p Kids content

// Logical operators (&&, ||)
if age >= 18 && hasLicense
  p Can drive
else
  p Cannot drive

// String equality
if status == "active"
  p Account active
else if status == "pending"
  p Pending approval
else
  p Account inactive

// Complex expressions
if (isAdmin || isModerator) && user.isActive
  p Administrative access
else
  p Regular access

// Array length checks
if items.length > 0
  p Cart has #{items.length} items
else
  p Cart is empty

// Nested conditions
if user.isActive
  if user.isPremium
    p Premium active user
  else
    p Regular active user
else
  p Inactive account
```

**Supported features:**
- ✅ Property access: `user.isPremium`, `array.length`
- ✅ Comparison operators: `>`, `<`, `>=`, `<=`, `==`
- ✅ Logical operators: `&&` (AND), `||` (OR)
- ✅ String equality: `status == "active"`
- ✅ Unlimited `else if` chaining
- ✅ Nested conditionals
- ✅ Complex combined expressions

### Loops

```zpug
// Each with arrays
each item in items
  li= item

// Each with index
each item, i in items
  li #{i}: #{item}

// Optional chaining (NEW!) - Works everywhere
// Safely access properties that may not exist

// In interpolations
p #{user?.name}
p #{user?.profile?.bio}

// In buffered code
h1= user?.name
p= product?.description

// In attributes
a(href=user?.website)
div(class=item?.theme)

// In loops
each tag in product?.tags
  span.tag= tag

// Nested optional chaining
each item in data?.products?.featured
  li= item

// While loops
- var count = 0
while count < 5
  p Count: #{count}
  - count = count + 1
```

**Optional Chaining (`?.`):** Works in **all contexts** (interpolations, buffered code, attributes, loops). Eliminates manual `hasOwnProperty` checks. If the property doesn't exist, returns empty value—no errors thrown.

### Mixins with Arguments

```zpug
// Define mixin
mixin greeting(name)
  p Hello, #{name}!

mixin button(text, type)
  button(class=type)= text

// Use mixins
+greeting("World")
+greeting("Alice")

+button("Click me", "btn-primary")
+button("Cancel", "btn-secondary")

// Output:
// <p>Hello, World!</p>
// <p>Hello, Alice!</p>
// <button class="btn-primary">Click me</button>
// <button class="btn-secondary">Cancel</button>
```

### Template Inheritance (Extends/Block)

Build reusable layouts with template inheritance using `extends` and `block`:

```zpug
// layout.zpug - Base layout
doctype html
html
  head
    title
      block title
        | Default Title
  body
    header
      h1 My Website
    main
      block content
        p Default content
    footer
      block footer
        p © 2024

// page.zpug - Extends layout
extends layout.zpug

block title
  | Home Page

block content
  h2 Welcome
  p This replaces the default block content

// Output:
// <!DOCTYPE html>
// <html>
//   <head><title>Home Page</title></head>
//   <body>
//     <header><h1>My Website</h1></header>
//     <main>
//       <h2>Welcome</h2>
//       <p>This replaces the default block content</p>
//     </main>
//     <footer><p>© 2024</p></footer>
//   </body>
// </html>
```

**Block Modes:**

```zpug
// Replace (default) - Replaces parent block completely
block content
  p New content

// Append - Adds after parent block
block append content
  p Added after default

// Prepend - Adds before parent block
block prepend content
  p Added before default
```

**Path Syntax:**

```zpug
// Unquoted paths (recommended)
extends layout.zpug
extends ../layouts/base.zpug

// Quoted paths
extends "layout.zpug"
extends "../layouts/base.zpug"
```

**See [examples/extends/](examples/extends/) for complete working examples.**

### Comments

```zpug
//! Documentation comment (completely ignored)
//! Can appear before doctype declarations

//- Unbuffered comment (never in HTML)
//- This is only in source, never compiled

// Security: Comments are escaped
// Comment with --> injection attempt
// Output: <!-- Comment with - -> injection attempt -->
```

**Comment Types:**

| Syntax | Name | Processed? | In HTML? | Use Case |
|--------|------|------------|----------|----------|
| `//!` | Documentation | ❌ No | ❌ No | File metadata, author notes |
| `//-` | Unbuffered | ✅ Yes | ❌ No | Code comments |

**Comment Behavior:**

- **Documentation comments (`//!`)**: Completely ignored by tokenizer (can appear before `doctype`)
- **Production mode (default)**: All buffered comments (`//`) are **stripped** for minimal file size
- **Readable mode (`--format`)**: Pretty-print without comments
- **Unbuffered comments (`//-`)**: Always stripped in all modes

```bash
# Production: no comments, minified
zpug template.zpug -o output.html

# Readable: indentation without comments
zpug --format template.zpug -o output.html
```

This matches industry standards (Pug, HTML minifiers) where production output is optimized and development output is readable.

### UTF-8 Support

Full Unicode support for international characters in all template elements:

```zpug
doctype html
html(lang="es")
  head
    title Página en Español
  body
    h1 Bienvenido 🎉

    // Spanish
    p.información Este es un párrafo con acentos: José, María, Ángel

    // Portuguese
    p.português Programação em português com ã, õ, ç

    // French
    p.français Génération française avec é, è, ê, ç

    // German
    p#größe Deutsche Größe mit ä, ö, ü, ß

    // Emoji and symbols
    p Symbols: © ™ € £ ¥ • Emoji: 🚀 ✨ 💻 🌍
```

**Supported:**
- ✅ Accented characters in text: `á é í ó ú ñ ü ç`
- ✅ Accented characters in class names: `.información`
- ✅ Accented characters in IDs: `#descripción`
- ✅ Accented characters in comments: `// útil`
- ✅ Emoji and Unicode symbols: `🎉 © ™ €`
- ✅ All UTF-8 sequences (1-4 bytes)

## Programming API (Zig)

### Complete Example

```zig
const std = @import("std");
const parser = @import("src/parser/mod.zig");
const compiler = @import("src/compiler/mod.zig");
const runtime = @import("src/runtime.zig");
const formatter = @import("src/formatter.zig");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Create JavaScript runtime
    var js_runtime = try runtime.JsRuntime.init(allocator);
    defer js_runtime.deinit();

    // Set variables
    try js_runtime.setString("name", "Alice");
    try js_runtime.setNumber("age", 25);
    try js_runtime.setBool("active", true);

    // Parse template
    const source =
        \\doctype html
        \\html
        \\  body
        \\    h1= name
        \\    p Age: #{age}
    ;

    var pars = try parser.Parser.init(allocator, source);
    defer pars.deinit();
    const tree = try pars.parse();

    // Compile to HTML
    var comp = try compiler.Compiler.init(io, allocator, js_runtime);
    defer comp.deinit();
    const html = try comp.compile(tree);
    defer allocator.free(html);

    const pretty_html = try formatter.prettyPrintHtml(allocator, html);
    defer allocator.free(pretty_html);

    std.debug.print("{s}\n", .{html});
    std.debug.print("{s}\n", .{pretty_html});
}
```

### Working with JSON Data

```zig
// Set arrays
const items = [_][]const u8{ "apple", "banana", "orange" };
for (items) |item| {
    // Arrays are set via JavaScript code
    _ = try js_runtime.eval("var items = ['apple', 'banana', 'orange']");
}

// Set objects
_ = try js_runtime.eval("var user = {name: 'Bob', age: 30}");

// Access properties
const name = try js_runtime.eval("user.name");
defer allocator.free(name);
```

## Complete Documentation

### Getting Started
- **[GETTING-STARTED.md](docs/en/GETTING-STARTED.md)** - Step-by-step guide
- **[CLI.md](docs/en/CLI.md)** - Command line interface
- **[PUG-SYNTAX.md](docs/en/PUG-SYNTAX.md)** - Complete syntax reference

### Integration
- **[NODEJS-INTEGRATION.md](docs/en/NODEJS-INTEGRATION.md)** - Node.js integration (N-API)
- **[ZIG-PACKAGE.md](docs/en/ZIG-PACKAGE.md)** - Usage as Zig dependency
- **[TERMUX.md](docs/en/TERMUX.md)** - Compilation on Termux/Android

### Advanced
- **[LOOPS-INCLUDES-CACHE.md](docs/en/LOOPS-INCLUDES-CACHE.md)** - Loops, includes and cache
- **[API-REFERENCE.md](docs/en/API-REFERENCE.md)** - API documentation
- **[EXAMPLES.md](docs/en/EXAMPLES.md)** - Practical examples
- **[TESTS.md](docs/tests/README.md)** - Test documentation

## Testing & Verification

```bash
# Run all Zig unit tests (with std.testing.allocator leak detection)
zig build test

# Build ReleaseFast CLI and shared library
zig build -Doptimize=ReleaseFast
zig build lib-shared -Doptimize=ReleaseFast

# Run differential HTML parity suite against official pug@3.0.4
mkdir -p /tmp/pug-ref && (cd /tmp/pug-ref && bun add pug)
NODE_PATH=/tmp/pug-ref/node_modules bun tests/diff_pug.ts
```

**Verification status:**
- **83/83** Zig unit tests passing (**0 memory leaks**)
- **26/26** byte-for-byte HTML parity tests passing against official `pug@3.0.4`

## Benchmarks

All workloads are verified for **100% byte-for-byte HTML parity** against official `pug@3.0.4` before timing. Measured on Linux x86_64 with Zig `ReleaseFast` and Bun `1.4.5`.

### Native Pure-Zig (`zig build bench -Doptimize=ReleaseFast`)

| Workload | Output | Avg Latency | Throughput | Bandwidth |
|---|---:|---:|---:|---:|
| 1. Simple page | 363 B | 4.76 µs | 210,003 ops/s | 72.70 MB/s |
| 2. Dashboard / Mixins | 339 B | 20.49 µs | 48,807 ops/s | 15.78 MB/s |
| 3. Large table (1,000 rows) | 126,479 B | 1,251.65 µs | 799 ops/s | 96.37 MB/s |
| 4. Static-heavy template | 6,719 B | 46.30 µs | 21,597 ops/s | 138.39 MB/s |

### In-Process FFI (`libzig-pug.so` via `bun:ffi` vs `pug@3.0.4`)

| Workload | Output | `zig-pug` (ms) | `pug.render` (ms) | vs `pug.render` | `pug.compile` (ms) | `zig-pug` ops/s |
|---|---:|---:|---:|---:|---:|---:|
| 1. Simple page | 363 B | 0.0054 | 0.8351 | **153.67x** | 0.0004 | 184,006 |
| 2. Dashboard / Mixins | 339 B | 0.0230 | 1.4168 | **61.51x** | 0.0010 | 43,412 |
| 3. Large table (1,000 rows) | 126,479 B | 1.0677 | 2.3634 | **2.21x** | 0.7955 | 937 |
| 4. Static-heavy template | 6,929 B | 0.0483 | 8.4586 | **175.29x** | 0.0028 | 20,723 |

Reproduce locally:
```bash
zig build bench -Doptimize=ReleaseFast
zig build lib-shared -Doptimize=ReleaseFast
NODE_PATH=/tmp/pug-ref/node_modules bun benchmarks/bench_vs_pug.ts
```

## Architecture

zig-pug uses a **two-phase pure-Zig architecture** for processing templates:

```
Source (*.zpug / *.pug)
      ↓
  Tokenizer (lexical analysis)
      ↓
    Parser (syntactic analysis)
      ↓
      AST (abstract syntax tree)
      ↓
  Compiler ← Pure-Zig JS Runtime (z-interpreter, ES2025)
      ↓
    HTML (output)
```

### Security & Safety Limits

All untrusted template inputs are bounded by [`src/limits.zig`](src/limits.zig):
- `max_input_bytes` (16 MiB), `max_nodes` (500,000), `max_nesting_depth` (256)
- `max_include_depth` (32), `max_mixin_depth` (64), `max_loop_iterations` (100,000)
- Path traversal protection blocking `include`/`extends` paths that escape `base_path`
- Null-checked C-ABI v1 boundary in [`src/lib.zig`](src/lib.zig) and iterative (non-recursive) tokenization

## Performance Optimizations

- **Zero-allocation HTML & comment escaping** - Chunked `escapeHtmlInto` / `escapeCommentInto` writing directly into the output buffer
- **Zero-parse JS fast-path** - Direct `JSObject` property-chain resolution (`ident`, `a.b.c`, `!a.b`) and flat `class`/`style` object-literal evaluation without invoking the JS parser in tight loops
- **Native `each` loops** - Direct `JSArray`/`JSObject` binding per iteration with zero per-iteration JS eval
- **Compile-time lookups & deterministic LRU** - `comptime StaticStringMap` void elements and monotonic counter LRU in `TemplateCache`

## JavaScript Engine

zig-pug embeds [**z-interpreter**](https://github.com/carlos-sweb/z-interpreter), a 100% pure-Zig ECMAScript 2025 engine:

- **Zero C JS dependencies**: Pure Zig compilation across targets
- **Modern ES2025+ syntax**: Optional chaining (`?.`), nullish coalescing (`??`), arrow functions, template literals, `let`/`const`, destructuring, `String`/`Array`/`Object`/`Math`/`JSON` built-ins
- **Direct native binding**: JSON arrays and objects are constructed directly via `z-value` without generating or `eval`-ing JS source strings

## Project Status

### ✅ Completed (v4.1.0)

- [x] Replaced C `mujs` with 100% pure-Zig `z-interpreter` (ES2025)
- [x] Full Pug v3 feature parity (26/26 verified against `pug@3.0.4`)
- [x] Security & anti-DoS hardening (`src/limits.zig`, path traversal guard, hardened C-ABI v1 FFI)
- [x] Hot-path performance optimizations (2.2x–175x faster than `pug.render` across all 4 benchmark workloads)
- [x] 83/83 Zig unit tests with 0 memory leaks

### 🚧 In Progress

- [ ] Watch mode (`-w`)

### 📋 Roadmap

See [PLAN.md](docs/archive/PLAN.md) for the complete development plan.

## 📚 Documentation

### Technical Documentation

**Compilation Pipeline:**
- **[Tokenizer](docs/tokenizer.md)** ([Español](docs/tokenizer.es.md)) - Lexical analysis: state machine, token types, indentation handling
- **[Parser](docs/parser.md)** ([Español](docs/parser.es.md)) - Syntax analysis: recursive descent, AST building, error handling
- **[AST](docs/ast.md)** ([Español](docs/ast.es.md)) - Abstract Syntax Tree: node types, structure, visitor pattern
- **[Compiler](docs/compiler.md)** ([Español](docs/compiler.es.md)) - HTML generation: JavaScript evaluation, security, template features

**Language APIs:**
- **[C/C++ Guide](docs/c.md)** ([Español](docs/c.es.md)) - Getting started guide for using zig-pug from C/C++
- **[C API Reference](docs/c-api.md)** ([Español](docs/c-api.es.md)) - Complete C API reference with examples, error handling, and thread safety
- **[Node.js API](nodejs/README.md)** - Node.js addon documentation with TypeScript support

**Additional Resources:**
- **[CLI Documentation](docs/en/CLI.md)** - Complete command-line interface guide
- **[C Examples](examples/c/)** - Complete C examples with Makefile and CMake
- **[pkg-config Usage](docs/PKGCONFIG.md)** - Using zpug from C/C++ projects

### Language-Specific Guides

- **English:**
  - [CLI Guide](docs/en/CLI.md)
  - [Termux/Android Support](docs/en/TERMUX.md)
- **Español:**
  - [Guía CLI](docs/es/CLI.md)

## Contributing

Contributions are welcome! Please:

1. Fork the project
2. Create a branch (`git checkout -b feature/AmazingFeature`)
3. Commit your changes (`git commit -m 'Add AmazingFeature'`)
4. Push to the branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

## License

MIT License - see [LICENSE](LICENSE) for details

## Acknowledgments

- [Pug](https://pugjs.org/) - Original inspiration
- [Zig](https://ziglang.org/) - Programming language
- [z-interpreter](https://github.com/carlos-sweb/z-interpreter) - Pure-Zig ECMAScript 2025 engine

## Support

- **Issues**: [GitHub Issues](https://github.com/carlos-sweb/zig-pug/issues)

---

**Made with ❤️ in pure Zig 0.17**