//! Pure-Zig JavaScript Runtime powered by `z-interpreter` (ECMAScript 2025, 100% Test262).
//!
//! Replaces the C `mujs` engine with a zero-C-dependency pure-Zig JS interpreter
//! supporting full ES2025+ syntax (arrow functions, template literals, optional
//! chaining `?.`, nullish coalescing `??`, destructuring, `let`/`const`, etc.).
//!
//! Example usage:
//! ```zig
//! var runtime = try JsRuntime.init(allocator);
//! defer runtime.deinit();
//!
//! try runtime.setString("name", "Alice");
//! try runtime.setNumber("age", 30);
//!
//! const result = try runtime.eval("name.toUpperCase()"); // "ALICE"
//! defer allocator.free(result);
//! ```
const std = @import("std");
const zinterpreter = @import("zinterpreter");
const zvalue = @import("zvalue");

const Interpreter = zinterpreter.Interpreter;
const JSValue = zvalue.JSValue;

const max_json_depth: usize = 128;
const max_interned_exprs: usize = 4096;

/// Errors that can occur during JavaScript runtime operations.
pub const RuntimeError = error{
    OutOfMemory,
    EvalFailed,
    PropertyNotFound,
    InvalidExpression,
    TypeConversionFailed,
    CompileError,
    RuntimeError,
};

/// JavaScript value wrapper for compatibility with template variables.
pub const JsValue = struct {
    pub const Kind = enum { string, number, boolean };

    allocator: std.mem.Allocator,
    value: []const u8,
    kind: Kind = .string,

    pub fn deinit(self: *JsValue, allocator: std.mem.Allocator) void {
        _ = allocator;
        self.allocator.free(self.value);
    }

    pub fn clone(self: *const JsValue, allocator: std.mem.Allocator) !JsValue {
        return JsValue{
            .allocator = allocator,
            .value = try allocator.dupe(u8, self.value),
            .kind = self.kind,
        };
    }

    pub fn toString(self: *const JsValue, allocator: std.mem.Allocator) ![]const u8 {
        return try allocator.dupe(u8, self.value);
    }
};

