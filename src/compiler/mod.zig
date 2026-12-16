//! Compiler module - Code Generation
//!
//! This module converts an Abstract Syntax Tree (AST) into HTML output.
//! It's the final phase of the compilation pipeline.
//!
//! Flow:
//! 1. Compiler.init() creates compiler with JavaScript runtime
//! 2. compile() walks AST and generates HTML
//! 3. Each node type has its own compile function
//! 4. Returns complete HTML string
//!
//! Example:
//! ```zig
//! var parser = try Parser.init(allocator, source);
//! defer parser.deinit();
//!
//! const document = try parser.parse();
//!
//! var js_runtime = try runtime.JsRuntime.init(allocator);
//! defer js_runtime.deinit();
//!
//! var compiler = try Compiler.init(allocator, js_runtime);
//! defer compiler.deinit();
//!
//! const html = try compiler.compile(document);
//! defer allocator.free(html);
//! ```
//!
//! Compiler features:
//! - HTML generation from AST nodes
//! - JavaScript expression evaluation via runtime
//! - Template inheritance (extends/block)
//! - Mixin definitions and calls
//! - Include directive support
//! - Comment inclusion control
//! - Template caching
//!
//! Output modes:
//! - Standard: Minified HTML (no indentation, no comments)
//! - Pretty: Indented HTML with comments (--pretty flag)
//! - Format: Indented HTML without comments (--format flag)

const std = @import("std");
const ast = @import("../ast/mod.zig");
const runtime = @import("../runtime.zig");
const cache = @import("../cache.zig");
const Parser = @import("../parser/mod.zig").Parser;

// Import error types from errors.zig
const errors = @import("errors.zig");
pub const ErrorType = errors.ErrorType;
pub const CompilationError = errors.CompilationError;
pub const CompilerError = errors.CompilerError;

// Import escaping functions
const escaping = @import("escaping.zig");
const formatter = @import("../formatter.zig");
const limits = @import("../limits.zig");
const zvalue = @import("zvalue");
const JSValue = zvalue.JSValue;

/// Child block information for template inheritance
///
/// Stores the mode and body of a block from a child template.
/// Used when processing extends/block directives.
const ChildBlockInfo = struct {
    mode: ast.BlockMode,
    body: std.ArrayListUnmanaged(*ast.AstNode),
};

