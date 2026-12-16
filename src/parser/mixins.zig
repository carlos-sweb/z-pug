//! Mixin Definition and Call Parsing
//!
//! Supports default parameter values (`mixin pet(name='cat')`), rest parameters,
//! caller-supplied attributes (`+link(href="/")(class="btn")`, `+link.btn`, `&attributes`),
//! and caller-supplied block bodies (`+card\n  p Body`).

const std = @import("std");
const ast = @import("../ast/mod.zig");
const helpers = @import("helpers.zig");
const attributes_parser = @import("attributes.zig");

pub const Parser = @import("mod.zig").Parser;

pub fn parseMixinDefinition(self: *Parser) anyerror!*ast.AstNode {
    const arena_allocator = self.arena.allocator();
    const start_line = self.current.line;
    try helpers.advance(self); // consume 'mixin'

    const name_token = try helpers.expect(self, .Ident);
    const name = name_token.value;

    var params: std.ArrayListUnmanaged([]const u8) = .empty;
    var param_defaults: std.ArrayListUnmanaged(?[]const u8) = .empty;
    var rest_param: ?[]const u8 = null;

    if (helpers.match(self, &.{.LParen})) {
        try helpers.advance(self); // consume '('

        while (!helpers.match(self, &.{ .RParen, .Eof })) {
            if (helpers.match(self, &.{.Dot})) {
                try helpers.advance(self);
                if (helpers.match(self, &.{.Dot})) {
                    try helpers.advance(self);
                    if (helpers.match(self, &.{.Dot})) {
                        try helpers.advance(self);
                        if (helpers.match(self, &.{.Ident})) {
                            rest_param = self.current.value;
                            try helpers.advance(self);
                        }
                    }
                }
            } else if (helpers.match(self, &.{.Ident})) {
                const param_name = self.current.value;
                try helpers.advance(self);
                try params.append(arena_allocator, param_name);

                var def_val: ?[]const u8 = null;
                if (helpers.match(self, &.{.BufferedCode})) {
                    try helpers.advance(self); // consume '='
                    var def_buf: std.ArrayListUnmanaged(u8) = .empty;
                    var pdepth: usize = 0;
                    var bdepth: usize = 0;
                    var cdepth: usize = 0;
                    while (!helpers.match(self, &.{.Eof})) {
                        if (self.current.type == .Comma and pdepth == 0 and bdepth == 0 and cdepth == 0) break;
                        if (self.current.type == .RParen and pdepth == 0 and bdepth == 0 and cdepth == 0) break;
                        switch (self.current.type) {
                            .LParen => pdepth += 1,
                            .RParen => pdepth -= 1,
                            .LBracket => bdepth += 1,
                            .RBracket => bdepth -= 1,
                            .LBrace => cdepth += 1,
                            .RBrace => cdepth -= 1,
                            else => {},
                        }
                        if (self.current.type == .String) {
                            try def_buf.append(arena_allocator, '"');
                            try def_buf.appendSlice(arena_allocator, self.current.value);
                            try def_buf.append(arena_allocator, '"');
                        } else {
                            try def_buf.appendSlice(arena_allocator, self.current.value);
                        }
                        try helpers.advance(self);
                    }
                    if (def_buf.items.len > 0) {
                        def_val = try def_buf.toOwnedSlice(arena_allocator);
                    }
                }
                try param_defaults.append(arena_allocator, def_val);
            }

            if (helpers.match(self, &.{.Comma})) {
                try helpers.advance(self);
            } else if (!helpers.match(self, &.{ .RParen, .Eof })) {
                try helpers.advance(self);
            }
        }

        _ = try helpers.expect(self, .RParen);
    }

    try helpers.skipNewlines(self);
    var body: std.ArrayListUnmanaged(*ast.AstNode) = .empty;
    if (helpers.match(self, &.{.Indent})) {
        try helpers.advance(self);
        try self.parseChildren(&body);
        if (helpers.match(self, &.{.Dedent})) {
            try helpers.advance(self);
        }
    }

    return try ast.AstNode.create(
        arena_allocator,
        .MixinDef,
        start_line,
        1,
        .{ .MixinDef = .{
            .name = name,
            .params = params,
            .param_defaults = param_defaults,
            .rest_param = rest_param,
            .body = body,
        } },
    );
}

