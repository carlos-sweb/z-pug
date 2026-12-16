# Editor Support for `z-pug` (`.zpug`)

Full Pug v3 syntax highlighting for **VS Code**, **Sublime Text**, **Vim / Neovim**, and **Prism.js** (web), covering doctypes, comments (`//`, `//-`, `//!`), tags & shorthands, multiline attributes, `&attributes`, embedded JavaScript/CSS (`script.`, `style.`, `#{...}`, `!{...}`, `=`, `!=`, `-`), inline tags (`#[...]`), block expansion (`:`), control flow, mixins, templates (`extends`/`block`/`include`), and filters (`:plain`, `:cdata`, `:escape`, `:custom`).

| Target | Directory | Highlights |
|---|---|---|
| **VS Code** | [`vscode/`](vscode/README.md) | TextMate grammar (`source.zpug`), embedded JS/CSS, snippets, auto-closing pairs |
| **Sublime Text** | [`sublime/`](sublime/README.md) | Sublime Syntax v2 (`z-pug.sublime-syntax`), push/pop stacks, line comments |
| **Vim / Neovim** | [`vim/`](vim/README.md) | `ftdetect`, `syntax` (with JS/CSS include), `indent`, `ftplugin` |
| **Prism.js** | [`prism/`](prism/README.md) | UMD/browser `prism-zpug.js` (`Prism.languages.zpug` / `z-pug`) with JS/CSS embedding |

Use [`sample.zpug`](sample.zpug) as the shared visual test fixture across all editors.