/// Compiler - Generates HTML from AST
///
/// Stateful code generator that walks AST and outputs HTML.
/// Maintains context for template features like mixins, blocks, includes.
///
/// Fields:
/// - allocator: Memory allocator
/// - runtime: JavaScript runtime for expression evaluation
/// - output: HTML output buffer
/// - mixins: Map of mixin name → definition node
/// - base_path: Directory path for resolving relative includes
/// - template_cache: Optional cache for compiled includes
/// - child_blocks: Blocks defined in child template (for extends)
/// - has_errors: Whether any errors occurred (strict mode)
///
/// Usage:
/// ```zig
/// var compiler = try Compiler.init(allocator, js_runtime);
/// defer compiler.deinit();
///
/// compiler.pretty = true;  // Enable pretty-print
/// const html = try compiler.compile(ast_document);
/// defer allocator.free(html);
/// ```
pub const Compiler = struct {
    const Self = @This();
    io: std.Io,
    allocator: std.mem.Allocator,
    runtime: *runtime.JsRuntime,
    output: std.ArrayList(u8),
    mixins: std.StringHashMap(*ast.AstNode), // Store mixin definitions
    base_path: ?[]const u8, // Base path for resolving includes
    template_cache: ?*cache.TemplateCache, // Optional template cache
    child_blocks: std.StringHashMap(ChildBlockInfo), // Blocks from child template
    has_errors: bool, // Track if any compilation errors occurred (for strict mode)
    errors: std.ArrayList(CompilationError), // Accumulated compilation errors
    loop_depth: usize, // Unique temps for nested each loops
    compile_depth: usize,
    include_depth: usize,
    mixin_depth: usize,
    allow_outside_base_path: bool,
    is_terse: bool,
    is_xml: bool,
    mixin_block_stack: std.ArrayListUnmanaged(?*const std.ArrayListUnmanaged(*ast.AstNode)),
    filter_fn: ?*const fn (allocator: std.mem.Allocator, name: []const u8, content: []const u8) anyerror!?[]u8,

    /// Add a compilation error to the errors list
    fn addError(
        self: *Self,
        error_type: ErrorType,
        line: usize,
        message: []const u8,
        detail: ?[]const u8,
        hint: ?[]const u8,
    ) void {
        const err = CompilationError{
            .type = error_type,
            .line = line,
            .message = self.allocator.dupeSentinel(u8, message, 0) catch return,
            .detail = if (detail) |d| self.allocator.dupeSentinel(u8, d, 0) catch null else null,
            .hint = if (hint) |h| self.allocator.dupeSentinel(u8, h, 0) catch null else null,
        };
        self.errors.append(self.allocator, err) catch return;
        self.has_errors = true;
    }

    /// Initialize compiler with JavaScript runtime
    ///
    /// Parameters:
    /// - allocator: Memory allocator
    /// - js_runtime: JavaScript runtime for evaluating expressions
    ///
    /// Returns: Initialized compiler
    ///
    /// Example:
    /// ```zig
    /// var js_runtime = try runtime.JsRuntime.init(allocator);
    /// defer js_runtime.deinit();
    ///
    /// var compiler = try Compiler.init(allocator, js_runtime);
    /// defer compiler.deinit();
    /// ```
    pub fn init(io: std.Io, allocator: std.mem.Allocator, js_runtime: *runtime.JsRuntime) !*Self {
        const compiler = try allocator.create(Self);
        compiler.* = .{
            .io = io,
            .allocator = allocator,
            .runtime = js_runtime,
            .output = .empty,
            .has_errors = false, // Start with no errors
            .mixins = std.StringHashMap(*ast.AstNode).init(allocator),
            .base_path = null,
            .template_cache = null,
            .child_blocks = std.StringHashMap(ChildBlockInfo).init(allocator),
            .errors = .empty,
            .loop_depth = 0,
            .compile_depth = 0,
            .include_depth = 0,
            .mixin_depth = 0,
            .allow_outside_base_path = false,
            .is_terse = true,
            .is_xml = false,
            .mixin_block_stack = .empty,
            .filter_fn = null,
        };
        return compiler;
    }

    /// Set base directory path for resolving relative includes
    ///
    /// When template uses 'include header.zpug', this path is used
    /// to locate the included file.
    ///
    /// Parameters:
    /// - path: Absolute or relative path to template directory
    pub fn setBasePath(self: *Self, path: []const u8) void {
        self.base_path = path;
    }

    /// Set template cache for faster compilation
    ///
    /// Cache stores parsed and compiled templates to avoid
    /// re-parsing includes on every compilation.
    ///
    /// Parameters:
    /// - template_cache: Cache instance to use
    pub fn setCache(self: *Self, template_cache: *cache.TemplateCache) void {
        self.template_cache = template_cache;
    }

    /// Free compiler resources
    ///
    /// Cleans up output buffer, mixin map, block map, and accumulated errors.
    pub fn deinit(self: *Self) void {
        self.output.deinit(self.allocator);
        self.mixins.deinit();
        self.child_blocks.deinit();
        self.mixin_block_stack.deinit(self.allocator);
        // Free accumulated errors
        for (self.errors.items) |*err| {
            err.deinit(self.allocator);
        }
        self.errors.deinit(self.allocator);
        self.allocator.destroy(self);
    }

    /// Compile AST document to HTML string
    ///
    /// Main entry point for compilation. Walks the AST and
    /// generates HTML output based on compiler settings.
    ///
    /// Parameters:
    /// - node: Root AST node (usually Document)
    ///
    /// Returns: HTML string (caller owns memory)
    ///
    /// Example:
    /// ```zig
    /// const html = try compiler.compile(document);
    /// defer allocator.free(html);
    /// ```
    pub fn compile(self: *Self, node: *ast.AstNode) ![]const u8 {
        // Clear previous errors
        for (self.errors.items) |*err| {
            err.deinit(self.allocator);
        }
        self.errors.clearRetainingCapacity();
        self.has_errors = false;
        self.compile_depth = 0;
        self.include_depth = 0;
        self.mixin_depth = 0;
        self.is_terse = true;
        self.is_xml = false;
        self.mixin_block_stack.clearRetainingCapacity();

        // Pre-reserve initial output buffer to avoid early reallocations
        try self.output.ensureTotalCapacity(self.allocator, 4096);

        try self.compileNode(node);

        // If errors accumulated, return CompilationFailed
        if (self.errors.items.len > 0) {
            return error.CompilationFailed;
        }

        return try self.output.toOwnedSlice(self.allocator);
    }

    /// Dispatch compilation to appropriate function based on node type
    ///
    /// Central dispatcher that routes each AST node type to its
    /// corresponding compile function.
    fn compileNode(self: *Self, node: *ast.AstNode) anyerror!void {
        self.compile_depth += 1;
        if (self.compile_depth > limits.max_nesting_depth) {
            self.compile_depth -= 1;
            self.addError(.DepthLimitExceeded, node.line, "Maximum nesting depth exceeded", null, null);
            return error.DepthLimitExceeded;
        }
        defer self.compile_depth -= 1;

        switch (node.data) {
            .Document => try self.compileDocument(node),
            .Tag => try self.compileTag(node),
            .Text => try self.compileText(node),
            .Interpolation => try self.compileInterpolation(node),
            .Code => try self.compileCode(node),
            .Comment => try self.compileComment(node),
            .Conditional => try self.compileConditional(node),
            .Loop => try self.compileLoop(node),
            .MixinDef => try self.registerMixin(node),
            .MixinCall => try self.compileMixinCall(node),
            .Include => try self.compileInclude(node),
            .Block => try self.compileBlock(node),
            .Extends => {}, // Handled by compileDocument
            .Case => try self.compileCase(node),
            .When => {}, // Handled by Case
            .Filter => try self.compileFilter(node),
        }
    }

    // ========================================================================
    // Document Compilation
    // ========================================================================

    /// Compile root Document node
    ///
    /// Handles:
    /// 1. Doctype declaration output
    /// 2. Mixin registration
    /// 3. Template inheritance (extends)
    /// 4. Block collection for child templates
    /// 5. Normal content compilation
    fn compileDocument(self: *Self, node: *ast.AstNode) !void {
        const doc = &node.data.Document;

        // Output doctype if present
        if (doc.doctype) |doctype_value| {
            self.is_terse = std.ascii.eqlIgnoreCase(doctype_value, "html");
            self.is_xml = std.ascii.eqlIgnoreCase(doctype_value, "xml");
            if (std.ascii.eqlIgnoreCase(doctype_value, "html")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html>");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "xml")) {
                try self.output.appendSlice(self.allocator, "<?xml version=\"1.0\" encoding=\"utf-8\" ?>");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "transitional")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.0 Transitional//EN\" \"http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd\">");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "strict")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.0 Strict//EN\" \"http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd\">");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "frameset")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.0 Frameset//EN\" \"http://www.w3.org/TR/xhtml1/DTD/xhtml1-frameset.dtd\">");
            } else if (std.mem.eql(u8, doctype_value, "1.1")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.1//EN\" \"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd\">");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "basic")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML Basic 1.1//EN\" \"http://www.w3.org/TR/xhtml-basic/xhtml-basic11.dtd\">");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "mobile")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE html PUBLIC \"-//WAPFORUM//DTD XHTML Mobile 1.2//EN\" \"http://www.openmobilealliance.org/tech/DTD/xhtml-mobile12.dtd\">");
            } else if (std.ascii.eqlIgnoreCase(doctype_value, "plist")) {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">");
            } else {
                try self.output.appendSlice(self.allocator, "<!DOCTYPE ");
                try self.output.appendSlice(self.allocator, doctype_value);
                try self.output.appendSlice(self.allocator, ">");
            }
        }

        // First pass: register all mixins and check for extends
        var extends_path: ?[]const u8 = null;
        var extends_line: usize = 0;
        for (doc.children.items) |child| {
            if (child.type == .MixinDef) {
                try self.registerMixin(child);
            } else if (child.type == .Extends) {
                extends_path = child.data.Extends.path;
                extends_line = child.line;
            } else if (child.type == .Block) {
                // Collect blocks from child template
                const block_data = &child.data.Block;
                try self.child_blocks.put(block_data.name, .{
                    .mode = block_data.mode,
                    .body = block_data.body,
                });
            }
        }

        // If extends, load and compile parent template
        if (extends_path) |parent_path| {
            try self.compileExtends(parent_path, extends_line);
            return;
        }

        // No extends: compile everything else normally
        for (doc.children.items) |child| {
            if (child.type != .MixinDef and child.type != .Extends and child.type != .Block) {
                try self.compileNode(child);
            }
        }
    }

    // ========================================================================
    // Template Inheritance (Extends/Block)
    // ========================================================================

    /// Compile extends directive - load and compile parent template
    ///
    /// Resolves parent template path, loads and parses it,
    /// then compiles with child blocks available for override.
    fn pathEscapesBase(rel_path: []const u8) bool {
        if (rel_path.len == 0) return false;
        if (std.fs.path.isAbsolute(rel_path) or rel_path[0] == '/' or rel_path[0] == '\\') {
            return true;
        }
        var depth: isize = 0;
        var it = std.mem.tokenizeAny(u8, rel_path, "/\\");
        while (it.next()) |seg| {
            if (std.mem.eql(u8, seg, ".")) continue;
            if (std.mem.eql(u8, seg, "..")) {
                depth -= 1;
                if (depth < 0) return true;
            } else {
                depth += 1;
            }
        }
        return false;
    }

    fn resolveSafePath(self: *Self, rel_path: []const u8, line: usize) ![]u8 {
        if (self.base_path) |base| {
            if (!self.allow_outside_base_path and pathEscapesBase(rel_path)) {
                self.addError(
                    .PathTraversal,
                    line,
                    "Template path escapes base directory",
                    rel_path,
                    "Use a relative path inside the base template directory",
                );
                return error.PathTraversal;
            }
            const dir = std.fs.path.dirname(base) orelse ".";
            return try std.fs.path.join(self.allocator, &.{ dir, rel_path });
        }
        return try self.allocator.dupe(u8, rel_path);
    }

    fn compileExtends(self: *Self, parent_path: []const u8, line: usize) !void {
        if (self.include_depth >= limits.max_include_depth) {
            self.addError(.IncludeDepthExceeded, line, "Maximum include/extends depth exceeded", parent_path, "Check for circular extends directives");
            return error.IncludeDepthExceeded;
        }
        self.include_depth += 1;
        defer self.include_depth -= 1;

        const full_path = try self.resolveSafePath(parent_path, line);
        defer self.allocator.free(full_path);

        // Read parent file
        const file_content = std.Io.Dir.cwd().readFileAlloc(self.io, full_path, self.allocator, .limited(1024 * 1024)) catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .ExtendsFileNotFound,
                line,
                "Failed to read extends file",
                detail,
                "Make sure the file exists and is readable",
            );
            return error.ExtendsFileNotFound;
        };
        defer self.allocator.free(file_content);

        // Parse parent template
        var parser = Parser.init(self.allocator, file_content) catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .ExtendsParseError,
                line,
                "Failed to initialize parser for extends file",
                detail,
                "Check the file for syntax errors",
            );
            return error.ExtendsParseError;
        };
        defer parser.deinit();

        const parent_ast = parser.parse() catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .ExtendsParseError,
                line,
                "Failed to parse extends file",
                detail,
                "Check the file for syntax errors",
            );
            return error.ExtendsParseError;
        };

        // Compile parent template (blocks will be substituted via child_blocks)
        try self.compileNode(parent_ast);
    }

    /// Compile block directive
    ///
    /// If child template overrode this block (in child_blocks map),
    /// use child content based on the block mode (Replace, Append, or Prepend).
    /// Otherwise use default content.
    fn compileBlock(self: *Self, node: *ast.AstNode) !void {
        const block = &node.data.Block;

        // Anonymous `block` inside a mixin renders the caller-supplied block
        if (block.name.len == 0) {
            if (self.mixin_block_stack.items.len > 0) {
                if (self.mixin_block_stack.items[self.mixin_block_stack.items.len - 1]) |caller_body| {
                    for (caller_body.items) |child| {
                        try self.compileNode(child);
                    }
                    return;
                }
            }
            for (block.body.items) |child| {
                try self.compileNode(child);
            }
            return;
        }

        // Check if child template has overridden this block
        if (self.child_blocks.get(block.name)) |child_block_info| {
            switch (child_block_info.mode) {
                .Replace => {
                    // Replace default content with child content
                    for (child_block_info.body.items) |child| {
                        try self.compileNode(child);
                    }
                },
                .Prepend => {
                    // Render child content first, then default content
                    for (child_block_info.body.items) |child| {
                        try self.compileNode(child);
                    }
                    for (block.body.items) |child| {
                        try self.compileNode(child);
                    }
                },
                .Append => {
                    // Render default content first, then child content
                    for (block.body.items) |child| {
                        try self.compileNode(child);
                    }
                    for (child_block_info.body.items) |child| {
                        try self.compileNode(child);
                    }
                },
            }
        } else {
            // Render default block content
            for (block.body.items) |child| {
                try self.compileNode(child);
            }
        }
    }

    // ========================================================================
    // Tag Compilation
    // ========================================================================

    /// Compile HTML tag element
    ///
    /// Generates opening tag, attributes, content, and closing tag.
    /// Handles void elements (img, input, br, etc.) correctly.
    /// Applies pretty-print indentation if enabled.
    fn compileTag(self: *Self, node: *ast.AstNode) !void {
        const tag = &node.data.Tag;

        // Don't render empty tag names (fragment containers from parsePipeText)
        if (tag.name.len == 0) {
            // Just render children
            for (tag.children.items) |child| {
                try self.compileNode(child);
            }
            return;
        }

        // Opening tag
        try self.output.appendSlice(self.allocator, "<");
        try self.output.appendSlice(self.allocator, tag.name);

        // Attributes
        if (tag.attributes.items.len > 0) {
            try self.compileAttributes(&tag.attributes, node.line);
        }

        // Self-closing tags (in XML mode, HTML void elements are regular elements)
        const is_void_element = !self.is_xml and formatter.isVoidElement(tag.name);
        if (is_void_element or tag.is_self_closing) {
            try self.output.appendSlice(self.allocator, if (self.is_terse) ">" else "/>");
            return;
        }

        try self.output.appendSlice(self.allocator, ">");

        // Children
        for (tag.children.items) |child| {
            try self.compileNode(child);
        }

        // Closing tag
        try self.output.appendSlice(self.allocator, "</");
        try self.output.appendSlice(self.allocator, tag.name);
        try self.output.appendSlice(self.allocator, ">");
    }

    fn appendClassTokensFromJs(self: *Self, classes: *std.ArrayList(u8), val: JSValue) anyerror!void {
        switch (val.unpack()) {
            .undefined, .null => {},
            .boolean => |b| {
                if (b) {
                    if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                    try classes.appendSlice(self.allocator, "true");
                }
            },
            .string => |box| {
                const s = box.value.data;
                if (s.len > 0) {
                    if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                    try classes.appendSlice(self.allocator, s);
                }
            },
            .array => |box| {
                for (box.value.toSlice()) |item| {
                    try self.appendClassTokensFromJs(classes, item);
                }
            },
            .object => |box| {
                const keys = try box.value.keys(self.allocator);
                defer self.allocator.free(keys);
                for (keys) |k| {
                    if (k.len > 0 and k[0] == 0) continue;
                    if (box.value.get(k)) |v| {
                        if (v.isTruthy()) {
                            if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                            try classes.appendSlice(self.allocator, k);
                        }
                    }
                }
            },
            else => {
                const s = try self.runtime.valueToString(val);
                defer self.allocator.free(s);
                if (s.len > 0) {
                    if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                    try classes.appendSlice(self.allocator, s);
                }
            },
        }
    }

    fn formatStyleFromJs(self: *Self, val: JSValue) !?[]u8 {
        switch (val.unpack()) {
            .undefined, .null => return null,
            .boolean => |b| if (!b) return null,
            .object => |box| {
                const keys = try box.value.keys(self.allocator);
                defer self.allocator.free(keys);
                var buf: std.ArrayList(u8) = .empty;
                errdefer buf.deinit(self.allocator);
                for (keys) |k| {
                    if (k.len > 0 and k[0] == 0) continue;
                    if (box.value.get(k)) |v| {
                        if (v.isUndefined() or v.isNull()) continue;
                        const vs = try self.runtime.valueToString(v);
                        defer self.allocator.free(vs);
                        try buf.appendSlice(self.allocator, k);
                        try buf.append(self.allocator, ':');
                        try buf.appendSlice(self.allocator, vs);
                        try buf.append(self.allocator, ';');
                    }
                }
                if (buf.items.len == 0) {
                    buf.deinit(self.allocator);
                    return null;
                }
                return try buf.toOwnedSlice(self.allocator);
            },
            else => {},
        }
        return try self.runtime.valueToString(val);
    }

    fn emitSingleAttribute(
        self: *Self,
        name: []const u8,
        val: JSValue,
        is_unescaped: bool,
        classes: *std.ArrayList(u8),
        has_class_slot: *bool,
    ) !void {
        if (std.mem.eql(u8, name, "class")) {
            has_class_slot.* = true;
            try self.appendClassTokensFromJs(classes, val);
            return;
        }
        if (std.mem.eql(u8, name, "style")) {
            if (try self.formatStyleFromJs(val)) |style_str| {
                defer self.allocator.free(style_str);
                try self.output.append(self.allocator, ' ');
                try self.output.appendSlice(self.allocator, "style=\"");
                if (is_unescaped) {
                    try self.output.appendSlice(self.allocator, style_str);
                } else {
                    try escaping.escapeHtmlInto(self.allocator, &self.output, style_str);
                }
                try self.output.append(self.allocator, '"');
            }
            return;
        }
        switch (val.unpack()) {
            .undefined, .null => return,
            .boolean => |b| {
                if (!b) return;
                try self.output.append(self.allocator, ' ');
                try self.output.appendSlice(self.allocator, name);
                if (!self.is_terse) {
                    try self.output.appendSlice(self.allocator, "=\"");
                    try self.output.appendSlice(self.allocator, name);
                    try self.output.append(self.allocator, '"');
                }
                return;
            },
            .string => |box| {
                try self.output.append(self.allocator, ' ');
                try self.output.appendSlice(self.allocator, name);
                try self.output.appendSlice(self.allocator, "=\"");
                if (is_unescaped) {
                    try self.output.appendSlice(self.allocator, box.value.data);
                } else {
                    try escaping.escapeHtmlInto(self.allocator, &self.output, box.value.data);
                }
                try self.output.append(self.allocator, '"');
                return;
            },
            else => {},
        }
        const str = try self.runtime.valueToString(val);
        defer self.allocator.free(str);
        try self.output.append(self.allocator, ' ');
        try self.output.appendSlice(self.allocator, name);
        try self.output.appendSlice(self.allocator, "=\"");
        if (is_unescaped) {
            try self.output.appendSlice(self.allocator, str);
        } else {
            try escaping.escapeHtmlInto(self.allocator, &self.output, str);
        }
        try self.output.append(self.allocator, '"');
    }

    /// Unwrap a simple flat object literal `{ key1: expr1, key2: expr2 }` into slices.
    /// Returns false if the expression is not a flat object literal (e.g. nested {}, [], (), spreads).
    fn parseFlatObjectEntry(entry_raw: []const u8) ?struct { key: []const u8, val_expr: []const u8 } {
        const entry = std.mem.trim(u8, entry_raw, " \t\r\n");
        if (entry.len == 0) return null;
        if (std.mem.startsWith(u8, entry, "...")) return null;

        // Quoted key: 'foo': expr or "foo": expr
        if (entry[0] == '\'' or entry[0] == '"') {
            const q = entry[0];
            var i: usize = 1;
            while (i < entry.len and entry[i] != q) : (i += 1) {
                if (entry[i] == '\\') return null;
            }
            if (i >= entry.len) return null;
            const key = entry[1..i];
            const rest = std.mem.trim(u8, entry[i + 1 ..], " \t\r\n");
            if (rest.len == 0 or rest[0] != ':') return null;
            const val_expr = std.mem.trim(u8, rest[1..], " \t\r\n");
            if (val_expr.len == 0) return null;
            return .{ .key = key, .val_expr = val_expr };
        }

        // Unquoted identifier/kebab key: active: row.active
        const colon = std.mem.indexOfScalar(u8, entry, ':') orelse return null;
        const key = std.mem.trim(u8, entry[0..colon], " \t\r\n");
        if (key.len == 0) return null;
        for (key) |c| {
            if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '$' or c == '-')) {
                return null;
            }
        }
        const val_expr = std.mem.trim(u8, entry[colon + 1 ..], " \t\r\n");
        if (val_expr.len == 0) return null;
        return .{ .key = key, .val_expr = val_expr };
    }

    fn isFlatObjectLiteralBody(body: []const u8) bool {
        var in_quote: ?u8 = null;
        for (body) |c| {
            if (in_quote) |q| {
                if (c == '\\' or c == ',') return false;
                if (c == q) in_quote = null;
                continue;
            }
            if (c == '\'' or c == '"') {
                in_quote = c;
                continue;
            }
            if (c == '{' or c == '}' or c == '[' or c == ']' or c == '(' or c == ')' or c == '`') {
                return false;
            }
        }
        return in_quote == null;
    }

    /// Fast-path for `class={active: row.active, inactive: !row.active}` without JS parsing or JSObject GC.
    fn tryFastClassObject(self: *Self, expr: []const u8, classes: *std.ArrayList(u8)) !bool {
        const s = std.mem.trim(u8, expr, " \t\r\n");
        if (s.len < 2 or s[0] != '{' or s[s.len - 1] != '}') return false;
        const body = std.mem.trim(u8, s[1 .. s.len - 1], " \t\r\n");
        if (body.len == 0) return true;
        if (!isFlatObjectLiteralBody(body)) return false;

        // First pass: validate all entries before mutating `classes`
        var check_it = std.mem.splitScalar(u8, body, ',');
        while (check_it.next()) |raw_entry| {
            const trimmed = std.mem.trim(u8, raw_entry, " \t\r\n");
            if (trimmed.len == 0) continue; // trailing comma
            if (parseFlatObjectEntry(trimmed) == null) return false;
        }

        // Second pass: evaluate each value expression directly via runtime.evalValue
        const saved_len = classes.items.len;
        var it = std.mem.splitScalar(u8, body, ',');
        while (it.next()) |raw_entry| {
            const trimmed = std.mem.trim(u8, raw_entry, " \t\r\n");
            if (trimmed.len == 0) continue;
            const entry = parseFlatObjectEntry(trimmed).?;
            const val = self.runtime.evalValue(entry.val_expr) catch {
                classes.items.len = saved_len;
                return false;
            };
            if (val.isTruthy()) {
                if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                try classes.appendSlice(self.allocator, entry.key);
            }
        }
        return true;
    }

    /// Fast-path for `style={color: 'red', background: 'green'}` without JS parsing or JSObject GC.
    fn tryFastStyleObject(self: *Self, expr: []const u8, is_unescaped: bool) !bool {
        const s = std.mem.trim(u8, expr, " \t\r\n");
        if (s.len < 2 or s[0] != '{' or s[s.len - 1] != '}') return false;
        const body = std.mem.trim(u8, s[1 .. s.len - 1], " \t\r\n");
        if (body.len == 0) return true;
        if (!isFlatObjectLiteralBody(body)) return false;

        // First pass: validate all entries
        var check_it = std.mem.splitScalar(u8, body, ',');
        while (check_it.next()) |raw_entry| {
            const trimmed = std.mem.trim(u8, raw_entry, " \t\r\n");
            if (trimmed.len == 0) continue;
            if (parseFlatObjectEntry(trimmed) == null) return false;
        }

        // Second pass: build style value directly
        var style_buf: std.ArrayList(u8) = .empty;
        defer style_buf.deinit(self.allocator);
        var it = std.mem.splitScalar(u8, body, ',');
        while (it.next()) |raw_entry| {
            const trimmed = std.mem.trim(u8, raw_entry, " \t\r\n");
            if (trimmed.len == 0) continue;
            const entry = parseFlatObjectEntry(trimmed).?;
            const val = self.runtime.evalValue(entry.val_expr) catch return false;
            if (val.isUndefined() or val.isNull()) continue;
            try style_buf.appendSlice(self.allocator, entry.key);
            try style_buf.append(self.allocator, ':');
            if (val.unpack() == .string) {
                try style_buf.appendSlice(self.allocator, val.asString().value.data);
            } else {
                const vs = try self.runtime.valueToString(val);
                defer self.allocator.free(vs);
                try style_buf.appendSlice(self.allocator, vs);
            }
            try style_buf.append(self.allocator, ';');
        }

        if (style_buf.items.len > 0) {
            try self.output.appendSlice(self.allocator, " style=\"");
            if (is_unescaped) {
                try self.output.appendSlice(self.allocator, style_buf.items);
            } else {
                try escaping.escapeHtmlInto(self.allocator, &self.output, style_buf.items);
            }
            try self.output.append(self.allocator, '"');
        }
        return true;
    }

    fn evalAttributeExpr(self: *Self, expr: []const u8) !JSValue {
        const trimmed = std.mem.trim(u8, expr, " \t\r\n");
        if (trimmed.len > 0 and trimmed[0] == '{') {
            const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{trimmed});
            defer self.allocator.free(wrapped);
            return try self.runtime.evalValue(wrapped);
        }
        return try self.runtime.evalValue(trimmed);
    }

    fn compileAttributes(self: *Self, attributes: *const std.ArrayListUnmanaged(ast.Attribute), line: usize) !void {
        var classes: std.ArrayList(u8) = .empty;
        defer classes.deinit(self.allocator);
        var has_class = false;
        var class_insert_pos: ?usize = null;

        for (attributes.items) |attr| {
            // Handle `&attributes(obj)` spread
            if (std.mem.eql(u8, attr.name, "&attributes")) {
                const expr = attr.value orelse continue;
                const val = self.evalAttributeExpr(expr) catch {
                    self.addError(.AttributeEvalFailed, line, "Failed to evaluate &attributes expression", expr, null);
                    continue;
                };
                switch (val.unpack()) {
                    .object => |box| {
                        const keys = try box.value.keys(self.allocator);
                        defer self.allocator.free(keys);
                        for (keys) |k| {
                            if (k.len > 0 and k[0] == 0) continue;
                            if (box.value.get(k)) |v| {
                                if (std.mem.eql(u8, k, "class") and class_insert_pos == null) {
                                    class_insert_pos = self.output.items.len;
                                }
                                try self.emitSingleAttribute(k, v, false, &classes, &has_class);
                            }
                        }
                    },
                    else => {},
                }
                continue;
            }

            if (std.mem.eql(u8, attr.name, "class")) {
                if (class_insert_pos == null) class_insert_pos = self.output.items.len;
                has_class = true;
                if (attr.value) |value| {
                    if (attr.is_expression) {
                        if (try self.tryFastClassObject(value, &classes)) continue;
                        const val = self.evalAttributeExpr(value) catch {
                            self.addError(.AttributeEvalFailed, line, "Failed to evaluate class attribute", value, null);
                            continue;
                        };
                        try self.appendClassTokensFromJs(&classes, val);
                    } else if (value.len > 0) {
                        if (classes.items.len > 0) try classes.append(self.allocator, ' ');
                        try classes.appendSlice(self.allocator, value);
                    }
                }
                continue;
            }

            if (attr.value) |value| {
                if (attr.is_expression) {
                    if (std.mem.eql(u8, attr.name, "style")) {
                        if (try self.tryFastStyleObject(value, attr.is_unescaped)) continue;
                    }
                    const val = self.evalAttributeExpr(value) catch {
                        const detail = std.fmt.allocPrint(self.allocator, "Attribute: {s}={s}", .{ attr.name, value }) catch null;
                        defer if (detail) |d| self.allocator.free(d);
                        const hint = std.fmt.allocPrint(self.allocator, "Make sure the variable '{s}' is defined", .{value}) catch null;
                        defer if (hint) |h| self.allocator.free(h);
                        self.addError(.AttributeEvalFailed, line, "Failed to evaluate attribute expression", detail, hint);
                        continue;
                    };
                    try self.emitSingleAttribute(attr.name, val, attr.is_unescaped, &classes, &has_class);
                } else {
                    try self.output.append(self.allocator, ' ');
                    try self.output.appendSlice(self.allocator, attr.name);
                    try self.output.appendSlice(self.allocator, "=\"");
                    if (attr.is_unescaped) {
                        try self.output.appendSlice(self.allocator, value);
                    } else {
                        try escaping.escapeHtmlInto(self.allocator, &self.output, value);
                    }
                    try self.output.append(self.allocator, '"');
                }
            } else {
                // Static boolean attribute (e.g. `disabled`, `checked`)
                try self.output.append(self.allocator, ' ');
                try self.output.appendSlice(self.allocator, attr.name);
                if (!self.is_terse) {
                    try self.output.appendSlice(self.allocator, "=\"");
                    try self.output.appendSlice(self.allocator, attr.name);
                    try self.output.append(self.allocator, '"');
                }
            }
        }

        // Insert merged `class="..."` at the position of the first class attribute
        if (has_class and classes.items.len > 0) {
            const pos = class_insert_pos orelse self.output.items.len;
            if (pos == self.output.items.len) {
                try self.output.appendSlice(self.allocator, " class=\"");
                try escaping.escapeHtmlInto(self.allocator, &self.output, classes.items);
                try self.output.append(self.allocator, '"');
            } else {
                var cls_attr: std.ArrayList(u8) = .empty;
                defer cls_attr.deinit(self.allocator);
                try cls_attr.ensureTotalCapacity(self.allocator, classes.items.len + 9);
                try cls_attr.appendSlice(self.allocator, " class=\"");
                try escaping.escapeHtmlInto(self.allocator, &cls_attr, classes.items);
                try cls_attr.append(self.allocator, '"');
                try self.output.insertSlice(self.allocator, pos, cls_attr.items);
            }
        }
    }

    // ========================================================================
    // Text & Interpolation Compilation
    // ========================================================================

    /// Compile text node - outputs literal text content
    fn compileText(self: *Self, node: *ast.AstNode) !void {
        const text = &node.data.Text;
        try self.output.appendSlice(self.allocator, text.content);
    }

    /// Compile interpolation - evaluates JavaScript expression
    ///
    /// Handles #{expr} (escaped) and !{expr} (unescaped).
    /// Evaluates expression using JavaScript runtime.
    fn appendJsValueOutput(self: *Self, val: JSValue, is_unescaped: bool) !void {
        switch (val.unpack()) {
            .string => |box| {
                const s = box.value.data;
                if (is_unescaped) {
                    try self.output.appendSlice(self.allocator, s);
                } else {
                    try escaping.escapeHtmlInto(self.allocator, &self.output, s);
                }
                return;
            },
            .number => |n| {
                if (std.math.isFinite(n) and @trunc(n) == n and n >= -9007199254740991.0 and n <= 9007199254740991.0) {
                    const iv: i64 = @intFromFloat(n);
                    var num_buf: [32]u8 = undefined;
                    const s = std.fmt.bufPrint(&num_buf, "{d}", .{iv}) catch unreachable;
                    try self.output.appendSlice(self.allocator, s);
                    return;
                }
            },
            else => {},
        }
        const result = try self.runtime.valueToString(val);
        defer self.allocator.free(result);
        if (is_unescaped) {
            try self.output.appendSlice(self.allocator, result);
        } else {
            try escaping.escapeHtmlInto(self.allocator, &self.output, result);
        }
    }

    fn compileInterpolation(self: *Self, node: *ast.AstNode) !void {
        const interp = &node.data.Interpolation;

        // Evaluate the JavaScript expression using runtime (native ES2025+ incl. ?. / ??)
        const val = self.runtime.evalValue(interp.expression) catch {
            const detail = std.fmt.allocPrint(self.allocator, "Expression: #{{{s}}}", .{interp.expression}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .InterpolationEvalFailed,
                node.line,
                "Failed to evaluate interpolation",
                detail,
                "Check that all variables used in the expression are defined",
            );
            // Don't generate output on error (strict mode)
            return;
        };

        try self.appendJsValueOutput(val, interp.is_unescaped);
    }

    /// Compile code node (=, !=, -)
    ///
    /// Evaluates JavaScript code and optionally outputs result.
    /// - Buffered (=): Output escaped result
    /// - Unescaped (!=): Output raw result
    /// - Unbuffered (-): Execute only, no output
    fn compileCode(self: *Self, node: *ast.AstNode) !void {
        const code = &node.data.Code;

        // Evaluate the code directly (z-interpreter supports native ES2025+)
        const val = self.runtime.evalValue(code.code) catch {
            const detail = std.fmt.allocPrint(self.allocator, "Code: {s}", .{code.code}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .CodeExecutionFailed,
                node.line,
                "Failed to execute code",
                detail,
                null,
            );
            return;
        };

        // If unbuffered, we just executed it — zero string conversion needed
        if (!code.is_buffered) return;

        try self.appendJsValueOutput(val, code.is_unescaped);
    }

    /// Buffered comments (//) become HTML comments. Unbuffered (//-) stay out.
    /// "--" is already broken up by escapeCommentInto so the comment cannot close early.
    fn compileComment(self: *Self, node: *ast.AstNode) !void {
        const comment = &node.data.Comment;
        if (!comment.is_buffered) return;

        try self.output.appendSlice(self.allocator, "<!-- ");
        try escaping.escapeCommentInto(self.allocator, &self.output, comment.content);
        try self.output.appendSlice(self.allocator, " -->");
    }

    // ========================================================================
    // Conditional Compilation
    // ========================================================================

    fn compileConditional(self: *Self, node: *ast.AstNode) !void {
        const cond = &node.data.Conditional;

        // Evaluate condition directly; ReferenceError / eval failure is falsy (Pug semantics).
        const is_true = if (self.runtime.evalValue(cond.condition)) |val|
            val.isTruthy()
        else |_|
            false;

        const should_execute = if (cond.is_unless) !is_true else is_true;

        if (should_execute) {
            for (cond.then_branch.items) |child| {
                try self.compileNode(child);
            }
        } else if (cond.else_branch) |*else_branch| {
            for (else_branch.items) |child| {
                try self.compileNode(child);
            }
        }
    }

    // ========================================================================
    // Loop Compilation
    // ========================================================================

    fn compileLoop(self: *Self, node: *ast.AstNode) !void {
        const loop = &node.data.Loop;

        if (loop.is_while) {
            var iters: usize = 0;
            while (true) {
                const cond_val = self.runtime.evalValue(loop.iterable) catch break;
                if (!cond_val.isTruthy()) break;
                iters += 1;
                if (iters > limits.max_loop_iterations) {
                    self.addError(.LoopLimitExceeded, node.line, "While loop iteration limit exceeded", loop.iterable, null);
                    return error.LoopLimitExceeded;
                }
                for (loop.body.items) |child| {
                    try self.compileNode(child);
                }
            }
            return;
        }

        // Evaluate iterable directly via native JSValue — zero JS parser/eval overhead per iteration!
        const iter_val = self.runtime.evalValue(loop.iterable) catch {
            if (loop.else_branch) |*else_branch| {
                for (else_branch.items) |child| try self.compileNode(child);
            }
            return;
        };

        switch (iter_val.unpack()) {
            .array => |arr_box| {
                const items = arr_box.value.toSlice();
                if (items.len == 0) {
                    if (loop.else_branch) |*else_branch| {
                        for (else_branch.items) |child| try self.compileNode(child);
                    }
                    return;
                }
                if (items.len > limits.max_loop_iterations) {
                    self.addError(.LoopLimitExceeded, node.line, "Loop iteration limit exceeded", loop.iterable, null);
                    return error.LoopLimitExceeded;
                }
                for (items, 0..) |item_val, i| {
                    try self.runtime.setRawGlobal(loop.iterator, item_val);
                    if (loop.index) |index_name| {
                        try self.runtime.setNumber(index_name, @floatFromInt(i));
                    }
                    for (loop.body.items) |child| {
                        try self.compileNode(child);
                    }
                }
            },
            .object => |obj_box| {
                const keys = try obj_box.value.keys(self.allocator);
                defer self.allocator.free(keys);
                var count: usize = 0;
                for (keys) |k| {
                    if (k.len > 0 and k[0] == 0) continue;
                    count += 1;
                    if (count > limits.max_loop_iterations) {
                        self.addError(.LoopLimitExceeded, node.line, "Loop iteration limit exceeded", loop.iterable, null);
                        return error.LoopLimitExceeded;
                    }
                    const prop_val = obj_box.value.get(k) orelse JSValue.UNDEFINED;
                    try self.runtime.setRawGlobal(loop.iterator, prop_val);
                    if (loop.index) |index_name| {
                        try self.runtime.setString(index_name, k);
                    }
                    for (loop.body.items) |child| {
                        try self.compileNode(child);
                    }
                }
                if (count == 0) {
                    if (loop.else_branch) |*else_branch| {
                        for (else_branch.items) |child| try self.compileNode(child);
                    }
                }
            },
            else => {
                if (loop.else_branch) |*else_branch| {
                    for (else_branch.items) |child| try self.compileNode(child);
                }
            },
        }
    }

    // ========================================================================
    // Include Compilation
    // ========================================================================

    fn compileInclude(self: *Self, node: *ast.AstNode) !void {
        const include = &node.data.Include;

        if (self.include_depth >= limits.max_include_depth) {
            self.addError(.IncludeDepthExceeded, node.line, "Maximum include/extends depth exceeded", include.path, "Check for circular include directives");
            return error.IncludeDepthExceeded;
        }
        self.include_depth += 1;
        defer self.include_depth -= 1;

        const full_path = try self.resolveSafePath(include.path, node.line);
        defer self.allocator.free(full_path);

        // Read file content
        //const file_content = std.fs.cwd().readFileAlloc(
        const file_content = std.Io.Dir.cwd().readFileAlloc(self.io, full_path, self.allocator, .limited(1024 * 1024)) catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .IncludeFileNotFound,
                node.line,
                "Failed to read include file",
                detail,
                "Make sure the file exists and is readable",
            );
            return error.IncludeFileNotFound;
        };
        defer self.allocator.free(file_content);

        // Check cache if available
        if (self.template_cache) |tmpl_cache| {
            const source_hash = cache.hashSource(file_content);
            if (tmpl_cache.getIfValid(full_path, source_hash)) |cached_html| {
                try self.output.appendSlice(self.allocator, cached_html);
                return;
            }
        }

        // Plain-text / filtered include for non-.pug/.zpug files (e.g. .css, .js, .html, .txt)
        const is_pug_file = std.mem.endsWith(u8, full_path, ".pug") or std.mem.endsWith(u8, full_path, ".zpug");
        if (include.filter) |flt_name| {
            try self.applyFilter(flt_name, file_content);
            return;
        }
        if (!is_pug_file) {
            try self.output.appendSlice(self.allocator, file_content);
            return;
        }

        // Parse the included file
        var parser = Parser.init(self.allocator, file_content) catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .IncludeParseError,
                node.line,
                "Failed to initialize parser for include file",
                detail,
                "Check the file for syntax errors",
            );
            return error.IncludeParseError;
        };
        defer parser.deinit();

        const included_ast = parser.parse() catch {
            const detail = std.fmt.allocPrint(self.allocator, "File: {s}", .{full_path}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .IncludeParseError,
                node.line,
                "Failed to parse include file",
                detail,
                "Check the file for syntax errors",
            );
            return error.IncludeParseError;
        };

        // Compile the included AST
        // Save current output position to extract just the include
        const start_pos = self.output.items.len;

        // Compile
        try self.compileNode(included_ast);

        // Cache the result if cache is available
        if (self.template_cache) |tmpl_cache| {
            const included_html = self.output.items[start_pos..];
            const source_hash = cache.hashSource(file_content);
            tmpl_cache.put(full_path, included_html, source_hash) catch {};
        }
    }

    // ========================================================================
    // Filter Compilation (:plain, :cdata, :escape + extensible filter_fn)
    // ========================================================================

    fn applyFilter(self: *Self, name: []const u8, content: []const u8) !void {
        if (self.filter_fn) |custom| {
            if (try custom(self.allocator, name, content)) |out| {
                defer self.allocator.free(out);
                try self.output.appendSlice(self.allocator, out);
                return;
            }
        }
        if (std.mem.eql(u8, name, "plain")) {
            try self.output.appendSlice(self.allocator, content);
        } else if (std.mem.eql(u8, name, "cdata")) {
            try self.output.appendSlice(self.allocator, "<![CDATA[\n");
            try self.output.appendSlice(self.allocator, content);
            try self.output.appendSlice(self.allocator, "\n]]>");
        } else if (std.mem.eql(u8, name, "escape")) {
            try escaping.escapeHtmlInto(self.allocator, &self.output, content);
        } else {
            try self.output.appendSlice(self.allocator, content);
        }
    }

    fn compileFilter(self: *Self, node: *ast.AstNode) !void {
        const flt = &node.data.Filter;
        try self.applyFilter(flt.name, flt.content);
    }

    // ========================================================================
    // Case Compilation
    // ========================================================================

    fn compileCase(self: *Self, node: *ast.AstNode) !void {
        const case_node = &node.data.Case;

        const val = self.runtime.evalValue(case_node.expression) catch {
            if (case_node.default) |*default_branch| {
                for (default_branch.items) |child| {
                    try self.compileNode(child);
                }
            }
            return;
        };

        var owned_case: ?[]u8 = null;
        defer if (owned_case) |s| self.allocator.free(s);
        const case_value: []const u8 = if (val.unpack() == .string)
            val.asString().value.data
        else blk: {
            owned_case = self.runtime.valueToString(val) catch {
                if (case_node.default) |*default_branch| {
                    for (default_branch.items) |child| try self.compileNode(child);
                }
                return;
            };
            break :blk owned_case.?;
        };

        // Check each when clause (with Pug fall-through for empty when blocks)
        var falling_through = false;
        for (case_node.cases.items) |when_node| {
            const when = &when_node.data.When;

            var matched = falling_through;
            if (!matched) {
                for (when.values.items) |value| {
                    if (std.mem.eql(u8, case_value, value)) {
                        matched = true;
                        break;
                    }
                }
            }

            if (matched) {
                if (when.body.items.len == 0) {
                    falling_through = true;
                    continue;
                }
                for (when.body.items) |child| {
                    try self.compileNode(child);
                }
                return; // Exit after executing matched body
            }
        }

        // No match (or fall-through reached default): execute default if exists
        if (case_node.default) |*default_body| {
            for (default_body.items) |child| {
                try self.compileNode(child);
            }
        }
    }

    // ========================================================================
    // Mixin Compilation
    // ========================================================================

    fn registerMixin(self: *Self, node: *ast.AstNode) !void {
        const mixin = &node.data.MixinDef;
        try self.mixins.put(mixin.name, node);
    }

    fn compileMixinCall(self: *Self, node: *ast.AstNode) !void {
        const call = &node.data.MixinCall;

        if (self.mixin_depth >= limits.max_mixin_depth) {
            self.addError(.MixinDepthExceeded, node.line, "Maximum mixin recursion depth exceeded", call.name, "Check for recursive mixin calls");
            return error.MixinDepthExceeded;
        }
        self.mixin_depth += 1;
        defer self.mixin_depth -= 1;

        // Find mixin definition
        const mixin_node = self.mixins.get(call.name) orelse {
            const detail = std.fmt.allocPrint(self.allocator, "Mixin name: {s}", .{call.name}) catch null;
            defer if (detail) |d| self.allocator.free(d);

            self.addError(
                .MixinNotFound,
                node.line,
                "Mixin not found",
                detail,
                "Make sure the mixin is defined before calling it",
            );
            return error.MixinNotFound;
        };

        const mixin_def = &mixin_node.data.MixinDef;

        // Bind parameters to arguments in runtime context
        for (mixin_def.params.items, 0..) |param, i| {
            if (i < call.args.items.len) {
                // Evaluate the argument and set as variable
                const arg_value = call.args.items[i];
                const set_var_expr = try std.fmt.allocPrint(
                    self.allocator,
                    "var {s} = {s}",
                    .{ param, arg_value },
                );
                defer self.allocator.free(set_var_expr);

                if (self.runtime.eval(set_var_expr)) |r| {
                    self.allocator.free(r);
                } else |_| {
                    // Silently skip parameter if setting fails
                }
            } else {
                // Default parameter value if declared, otherwise `undefined`
                const def_expr: []const u8 = if (i < mixin_def.param_defaults.items.len)
                    (mixin_def.param_defaults.items[i] orelse "undefined")
                else
                    "undefined";
                const set_default_expr = try std.fmt.allocPrint(
                    self.allocator,
                    "var {s} = {s}",
                    .{ param, def_expr },
                );
                defer self.allocator.free(set_default_expr);
                if (self.runtime.eval(set_default_expr)) |r| {
                    self.allocator.free(r);
                } else |_| {}
            }
        }

        // Handle rest parameter if present
        if (mixin_def.rest_param) |rest_param| {
            // Create array from remaining arguments
            var rest_args: std.ArrayList(u8) = .empty;
            defer rest_args.deinit(self.allocator);

            try rest_args.appendSlice(self.allocator, "var ");
            try rest_args.appendSlice(self.allocator, rest_param);
            try rest_args.appendSlice(self.allocator, " = [");

            const start_idx = mixin_def.params.items.len;
            for (call.args.items[start_idx..], 0..) |arg, j| {
                if (j > 0) {
                    try rest_args.appendSlice(self.allocator, ", ");
                }
                try rest_args.appendSlice(self.allocator, arg);
            }

            try rest_args.appendSlice(self.allocator, "]");

            const rest_expr = try rest_args.toOwnedSlice(self.allocator);
            defer self.allocator.free(rest_expr);

            if (self.runtime.eval(rest_expr)) |r| {
                self.allocator.free(r);
            } else |_| {
                // Silently skip rest parameter if setting fails
            }
        }

        // Bind `attributes` JS object for caller-supplied mixin attributes
        const prev_attributes = self.runtime.getRawGlobal("attributes");
        const attrs_obj = try self.runtime.interp.gcNewObject();
        {
            const arena = self.runtime.interp.arena_state.allocator();
            var cls_buf: std.ArrayList(u8) = .empty;
            defer cls_buf.deinit(self.allocator);
            for (call.attributes.items) |attr| {
                if (std.mem.eql(u8, attr.name, "&attributes")) {
                    const expr = attr.value orelse continue;
                    const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{expr});
                    defer self.allocator.free(wrapped);
                    const val = self.runtime.evalValue(wrapped) catch continue;
                    switch (val.unpack()) {
                        .object => |box| {
                            const keys = try box.value.keys(self.allocator);
                            defer self.allocator.free(keys);
                            for (keys) |k| {
                                if (k.len > 0 and k[0] == 0) continue;
                                if (box.value.get(k)) |v| {
                                    if (std.mem.eql(u8, k, "class")) {
                                        try self.appendClassTokensFromJs(&cls_buf, v);
                                    } else {
                                        const ok = try arena.dupe(u8, k);
                                        try attrs_obj.asObject().value.set(ok, v.retain());
                                    }
                                }
                            }
                        },
                        else => {},
                    }
                    continue;
                }
                if (std.mem.eql(u8, attr.name, "class")) {
                    if (attr.value) |v| {
                        if (attr.is_expression) {
                            const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{v});
                            defer self.allocator.free(wrapped);
                            const jv = self.runtime.evalValue(wrapped) catch continue;
                            try self.appendClassTokensFromJs(&cls_buf, jv);
                        } else if (v.len > 0) {
                            if (cls_buf.items.len > 0) try cls_buf.append(self.allocator, ' ');
                            try cls_buf.appendSlice(self.allocator, v);
                        }
                    }
                    continue;
                }
                const ok = try arena.dupe(u8, attr.name);
                if (attr.value) |v| {
                    if (attr.is_expression) {
                        const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{v});
                        defer self.allocator.free(wrapped);
                        const jv = self.runtime.evalValue(wrapped) catch JSValue.UNDEFINED;
                        try attrs_obj.asObject().value.set(ok, jv.retain());
                    } else {
                        const js_s = try self.runtime.interp.gcNewString(v);
                        try attrs_obj.asObject().value.set(ok, js_s.retain());
                    }
                } else {
                    try attrs_obj.asObject().value.set(ok, JSValue.fromBool(true));
                }
            }
            if (cls_buf.items.len > 0) {
                const js_c = try self.runtime.interp.gcNewString(cls_buf.items);
                try attrs_obj.asObject().value.set("class", js_c.retain());
            }
        }
        try self.runtime.setRawGlobal("attributes", attrs_obj);
        defer {
            if (prev_attributes) |pa| {
                self.runtime.setRawGlobal("attributes", pa) catch {};
            } else {
                self.runtime.deleteGlobal("attributes");
            }
        }

        // Push caller-supplied block onto mixin_block_stack & bind `block` boolean
        const prev_block = self.runtime.getRawGlobal("block");
        const caller_block_ptr: ?*const std.ArrayListUnmanaged(*ast.AstNode) = if (call.body) |*b| b else null;
        try self.mixin_block_stack.append(self.allocator, caller_block_ptr);
        defer _ = self.mixin_block_stack.pop();
        try self.runtime.setBool("block", caller_block_ptr != null);
        defer {
            if (prev_block) |pb| {
                self.runtime.setRawGlobal("block", pb) catch {};
            } else {
                self.runtime.deleteGlobal("block");
            }
        }

        // Compile the mixin body
        for (mixin_def.body.items) |child| {
            try self.compileNode(child);
        }
    }
};