pub fn parseMixinCall(self: *Parser) anyerror!*ast.AstNode {
    const arena_allocator = self.arena.allocator();
    const start_line = self.current.line;
    try helpers.advance(self); // consume '+'

    const name_token = try helpers.expect(self, .Ident);
    const name = name_token.value;

    var args: std.ArrayListUnmanaged([]const u8) = .empty;
    var attributes: std.ArrayListUnmanaged(ast.Attribute) = .empty;

    // 1. Optional positional argument list `(...)` — unless it uses `key=val` attribute syntax
    if (helpers.match(self, &.{.LParen})) {
        // Peek ahead in source: if `(` starts with `ident =`, treat as attributes (`+link(href="/")`)
        const is_attr_paren = blk: {
            var p = self.tokenizer.pos;
            const src = self.tokenizer.source;
            while (p < src.len and (src[p] == ' ' or src[p] == '\t' or src[p] == '\n' or src[p] == '\r')) : (p += 1) {}
            const id_start = p;
            while (p < src.len and (std.ascii.isAlphanumeric(src[p]) or src[p] == '_' or src[p] == '-')) : (p += 1) {}
            if (p == id_start) break :blk false;
            while (p < src.len and (src[p] == ' ' or src[p] == '\t')) : (p += 1) {}
            if (p < src.len and src[p] == '=' and (p + 1 >= src.len or src[p + 1] != '=')) break :blk true;
            if (p + 1 < src.len and src[p] == '!' and src[p + 1] == '=') break :blk true;
            break :blk false;
        };

        if (is_attr_paren) {
            try attributes_parser.parseAttributes(self, &attributes);
        } else {
            try helpers.advance(self); // consume '('

            while (!helpers.match(self, &.{ .RParen, .Eof })) {
                var arg: std.ArrayListUnmanaged(u8) = .empty;
                var pdepth: usize = 0;
                var bdepth: usize = 0;
                var cdepth: usize = 0;

                while (!helpers.match(self, &.{.Eof})) {
                    if (self.current.type == .Comma and pdepth == 0 and bdepth == 0 and cdepth == 0) break;
                    if (self.current.type == .RParen and pdepth == 0 and bdepth == 0 and cdepth == 0) break;
                    switch (self.current.type) {
                        .LParen => pdepth += 1,
                        .RParen => pdepth -= 1,
                        .LBracket => bdepth += 1,
                        .RBracket => bdepth -= 1,
                        .LBrace => cdepth += 1,
                        .RBrace => cdepth -= 1,
                        else => {},
                    }
                    if (self.current.type == .String) {
                        try arg.append(arena_allocator, '"');
                        try arg.appendSlice(arena_allocator, self.current.value);
                        try arg.append(arena_allocator, '"');
                    } else {
                        try arg.appendSlice(arena_allocator, self.current.value);
                    }
                    try helpers.advance(self);
                }

                if (arg.items.len > 0) {
                    try args.append(arena_allocator, try arg.toOwnedSlice(arena_allocator));
                }

                if (helpers.match(self, &.{.Comma})) {
                    try helpers.advance(self);
                }
            }

            _ = try helpers.expect(self, .RParen);
        }
    }

    // 2. Optional attributes after call: `(class="btn")`, `.btn`, `#id`, `&attributes(obj)`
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

    // 3. Optional caller-supplied block body
    try helpers.skipNewlines(self);
    var body: ?std.ArrayListUnmanaged(*ast.AstNode) = null;
    if (helpers.match(self, &.{.Indent})) {
        try helpers.advance(self);
        var block_body: std.ArrayListUnmanaged(*ast.AstNode) = .empty;
        try self.parseChildren(&block_body);
        if (helpers.match(self, &.{.Dedent})) {
            try helpers.advance(self);
        }
        body = block_body;
    }

    return try ast.AstNode.create(
        arena_allocator,
        .MixinCall,
        start_line,
        1,
        .{ .MixinCall = .{
            .name = name,
            .args = args,
            .attributes = attributes,
            .body = body,
        } },
    );
}
