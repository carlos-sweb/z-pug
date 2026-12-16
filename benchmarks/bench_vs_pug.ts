/**
 * In-process FFI benchmark: `zig-pug` (ReleaseFast `libzig-pug.so` via `bun:ffi`)
 * vs official `pug@3.0.4` (`pug.render` and precompiled `pug.compile`).
 *
 * Build & run:
 *   zig build lib-shared -Doptimize=ReleaseFast
 *   NODE_PATH=/tmp/pug-ref/node_modules bun benchmarks/bench_vs_pug.ts
 */

import { dlopen, FFIType, CString, ptr } from "bun:ffi";
import * as fs from "node:fs";
import * as path from "node:path";
import pug from "pug";

const candidates = [
  "zig-out/lib/libzig-pug.so",
  "zig-out/lib/libzigpug.so",
  "zig-out/lib/libzig-pug.dylib",
];
const libPath = candidates
  .map((c) => path.resolve(process.cwd(), c))
  .find((p) => fs.existsSync(p));

if (!libPath) {
  console.error("Error: shared library not found in zig-out/lib/.");
  console.error("Build it first with: zig build lib-shared -Doptimize=ReleaseFast");
  process.exit(2);
}

const lib = dlopen(libPath, {
  zigpug_init: { args: [], returns: FFIType.ptr },
  zigpug_free: { args: [FFIType.ptr], returns: FFIType.void },
  zigpug_compile: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.ptr },
  zigpug_free_string: { args: [FFIType.ptr], returns: FFIType.void },
  zigpug_set_string: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.bool },
  zigpug_set_int: { args: [FFIType.ptr, FFIType.ptr, FFIType.i64], returns: FFIType.bool },
  zigpug_set_bool: { args: [FFIType.ptr, FFIType.ptr, FFIType.bool], returns: FFIType.bool },
  zigpug_set_array_json: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.bool },
  zigpug_set_object_json: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.bool },
});

const enc = new TextEncoder();
function cstr(s: string): Uint8Array {
  return enc.encode(s + "\0");
}

interface Workload {
  name: string;
  template: string;
  locals: Record<string, unknown>;
  warmup: number;
  iters: number;
}

function makeRows(count: number) {
  const rows = [];
  for (let i = 0; i < count; i++) {
    rows.push({
      id: i + 1,
      name: `User <${i + 1}> & Co`,
      email: `user${i + 1}@example.com`,
      role: i % 3 === 0 ? "admin" : i % 3 === 1 ? "editor" : "viewer",
      active: i % 2 === 0,
    });
  }
  return rows;
}

function makeStaticHeavy(): string {
  const lines = [
    "doctype html",
    'html(lang="en")',
    "  head",
    '    meta(charset="utf-8")',
    "    title #{title}",
    '    link(rel="stylesheet" href="/app.css")',
    "  body.page",
    "    header.site-header",
    "      nav.main-nav",
    "        ul",
    '          li: a(href="/") Home',
    '          li: a(href="/docs") Docs',
    '          li: a(href="/pricing") Pricing',
    '          li: a(href="/about") About',
    "    main.content",
  ];
  for (let s = 1; s <= 12; s++) {
    lines.push(`      section.panel(id="sec-${s}")`);
    lines.push(`        h2 Section ${s} Overview`);
    lines.push(`        p.lead Static content block number ${s} with standard HTML structure.`);
    lines.push("        ul.features");
    for (let k = 1; k <= 5; k++) {
      lines.push(`          li.item(data-idx="${k}") Feature ${s}.${k} — fast pure-Zig rendering`);
    }
  }
  lines.push("    footer.site-footer");
  lines.push("      p Copyright #{year} Acme Corp");
  return lines.join("\n");
}

const WORKLOADS: Workload[] = [
  {
    name: "1. Simple page",
    warmup: 200,
    iters: 2000,
    locals: { title: "Welcome", user: "Alice", notifications: 5 },
    template: `doctype html
html(lang="en")
  head
    meta(charset="utf-8")
    title #{title}
  body.app
    header.top
      h1 Hello, #{user}!
      p.badge You have #{notifications} notifications
    main
      ul.nav
        li: a(href="/home") Home
        li: a(href="/profile") Profile
        li: a(href="/settings") Settings`,
  },
  {
    name: "2. Dashboard / Mixins",
    warmup: 100,
    iters: 1000,
    locals: {
      role: "admin",
      dark: true,
      user: { name: "Carlos", plan: "pro" },
    },
    template: `doctype html
mixin card(heading)
  section.card&attributes(attributes)
    h2= heading
    if block
      block
    else
      p Empty
html
  body(class={dark: dark, light: !dark})
    header
      case role
        when 'admin'
          span.badge-admin Administrator
        when 'editor'
          span.badge-editor Editor
        default
          span.badge-guest Guest
    main(style={display: 'grid', gap: '16px'})
      +card('Account')(data-plan=user.plan)
        p Signed in as #[strong #{user.name}] (#{user.plan})
      +card('Status')
        if dark
          p Theme: Dark
        else
          p Theme: Light`,
  },
  {
    name: "3. Large table (1,000 rows)",
    warmup: 5,
    iters: 30,
    locals: { rows: makeRows(1000) },
    template: `doctype html
table.users
  thead
    tr
      th ID
      th Name
      th Email
      th Role
  tbody
    each row in rows
      tr(class={active: row.active, inactive: !row.active})
        td= row.id
        td #{row.name}
        td #{row.email}
        td.role #{row.role}`,
  },
  {
    name: "4. Static-heavy template",
    warmup: 100,
    iters: 1000,
    locals: { title: "Documentation", year: 2026 },
    template: makeStaticHeavy(),
  },
];