// Helper function to compile a complete template
pub fn compileTemplate(
    allocator: std.mem.Allocator,
    node: *ast.AstNode,
    context: anytype,
) ![]const u8 {
    // Create runtime
    var js_runtime = try runtime.JsRuntime.init(allocator);
    defer js_runtime.deinit();

    // Set context variables
    // TODO: Convert context to JsValues and set in runtime
    _ = context;

    // Create compiler
    var compiler = try Compiler.init(allocator, js_runtime);
    defer compiler.deinit();

    // Compile
    return try compiler.compile(node);
}

// ============================================================================
// Tests
// ============================================================================

test "compiler - simple tag" {
    const source = "div Hello World";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<div>Hello World</div>", html);
}

test "compiler - tag with attributes" {
    const source = "a(href=\"/home\" title=\"Home\") Link";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<a href=\"/home\" title=\"Home\">Link</a>", html);
}

test "compiler - interpolation" {
    const source = "p Hello #{name}";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    // Set context
    const name_val = try runtime.jsValueFromString(std.testing.allocator, "John");
    try js_runtime.setContext("name", name_val);
    // Free the original value after it's been cloned by setContext
    var name_copy = name_val;
    name_copy.deinit(std.testing.allocator);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Hello John</p>", html);
}

test "compiler - conditional true" {
    const source =
        \\if loggedIn
        \\  p Welcome back !
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var loggedIn_val = try runtime.jsValueFromBool(std.testing.allocator, true);
    defer loggedIn_val.deinit(std.testing.allocator);
    try js_runtime.setContext("loggedIn", loggedIn_val);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Welcome back !</p>", html);
}

