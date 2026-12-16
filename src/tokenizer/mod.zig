//! Tokenizer — Lexical Analysis
//!
//! Converts Pug template source into a flat stream of tokens.
//! This is the first phase of the compilation pipeline.
//!
//! Responsibilities:
//!   - Recognize surface syntax: tags, classes, ids, strings, symbols
//!   - Track indentation and emit Indent/Dedent tokens
//!   - Recognize Pug keywords
//!   - Recognize interpolation #{...} and !{...}
//!   - Recognize comments // and //-
//!
//! NOT the tokenizer's responsibility:
//!   - Understanding attribute context
//!   - Interpreting JS expressions
//!   - Deciding what follows = in an attribute
//!   - Any semantic meaning beyond surface character patterns
//!
//! Usage:
//!   var tokenizer = try Tokenizer.init(allocator, source);
//!   defer tokenizer.deinit();
//!   while (true) {
//!       const token = try tokenizer.next();
//!       if (token.type == .Eof) break;
//!   }

const std = @import("std");
const limits = @import("../limits.zig");

pub const TokenizerState = @import("TokenizerState.zig").TokenizerState;
pub const TokenType = @import("TokenType.zig").TokenType;
pub const Token = @import("Token.zig").Token;
pub const TokenizerError = @import("TokenizerError.zig").TokenizerError;

const scanIdentifier = @import("scanIdentifier.zig").scanIdentifier;
const scanString = @import("scanString.zig").scanString;
const scanComment = @import("scanComment.zig").scanComment;
const skipDocComment = @import("scanComment.zig").skipDocComment;
const scanInterpolation = @import("scanInterpolation.zig").scanInterpolation;
const scanTagInterpolation = @import("scanInterpolation.zig").scanTagInterpolation;
const scanSymbol = @import("scanSymbol.zig").scanSymbol;
const scanText = @import("scanText.zig").scanText;

const utils = @import("utils.zig");