function bindLocals(ctx: number, locals: Record<string, unknown>) {
  for (const [k, v] of Object.entries(locals)) {
    const kb = cstr(k);
    if (typeof v === "string") {
      lib.symbols.zigpug_set_string(ctx, ptr(kb), ptr(cstr(v)));
    } else if (typeof v === "number") {
      lib.symbols.zigpug_set_int(ctx, ptr(kb), BigInt(Math.trunc(v)));
    } else if (typeof v === "boolean") {
      lib.symbols.zigpug_set_bool(ctx, ptr(kb), v);
    } else if (Array.isArray(v)) {
      lib.symbols.zigpug_set_array_json(ctx, ptr(kb), ptr(cstr(JSON.stringify(v))));
    } else if (v && typeof v === "object") {
      lib.symbols.zigpug_set_object_json(ctx, ptr(kb), ptr(cstr(JSON.stringify(v))));
    }
  }
}

function renderZigPug(ctx: number, tplBuf: Uint8Array): string {
  const outPtr = lib.symbols.zigpug_compile(ctx, ptr(tplBuf));
  if (!outPtr) throw new Error("zigpug_compile returned null");
  const html = new CString(outPtr).toString();
  lib.symbols.zigpug_free_string(outPtr);
  return html;
}

console.log(`Loaded: ${libPath}`);
console.log(`Runtime: Bun ${Bun.version} | Reference: pug@3.0.4\n`);

interface RowResult {
  name: string;
  zpugMs: number;
  pugRenderMs: number;
  pugCompileMs: number;
  bytes: number;
}

const results: RowResult[] = [];

for (const w of WORKLOADS) {
  const ctx = lib.symbols.zigpug_init();
  if (!ctx) throw new Error("zigpug_init failed");
  try {
    bindLocals(ctx, w.locals);
    const tplBuf = cstr(w.template);

    // 1. Parity assertion before timing
    const expected = pug.render(w.template, { ...w.locals });
    const actual = renderZigPug(ctx, tplBuf);
    if (actual !== expected) {
      console.error(`PARITY MISMATCH on [${w.name}]!`);
      console.error(`  EXP (${expected.length}B): ${expected.slice(0, 200)}`);
      console.error(`  ACT (${actual.length}B): ${actual.slice(0, 200)}`);
      process.exit(1);
    }

    const compiledPug = pug.compile(w.template);

    // 2. Warmup
    for (let i = 0; i < w.warmup; i++) {
      renderZigPug(ctx, tplBuf);
      pug.render(w.template, w.locals);
      compiledPug(w.locals);
    }

    // 3. Time zig-pug (full parse + compile + render)
    const t0 = performance.now();
    for (let i = 0; i < w.iters; i++) {
      const outPtr = lib.symbols.zigpug_compile(ctx, ptr(tplBuf));
      lib.symbols.zigpug_free_string(outPtr);
    }
    const zpugMs = (performance.now() - t0) / w.iters;

    // 4. Time pug.render (compile + render)
    const t1 = performance.now();
    for (let i = 0; i < w.iters; i++) {
      pug.render(w.template, w.locals);
    }
    const pugRenderMs = (performance.now() - t1) / w.iters;

    // 5. Time pug.compile (precompiled render only)
    const t2 = performance.now();
    for (let i = 0; i < w.iters; i++) {
      compiledPug(w.locals);
    }
    const pugCompileMs = (performance.now() - t2) / w.iters;

    results.push({
      name: w.name,
      zpugMs,
      pugRenderMs,
      pugCompileMs,
      bytes: actual.length,
    });
  } finally {
    lib.symbols.zigpug_free(ctx);
  }
}

console.log(
  "| Workload | Output | zig-pug (ms) | pug.render (ms) | vs pug.render | pug.compile (ms) | zig-pug ops/s |"
);
console.log(
  "|----------|--------|--------------|-----------------|---------------|------------------|---------------|"
);
for (const r of results) {
  const vsRender = r.pugRenderMs / r.zpugMs;
  const ops = Math.round(1000 / r.zpugMs);
  console.log(
    `| ${r.name.padEnd(27)} | ${String(r.bytes).padStart(6)}B | ${r.zpugMs.toFixed(4).padStart(12)} | ${r.pugRenderMs.toFixed(4).padStart(15)} | ${(vsRender.toFixed(2) + "x").padStart(13)} | ${r.pugCompileMs.toFixed(4).padStart(16)} | ${ops.toLocaleString().padStart(13)} |`
  );
}
console.log("\nAll 4 workloads verified 100% byte-for-byte HTML parity with pug@3.0.4.");