test "compiler - conditional false" {
    const source =
        \\if loggedIn
        \\  p Welcome back!
        \\else
        \\  p Please log in
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var loggedIn_val = try runtime.jsValueFromBool(std.testing.allocator, false);
    defer loggedIn_val.deinit(std.testing.allocator);
    try js_runtime.setContext("loggedIn", loggedIn_val);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Please log in</p>", html);
}

test "compiler - mixin call" {
    const source =
        \\mixin greeting
        \\  p Hello !
        \\+greeting
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Hello !</p>", html);
}

test "compiler - html escaping" {
    const source = "p #{content}";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    // Set XSS-like content
    const content_val = try runtime.jsValueFromString(std.testing.allocator, "<script>alert('xss')</script>");
    try js_runtime.setContext("content", content_val);
    var content_copy = content_val;
    content_copy.deinit(std.testing.allocator);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    // Should escape HTML characters
    try std.testing.expectEqualStrings("<p>&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;</p>", html);
}

test "compiler - html escaping special chars" {
    const source = "p #{text}";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    // Set content with all special chars
    const text_val = try runtime.jsValueFromString(std.testing.allocator, "A & B < C > D \"E\" 'F'");
    try js_runtime.setContext("text", text_val);
    var text_copy = text_val;
    text_copy.deinit(std.testing.allocator);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>A &amp; B &lt; C &gt; D &quot;E&quot; &#39;F&#39;</p>", html);
}

