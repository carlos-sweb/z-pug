//! Tag Parsing
//!
//! Handles HTML tags, implicit divs, `.class`/`#id` shorthands, `(attrs)`,
//! `&attributes(obj)`, dot text blocks (`script.`, `p.`), and block expansion (`a: img`).

const std = @import("std");
const ast = @import("../ast/mod.zig");
const helpers = @import("helpers.zig");
const attributes_parser = @import("attributes.zig");
const text_parser = @import("text.zig");
const code_parser = @import("code.zig");

pub const Parser = @import("mod.zig").Parser;

fn parseTagTail(
    self: *Parser,
    tag_name: []const u8,
    line: usize,
    column: usize,
) anyerror!*ast.AstNode {
    const arena_allocator = self.arena.allocator();
    var attributes: std.ArrayListUnmanaged(ast.Attribute) = .empty;
    var children: std.ArrayListUnmanaged(*ast.AstNode) = .empty;

    // Parse any sequence of .class, #id, (...), and &attributes(...)
    while (helpers.match(self, &.{ .Class, .Id, .LParen, .AndAttributes })) {
        switch (self.current.type) {
            .Class => {
                const class_token = self.current;
                try helpers.advance(self);
                try attributes.append(arena_allocator, .{
                    .name = "class",
                    .value = class_token.value,
                    .is_unescaped = false,
                    .is_expression = false,
                });
            },
            .Id => {
                const id_token = self.current;
                try helpers.advance(self);
                try attributes.append(arena_allocator, .{
                    .name = "id",
                    .value = id_token.value,
                    .is_unescaped = false,
                    .is_expression = false,
                });
            },
            .LParen => {
                try attributes_parser.parseAttributes(self, &attributes);
            },
            .AndAttributes => {
                try attributes_parser.parseAndAttributes(self, &attributes);
            },
            else => break,
        }
    }

    // 1. Dot text block (`script.`, `style.`, `p.`, `div.foo.`)
    if (helpers.match(self, &.{.Dot})) {
        const raw_block = try self.tokenizer.readRawIndentedBlock(arena_allocator);
        self.current = try self.tokenizer.next();
        if (raw_block.len > 0) {
            try text_parser.parseInterpolatedRawText(self, raw_block, line, &children);
        }
        return try ast.AstNode.create(
            arena_allocator,
            .Tag,
            line,
            column,
            .{ .Tag = .{
                .name = tag_name,
                .attributes = attributes,
                .children = children,
                .is_self_closing = false,
            } },
        );
    }

    // 2. Block expansion (`a: img(src="...")`, `ul: li: a(href="/") Home`)
    if (helpers.match(self, &.{.Colon})) {
        try helpers.advance(self); // consume ':'
        const expanded_child = try self.parseStatement();
        try children.append(arena_allocator, expanded_child);
        return try ast.AstNode.create(
            arena_allocator,
            .Tag,
            line,
            column,
            .{ .Tag = .{
                .name = tag_name,
                .attributes = attributes,
                .children = children,
                .is_self_closing = false,
            } },
        );
    }

    // 3. Inline buffered/unescaped code (`p= value`, `div!= html`) or inline text
    if (helpers.match(self, &.{ .BufferedCode, .UnescapedCode })) {
        const code_node = try code_parser.parseCode(self);
        try children.append(arena_allocator, code_node);
    } else if (!helpers.match(self, &.{ .Newline, .Indent, .Dedent, .Eof })) {
        const inline_nodes = try text_parser.parseInlineText(self);
        try children.appendSlice(arena_allocator, inline_nodes.items);
    }

    // 4. Indented children
    try helpers.skipNewlines(self);
    if (helpers.match(self, &.{.Indent})) {
        try helpers.advance(self); // consume INDENT
        try self.parseChildren(&children);
        if (helpers.match(self, &.{.Dedent})) {
            try helpers.advance(self); // consume DEDENT
        }
    }

    return try ast.AstNode.create(
        arena_allocator,
        .Tag,
        line,
        column,
        .{ .Tag = .{
            .name = tag_name,
            .attributes = attributes,
            .children = children,
            .is_self_closing = false,
        } },
    );
}

pub fn parseTag(self: *Parser) anyerror!*ast.AstNode {
    const token = try helpers.expect(self, .Ident);
    return try parseTagTail(self, token.value, token.line, token.column);
}

pub fn parseImplicitDiv(self: *Parser) anyerror!*ast.AstNode {
    const first_token = self.current;
    return try parseTagTail(self, "div", first_token.line, first_token.column);
}