/// Pure-Zig JavaScript Runtime powered by `z-interpreter`.
pub const JsRuntime = struct {
    allocator: std.mem.Allocator,
    discard_buf: [256]u8 = undefined,
    discard_writer: std.Io.Writer.Discarding,
    interp: Interpreter,
    interned_exprs: std.StringHashMapUnmanaged(void) = .empty,

    const Self = @This();

    /// Initialize a new pure-Zig JavaScript runtime with a clean global scope.
    pub fn init(allocator: std.mem.Allocator) !*Self {
        const runtime = try allocator.create(Self);
        errdefer allocator.destroy(runtime);

        runtime.allocator = allocator;
        runtime.discard_writer = .init(&runtime.discard_buf);
        runtime.interp = try Interpreter.init(allocator, &runtime.discard_writer.writer);
        runtime.interned_exprs = .empty;

        return runtime;
    }

    /// Free the runtime and all associated JS objects, environments, and arenas.
    pub fn deinit(self: *Self) void {
        self.interned_exprs.deinit(self.allocator);
        self.interp.deinit();
        self.allocator.destroy(self);
    }

    /// Bind or update a global variable across `global_env`, `script_env`, and `globalThis`.
    /// Duplicates `key` into the interpreter's arena so callers may safely free `key`.
    fn setGlobalValue(self: *Self, key: []const u8, val: JSValue) !void {
        const arena = self.interp.arena_state.allocator();
        const owned_key = try arena.dupe(u8, key);

        try self.interp.defineGlobal(owned_key, val);
        if (self.interp.script_env) |senv| {
            if (senv.declaresLocally(key)) {
                try senv.define(self.interp.gc_allocator, owned_key, val.retain());
            }
        }
        if (self.interp.global_object) |go| {
            try go.asObject().value.set(owned_key, val.retain());
        }
    }

    const JS_KEYWORDS = std.StaticStringMap(void).initComptime(.{
        .{ "var", {} },     .{ "let", {} },     .{ "const", {} },      .{ "function", {} },
        .{ "return", {} },  .{ "typeof", {} },  .{ "void", {} },       .{ "delete", {} },
        .{ "new", {} },     .{ "in", {} },      .{ "instanceof", {} }, .{ "this", {} },
        .{ "class", {} },   .{ "if", {} },      .{ "else", {} },       .{ "for", {} },
        .{ "while", {} },   .{ "do", {} },      .{ "switch", {} },     .{ "case", {} },
        .{ "default", {} }, .{ "break", {} },   .{ "continue", {} },   .{ "try", {} },
        .{ "catch", {} },   .{ "finally", {} }, .{ "throw", {} },      .{ "await", {} },
        .{ "async", {} },   .{ "yield", {} },   .{ "with", {} },       .{ "debugger", {} },
        .{ "super", {} },   .{ "import", {} },  .{ "export", {} },
    });

    fn isPlainIdent(s: []const u8) bool {
        if (s.len == 0) return false;
        const c0 = s[0];
        if (!((c0 >= 'a' and c0 <= 'z') or (c0 >= 'A' and c0 <= 'Z') or c0 == '_' or c0 == '$')) return false;
        for (s[1..]) |c| {
            if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '$')) return false;
        }
        return !JS_KEYWORDS.has(s);
    }

    fn resolveSimplePath(self: *Self, s: []const u8) ?JSValue {
        if (s.len == 0) return null;
        var it = std.mem.splitScalar(u8, s, '.');
        const root = it.next() orelse return null;
        if (!isPlainIdent(root)) return null;

        var cur: JSValue = blk: {
            if (self.interp.script_env) |senv| {
                if (senv.getLocalBinding(root)) |v| break :blk v;
            }
            if (self.interp.global_env.get(root)) |v| break :blk v;
            if (self.interp.global_object) |go| {
                if (go.asObject().value.get(root)) |v| break :blk v;
            }
            return null;
        };

        while (it.next()) |prop| {
            if (!isPlainIdent(prop)) return null;
            if (cur.unpack() != .object) return null;
            cur = cur.asObject().value.get(prop) orelse return null;
        }
        return cur;
    }

    /// Allocation-free fast-path for simple JS expressions before falling back to `interp.run`.
    fn tryFastEval(self: *Self, raw: []const u8) ?JSValue {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (s.len == 0) return null;

        // 1. Boolean / null / undefined literals
        if (std.mem.eql(u8, s, "true")) return JSValue.fromBool(true);
        if (std.mem.eql(u8, s, "false")) return JSValue.fromBool(false);
        if (std.mem.eql(u8, s, "null")) return JSValue.NULL;
        if (std.mem.eql(u8, s, "undefined")) return JSValue.UNDEFINED;

        // 2. Simple string literal ('...' or "...") with no escapes or embedded quotes
        if (s.len >= 2 and (s[0] == '\'' or s[0] == '"') and s[s.len - 1] == s[0]) {
            const q = s[0];
            const inner = s[1 .. s.len - 1];
            var clean = true;
            for (inner) |c| {
                if (c == q or c == '\\' or c == '\n' or c == '\r') {
                    clean = false;
                    break;
                }
            }
            if (clean) {
                return self.interp.gcNewString(inner) catch null;
            }
            return null;
        }

        // 3. Simple decimal number literal
        if (s[0] >= '0' and s[0] <= '9') {
            if (s.len > 1 and s[0] == '0' and s[1] != '.') return null;
            var dots: usize = 0;
            var valid = true;
            for (s) |c| {
                if (c == '.') {
                    dots += 1;
                    if (dots > 1) {
                        valid = false;
                        break;
                    }
                } else if (c < '0' or c > '9') {
                    valid = false;
                    break;
                }
            }
            if (valid) {
                if (std.fmt.parseFloat(f64, s)) |num| {
                    return JSValue.fromNumber(num);
                } else |_| {}
            }
            return null;
        }

        // 4. Logical negation of simple path or literal (`!ident`, `!a.b`)
        if (s[0] == '!' and (s.len < 2 or s[1] != '=')) {
            const inner = std.mem.trim(u8, s[1..], " \t\r\n");
            if (self.tryFastEval(inner)) |val| {
                return JSValue.fromBool(!val.isTruthy());
            }
            return null;
        }

        // 5. Simple identifier or dotted property chain (`ident`, `a.b`, `a.b.c`)
        return self.resolveSimplePath(s);
    }

    /// Evaluate a JavaScript expression/script and return its raw `JSValue`.
    pub fn evalValue(self: *Self, expr: []const u8) RuntimeError!JSValue {
        if (self.tryFastEval(expr)) |fast_val| {
            return fast_val;
        }
        const owned_expr = if (self.interned_exprs.getKey(expr)) |cached|
            cached
        else blk: {
            const duped = self.interp.arena_state.allocator().dupe(u8, expr) catch return RuntimeError.OutOfMemory;
            if (self.interned_exprs.count() < max_interned_exprs) {
                self.interned_exprs.put(self.allocator, duped, {}) catch {};
            }
            break :blk duped;
        };
        return self.interp.run(owned_expr) catch |err| {
            return switch (err) {
                error.OutOfMemory => RuntimeError.OutOfMemory,
                else => RuntimeError.EvalFailed,
            };
        };
    }

    /// Convert any `JSValue` to its ECMAScript `ToString` representation.
    /// Caller owns the returned slice and must free it with `self.allocator`.
    pub fn valueToString(self: *Self, val: JSValue) RuntimeError![]u8 {
        return self.interp.toDisplayStringJS(self.allocator, val) catch |err| {
            return switch (err) {
                error.OutOfMemory => RuntimeError.OutOfMemory,
                else => RuntimeError.TypeConversionFailed,
            };
        };
    }

    /// Expose `setGlobalValue` for internal compiler bindings (e.g. mixin `attributes`).
    pub fn setRawGlobal(self: *Self, key: []const u8, val: JSValue) !void {
        try self.setGlobalValue(key, val);
    }

    /// Get a global binding if present (used to save/restore mixin `attributes`).
    pub fn getRawGlobal(self: *Self, key: []const u8) ?JSValue {
        if (self.interp.script_env) |senv| {
            if (senv.getLocalBinding(key)) |v| return v;
        }
        return self.interp.global_env.get(key);
    }

    /// Evaluate a JavaScript expression/script and return its ECMAScript `ToString` result.
    /// Caller owns the returned slice and must free it with `self.allocator`.
    pub fn eval(self: *Self, expr: []const u8) ![]const u8 {
        const val = try self.evalValue(expr);
        return try self.valueToString(val);
    }

    /// Set a context variable from a `JsValue` wrapper preserving its JS type.
    pub fn setContext(self: *Self, key: []const u8, value: JsValue) !void {
        switch (value.kind) {
            .boolean => try self.setBool(key, std.mem.eql(u8, value.value, "true")),
            .number => {
                if (std.fmt.parseFloat(f64, value.value)) |num| {
                    try self.setNumber(key, num);
                } else |_| {
                    try self.setString(key, value.value);
                }
            },
            .string => try self.setString(key, value.value),
        }
    }

    /// Set a string variable in the JavaScript global scope.
    pub fn setString(self: *Self, key: []const u8, value: []const u8) !void {
        const js_str = try self.interp.gcNewString(value);
        try self.setGlobalValue(key, js_str);
    }

    /// Set a number variable in the JavaScript global scope.
    pub fn setNumber(self: *Self, key: []const u8, value: f64) !void {
        try self.setGlobalValue(key, JSValue.fromNumber(value));
    }

    /// Remove a global binding. Does nothing if the name is absent.
    pub fn deleteGlobal(self: *Self, key: []const u8) void {
        if (self.interp.script_env) |senv| {
            _ = senv.removeBinding(key);
        }
        _ = self.interp.global_env.removeBinding(key);
        if (self.interp.global_object) |go| {
            _ = go.asObject().value.delete(key) catch {};
        }
    }

    /// Set a boolean variable in the JavaScript global scope.
    pub fn setBool(self: *Self, key: []const u8, value: bool) !void {
        try self.setGlobalValue(key, JSValue.fromBool(value));
    }

    /// Set an integer variable in the JavaScript global scope.
    pub fn setInt(self: *Self, key: []const u8, value: i64) !void {
        try self.setNumber(key, @as(f64, @floatFromInt(value)));
    }

    /// Legacy method for evaluating property paths.
    pub fn evalPropertyAccess(self: *Self, root: *const JsValue, path: []const u8) ![]const u8 {
        _ = root;
        return try self.eval(path);
    }

    /// Set an array variable directly from `std.json.Value` items (no JS `eval`).
    pub fn setArrayFromJson(self: *Self, key: []const u8, values: []const std.json.Value) !void {
        const arr = try self.jsonArrayToJs(values, 0);
        try self.setGlobalValue(key, arr);
    }

    /// Set an object variable directly from a `std.json.ObjectMap` (no JS `eval`).
    pub fn setObjectFromJson(self: *Self, key: []const u8, obj: std.json.ObjectMap) !void {
        const js_obj = try self.jsonObjectToJs(obj, 0);
        try self.setGlobalValue(key, js_obj);
    }

    /// Trigger garbage collection to reclaim unreachable JavaScript objects.
    pub fn gc(self: *Self) void {
        self.interp.collectGarbage();
    }

    fn jsonValueToJs(self: *Self, val: std.json.Value, depth: usize) RuntimeError!JSValue {
        if (depth > max_json_depth) return RuntimeError.InvalidExpression;
        return switch (val) {
            .null => JSValue.NULL,
            .bool => |b| JSValue.fromBool(b),
            .integer => |i| JSValue.fromNumber(@as(f64, @floatFromInt(i))),
            .float => |f| JSValue.fromNumber(f),
            .number_string => |s| blk: {
                const parsed = std.fmt.parseFloat(f64, s) catch {
                    break :blk self.interp.gcNewString(s) catch return RuntimeError.OutOfMemory;
                };
                break :blk JSValue.fromNumber(parsed);
            },
            .string => |s| self.interp.gcNewString(s) catch return RuntimeError.OutOfMemory,
            .array => |arr| try self.jsonArrayToJs(arr.items, depth + 1),
            .object => |obj| try self.jsonObjectToJs(obj, depth + 1),
        };
    }

    fn jsonArrayToJs(self: *Self, values: []const std.json.Value, depth: usize) RuntimeError!JSValue {
        if (depth > max_json_depth) return RuntimeError.InvalidExpression;
        const arr = self.interp.gcNewArray() catch return RuntimeError.OutOfMemory;
        for (values) |item| {
            const js_item = try self.jsonValueToJs(item, depth + 1);
            _ = arr.asArray().value.push(js_item.retain()) catch return RuntimeError.OutOfMemory;
        }
        return arr;
    }

    fn jsonObjectToJs(self: *Self, obj: std.json.ObjectMap, depth: usize) RuntimeError!JSValue {
        if (depth > max_json_depth) return RuntimeError.InvalidExpression;
        const js_obj = self.interp.gcNewObject() catch return RuntimeError.OutOfMemory;
        const arena = self.interp.arena_state.allocator();
        var it = obj.iterator();
        while (it.next()) |entry| {
            const owned_key = arena.dupe(u8, entry.key_ptr.*) catch return RuntimeError.OutOfMemory;
            const js_val = try self.jsonValueToJs(entry.value_ptr.*, depth + 1);
            js_obj.asObject().value.set(owned_key, js_val.retain()) catch return RuntimeError.OutOfMemory;
        }
        return js_obj;
    }
};

