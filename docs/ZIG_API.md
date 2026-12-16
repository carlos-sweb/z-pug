# Native Zig API (`z_pug`)

`z-pug` exports the `z_pug` Zig module (requiring **Zig 0.17+**) with zero C JS runtime dependencies.

## Package Setup

Add `z-pug` to your `build.zig.zon`:

```zig
.dependencies = .{
    .z_pug = .{
        .url = "https://github.com/carlos-sweb/z-pug/archive/refs/tags/v4.1.0.tar.gz",
        .hash = "...",
    },
},
```

Wire the module in your `build.zig`:

```zig
const zpug_dep = b.dependency("z_pug", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("z_pug", zpug_dep.module("z_pug"));
```

## Exported Symbols (`src/lib.zig`)

- **Pipeline**: `Tokenizer`, `Parser`, `Compiler`, `AstNode`, `ast`
- **JS Runtime**: `JsRuntime`, `JsValue`, `runtime`, `jsValueFromString`, `jsValueFromInt`, `jsValueFromFloat`, `jsValueFromBool`
- **Caching & Formatting**: `TemplateCache`, `hashSource`, `formatter` (`prettyPrintHtml`, `minifyHtml`, `isVoidElement`)
- **Safety Limits**: `limits`

## End-to-End Compilation Example

```zig
const std = @import("std");
const z_pug = @import("z_pug");

pub fn renderPage(allocator: std.mem.Allocator) ![]const u8 {
    var threaded: std.Io.Threaded = .init(allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    const template =
        \\doctype html
        \\html
        \\  body
        \\    h1 Hello #{user.name}!
        \\    ul
        \\      each item in items
        \\        li= item
    ;

    // 1. Parse template into an AST (owned by parser's arena)
    var parser = try z_pug.Parser.init(allocator, template);
    defer parser.deinit();
    const tree = try parser.parse();

    // 2. Initialize pure-Zig ES2025 runtime and bind context
    var js = try z_pug.JsRuntime.init(allocator);
    defer js.deinit();

    const parsed_user = try std.json.parseFromSlice(
        std.json.Value,
        allocator,
        "{\"name\":\"Alice\"}",
        .{},
    );
    defer parsed_user.deinit();
    try js.setObjectFromJson("user", parsed_user.value.object);

    const parsed_items = try std.json.parseFromSlice(
        std.json.Value,
        allocator,
        "[\"Zig\",\"Pug\",\"ES2025\"]",
        .{},
    );
    defer parsed_items.deinit();
    try js.setArrayFromJson("items", parsed_items.value.array.items);

    // 3. Compile AST to HTML (caller owns returned slice)
    var compiler = try z_pug.Compiler.init(io, allocator, js);
    defer compiler.deinit();

    return try compiler.compile(tree);
}
```

## Template Caching (Deterministic LRU)

`TemplateCache` uses Wyhash (`hashSource`) for source-change detection and a monotonic `u64` access sequence for deterministic LRU eviction (zero clock syscalls):

```zig
var cache = z_pug.TemplateCache.init(io, allocator, 128); // max 128 entries (0 = unlimited)
defer cache.deinit();

const hash = z_pug.hashSource(source);
const html = if (cache.getIfValid("index.pug", hash)) |cached|
    try allocator.dupe(u8, cached)
else blk: {
    const rendered = try compiler.compile(tree);
    try cache.put("index.pug", rendered, hash);
    break :blk rendered;
};
defer allocator.free(html);
```

## HTML Formatting (`formatter`)

```zig
const pretty = try z_pug.formatter.prettyPrintHtml(allocator, html);
defer allocator.free(pretty);

const compact = try z_pug.formatter.minifyHtml(allocator, pretty);
defer allocator.free(compact);
```

## Custom Filter Hook (`Compiler.filter_fn`)

Register custom `:filter` handlers without modifying the compiler:

```zig
fn upperFilter(alloc: std.mem.Allocator, name: []const u8, content: []const u8) !?[]u8 {
    if (!std.mem.eql(u8, name, "upper")) return null;
    const out = try alloc.alloc(u8, content.len);
    for (content, 0..) |c, i| out[i] = std.ascii.toUpper(c);
    return out;
}

compiler.filter_fn = upperFilter;
```

Return `null` from `filter_fn` to fall back to built-in filters (`:plain`, `:cdata`, `:escape`).

## Memory Ownership Rules

- `Parser.parse()` allocates all AST nodes in `parser.arena`; keep `parser` alive until `compiler.compile(tree)` completes, then `defer parser.deinit()`.
- `Compiler.compile(tree)` returns a newly allocated `[]const u8` owned by the caller (`defer allocator.free(html)`).
- `JsRuntime.init(allocator)` returns a heap-allocated `*JsRuntime`; always pair with `defer js.deinit()`.
- `Compiler.init(io, allocator, js)` borrows `js` and returns `*Compiler`; always pair with `defer compiler.deinit()`.
