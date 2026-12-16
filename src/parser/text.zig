//! Text Parsing
//!
//! This module handles parsing of inline text and piped text blocks.

const std = @import("std");
const ast = @import("../ast/mod.zig");
const helpers = @import("helpers.zig");
const limits = @import("../limits.zig");
const tokenizer_mod = @import("../tokenizer/mod.zig");

/// Parser forward declaration
pub const Parser = @import("mod.zig").Parser;

/// Parse an inline tag string (the interior of `#[...]`) into an AST node
/// allocated in `self.arena`, sharing depth and node_count limits.
pub fn parseInlineTag(self: *Parser, inner_src: []const u8) anyerror!*ast.AstNode {
    if (self.depth + 1 > limits.max_nesting_depth) return error.DepthLimitExceeded;
    const trimmed = std.mem.trim(u8, inner_src, " \t\r\n");
    var sub_tok = try tokenizer_mod.Tokenizer.init(self.allocator, trimmed);
    defer sub_tok.deinit();
    const first_tok = try sub_tok.next();

    var sub_parser = Parser{
        .tokenizer = sub_tok,
        .current = first_tok,
        .allocator = self.allocator,
        .arena = self.arena,
        .node_count = self.node_count,
        .depth = self.depth + 1,
    };
    const node = try sub_parser.parseStatement();
    // Propagate updated arena state & node count back to parent parser
    self.arena = sub_parser.arena;
    self.node_count = sub_parser.node_count;
    // Keep sub_tok owned by defer sub_tok.deinit() above; sub_parser.tokenizer is a copy
    sub_tok = sub_parser.tokenizer;
    return node;
}

/// Split raw text (from dot text blocks like `p.` or `script.`) into Text,
/// Interpolation (`#{...}` / `!{...}`), and inline tag (`#[...]`) nodes.
pub fn parseInterpolatedRawText(
    self: *Parser,
    raw: []const u8,
    line: usize,
    out: *std.ArrayListUnmanaged(*ast.AstNode),
) anyerror!void {
    const alloc = self.arena.allocator();
    var i: usize = 0;
    var chunk_start: usize = 0;

    while (i < raw.len) {
        if ((raw[i] == '#' or raw[i] == '!') and i + 1 < raw.len and raw[i + 1] == '{') {
            if (i > chunk_start) {
                try out.append(alloc, try ast.AstNode.create(alloc, .Text, line, 1, .{
                    .Text = .{ .content = raw[chunk_start..i], .is_raw = true },
                }));
            }
            const is_unescaped = raw[i] == '!';
            const expr_start = i + 2;
            var j = expr_start;
            var depth: usize = 1;
            while (j < raw.len and depth > 0) : (j += 1) {
                if (raw[j] == '{') depth += 1 else if (raw[j] == '}') depth -= 1;
            }
            if (depth == 0) {
                try out.append(alloc, try ast.AstNode.create(alloc, .Interpolation, line, 1, .{
                    .Interpolation = .{ .expression = raw[expr_start .. j - 1], .is_unescaped = is_unescaped },
                }));
                i = j;
                chunk_start = i;
                continue;
            }
        } else if (raw[i] == '#' and i + 1 < raw.len and raw[i + 1] == '[') {
            if (i > chunk_start) {
                try out.append(alloc, try ast.AstNode.create(alloc, .Text, line, 1, .{
                    .Text = .{ .content = raw[chunk_start..i], .is_raw = true },
                }));
            }
            const tag_start = i + 2;
            var j = tag_start;
            var depth: usize = 1;
            var quote: ?u8 = null;
            while (j < raw.len and depth > 0) : (j += 1) {
                const c = raw[j];
                if (quote) |q| {
                    if (c == '\\' and j + 1 < raw.len) {
                        j += 1;
                        continue;
                    }
                    if (c == q) quote = null;
                } else {
                    if (c == '"' or c == '\'') quote = c else if (c == '[') depth += 1 else if (c == ']') depth -= 1;
                }
            }
            if (depth == 0) {
                const tag_node = try parseInlineTag(self, raw[tag_start .. j - 1]);
                try out.append(alloc, tag_node);
                i = j;
                chunk_start = i;
                continue;
            }
        }
        i += 1;
    }

    if (chunk_start < raw.len) {
        try out.append(alloc, try ast.AstNode.create(alloc, .Text, line, 1, .{
            .Text = .{ .content = raw[chunk_start..], .is_raw = true },
        }));
    }
}

