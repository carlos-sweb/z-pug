/**
 * Differential test suite: official `pug` (v3) vs `./zig-out/bin/zpug`.
 *
 * Run with Bun or Node:
 *   bun tests/diff_pug.ts
 *   node tests/diff_pug.ts
 *
 * Requires `pug` installed in node_modules (e.g. `bun add -d pug` or `npm i --no-save pug`).
 */

import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import pug from "pug";

interface TestCase {
  name: string;
  template: string;
  locals?: Record<string, unknown>;
  /** Extra sibling files to create in the temp dir (for include/extends tests). */
  files?: Record<string, string>;
}

const ZPUG_BIN = path.resolve(process.cwd(), "zig-out/bin/zpug");

if (!fs.existsSync(ZPUG_BIN)) {
  console.error(`Error: zpug binary not found at ${ZPUG_BIN}`);
  console.error("Build it first with: zig build -Doptimize=ReleaseFast");
  process.exit(2);
}

const CASES: TestCase[] = [
  // 1. Block-in-a-tag / Dot text blocks
  {
    name: "dot block: p. with indentation and interpolation",
    template: `- var who = 'World'
p.
  Hello #{who}
    indented line
  last line`,
  },
  {
    name: "dot block: script. and style. preserving newlines",
    template: `script.
  if (a < b) {
    console.log("ok");
  }
style.
  body {
    color: red;
  }`,
  },
  {
    name: "dot block: unescaped !{} and inline tag #[] interpolation",
    template: `- var raw = '<b>bold</b>'
div.
  Raw: !{raw}
  Tag: #[em emphasized]`,
  },

  // 2. Tag expansion & inline tag interpolation
  {
    name: "block expansion: ul: li: a",
    template: `ul: li: a(href="/home") Home`,
  },
  {
    name: "block expansion: a: img (HTML5 doctype)",
    template: `doctype html
a(href="/"): img(src="logo.png" alt="Logo")`,
  },
  {
    name: "block expansion: a: img (XHTML strict doctype)",
    template: `doctype strict
a(href="/"): img(src="logo.png" alt="Logo")`,
  },
  {
    name: "inline tag interpolation: nested #[strong #[em]]",
    template: `p This is #[strong very #[em important]] text.`,
  },
  {
    name: "inline tag interpolation: with attributes and shorthand",
    template: `p Visit #[a.ext(href="https://example.com") Example] now.`,
  },

  // 3. Advanced attributes
  {
    name: "attributes: &attributes(obj) merging",
    template: `- var attrs = { 'data-foo': 'bar', id: 'main' }
div(title="hi")&attributes(attrs)`,
  },
  {
    name: "attributes: class merging (shorthand + string + array + object + &attributes)",
    template: `- var extra = { class: 'dyn' }
div.base(class="str" class=['a', 'b'] class={active: true, hidden: false})&attributes(extra)`,
  },
  {
    name: "attributes: style object",
    template: `div(style={color: 'red', background: 'green'})`,
  },
  {
    name: "attributes: dynamic boolean, null, undefined (HTML5 terse)",
    template: `doctype html
input(type="checkbox" checked=true disabled=false value=null title=undefined)`,
  },
  {
    name: "attributes: dynamic boolean (XML non-terse)",
    template: `doctype xml
input(disabled=true)`,
  },

  // 4. Control flow completeness
  {
    name: "control flow: while loop",
    template: `- var n = 0
ul
  while n < 4
    li= n++`,
  },
  {
    name: "control flow: each ... else (empty)",
    template: `- var items = []
ul
  each item in items
    li= item
  else
    li Nothing here`,
  },
  {
    name: "control flow: each ... else (non-empty)",
    template: `- var items = ['x', 'y']
ul
  each item in items
    li= item
  else
    li Nothing here`,
  },
  {
    name: "control flow: case/when fall-through",
    template: `- var status = 'b'
case status
  when 'a'
  when 'b'
    p Matched A or B
  default
    p Other`,
  },
  {
    name: "control flow: case/when block expansion",
    template: `- var code = 2
case code
  when 1: p One
  when 2: p Two
  default: p Many`,
  },
  {
    name: "control flow: multiline unbuffered code block",
    template: `-
  var a = 10
  var b = 32
  var sum = a + b
p= sum`,
  },

  // 5. Mixins completeness
  {
    name: "mixin: block slot with if block / else",
    template: `mixin card(title)
  .card
    h2= title
    if block
      block
    else
      p No body
+card('With Body')
  p Hello
+card('Empty')`,
  },
  {
    name: "mixin: attributes object & &attributes(attributes)",
    template: `mixin link(href, name)
  a(class!=attributes.class href=href)= name
+link('/about', 'About')(class='btn')`,
  },
  {
    name: "mixin: &attributes(attributes) forwarding",
    template: `mixin btn(label)
  button.btn&attributes(attributes)= label
+btn('Save')(type='submit' data-action='save')`,
  },
  {
    name: "mixin: default parameter values",
    template: `mixin pet(name='cat', sound='meow')
  p #{name} says #{sound}
+pet
+pet('dog', 'woof')`,
  },

  // 6. Template composition & filters
  {
    name: "include: plain-text .css and .txt files verbatim",
    files: {
      "inc.css": "body { margin: 0; }\n",
      "note.txt": "plain text content",
    },
    template: `style
  include inc.css
p
  include note.txt`,
  },
  {
    name: "filters: :plain and :cdata",
    template: `p
  :plain
    hello plain
:cdata
  x < y & z`,
  },
  {
    name: "locals via --vars JSON",
    locals: { user: "Alice", count: 3 },
    template: `p Hello #{user} (#{count})`,
  },
];

