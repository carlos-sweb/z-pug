# C-ABI v1 & FFI Guide (`libz-pug`)

`z-pug` builds both static (`libz-pug.a`) and shared (`libz-pug.so` / `libz-pug.dylib` / `z-pug.dll`) libraries exposing a stable, null-safe C-ABI v1 interface.

```bash
zig build lib-static -Doptimize=ReleaseFast   # zig-out/lib/libz-pug.a
zig build lib-shared -Doptimize=ReleaseFast   # zig-out/lib/libz-pug.so
zig build lib -Doptimize=ReleaseFast          # both
```

> **ABI Compatibility Note:** Exported C symbols retain the `zigpug_*` prefix (matching `include/zigpug.h` and `include/zigpug.hpp`) for 100% C-ABI v1 backwards compatibility.

## Exported Symbols (`src/lib.zig`)

### Lifecycle, Compilation & Diagnostics
| Symbol | Signature |
|---|---|
| `zigpug_init` | `ZigPugContext* zigpug_init(void)` |
| `zigpug_free` | `void zigpug_free(ZigPugContext* ctx)` |
| `zigpug_compile` | `char* zigpug_compile(ZigPugContext* ctx, const char* pug_source)` |
| `zigpug_free_string` | `void zigpug_free_string(char* str)` |
| `zigpug_get_error_count` | `size_t zigpug_get_error_count(ZigPugContext* ctx)` |
| `zigpug_get_error` | `bool zigpug_get_error(ZigPugContext* ctx, size_t index, size_t* line_out, const char** message_out, const char** detail_out, const char** hint_out)` |
| `zigpug_version` | `const char* zigpug_version(void)` |

### Variable Setters
| Symbol | Signature |
|---|---|
| `zigpug_set_string` | `bool zigpug_set_string(ZigPugContext* ctx, const char* key, const char* value)` |
| `zigpug_set_int` | `bool zigpug_set_int(ZigPugContext* ctx, const char* key, int64_t value)` |
| `zigpug_set_bool` | `bool zigpug_set_bool(ZigPugContext* ctx, const char* key, bool value)` |
| `zigpug_set_array_json` | `bool zigpug_set_array_json(ZigPugContext* ctx, const char* key, const char* json_str)` |
| `zigpug_set_object_json` | `bool zigpug_set_object_json(ZigPugContext* ctx, const char* key, const char* json_str)` |

### Array & Object Builders
| Symbol | Signature |
|---|---|
| `zigpug_array_create` / `zigpug_array_free` | `ArrayBuilder* zigpug_array_create(ZigPugContext* ctx)` / `void zigpug_array_free(ArrayBuilder* arr)` |
| `zigpug_array_add_string` | `bool zigpug_array_add_string(ArrayBuilder* arr, const char* value)` |
| `zigpug_array_add_int` / `_double` / `_bool` / `_null` | `bool zigpug_array_add_*(ArrayBuilder* arr, ...)` |
| `zigpug_set_array` | `bool zigpug_set_array(ZigPugContext* ctx, const char* key, ArrayBuilder* arr)` |
| `zigpug_object_create` / `zigpug_object_free` | `ObjectBuilder* zigpug_object_create(ZigPugContext* ctx)` / `void zigpug_object_free(ObjectBuilder* obj)` |
| `zigpug_object_set_string` | `bool zigpug_object_set_string(ObjectBuilder* obj, const char* key, const char* value)` |
| `zigpug_object_set_int` / `_double` / `_bool` / `_null` | `bool zigpug_object_set_*(ObjectBuilder* obj, const char* key, ...)` |
| `zigpug_set_object` | `bool zigpug_set_object(ZigPugContext* ctx, const char* key, ObjectBuilder* obj)` |

### HTML Formatting
| Symbol | Signature |
|---|---|
| `zigpug_pretty_print` | `char* zigpug_pretty_print(const char* html, int include_comments)` |
| `zigpug_minify` | `char* zigpug_minify(const char* html)` |

## NULL-Safety Guarantees

Every exported function accepting a context, builder, or `const char*` parameter validates pointers before dereferencing:
- Passing `NULL` for `ctx`, `arr`, `obj`, `key`, `value`, `pug_source`, `json_str`, or `html` returns `NULL` or `false` (never dereferences `NULL`).
- Passing `NULL` to `zigpug_free`, `zigpug_free_string`, `zigpug_array_free`, or `zigpug_object_free` is a safe no-op.
- Every non-`NULL` `char*` returned by `zigpug_compile`, `zigpug_pretty_print`, or `zigpug_minify` **must** be freed with `zigpug_free_string`.

## Minimal C Example

```c
#include <stdio.h>
#include "zigpug.h"

int main(void) {
    ZigPugContext* ctx = zigpug_init();
    if (!ctx) return 1;

    zigpug_set_string(ctx, "name", "World");
    zigpug_set_int(ctx, "count", 3);

    char* html = zigpug_compile(ctx, "p Hello #{name} (#{count})!");
    if (html) {
        puts(html); // <p>Hello World (3)!</p>
        zigpug_free_string(html);
    }

    zigpug_free(ctx);
    return 0;
}
```

Compile and link:
```bash
cc example.c -Iinclude -Lzig-out/lib -lz-pug -Wl,-rpath,'$ORIGIN/zig-out/lib' -o example
```

## Minimal `bun:ffi` Example

```ts
import { dlopen, FFIType, CString, ptr } from "bun:ffi";

const lib = dlopen("zig-out/lib/libz-pug.so", {
  zigpug_init: { args: [], returns: FFIType.ptr },
  zigpug_free: { args: [FFIType.ptr], returns: FFIType.void },
  zigpug_set_string: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.bool },
  zigpug_compile: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.ptr },
  zigpug_free_string: { args: [FFIType.ptr], returns: FFIType.void },
});

const enc = new TextEncoder();
const cstr = (s: string) => enc.encode(s + "\0");

const ctx = lib.symbols.zigpug_init();
lib.symbols.zigpug_set_string(ctx, ptr(cstr("name")), ptr(cstr("Bun")));

const out = lib.symbols.zigpug_compile(ctx, ptr(cstr("h1 Hello #{name}!")));
console.log(new CString(out).toString()); // <h1>Hello Bun!</h1>

lib.symbols.zigpug_free_string(out);
lib.symbols.zigpug_free(ctx);
```