pub fn jsValueFromString(allocator: std.mem.Allocator, value: []const u8) !JsValue {
    return JsValue{
        .allocator = allocator,
        .value = try allocator.dupe(u8, value),
        .kind = .string,
    };
}

pub fn jsValueFromNumber(allocator: std.mem.Allocator, value: f64) !JsValue {
    const str = try std.fmt.allocPrint(allocator, "{d}", .{value});
    return JsValue{
        .allocator = allocator,
        .value = str,
        .kind = .number,
    };
}

pub fn jsValueFromBool(allocator: std.mem.Allocator, value: bool) !JsValue {
    const str = if (value) "true" else "false";
    return JsValue{
        .allocator = allocator,
        .value = try allocator.dupe(u8, str),
        .kind = .boolean,
    };
}

// ============================================================================
// Tests
// ============================================================================

test "runtime - basic variable access" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    try runtime.setString("name", "Alice");
    const result = try runtime.eval("name");
    defer allocator.free(result);

    try std.testing.expectEqualStrings("Alice", result);
}

test "runtime - string methods" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    try runtime.setString("name", "World");

    const lower = try runtime.eval("name.toLowerCase()");
    defer allocator.free(lower);
    try std.testing.expectEqualStrings("world", lower);

    const upper = try runtime.eval("name.toUpperCase()");
    defer allocator.free(upper);
    try std.testing.expectEqualStrings("WORLD", upper);
}