pub const Tokenizer = struct {
    source: []const u8,
    pos: usize,
    line: usize,
    column: usize,
    allocator: std.mem.Allocator,
    indent_stack: std.ArrayListUnmanaged(usize),
    pending_tokens: std.ArrayListUnmanaged(Token),
    at_line_start: bool,
    state: TokenizerState,
    paren_depth: usize,
    after_space: bool, // true when skipWhitespace consumed at least one space
    last_token_type: TokenType, // type of the last emitted token
    line_started_with_keyword: bool, // true when the first token of the line was a keyword

    pub fn init(allocator: std.mem.Allocator, source: []const u8) !Tokenizer {
        if (source.len > limits.max_input_bytes) return error.InputTooLarge;
        var tokenizer = Tokenizer{
            .source = source,
            .pos = 0,
            .line = 1,
            .column = 1,
            .allocator = allocator,
            .indent_stack = .empty,
            .pending_tokens = .empty,
            .at_line_start = true,
            .state = .Root,
            .paren_depth = 0,
            .after_space = false,
            .last_token_type = .Eof,
            .line_started_with_keyword = false,
        };
        try tokenizer.indent_stack.append(allocator, 0);
        return tokenizer;
    }

    pub fn deinit(self: *Tokenizer) void {
        self.indent_stack.deinit(self.allocator);
        self.pending_tokens.deinit(self.allocator);
    }

    // =========================================================================
    // Navigation
    // =========================================================================

    pub fn peekChar(self: *Tokenizer) ?u8 {
        if (self.pos >= self.source.len) return null;
        return self.source[self.pos];
    }

    pub fn peekAhead(self: *Tokenizer, offset: usize) ?u8 {
        const pos = self.pos + offset;
        if (pos >= self.source.len) return null;
        return self.source[pos];
    }

    pub fn advance(self: *Tokenizer) ?u8 {
        if (self.pos >= self.source.len) return null;
        const ch = self.source[self.pos];
        self.pos += 1;
        if (ch == '\n') {
            self.line += 1;
            self.column = 1;
        } else {
            self.column += 1;
        }
        return ch;
    }

    pub fn skipWhitespaceExceptNewline(self: *Tokenizer) void {
        const pos_before = self.pos;
        while (self.peekChar()) |ch| {
            if (ch == ' ' or ch == '\t' or ch == '\r') {
                _ = self.advance();
            } else {
                break;
            }
        }
        self.after_space = self.pos > pos_before;
    }

    // =========================================================================
    // Indentation — emits Indent/Dedent tokens
    // =========================================================================

    fn handleIndentation(self: *Tokenizer) !void {
        if (!self.at_line_start) return;

        var indent: usize = 0;
        while (self.peekChar()) |ch| {
            if (ch == ' ') {
                indent += 1;
                _ = self.advance();
            } else if (ch == '\t') {
                return error.InvalidIndentation;
            } else {
                break;
            }
        }

        // Skip empty lines
        if (self.peekChar()) |ch| {
            if (ch == '\n') {
                self.at_line_start = true;
                return;
            }
        }

        const current = self.indent_stack.items[self.indent_stack.items.len - 1];

        if (indent > current) {
            try self.indent_stack.append(self.allocator, indent);
            try self.pending_tokens.append(self.allocator, Token.init(.Indent, "", self.line, 1));
        } else if (indent < current) {
            var count: usize = 0;
            while (self.indent_stack.items.len > 0 and
                self.indent_stack.items[self.indent_stack.items.len - 1] > indent)
            {
                _ = self.indent_stack.pop();
                count += 1;
            }
            if (self.indent_stack.items.len == 0 or
                self.indent_stack.items[self.indent_stack.items.len - 1] != indent)
            {
                return error.InvalidIndentation;
            }
            var i: usize = 0;
            while (i < count) : (i += 1) {
                try self.pending_tokens.append(self.allocator, Token.init(.Dedent, "", self.line, 1));
            }
        }

        self.at_line_start = false;
    }

    // =========================================================================
    // Main dispatch — 3 states only
    // =========================================================================

    pub fn next(self: *Tokenizer) !Token {
        while (true) {
            // Pending Indent/Dedent tokens — O(1) with pop()
            if (self.pending_tokens.items.len > 0) {
                return self.pending_tokens.pop().?;
            }

            try self.handleIndentation();

            if (self.pending_tokens.items.len > 0) {
                return self.pending_tokens.pop().?;
            }

            self.skipWhitespaceExceptNewline();

            const ch = self.peekChar() orelse {
                // Flush remaining Dedents at EOF
                if (self.indent_stack.items.len > 1) {
                    _ = self.indent_stack.pop();
                    return Token.init(.Dedent, "", self.line, self.column);
                }
                return Token.init(.Eof, "", self.line, self.column);
            };

            // A newline inside () is attribute whitespace, not a new indented line.
            if (ch == '\n') {
                if (self.paren_depth > 0) {
                    _ = self.advance();
                    self.at_line_start = false;
                    self.after_space = true;
                    self.state = .Root;
                    continue;
                }
                self.at_line_start = true;
                self.state = .Root;
                self.after_space = false;
                self.last_token_type = .Newline;
                self.line_started_with_keyword = false;
                const line = self.line;
                _ = self.advance();
                return Token.init(.Newline, "\n", line, 1);
            }

            // Comments — context independent
            if (ch == '/' and self.peekAhead(1) == '/') {
                if (self.peekAhead(2) == '!') {
                    skipDocComment(self);
                    continue;
                }
                return scanComment(self);
            }

            // Inline tag interpolation `#[...]` — context independent
            if (ch == '#' and self.peekAhead(1) == '[') {
                const was_text = self.last_token_type == .Text or
                    self.last_token_type == .EscapedInterpol or
                    self.last_token_type == .UnescapedInterpol or
                    self.last_token_type == .TagInterpol;
                const token = try scanTagInterpolation(self);
                self.last_token_type = token.type;
                if (was_text) self.state = .Text;
                return token;
            }

            // Interpolation — context independent
            if ((ch == '#' or ch == '!') and self.peekAhead(1) == '{') {
                const was_text = self.last_token_type == .Text or
                    self.last_token_type == .EscapedInterpol or
                    self.last_token_type == .UnescapedInterpol or
                    self.last_token_type == .TagInterpol;
                const token = try scanInterpolation(self);
                self.last_token_type = token.type;
                // If we were in text context, restore Text state so trailing
                // content like "!" in "#{name}!" is consumed as text not a symbol.
                if (was_text) self.state = .Text;
                return token;
            }

            return switch (self.state) {
                .Root, .Indent => {
                    // Space after a tag (Ident/Class/Id) outside parentheses → plain text
                    // Only when the line did NOT start with a keyword — keywords never
                    // introduce text content, they introduce directive arguments.
                    if (self.after_space and
                        self.paren_depth == 0 and
                        !self.line_started_with_keyword and
                        (self.last_token_type == .Ident or
                            self.last_token_type == .Class or
                            self.last_token_type == .Id or
                            self.last_token_type == .RParen))
                    {
                        self.state = .Text;
                        const token = try scanText(self);
                        self.last_token_type = token.type;
                        return token;
                    }
                    if (ch == '"' or ch == '\'') {
                        const token = try scanString(self, ch);
                        self.last_token_type = token.type;
                        return token;
                    }

                    // After "in" — capture the rest of the line as Iterable.
                    // Must be checked BEFORE isAlphabetic so simple variable names
                    // like "items" are captured whole, not scanned as Ident.
                    if (self.last_token_type == .In) {
                        const iter_line = self.line;
                        const iter_col = self.column;
                        const iter_start = self.pos;
                        while (self.peekChar()) |c| {
                            if (c == '\n') break;
                            _ = self.advance();
                        }
                        const iter_value = self.source[iter_start..self.pos];
                        self.last_token_type = .Iterable;
                        return Token.init(.Iterable, iter_value, iter_line, iter_col);
                    }

                    // After "include" or "extends" — capture the path as Text.
                    // Paths contain '/' which is not a valid symbol token.
                    // Example: include partials/header → Text("partials/header")
                    if (self.last_token_type == .Include or self.last_token_type == .Extends) {
                        const path_line = self.line;
                        const path_col = self.column;
                        const path_start = self.pos;
                        while (self.peekChar()) |c| {
                            if (c == '\n') break;
                            _ = self.advance();
                        }
                        const path_value = self.source[path_start..self.pos];
                        self.last_token_type = .Text;
                        return Token.init(.Text, path_value, path_line, path_col);
                    }

                    if (std.ascii.isAlphabetic(ch) or ch == '_' or utils.isUtf8Start(ch)) {
                        const token = try scanIdentifier(self);
                        self.last_token_type = token.type;
                        // Track if the first token of this line was a keyword
                        if (!self.line_started_with_keyword) {
                            self.line_started_with_keyword = utils.isKeywordType(token.type);
                        }
                        return token;
                    }

                    const token = try scanSymbol(self);
                    self.last_token_type = token.type;
                    return token;
                },

                .Text => {
                    const token = try scanText(self);
                    self.last_token_type = token.type;
                    return token;
                },
            };
        }
    }

    /// Reads an indented raw block (for dot text blocks `p.`/`script.`, multiline `-` code,
    /// and `:filter` blocks) preserving relative indentation and newlines.
    /// Expects `self.pos` to be at the end of the opening line (at `\n` or EOF).
    pub fn readRawIndentedBlock(self: *Tokenizer, alloc: std.mem.Allocator) ![]u8 {
        // Consume rest of opening line (trailing spaces + '\n')
        while (self.peekChar()) |c| {
            if (c == '\n') {
                _ = self.advance();
                break;
            }
            if (c == ' ' or c == '\t' or c == '\r') {
                _ = self.advance();
            } else {
                break;
            }
        }

        const base_indent = self.indent_stack.items[self.indent_stack.items.len - 1];
        const block_start_pos = self.pos;

        // First pass: find all lines belonging to the block & compute min_indent of non-blank lines
        var scan_pos = self.pos;
        var min_indent: usize = std.math.maxInt(usize);
        var last_nonblank_end = self.pos;
        var has_any_line = false;

        while (scan_pos < self.source.len) {
            const line_start = scan_pos;
            var indent: usize = 0;
            while (scan_pos < self.source.len and self.source[scan_pos] == ' ') {
                indent += 1;
                scan_pos += 1;
            }
            var line_end = scan_pos;
            while (line_end < self.source.len and self.source[line_end] != '\n') : (line_end += 1) {}

            const is_blank = (scan_pos == line_end) or (line_end == scan_pos + 1 and self.source[scan_pos] == '\r');
            if (is_blank) {
                scan_pos = if (line_end < self.source.len) line_end + 1 else line_end;
                continue;
            }

            if (indent <= base_indent) {
                scan_pos = line_start;
                break;
            }

            has_any_line = true;
            if (indent < min_indent) min_indent = indent;
            last_nonblank_end = line_end;
            scan_pos = if (line_end < self.source.len) line_end + 1 else line_end;
        }

        if (!has_any_line) {
            self.at_line_start = true;
            self.state = .Root;
            self.after_space = false;
            return try alloc.dupe(u8, "");
        }

        // Second pass: assemble dedented lines up to `last_nonblank_end`
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(alloc);

        var cur = block_start_pos;
        var first = true;
        while (cur < last_nonblank_end) {
            var line_end = cur;
            while (line_end < last_nonblank_end and self.source[line_end] != '\n') : (line_end += 1) {}

            if (!first) try out.append(alloc, '\n');
            first = false;

            // Trim trailing \r if present
            const clean_end = if (line_end > cur and self.source[line_end - 1] == '\r') line_end - 1 else line_end;
            const raw_line = self.source[cur..clean_end];
            if (raw_line.len > min_indent) {
                try out.appendSlice(alloc, raw_line[min_indent..]);
            }
            cur = if (line_end < self.source.len and self.source[line_end] == '\n') line_end + 1 else line_end;
        }

        // Advance tokenizer cursor to `scan_pos` updating line/column accurately
        while (self.pos < scan_pos) {
            _ = self.advance();
        }
        self.at_line_start = true;
        self.state = .Root;
        self.after_space = false;
        self.last_token_type = .Newline;
        self.line_started_with_keyword = false;

        return try out.toOwnedSlice(alloc);
    }
};

test "tokenizer - many consecutive doc comments without stack growth" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    for (0..5000) |_| {
        try buf.appendSlice(alloc, "//! doc comment line\n");
    }
    try buf.appendSlice(alloc, "p Hello\n");

    var tok = try Tokenizer.init(alloc, buf.items);
    defer tok.deinit();

    var found_ident = false;
    while (true) {
        const t = try tok.next();
        if (t.type == .Ident and std.mem.eql(u8, t.value, "p")) {
            found_ident = true;
            break;
        }
        if (t.type == .Eof) break;
    }
    try std.testing.expect(found_ident);
}
