# Security & Safety Architecture

`z-pug` is hardened for untrusted template inputs, hostile nesting/loops, and safe C-ABI FFI embedding.

## Anti-DoS Bounds (`src/limits.zig`)

All resource-intensive stages enforce explicit compile-time constants defined in [`src/limits.zig`](../src/limits.zig):

| Limit | Default | Enforced In | Error Returned |
|---|---:|---|---|
| `max_input_bytes` | `16 MiB` (`16 * 1024 * 1024`) | `Tokenizer.init` | `error.InputTooLarge` |
| `max_nesting_depth` | `256` | `Parser` & `Compiler.compileNode` | `error.DepthLimitExceeded` |
| `max_nodes` | `500,000` | `Parser` node allocation | `error.NodeLimitExceeded` |
| `max_include_depth` | `32` | `Compiler.compileInclude` & `compileExtends` | `error.IncludeDepthExceeded` |
| `max_mixin_depth` | `64` | `Compiler.compileMixinCall` | `error.MixinDepthExceeded` |
| `max_loop_iterations` | `100,000` | `Compiler.compileLoop` (`each` & `while`) | `error.LoopLimitExceeded` |

These bounds prevent:
- Stack overflow from deeply nested tags or circular `include` / `extends` / recursive `mixin` calls.
- CPU exhaustion from infinite `while` loops or oversized arrays.
- Memory exhaustion from multi-gigabyte templates or AST node bombs.

## Path Traversal Protection

When `compiler.setBasePath(path)` is set (including automatically by the `zpug` CLI), `Compiler.allow_outside_base_path` defaults to **`false`**:

- `include` and `extends` paths are normalized and checked by `pathEscapesBase()`.
- Absolute paths (`/etc/passwd`, `\\server\...`) and relative escapes (`../../secret.txt`) are rejected with `error.PathTraversal` before touching the filesystem.
- Set `compiler.allow_outside_base_path = true` explicitly only when compiling trusted templates that intentionally reference parent directories.

## XSS & Injection Prevention

- **HTML Escaping**: `#{...}`, `=`, and escaped attributes escape `&`, `<`, `>`, `"`, and `'` via zero-allocation chunked `escapeHtmlInto()`.
- **Comment Escaping**: Buffered HTML comments (`//`) break up `--` into `- -` via `escapeCommentInto()` so user content cannot prematurely close `<!-- ... -->`.
- **Native JSON Binding (No `eval`)**: `setArrayFromJson` and `setObjectFromJson` construct `JSArray` and `JSObject` values directly through `z-interpreter` / `z-value` APIs (bounded at nesting depth 128) instead of generating and `eval`-ing JavaScript source strings — eliminating JS injection and unbounded parser cache growth.

## Structural & Memory Safety

- **Iterative Tokenizer**: `Tokenizer.next()` uses an iterative `while (true)` loop instead of recursion, so thousands of consecutive `//!` doc comments or multiline attribute newlines consume `O(1)` stack space.
- **Hardened C-ABI v1 Boundary**: All exported `src/lib.zig` functions take nullable pointers (`?*ZigPugContext`, `?[*:0]const u8`, etc.) and reject `NULL` safely without UB.
- **Zero Memory Leaks**: All **83/83** unit tests run under `std.testing.allocator`, verifying zero leaked bytes across normal paths, error paths, builder key overwrites, and limit rejections.