/// Spaces that skipWhitespaceExceptNewline dropped between two tokens.
/// last_end is the exclusive end column of the previous token, or 0 at the start of the line.
fn appendColumnGap(buffer: *std.ArrayList(u8), allocator: std.mem.Allocator, column: usize, last_end: usize) !void {
    if (last_end == 0 or column <= last_end) return;
    var gap = column - last_end;
    while (gap > 0) : (gap -= 1) {
        try buffer.append(allocator, ' ');
    }
}

pub fn parseInlineText(self: *Parser) anyerror!std.ArrayListUnmanaged(*ast.AstNode) {
    const arena_allocator = self.arena.allocator();
    var nodes: std.ArrayListUnmanaged(*ast.AstNode) = .empty;
    var text_buffer: std.ArrayList(u8) = .empty;
    const start_line = self.current.line;
    var last_token_end_col: usize = 0;

    while (!helpers.match(self, &.{ .Newline, .Eof })) {
        if (helpers.match(self, &.{ .EscapedInterpol, .UnescapedInterpol })) {
            // A space between #{a} and #{b} never becomes a token. Recover it from columns.
            // Space before interpolation (e.g. `p #{name} says #{sound}`)
            try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);

            // Flush accumulated text as a Text node
            if (text_buffer.items.len > 0) {
                const text_node = try ast.AstNode.create(
                    arena_allocator,
                    .Text,
                    start_line,
                    1,
                    .{ .Text = .{
                        .content = try text_buffer.toOwnedSlice(arena_allocator),
                        .is_raw = false,
                    } },
                );
                try nodes.append(arena_allocator, text_node);
                text_buffer = .empty;
            }

            // Create Interpolation node
            const is_unescaped = self.current.type == .UnescapedInterpol;
            const expr_value = self.current.value;
            const expr_line = self.current.line;
            const expr_col = self.current.column;
            last_token_end_col = expr_col + expr_value.len + 3; // #{...} = 3 extra chars
            try helpers.advance(self);

            const interp_node = try ast.AstNode.create(
                arena_allocator,
                .Interpolation,
                expr_line,
                expr_col,
                .{ .Interpolation = .{
                    .expression = expr_value,
                    .is_unescaped = is_unescaped,
                } },
            );
            try nodes.append(arena_allocator, interp_node);
        } else if (helpers.match(self, &.{.TagInterpol})) {
            if (text_buffer.items.len == 0) {
                try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);
            }
            if (text_buffer.items.len > 0) {
                const text_node = try ast.AstNode.create(
                    arena_allocator,
                    .Text,
                    start_line,
                    1,
                    .{ .Text = .{
                        .content = try text_buffer.toOwnedSlice(arena_allocator),
                        .is_raw = false,
                    } },
                );
                try nodes.append(arena_allocator, text_node);
                text_buffer = .empty;
            }
            const inner_src = self.current.value;
            const col = self.current.column;
            last_token_end_col = col + inner_src.len + 3; // #[...] = 3 extra chars
            try helpers.advance(self);
            const tag_node = try parseInlineTag(self, inner_src);
            try nodes.append(arena_allocator, tag_node);
        } else {
            // Skip empty tokens (can occur when EOF is reached without newline)
            if (self.current.value.len == 0) {
                try helpers.advance(self);
                continue;
            }

            // Space after an interpolation or previous token was skipped before this text token.
            try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);

            // Accumulate text
            try text_buffer.appendSlice(arena_allocator, self.current.value);
            last_token_end_col = self.current.column + self.current.value.len;
            try helpers.advance(self);
        }
    }

    // Flush remaining text
    if (text_buffer.items.len > 0) {
        const text_node = try ast.AstNode.create(
            arena_allocator,
            .Text,
            start_line,
            1,
            .{ .Text = .{
                .content = try text_buffer.toOwnedSlice(arena_allocator),
                .is_raw = false,
            } },
        );
        try nodes.append(arena_allocator, text_node);
    }

    return nodes;
}