test "runtime - numbers and arithmetic" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    try runtime.setNumber("age", 42);

    const result = try runtime.eval("age + 10");
    defer allocator.free(result);
    try std.testing.expectEqualStrings("52", result);
}

test "runtime - booleans" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    try runtime.setBool("active", true);

    const result = try runtime.eval("active");
    defer allocator.free(result);
    try std.testing.expectEqualStrings("true", result);
}

test "runtime - object property access" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    const _r = try runtime.eval("var user = {name: 'Bob', age: 30}");
    allocator.free(_r);

    const name = try runtime.eval("user.name");
    defer allocator.free(name);
    try std.testing.expectEqualStrings("Bob", name);

    const age = try runtime.eval("user.age");
    defer allocator.free(age);
    try std.testing.expectEqualStrings("30", age);
}

test "runtime - JsValue compatibility" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    var name_val = try jsValueFromString(allocator, "Alice");
    defer name_val.deinit(allocator);

    try runtime.setContext("name", name_val);

    const result = try runtime.eval("name");
    defer allocator.free(result);
    try std.testing.expectEqualStrings("Alice", result);
}

test "runtime - array indexing" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    const _r = try runtime.eval("var items = ['first', 'second', 'third']");
    allocator.free(_r);
    const result = try runtime.eval("items[1]");
    defer allocator.free(result);
    try std.testing.expectEqualStrings("second", result);
}