test "compiler - unescaped interpolation" {
    const source = "p !{html}";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    // Set trusted HTML content
    const html_val = try runtime.jsValueFromString(std.testing.allocator, "<strong>Bold</strong>");
    try js_runtime.setContext("html", html_val);
    var html_copy = html_val;
    html_copy.deinit(std.testing.allocator);

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const result = try compiler.compile(tree);
    defer std.testing.allocator.free(result);

    // Should NOT escape - unescaped interpolation
    try std.testing.expectEqualStrings("<p><strong>Bold</strong></p>", result);
}

test "compiler - tag= buffered code" {
    const source =
        \\- var greeting = "Hello"
        \\p= greeting
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Hello</p>", html);
}

test "compiler - tag!= unescaped code" {
    const source =
        \\- var html = "<em>italic</em>"
        \\div!= html
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<div><em>italic</em></div>", html);
}

test "compiler - attribute expressions" {
    const source =
        \\- var myClass = "primary"
        \\button(class=myClass) Click
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<button class=\"primary\">Click</button>", html);
}

test "compiler - unbuffered code" {
    const source =
        \\- var x = 10
        \\- var y = 20
        \\p Sum: #{x + y}
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Sum: 30</p>", html);
}

test "compiler - multiple classes" {
    const source = "div.box.highlight Content";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<div class=\"box highlight\">Content</div>", html);
}

