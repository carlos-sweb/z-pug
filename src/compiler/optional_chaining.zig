//! Optional Chaining Pass-Through
//!
//! Previously transformed ES2020 optional chaining (`?.`) into ES5.1 code for C `mujs`.
//! `z-interpreter` supports optional chaining (`?.`) and nullish coalescing (`??`)
//! natively, so this helper is now a zero-overhead pass-through retained for API
//! compatibility.

const std = @import("std");

pub fn transformOptionalChaining(
    allocator: std.mem.Allocator,
    expr: []const u8,
) ![]const u8 {
    return try allocator.dupe(u8, expr);
}

test "optional chaining - native pass-through" {
    const allocator = std.testing.allocator;
    const input = "obj?.prop?.nested";
    const result = try transformOptionalChaining(allocator, input);
    defer allocator.free(result);
    try std.testing.expectEqualStrings(input, result);
}
