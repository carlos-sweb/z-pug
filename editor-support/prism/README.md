# z-pug for Prism.js

Browser & UMD Prism.js highlighter (`prism-zpug.js`) registering `Prism.languages.zpug` and alias `Prism.languages['z-pug']`. Embeds `javascript` and `css` automatically when those Prism components are loaded, and degrades gracefully if they are not.

## Usage

### `<script>` (Browser / Static Site)
```html
<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/prismjs/themes/prism-tomorrow.min.css">
<script src="https://cdn.jsdelivr.net/npm/prismjs/prism.min.js"></script>
<script src="https://cdn.jsdelivr.net/npm/prismjs/components/prism-javascript.min.js"></script>
<script src="https://cdn.jsdelivr.net/npm/prismjs/components/prism-css.min.js"></script>
<script src="prism-zpug.js"></script>

<pre><code class="language-zpug">
doctype html
p Hello #{user?.name ?? 'World'}!
</code></pre>
```

### ESM / Bundler (Bun / Vite / Node)
```js
import Prism from 'prismjs';
import 'prismjs/components/prism-javascript';
import 'prismjs/components/prism-css';
import registerZpug from './editor-support/prism/prism-zpug.js';

registerZpug(Prism);

const html = Prism.highlight('p Hello #{name}!', Prism.languages.zpug, 'zpug');
```

## Repository

https://github.com/carlos-sweb/z-pug
