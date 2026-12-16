# z-pug

[![Zig 0.17](https://img.shields.io/badge/Zig-0.17-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/)
[![Pug v3 Parity](https://img.shields.io/badge/Pug%20v3%20Parity-26%2F26%20(100%25)-brightgreen)](docs/BENCHMARKS.md)
[![Unit Tests](https://img.shields.io/badge/Zig%20Tests-83%2F83%20(0%20leaks)-brightgreen)](docs/SECURITY.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A high-performance, **100% pure-Zig** Pug v3 template engine powered by [`z-interpreter`](https://github.com/carlos-sweb/z-interpreter) (ECMAScript 2025). Zero C JavaScript runtime dependencies (no `mujs`, no Node.js), full byte-for-byte HTML parity against official `pug@3.0.4`, hardened anti-DoS limits, and **2.2x–175x faster** than `pug.render`.

```pug
doctype html
html(lang="en")
  head
    meta(charset="utf-8")
    title #{title}
  body(class={dark: dark, light: !dark})
    h1 Hello, #{user?.name ?? 'Guest'}!
    ul: each item in items
      li= item
```

## Quick Start

### Build from Source

Requires **Zig 0.17+**:

```bash
git clone https://github.com/carlos-sweb/z-pug
cd z-pug
zig build -Doptimize=ReleaseFast              # Builds zig-out/bin/zpug
zig build lib-shared -Doptimize=ReleaseFast   # Builds zig-out/lib/libz-pug.so
zig build test                                # Runs 83/83 unit tests (0 leaks)
```

### CLI (`zpug`)

```bash
./zig-out/bin/zpug page.pug --vars data.json --stdout
./zig-out/bin/zpug -i page.pug -o index.html --var title="Home" -m
```

### Zig Library (`z_pug`)

```zig
const std = @import("std");
const z_pug = @import("z_pug");

pub fn main() !void {
    const allocator = std.heap.c_allocator;
    var threaded: std.Io.Threaded = .init(allocator, .{});
    defer threaded.deinit();

    var parser = try z_pug.Parser.init(allocator, "p Hello #{name}!");
    defer parser.deinit();
    const tree = try parser.parse();

    var js = try z_pug.JsRuntime.init(allocator);
    defer js.deinit();
    try js.setString("name", "World");

    var compiler = try z_pug.Compiler.init(threaded.io(), allocator, js);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer allocator.free(html); // "<p>Hello World!</p>"
}
```

## Highlights & Documentation

- **100% Pure-Zig ES2025**: Native `?.`, `??`, arrow functions, template literals, `let`/`const`, and direct native JSON binding without `eval`.
- **Verified Pug v3 Parity**: **26/26** byte-for-byte HTML parity against `pug@3.0.4` and **83/83** Zig unit tests with **0 memory leaks**.
- **Production Security**: Explicit anti-DoS limits, path traversal protection on `include`/`extends`, and null-safe C-ABI v1 FFI.

| Guide | Contents |
|---|---|
| [docs/FEATURES.md](docs/FEATURES.md) | Full Pug v3 syntax reference (dot blocks, inline tags, `&attributes`, control flow, mixins, filters) |
| [docs/CLI.md](docs/CLI.md) | `zpug` CLI flags, JSON/CSV variable loaders, stdin/stdout, formatting, exit codes |
| [docs/ZIG_API.md](docs/ZIG_API.md) | Native Zig package integration (`z_pug`), `JsRuntime`, `TemplateCache`, `formatter`, custom filters |
| [docs/C_ABI.md](docs/C_ABI.md) | C-ABI v1 (`libz-pug.so` / `libz-pug.a`) exported symbols, C and `bun:ffi` examples |
| [docs/SECURITY.md](docs/SECURITY.md) | Anti-DoS bounds (`src/limits.zig`), path traversal guard, XSS escaping, memory safety |
| [docs/BENCHMARKS.md](docs/BENCHMARKS.md) | Native pure-Zig and in-process FFI benchmarks vs `pug@3.0.4` with reproduction steps |

## Benchmark Snapshot

Measured in-process (`libz-pug.so` via `bun:ffi` vs `pug.render` from `pug@3.0.4` on Bun 1.4.5, Zig `ReleaseFast`, **100% byte-for-byte HTML parity** verified before timing):

| Workload | Output | `z-pug` (ms) | `pug.render` (ms) | Speedup |
|---|---:|---:|---:|---:|
| 1. Simple page | 363 B | `0.0054` | `0.8351` | **153.67x** |
| 2. Dashboard / Mixins | 339 B | `0.0230` | `1.4168` | **61.51x** |
| 3. Large table (1,000 rows) | 126,479 B | `1.0677` | `2.3634` | **2.21x** |
| 4. Static-heavy template | 6,929 B | `0.0483` | `8.4586` | **175.29x** |

See [docs/BENCHMARKS.md](docs/BENCHMARKS.md) for full native pure-Zig throughput (up to **210,003 ops/s** and **138.39 MB/s**) and reproduction commands.

## License

MIT — see [LICENSE](LICENSE).