test "runtime - complex expressions" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    try runtime.setString("firstName", "John");
    try runtime.setString("lastName", "Doe");

    const result = try runtime.eval("firstName + ' ' + lastName");
    defer allocator.free(result);
    try std.testing.expectEqualStrings("John Doe", result);
}

test "runtime - native JSON array and object binding without eval" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    const json_str =
        \\{"name":"Alice \"'\\; alert(1)","age":30,"active":true,"tags":["zig","pug"]}
    ;
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, json_str, .{});
    defer parsed.deinit();

    try runtime.setObjectFromJson("user", parsed.value.object);
    try runtime.setArrayFromJson("tags", parsed.value.object.get("tags").?.array.items);

    const name = try runtime.eval("user.name");
    defer allocator.free(name);
    try std.testing.expectEqualStrings("Alice \"'\\; alert(1)", name);

    const tag = try runtime.eval("tags[0] + ':' + user.tags[1]");
    defer allocator.free(tag);
    try std.testing.expectEqualStrings("zig:pug", tag);

    runtime.deleteGlobal("tags");
    try std.testing.expectError(RuntimeError.EvalFailed, runtime.eval("tags"));
    runtime.gc();
}

test "runtime - native ES2020 optional chaining and nullish coalescing" {
    const allocator = std.testing.allocator;

    const runtime = try JsRuntime.init(allocator);
    defer runtime.deinit();

    const _r = try runtime.eval("const u = { profile: { city: 'Madrid' } };");
    allocator.free(_r);

    const ok = try runtime.eval("u?.profile?.city ?? 'Unknown'");
    defer allocator.free(ok);
    try std.testing.expectEqualStrings("Madrid", ok);

    const missing = try runtime.eval("u?.missing?.deep ?? 'Fallback'");
    defer allocator.free(missing);
    try std.testing.expectEqualStrings("Fallback", missing);
}
