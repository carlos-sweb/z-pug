//! Native Zig micro-benchmark for `zig-pug` (zero FFI overhead).
//!
//! Run with:
//!   zig build bench -Doptimize=ReleaseFast

const std = @import("std");
const zig_pug = @import("zig_pug");

const SimpleTemplate =
    \\doctype html
    \\html(lang="en")
    \\  head
    \\    meta(charset="utf-8")
    \\    title #{title}
    \\  body.app
    \\    header.top
    \\      h1 Hello, #{user}!
    \\      p.badge You have #{notifications} notifications
    \\    main
    \\      ul.nav
    \\        li: a(href="/home") Home
    \\        li: a(href="/profile") Profile
    \\        li: a(href="/settings") Settings
;

const DashboardTemplate =
    \\doctype html
    \\mixin card(heading)
    \\  section.card&attributes(attributes)
    \\    h2= heading
    \\    if block
    \\      block
    \\    else
    \\      p Empty
    \\html
    \\  body(class={dark: dark, light: !dark})
    \\    header
    \\      case role
    \\        when 'admin'
    \\          span.badge-admin Administrator
    \\        when 'editor'
    \\          span.badge-editor Editor
    \\        default
    \\          span.badge-guest Guest
    \\    main(style={display: 'grid', gap: '16px'})
    \\      +card('Account')(data-plan=user.plan)
    \\        p Signed in as #[strong #{user.name}] (#{user.plan})
    \\      +card('Status')
    \\        if dark
    \\          p Theme: Dark
    \\        else
    \\          p Theme: Light
;

const TableTemplate =
    \\doctype html
    \\table.users
    \\  thead
    \\    tr
    \\      th ID
    \\      th Name
    \\      th Email
    \\      th Role
    \\  tbody
    \\    each row in rows
    \\      tr(class={active: row.active, inactive: !row.active})
    \\        td= row.id
    \\        td #{row.name}
    \\        td #{row.email}
    \\        td.role #{row.role}
;

fn buildStaticHeavy(allocator: std.mem.Allocator) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    try buf.appendSlice(allocator,
        \\doctype html
        \\html(lang="en")
        \\  head
        \\    meta(charset="utf-8")
        \\    title #{title}
        \\    link(rel="stylesheet" href="/app.css")
        \\  body.page
        \\    main.content
        \\
    );
    for (1..13) |s| {
        const sec = try std.fmt.allocPrint(allocator,
            \\      section.panel(id="sec-{d}")
            \\        h2 Section {d} Overview
            \\        p.lead Static content block number {d} with standard HTML structure.
            \\        ul.features
            \\
        , .{ s, s, s });
        defer allocator.free(sec);
        try buf.appendSlice(allocator, sec);
        for (1..6) |k| {
            const li = try std.fmt.allocPrint(
                allocator,
                "          li.item(data-idx=\"{d}\") Feature {d}.{d} - fast pure-Zig rendering\n",
                .{ k, s, k },
            );
            defer allocator.free(li);
            try buf.appendSlice(allocator, li);
        }
    }
    try buf.appendSlice(allocator, "    footer.site-footer\n      p Copyright #{year} Acme Corp\n");
    return buf.toOwnedSlice(allocator);
}

fn buildRowsJson(allocator: std.mem.Allocator, count: usize) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    try buf.append(allocator, '[');
    for (0..count) |i| {
        if (i > 0) try buf.append(allocator, ',');
        const role: []const u8 = if (i % 3 == 0) "admin" else if (i % 3 == 1) "editor" else "viewer";
        const active: []const u8 = if (i % 2 == 0) "true" else "false";
        const item = try std.fmt.allocPrint(
            allocator,
            "{{\"id\":{d},\"name\":\"User <{d}> & Co\",\"email\":\"user{d}@example.com\",\"role\":\"{s}\",\"active\":{s}}}",
            .{ i + 1, i + 1, i + 1, role, active },
        );
        defer allocator.free(item);
        try buf.appendSlice(allocator, item);
    }
    try buf.append(allocator, ']');
    return buf.toOwnedSlice(allocator);
}