// Built-in filter definitions for official pug so :plain / :cdata match
const PUG_FILTERS = {
  plain: (text: string) => text,
  cdata: (text: string) => `<![CDATA[\n${text}\n]]>`,
  escape: (text: string) =>
    text
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;"),
};

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), "zpug-diff-"));
let passed = 0;
let failed = 0;

try {
  for (let i = 0; i < CASES.length; i++) {
    const tc = CASES[i];
    const caseDir = path.join(tmpRoot, `case_${i}`);
    fs.mkdirSync(caseDir, { recursive: true });

    if (tc.files) {
      for (const [rel, content] of Object.entries(tc.files)) {
        fs.writeFileSync(path.join(caseDir, rel), content, "utf8");
      }
    }

    const tplPath = path.join(caseDir, "test.pug");
    fs.writeFileSync(tplPath, tc.template, "utf8");

    // 1. Render with official pug
    const expected = pug.render(tc.template, {
      filename: tplPath,
      filters: PUG_FILTERS,
      ...(tc.locals ?? {}),
    });

    // 2. Render with zpug CLI
    const args = [tplPath, "--stdout"];
    if (tc.locals) {
      const varsPath = path.join(caseDir, "vars.json");
      fs.writeFileSync(varsPath, JSON.stringify(tc.locals), "utf8");
      args.push("--vars", varsPath);
    }

    let actual = "";
    try {
      actual = execFileSync(ZPUG_BIN, args, {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      });
    } catch (err: any) {
      failed++;
      console.error(`FAIL [${tc.name}]: zpug exited with error`);
      if (err.stderr) console.error(`  stderr: ${String(err.stderr).trim()}`);
      continue;
    }

    if (actual === expected) {
      passed++;
      console.log(`PASS [${tc.name}]`);
    } else {
      failed++;
      console.error(`FAIL [${tc.name}]`);
      console.error(`  EXP: ${JSON.stringify(expected)}`);
      console.error(`  ACT: ${JSON.stringify(actual)}`);
    }
  }
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}

console.log(`\n=== Pug v3 Differential Suite ===`);
console.log(`  TOTAL  ${passed} / ${CASES.length} passed (${failed} failed)`);

if (failed > 0) {
  process.exit(1);
}
