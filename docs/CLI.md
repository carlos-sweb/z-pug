# CLI Reference (`zpug`)

`zpug` is the standalone command-line compiler built by `zig build -Doptimize=ReleaseFast` (`zig-out/bin/zpug`).

## Usage

```bash
zpug [OPTIONS] <input-files...>
zpug [OPTIONS] -i <input> -o <output>
zpug --stdin --stdout < template.pug > output.html
```

## Options

Verified against [`src/cli.zig`](../src/cli.zig) and [`src/help.txt`](../src/help.txt):

| Flag | Description |
|---|---|
| `-h`, `--help` | Print help message and exit (`0`) |
| `-v`, `--version` | Print version (`4.1.0`) and exit (`0`) |
| `-i`, `--input <file>` | Input `.pug`/`.zpug` file (repeatable) |
| `-o`, `--output <path>` | Output file or directory (defaults to stdout when omitted) |
| `--var <key>=<value>` | Set a single variable (auto-detects number, boolean, or string) |
| `--vars <file.json>` | Load variables from a JSON object file (strings, numbers, bools, arrays, nested objects) |
| `--array <key>=<v1,v2,...>` | Set an array variable from comma-separated values |
| `--json <key>=<json>` | Set a variable from an inline JSON literal |
| `-F`, `--format` | Pretty-print HTML output with indentation |
| `-m`, `--minify` | Minify HTML output |
| `-w`, `--watch` | Watch input files and recompile on changes |
| `--stdin` | Read template source from stdin |
| `--stdout` | Write compiled HTML to stdout |
| `-s`, `--silent` | Suppress non-error output |
| `-V`, `--verbose` | Print compilation diagnostics and output byte size |
| `-f`, `--force` | Overwrite existing output files without warning |

## Examples

### Compile to stdout with a JSON variables file
```bash
zpug template.pug --vars data.json --stdout
```

### Inline variables, CSV arrays, and JSON objects
```bash
zpug page.pug \
  --var title="Dashboard" \
  --var count=42 \
  --array tags=zig,pug,fast \
  --json user='{"name":"Alice","role":"admin"}' \
  -o index.html
```

### Formatting & Minification
```bash
# Pretty-printed readable HTML
zpug page.pug -F -o readable.html

# Minified HTML
zpug page.pug -m -o prod.html
```

### Unix Pipelines (stdin/stdout)
```bash
echo 'p Hello #{name}' | zpug --stdin --stdout --var name=Zig
# <p>Hello Zig</p>
```

## Error Reporting & Exit Codes

Compilation errors report line numbers, diagnostic messages, and hints to the terminal.

| Exit Code | Meaning |
|---|---|
| `0` | Success |
| `1` | Parse or compilation error (including safety limit or path traversal errors) |
| `2` | File I/O error (unreadable input or unwritable output) |
| `3` | Invalid CLI arguments |