test "compiler - mixin with arguments" {
    const source =
        \\mixin greet(name)
        \\  p Hello, #{name}
        \\+greet("World")
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expectEqualStrings("<p>Hello, World</p>", html);
}

test "compiler - comment escaping" {
    const source = "// Comment with --> dangerous";
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    // Should escape "-->" to prevent injection
    try std.testing.expect(std.mem.indexOf(u8, html, "- ->") != null);
}

test "compiler - doctype html" {
    const source =
        \\doctype html
        \\html
        \\  head
        \\    title Test
        \\  body
        \\    p Hello
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();

    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    const html = try compiler.compile(tree);
    defer std.testing.allocator.free(html);

    try std.testing.expect(std.mem.startsWith(u8, html, "<!DOCTYPE html>"));
    try std.testing.expect(std.mem.indexOf(u8, html, "<html>") != null);
}

test "compiler - recursive mixin hits MixinDepthExceeded" {
    const source =
        \\mixin loop()
        \\  +loop()
        \\+loop()
    ;
    var parser = try Parser.init(std.testing.allocator, source);
    defer parser.deinit();
    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
    defer compiler.deinit();

    try std.testing.expectError(error.MixinDepthExceeded, compiler.compile(tree));
}

test "compiler - path traversal is blocked when base_path is set" {
    const cases = [_][]const u8{
        "include ../secret.pug",
        "include sub/../../secret.pug",
        "include /etc/passwd",
        "extends ../layout.pug",
    };
    for (cases) |source| {
        var parser = try Parser.init(std.testing.allocator, source);
        defer parser.deinit();
        const tree = try parser.parse();

        var js_runtime = try runtime.JsRuntime.init(std.testing.allocator);
        defer js_runtime.deinit();

        var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
        defer threaded.deinit();
        const io = threaded.io();

        var compiler = try Compiler.init(io, std.testing.allocator, js_runtime);
        defer compiler.deinit();
        compiler.setBasePath("/srv/templates/index.pug");

        try std.testing.expectError(error.PathTraversal, compiler.compile(tree));
    }
}