fn runBench(
    io: std.Io,
    allocator: std.mem.Allocator,
    name: []const u8,
    source: []const u8,
    js_runtime: *zig_pug.JsRuntime,
    warmup: usize,
    iters: usize,
) !void {
    var total_bytes: usize = 0;

    for (0..warmup) |_| {
        var parser = try zig_pug.Parser.init(allocator, source);
        defer parser.deinit();
        const tree = try parser.parse();
        var comp = try zig_pug.Compiler.init(io, allocator, js_runtime);
        defer comp.deinit();
        const html = try comp.compile(tree);
        allocator.free(html);
    }

    const t0 = std.Io.Clock.now(.awake, io);
    for (0..iters) |_| {
        var parser = try zig_pug.Parser.init(allocator, source);
        defer parser.deinit();
        const tree = try parser.parse();
        var comp = try zig_pug.Compiler.init(io, allocator, js_runtime);
        defer comp.deinit();
        const html = try comp.compile(tree);
        total_bytes += html.len;
        allocator.free(html);
    }
    const t1 = std.Io.Clock.now(.awake, io);

    const elapsed_ns: i96 = t1.nanoseconds - t0.nanoseconds;
    const elapsed_s = @as(f64, @floatFromInt(elapsed_ns)) / 1e9;
    const avg_us = (elapsed_s * 1e6) / @as(f64, @floatFromInt(iters));
    const renders_per_sec = @as(f64, @floatFromInt(iters)) / elapsed_s;
    const mb_per_sec = (@as(f64, @floatFromInt(total_bytes)) / (1024.0 * 1024.0)) / elapsed_s;
    const out_bytes = total_bytes / iters;

    std.debug.print(
        "| {s:<27} | {d:>6}B | {d:>9.2} us | {d:>10.0} ops/s | {d:>7.2} MB/s |\n",
        .{ name, out_bytes, avg_us, renders_per_sec, mb_per_sec },
    );
}

pub fn main() !void {
    const allocator = std.heap.c_allocator;
    var threaded: std.Io.Threaded = .init(allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    std.debug.print("\n=== zig-pug Native Pure-Zig Benchmark (parse + compile + render) ===\n", .{});
    std.debug.print("| Workload                    | Output  | Avg Latency  | Throughput       | Bandwidth    |\n", .{});
    std.debug.print("|-----------------------------|---------|--------------|------------------|--------------|\n", .{});

    // 1. Simple page
    {
        var rt = try zig_pug.JsRuntime.init(allocator);
        defer rt.deinit();
        try rt.setString("title", "Welcome");
        try rt.setString("user", "Alice");
        try rt.setNumber("notifications", 5);
        try runBench(io, allocator, "1. Simple page", SimpleTemplate, rt, 200, 3000);
    }

    // 2. Dashboard / Mixins
    {
        var rt = try zig_pug.JsRuntime.init(allocator);
        defer rt.deinit();
        try rt.setString("role", "admin");
        try rt.setBool("dark", true);
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, "{\"name\":\"Carlos\",\"plan\":\"pro\"}", .{});
        defer parsed.deinit();
        try rt.setObjectFromJson("user", parsed.value.object);
        try runBench(io, allocator, "2. Dashboard / Mixins", DashboardTemplate, rt, 100, 1500);
    }

    // 3. Large table (1,000 rows)
    {
        var rt = try zig_pug.JsRuntime.init(allocator);
        defer rt.deinit();
        const rows_json = try buildRowsJson(allocator, 1000);
        defer allocator.free(rows_json);
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, rows_json, .{});
        defer parsed.deinit();
        try rt.setArrayFromJson("rows", parsed.value.array.items);
        try runBench(io, allocator, "3. Large table (1,000 rows)", TableTemplate, rt, 5, 50);
    }

    // 4. Static-heavy template
    {
        const static_tpl = try buildStaticHeavy(allocator);
        defer allocator.free(static_tpl);
        var rt = try zig_pug.JsRuntime.init(allocator);
        defer rt.deinit();
        try rt.setString("title", "Documentation");
        try rt.setNumber("year", 2026);
        try runBench(io, allocator, "4. Static-heavy template", static_tpl, rt, 100, 1500);
    }
}