/// Parse piped text (| literal text on its own line)
///
/// Pipe syntax forces text to be on its own line, useful for
/// multi-line text blocks or when text contains special characters.
///
/// Syntax: | This is literal text
///
/// Example:
/// ```
/// p
///   | First line of text
///   | Second line of text
/// ```
pub fn parsePipeText(self: *Parser) anyerror!*ast.AstNode {
    const arena_allocator = self.arena.allocator();
    _ = try helpers.expect(self, .Pipe);

    var nodes: std.ArrayListUnmanaged(*ast.AstNode) = .empty;
    var text_buffer: std.ArrayList(u8) = .empty;
    const start_line = self.current.line;
    var last_token_end_col: usize = 0;

    while (!helpers.match(self, &.{ .Newline, .Eof })) {
        if (helpers.match(self, &.{ .EscapedInterpol, .UnescapedInterpol })) {
            // Space before interpolation (e.g. `p #{name} says #{sound}`)
            try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);

            // Flush accumulated text as a Text node. The space before #{ is already in the text token.
            if (text_buffer.items.len > 0) {
                const text_node = try ast.AstNode.create(
                    arena_allocator,
                    .Text,
                    start_line,
                    1,
                    .{ .Text = .{
                        .content = try text_buffer.toOwnedSlice(arena_allocator),
                        .is_raw = true,
                    } },
                );
                try nodes.append(arena_allocator, text_node);
                text_buffer = .empty;
            }

            // Create Interpolation node
            const is_unescaped = self.current.type == .UnescapedInterpol;
            const expr_value = self.current.value;
            const expr_line = self.current.line;
            const expr_col = self.current.column;
            last_token_end_col = expr_col + expr_value.len + 3; // #{...} = 3 extra chars
            try helpers.advance(self);

            const interp_node = try ast.AstNode.create(
                arena_allocator,
                .Interpolation,
                expr_line,
                expr_col,
                .{ .Interpolation = .{
                    .expression = expr_value,
                    .is_unescaped = is_unescaped,
                } },
            );
            try nodes.append(arena_allocator, interp_node);
        } else if (helpers.match(self, &.{.TagInterpol})) {
            if (text_buffer.items.len == 0) {
                try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);
            }
            if (text_buffer.items.len > 0) {
                const text_node = try ast.AstNode.create(
                    arena_allocator,
                    .Text,
                    start_line,
                    1,
                    .{ .Text = .{
                        .content = try text_buffer.toOwnedSlice(arena_allocator),
                        .is_raw = false,
                    } },
                );
                try nodes.append(arena_allocator, text_node);
                text_buffer = .empty;
            }
            const inner_src = self.current.value;
            const col = self.current.column;
            last_token_end_col = col + inner_src.len + 3; // #[...] = 3 extra chars
            try helpers.advance(self);
            const tag_node = try parseInlineTag(self, inner_src);
            try nodes.append(arena_allocator, tag_node);
        } else {
            // Skip empty tokens (can occur when EOF is reached without newline)
            if (self.current.value.len == 0) {
                try helpers.advance(self);
                continue;
            }

            if (text_buffer.items.len == 0) {
                try appendColumnGap(&text_buffer, arena_allocator, self.current.column, last_token_end_col);
            }

            // Accumulate text
            try text_buffer.appendSlice(arena_allocator, self.current.value);
            last_token_end_col = self.current.column + self.current.value.len;
            try helpers.advance(self);
        }
    }

    // Flush remaining text
    if (text_buffer.items.len > 0) {
        const text_node = try ast.AstNode.create(
            arena_allocator,
            .Text,
            start_line,
            1,
            .{ .Text = .{
                .content = try text_buffer.toOwnedSlice(arena_allocator),
                .is_raw = true,
            } },
        );
        try nodes.append(arena_allocator, text_node);
    }

    // If only one node, return it directly
    if (nodes.items.len == 1) {
        return nodes.items[0];
    }

    // Multiple nodes: wrap in a Tag container with empty name (acts as fragment)
    return try ast.AstNode.create(
        arena_allocator,
        .Tag,
        start_line,
        1,
        .{ .Tag = .{
            .name = "",
            .attributes = .empty,
            .children = nodes,
            .is_self_closing = false,
        } },
    );
}
