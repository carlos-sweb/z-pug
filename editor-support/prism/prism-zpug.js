/**
 * Prism.js language definition for z-pug (.zpug) — Pug v3 template engine.
 * https://github.com/carlos-sweb/z-pug
 *
 * Registers `Prism.languages.zpug` and alias `Prism.languages['z-pug']`.
 * Embeds `javascript` and `css` when loaded; degrades gracefully otherwise.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory;
    if (root && root.Prism) {
      factory(root.Prism);
    }
  } else if (root && root.Prism) {
    factory(root.Prism);
  }
}(typeof globalThis !== 'undefined' ? globalThis : typeof self !== 'undefined' ? self : this, function registerZpug(Prism) {
  if (!Prism || !Prism.languages) return;

  var jsLang = Prism.languages.javascript || null;
  var cssLang = Prism.languages.css || null;

  var interpolation = {
    'interpolation': [
      {
        pattern: /#\{(?:[^{}]|\{[^{}]*\})*\}/,
        inside: {
          'punctuation': /^#\{|\}$/,
          'rest': jsLang || undefined
        }
      },
      {
        pattern: /!\{(?:[^{}]|\{[^{}]*\})*\}/,
        inside: {
          'punctuation': /^!\{|\}$/,
          'rest': jsLang || undefined
        }
      }
    ]
  };

  // Nested inline tag interpolation `#[strong very #[em important]]` (supports 2 levels of nesting linearly)
  var inlineTag = {
    pattern: /#\[(?:[^\[\]]|#\[[^\[\]]*\])*\]/,
    greedy: true,
    inside: {
      'punctuation': /^#\[|\]$/,
      'inline-tag': null, // wired recursively below
      'tag': {
        pattern: /^#\[[a-zA-Z][a-zA-Z0-9-]*/,
        inside: {
          'punctuation': /^#\[/
        }
      },
      'attr-name': /[.#][a-zA-Z0-9_-]+/,
      'interpolation': interpolation.interpolation
    }
  };
  inlineTag.inside['inline-tag'] = {
    pattern: /#\[[^\[\]]*\]/,
    inside: {
      'punctuation': /^#\[|\]$/,
      'tag': {
        pattern: /^#\[[a-zA-Z][a-zA-Z0-9-]*/,
        inside: { 'punctuation': /^#\[/ }
      },
      'attr-name': /[.#][a-zA-Z0-9_-]+/,
      'interpolation': interpolation.interpolation
    }
  };

  var attrInside = {
    'string': [
      {
        pattern: /"(?:\\.|[^"\\])*"/,
        greedy: true,
        inside: { 'interpolation': interpolation.interpolation }
      },
      {
        pattern: /'(?:\\.|[^'\\])*'/,
        greedy: true,
        inside: { 'interpolation': interpolation.interpolation }
      },
      {
        pattern: /`(?:\\.|[^`\\])*`/,
        greedy: true,
        inside: { 'interpolation': interpolation.interpolation }
      }
    ],
    'attr-name': {
      pattern: /(?:^|[\s,(])([a-zA-Z_:@][a-zA-Z0-9_.:@-]*)(?=\s*!?=|\s*[,)\n]|$)/,
      lookbehind: true
    },
    'operator': /!=|=/,
    'punctuation': /[(),{}\[\]:]/,
    'attr-value': jsLang ? {
      pattern: /[^,\s()]+/,
      inside: jsLang
    } : /[^,\s()]+/
  };

  var zpug = {
    // Doc comments `//!`
    'doc-comment': {
      pattern: /(^[ \t]*)\/\/!.*$/m,
      lookbehind: true,
      alias: 'comment',
      greedy: true
    },

    // Indented comment blocks (`//-` and `//`)
    'comment': {
      pattern: /(^([ \t]*))\/\/-?.*(?:\r?\n(?:\2[ \t]+.*|[ \t]*))*/m,
      lookbehind: true,
      greedy: true
    },

    // Doctypes
    'doctype': {
      pattern: /(^[ \t]*)doctype(?:\s+.*)?$/m,
      lookbehind: true,
      inside: {
        'keyword': /^doctype\b/,
        'string': /\S+$/
      }
    },

    // Embedded `script.` dot block (JavaScript)
    'script-block': {
      pattern: /(^([ \t]*))script(?:[.#][a-zA-Z0-9_-]+)*\.[ \t]*(?:\r?\n(?:\2[ \t]+.*|[ \t]*))+/m,
      lookbehind: true,
      greedy: true,
      inside: {
        'tag': {
          pattern: /^script(?:[.#][a-zA-Z0-9_-]+)*\./,
          inside: {
            'punctuation': /\.$/,
            'attr-name': /[.#][a-zA-Z0-9_-]+/
          }
        },
        'rest': jsLang || undefined
      }
    },

    // Embedded `style.` dot block (CSS)
    'style-block': {
      pattern: /(^([ \t]*))style(?:[.#][a-zA-Z0-9_-]+)*\.[ \t]*(?:\r?\n(?:\2[ \t]+.*|[ \t]*))+/m,
      lookbehind: true,
      greedy: true,
      inside: {
        'tag': {
          pattern: /^style(?:[.#][a-zA-Z0-9_-]+)*\./,
          inside: {
            'punctuation': /\.$/,
            'attr-name': /[.#][a-zA-Z0-9_-]+/
          }
        },
        'rest': cssLang || undefined
      }
    },

    // Multiline unbuffered JS code block (`-\n  ...`)
    'multiline-code': {
      pattern: /(^([ \t]*))-[ \t]*(?:\r?\n(?:\2[ \t]+.*|[ \t]*))+/m,
      lookbehind: true,
      greedy: true,
      inside: {
        'operator': /^-/,
        'rest': jsLang || undefined
      }
    },

    // Filters (`:plain`, `:cdata`, `:escape`, `:custom`)
    'filter': {
      pattern: /(^([ \t]*)):[a-zA-Z_][a-zA-Z0-9_-]*[ \t]*(?:\r?\n(?:\2[ \t]+.*|[ \t]*))*/m,
      lookbehind: true,
      greedy: true,
      inside: {
        'function': /^:[a-zA-Z_][a-zA-Z0-9_-]*/,
        'interpolation': interpolation.interpolation,
        'inline-tag': inlineTag
      }
    },

    // Template directives (`extends`, `include`, `block`, `append`, `prepend`)
    'template-directive': {
      pattern: /(^[ \t]*)(?:(?:extends|include)(?::[a-zA-Z_][a-zA-Z0-9_-]*)?\s+\S+|block(?:\s+(?:append|prepend))?(?:\s+[a-zA-Z_][a-zA-Z0-9_-]*)?|(?:append|prepend)\s+[a-zA-Z_][a-zA-Z0-9_-]*)/m,
      lookbehind: true,
      inside: {
        'keyword': /\b(?:extends|include|block|append|prepend)\b/,
        'filter': /:[a-zA-Z_][a-zA-Z0-9_-]*/,
        'string': /\S+$/
      }
    },

    // Mixin definition (`mixin name(args)`)
    'mixin-declaration': {
      pattern: /(^[ \t]*)mixin\s+[a-zA-Z_][a-zA-Z0-9_-]*(?:\([^)]*\))?/m,
      lookbehind: true,
      inside: {
        'keyword': /^mixin\b/,
        'function': /\b[a-zA-Z_][a-zA-Z0-9_-]*(?=\s*\(|$)/,
        'punctuation': /[()]/,
        'rest': jsLang || undefined
      }
    },

    // Mixin call (`+name(...)`)
    'mixin-call': {
      pattern: /(^[ \t]*)\+[a-zA-Z_][a-zA-Z0-9_-]*/m,
      lookbehind: true,
      inside: {
        'operator': /^\+/,
        'function': /[a-zA-Z_][a-zA-Z0-9_-]+/
      }
    },

    // Control flow (`each`/`for`, `if`/`else if`/`unless`/`while`/`case`/`when`/`default`/`else`)
    'flow-control': {
      pattern: /(^[ \t]*)(?:else\s+if|if|unless|while|case|when|each|for|else|default)\b(?![a-zA-Z0-9_-])[^\r\n]*/m,
      lookbehind: true,
      inside: {
        'keyword': /^(?:else\s+if|if|unless|while|case|when|each|for|else|default)\b|\bin\b/,
        'punctuation': /:(?=\s)/,
        'rest': jsLang || undefined
      }
    },

    // Standalone code lines (`- expr`, `= expr`, `!= expr`)
    'code': {
      pattern: /(^[ \t]*)(?:!=|=|-)[^\r\n]+/m,
      lookbehind: true,
      inside: {
        'operator': /^(?:!=|=|-)/,
        'rest': jsLang || undefined
      }
    },

    // Pipe text (`| ...`)
    'pipe-text': {
      pattern: /(^[ \t]*)\|[^\r\n]*/m,
      lookbehind: true,
      inside: {
        'punctuation': /^\|/,
        'interpolation': interpolation.interpolation,
        'inline-tag': inlineTag
      }
    },

    // `&attributes(expr)`
    'and-attributes': {
      pattern: /&attributes\((?:[^()]|\([^()]*\))*\)/,
      inside: {
        'keyword': /^&attributes/,
        'punctuation': /[()]/,
        'rest': jsLang || undefined
      }
    },

    // Multiline or single-line `(...)` attribute blocks
    'attributes': {
      pattern: /\((?:[^()]|\([^()]*\))*\)/,
      greedy: true,
      inside: attrInside
    },

    // Inline buffered/unescaped code attached to tags (`h1= title`, `div!= raw`)
    'inline-code': {
      pattern: /(?:!=|=)[ \t]*[^\r\n]+/,
      inside: {
        'operator': /^(?:!=|=)/,
        'rest': jsLang || undefined
      }
    },

    // Inline tag interpolation (`#[strong #[em text]]`)
    'inline-tag': inlineTag,

    // Interpolations (`#{...}`, `!{...}`)
    'interpolation': interpolation.interpolation,

    // Block expansion colon (`ul: li: a`)
    'punctuation': /:(?=\s)|\/(?=[ \t]*$)|\.(?=[ \t]*$)/m,

    // Class and ID shorthands (`.foo`, `#bar`)
    'attr-name': {
      pattern: /(?:^|(?<=[\s\w).\]#-]))[.#][a-zA-Z0-9_-]+/m
    },

    // HTML / custom hyphenated tags (`div`, `my-widget`)
    'tag': {
      pattern: /(^[ \t]*|:\s+)[a-zA-Z][a-zA-Z0-9-]*/m,
      lookbehind: true
    }
  };

  Prism.languages.zpug = zpug;
  Prism.languages['z-pug'] = zpug;
}));
