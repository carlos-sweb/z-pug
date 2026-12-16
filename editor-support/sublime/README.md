# z-pug for Sublime Text 3/4

Sublime Syntax v2 grammar (`z-pug.sublime-syntax`) with embedded JavaScript/CSS (`script.`, `style.`, `#{...}`, `!{...}`, multiline attributes, `-` code blocks) and line-comment toggling (`Comments.tmPreferences`).

## Installation

1. Open Sublime Text → **Preferences → Browse Packages...**
2. Copy `z-pug.sublime-syntax` and `Comments.tmPreferences` into `Packages/User/z-pug/` (or symlink):

```bash
# Linux
mkdir -p ~/.config/sublime-text/Packages/User/z-pug
cp editor-support/sublime/z-pug.sublime-syntax \
   editor-support/sublime/Comments.tmPreferences \
   ~/.config/sublime-text/Packages/User/z-pug/

# macOS
mkdir -p ~/Library/Application\ Support/Sublime\ Text/Packages/User/z-pug
cp editor-support/sublime/z-pug.sublime-syntax \
   editor-support/sublime/Comments.tmPreferences \
   ~/Library/Application\ Support/Sublime\ Text/Packages/User/z-pug/
```

Open [`../sample.zpug`](../sample.zpug) and verify the status bar displays **z-pug**.

## Repository

https://github.com/carlos-sweb/z-pug
