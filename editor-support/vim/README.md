# z-pug for Vim / Neovim

Standard Vim/Neovim plugin (`ftdetect`, `syntax` with embedded JavaScript/CSS, `indent`, and `ftplugin`) for `.zpug` templates.

## Installation

### `lazy.nvim` (Neovim)
```lua
{
  "carlos-sweb/z-pug",
  rtp = "editor-support/vim",
  ft = "zpug",
}
```

### `vim-plug` (Vim / Neovim)
```vim
Plug 'carlos-sweb/z-pug', { 'rtp': 'editor-support/vim' }
```

### Manual Copy
```bash
# Neovim
cp -r editor-support/vim/* ~/.config/nvim/

# Vim
cp -r editor-support/vim/* ~/.vim/
```

Open [`../sample.zpug`](../sample.zpug) and verify `:set filetype?` reports `filetype=zpug`.

## Repository

https://github.com/carlos-sweb/z-pug
