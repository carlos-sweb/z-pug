# Benchmarks & Performance

All benchmark workloads are verified for **100% byte-for-byte HTML parity** against official `pug@3.0.4` before timing.

- **Environment**: Linux x86_64, Zig 0.17 (`-Doptimize=ReleaseFast`), Bun `1.4.5`, reference `pug@3.0.4`.
- **Parity**: **26/26** differential tests (`tests/diff_pug.ts`) + **4/4** benchmark workloads verified exact byte-for-byte HTML equality.

## 1. Native Pure-Zig (`zig build bench -Doptimize=ReleaseFast`)

Measures full end-to-end `parse + compile + render` in pure Zig with zero FFI overhead ([`benchmarks/bench_native.zig`](../benchmarks/bench_native.zig)):

| Workload | Output | Avg Latency | Throughput | Bandwidth |
|---|---:|---:|---:|---:|
| 1. Simple page | 363 B | `4.76 µs` | 210,003 ops/s | 72.70 MB/s |
| 2. Dashboard / Mixins | 339 B | `20.49 µs` | 48,807 ops/s | 15.78 MB/s |
| 3. Large table (1,000 rows) | 126,479 B | `1,251.65 µs` | 799 ops/s | 96.37 MB/s |
| 4. Static-heavy template | 6,719 B | `46.30 µs` | 21,597 ops/s | 138.39 MB/s |

## 2. In-Process FFI (`libz-pug.so` via `bun:ffi` vs `pug@3.0.4`)

Measures `zigpug_compile` (full parse + compile + render across C-ABI v1) against `pug.render` (compile + render) and precompiled `pug.compile` ([`benchmarks/bench_vs_pug.ts`](../benchmarks/bench_vs_pug.ts)):

| Workload | Output | `z-pug` (ms) | `pug.render` (ms) | vs `pug.render` | `pug.compile` (ms) | `z-pug` ops/s |
|---|---:|---:|---:|---:|---:|---:|
| 1. Simple page | 363 B | `0.0054` | `0.8351` | **153.67x** | `0.0004` | 184,006 |
| 2. Dashboard / Mixins | 339 B | `0.0230` | `1.4168` | **61.51x** | `0.0010` | 43,412 |
| 3. Large table (1,000 rows) | 126,479 B | `1.0677` | `2.3634` | **2.21x** | `0.7955` | 937 |
| 4. Static-heavy template | 6,929 B | `0.0483` | `8.4586` | **175.29x** | `0.0028` | 20,723 |

## Hot-Path Optimizations

1. **Zero-allocation chunked escaping** (`src/compiler/escaping.zig`): `escapeHtmlInto` and `escapeCommentInto` copy contiguous safe slices directly into `Compiler.output` without intermediate allocations.
2. **Zero-parse JS fast-path** (`src/runtime.zig`): `tryFastEval` resolves plain identifiers, dotted property chains (`a.b.c`), logical negation (`!a.b`), and simple literals directly against `JSObject` / global environments without invoking the JS lexer/parser.
3. **Flat `class` / `style` object-literal fast-path** (`src/compiler/mod.zig`): `tryFastClassObject` and `tryFastStyleObject` evaluate `{active: row.active, inactive: !row.active}` directly in Zig without creating temporary `JSObject` allocations per row.
4. **Native `each` iteration** (`src/compiler/mod.zig`): iterates `JSArray` slices and `JSObject` keys directly in Zig, binding loop variables via `setRawGlobal` / `setNumber` with zero JS parsing per iteration.
5. **Compile-time lookups & deterministic LRU**: `comptime std.StaticStringMap(void)` for HTML void elements (`src/formatter.zig`), 4 KiB initial output buffer pre-reservation, and monotonic `u64` LRU eviction in `TemplateCache` (`src/cache.zig`).

## Reproduce Locally

```bash
# 1. Unit tests (83/83, 0 leaks) + ReleaseFast CLI & shared library
zig build test
zig build -Doptimize=ReleaseFast
zig build lib-shared -Doptimize=ReleaseFast

# 2. Install reference pug@3.0.4 in /tmp (keeps repo clean)
mkdir -p /tmp/pug-ref && (cd /tmp/pug-ref && bun add pug)

# 3. Run 26-case differential HTML parity suite
NODE_PATH=/tmp/pug-ref/node_modules bun tests/diff_pug.ts

# 4. Run native pure-Zig micro-benchmark
zig build bench -Doptimize=ReleaseFast

# 5. Run in-process FFI benchmark vs pug@3.0.4
NODE_PATH=/tmp/pug-ref/node_modules bun benchmarks/bench_vs_pug.ts
```