test "parser - excessive nesting depth hits DepthLimitExceeded" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    for (0..limits.max_nesting_depth + 10) |i| {
        try buf.appendNTimes(alloc, ' ', i * 2);
        try buf.appendSlice(alloc, "div\n");
    }
    var parser = try Parser.init(alloc, buf.items);
    defer parser.deinit();
    try std.testing.expectError(error.DepthLimitExceeded, parser.parse());
}

fn compileTestHelper(source: []const u8) ![]const u8 {
    const alloc = std.testing.allocator;
    var parser = try Parser.init(alloc, source);
    defer parser.deinit();
    const tree = try parser.parse();

    var js_runtime = try runtime.JsRuntime.init(alloc);
    defer js_runtime.deinit();

    var threaded: std.Io.Threaded = .init(alloc, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var compiler = try Compiler.init(io, alloc, js_runtime);
    defer compiler.deinit();

    return try compiler.compile(tree);
}

test "pug v3 - dot text blocks with indentation and interpolation" {
    const src =
        \\- var who = 'World'
        \\p.
        \\  Hello #{who}
        \\    indented line
        \\script.
        \\  if (a < b) {
        \\    console.log(1);
        \\  }
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<p>Hello World\n  indented line</p><script>if (a < b) {\n  console.log(1);\n}</script>",
        html,
    );
}

