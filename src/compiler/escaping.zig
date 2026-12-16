//! HTML and Comment Escaping
//!
//! Utilities for escaping HTML special characters and comment content
//! to prevent XSS attacks and injection vulnerabilities.

const std = @import("std");

/// Append HTML-escaped `input` directly into `out` using chunked copying.
/// Zero intermediate allocations; contiguous safe slices are copied in one call.
pub fn escapeHtmlInto(allocator: std.mem.Allocator, out: *std.ArrayList(u8), input: []const u8) !void {
    var chunk_start: usize = 0;
    for (input, 0..) |c, i| {
        const rep: []const u8 = switch (c) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            '\'' => "&#39;",
            else => continue,
        };
        if (i > chunk_start) {
            try out.appendSlice(allocator, input[chunk_start..i]);
        }
        try out.appendSlice(allocator, rep);
        chunk_start = i + 1;
    }
    if (chunk_start < input.len) {
        try out.appendSlice(allocator, input[chunk_start..]);
    }
}

/// Append comment-escaped `input` (replacing `--` with `- -`) directly into `out`
/// using chunked copying with zero intermediate allocations.
pub fn escapeCommentInto(allocator: std.mem.Allocator, out: *std.ArrayList(u8), input: []const u8) !void {
    var chunk_start: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        if (i + 1 < input.len and input[i] == '-' and input[i + 1] == '-') {
            if (i > chunk_start) {
                try out.appendSlice(allocator, input[chunk_start..i]);
            }
            try out.appendSlice(allocator, "- -");
            i += 2;
            chunk_start = i;
        } else {
            i += 1;
        }
    }
    if (chunk_start < input.len) {
        try out.appendSlice(allocator, input[chunk_start..]);
    }
}

/// Escape HTML special characters to prevent XSS attacks
///
/// Optimized version that pre-calculates size to avoid reallocations.
/// Escapes: &, <, >, ", '
///
/// Parameters:
/// - allocator: Memory allocator
/// - input: String to escape
///
/// Returns: Escaped string (caller owns memory)
///
/// Example:
/// ```zig
/// const escaped = try escapeHtml(allocator, "<script>alert('xss')</script>");
/// defer allocator.free(escaped);
/// // Result: "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;"
/// ```
pub fn escapeHtml(allocator: std.mem.Allocator, input: []const u8) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    try result.ensureTotalCapacity(allocator, input.len);
    try escapeHtmlInto(allocator, &result, input);
    return try result.toOwnedSlice(allocator);
}

/// Escape HTML comment content to prevent XSS/injection attacks
///
/// Replaces "--" with "- -" to prevent premature comment closing
/// which could lead to injection vulnerabilities.
///
/// Parameters:
/// - allocator: Memory allocator
/// - input: Comment content to escape
///
/// Returns: Escaped comment (caller owns memory)
///
/// Example:
/// ```zig
/// const escaped = try escapeComment(allocator, "Comment with --> dangerous");
/// defer allocator.free(escaped);
/// // Result: "Comment with - -> dangerous"
/// ```
pub fn escapeComment(allocator: std.mem.Allocator, input: []const u8) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    try result.ensureTotalCapacity(allocator, input.len);
    try escapeCommentInto(allocator, &result, input);
    return try result.toOwnedSlice(allocator);
}