test "pug v3 - block expansion and nested inline tag interpolation" {
    const src =
        \\ul: li: a(href="/") Home
        \\a: img(src="logo.png")
        \\p This is #[strong very #[em important]]!
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<ul><li><a href=\"/\">Home</a></li></ul><a><img src=\"logo.png\"></a><p>This is <strong>very <em>important</em></strong>!</p>",
        html,
    );
}

test "pug v3 - advanced attributes (&attributes, class merge, style object, booleans)" {
    const src =
        \\- var extra = { 'data-x': '1', class: 'dyn', disabled: true, hidden: false }
        \\div.base(class=['a', 'b'] class={active: true, off: false} style={color: 'red', background: 'green'})&attributes(extra)
        \\input(type="checkbox" checked=true disabled=false value=null title=undefined)
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<div class=\"base a b active dyn\" style=\"color:red;background:green;\" data-x=\"1\" disabled></div><input type=\"checkbox\" checked>",
        html,
    );
}

test "pug v3 - non-terse doctype boolean attributes" {
    const src =
        \\doctype xml
        \\input(disabled=true)
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<?xml version=\"1.0\" encoding=\"utf-8\" ?><input disabled=\"disabled\"></input>",
        html,
    );
}

test "pug v3 - while loop, each else, case fall-through, multiline unbuffered code" {
    const src =
        \\-
        \\  var n = 0
        \\  var empty = []
        \\ul
        \\  while n < 3
        \\    li= n++
        \\each x in empty
        \\  p= x
        \\else
        \\  p None
        \\- var status = 'b'
        \\case status
        \\  when 'a'
        \\  when 'b'
        \\    p Matched AB
        \\  when 'c': p Matched C
        \\  default: p Other
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<ul><li>0</li><li>1</li><li>2</li></ul><p>None</p><p>Matched AB</p>",
        html,
    );
}

test "pug v3 - mixins with block, attributes, and default params" {
    const src =
        \\mixin pet(name='cat')
        \\  li.pet= name
        \\mixin card(title)
        \\  .card&attributes(attributes)
        \\    h2= title
        \\    if block
        \\      block
        \\    else
        \\      p Empty
        \\ul
        \\  +pet
        \\  +pet('dog')
        \\+card('Hi')(class='featured' data-id='42')
        \\  p Body
        \\+card('Blank')
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "<ul><li class=\"pet\">cat</li><li class=\"pet\">dog</li></ul><div class=\"card featured\" data-id=\"42\"><h2>Hi</h2><p>Body</p></div><div class=\"card\"><h2>Blank</h2><p>Empty</p></div>",
        html,
    );
}

test "pug v3 - built-in filters (:plain, :cdata, :escape) and custom filter hook" {
    const src =
        \\:plain
        \\  hello world
        \\:cdata
        \\  a < b
        \\:escape
        \\  <div>&"x"</div>
    ;
    const html = try compileTestHelper(src);
    defer std.testing.allocator.free(html);
    try std.testing.expectEqualStrings(
        "hello world<![CDATA[\na < b\n]]>&lt;div&gt;&amp;&quot;x&quot;&lt;/div&gt;",
        html,
    );

    const upperFilter = struct {
        fn run(alloc: std.mem.Allocator, name: []const u8, content: []const u8) !?[]u8 {
            if (!std.mem.eql(u8, name, "upper")) return null;
            const out = try alloc.alloc(u8, content.len);
            for (content, 0..) |c, i| out[i] = std.ascii.toUpper(c);
            return out;
        }
    }.run;

    const alloc = std.testing.allocator;
    var p = try Parser.init(alloc, ":upper\n  hello");
    defer p.deinit();
    const tree = try p.parse();
    var js_rt = try runtime.JsRuntime.init(alloc);
    defer js_rt.deinit();
    var threaded: std.Io.Threaded = .init(alloc, .{});
    defer threaded.deinit();
    var c = try Compiler.init(threaded.io(), alloc, js_rt);
    defer c.deinit();
    c.filter_fn = upperFilter;
    const out = try c.compile(tree);
    defer alloc.free(out);
    try std.testing.expectEqualStrings("HELLO", out);
}

// Tests
test {
    _ = @import("tests.zig");
}
