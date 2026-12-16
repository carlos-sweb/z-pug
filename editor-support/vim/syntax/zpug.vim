" Vim syntax file
" Language: z-pug (.zpug) — Pug v3 template engine
" Maintainer: z-pug (https://github.com/carlos-sweb/z-pug)

if exists("b:current_syntax")
  finish
endif

let s:cpo_save = &cpo
set cpo&vim

" Embed JavaScript and CSS syntax definitions safely
unlet! b:current_syntax
silent! syntax include @zpugJs syntax/javascript.vim
unlet! b:current_syntax
silent! syntax include @zpugCss syntax/css.vim
unlet! b:current_syntax

" Doctypes
syntax match zpugDoctype /^\s*\<doctype\>\(\s\+.*\)\?$/ contains=zpugDoctypeKeyword
syntax keyword zpugDoctypeKeyword doctype contained

" Comments: doc `//!`, unbuffered `//-`, buffered `//` (including indented blocks)
syntax match zpugDocComment /^\s*\/\/!.*$/
syntax region zpugUnbufferedComment start=/^\z(\s*\)\/\/-/ end=/^\%(\z1\s\|\s*$\)\@!/
syntax region zpugBufferedComment start=/^\z(\s*\)\/\/\%([!-]\)\@!/ end=/^\%(\z1\s\|\s*$\)\@!/

" Embedded dot blocks: `script.` (JS) and `style.` (CSS)
syntax region zpugScriptBlock
      \ start=/^\z(\s*\)script\%([.#][a-zA-Z0-9_-]\+\)*\.\s*$/
      \ end=/^\%(\z1\s\|\s*$\)\@!/
      \ contains=@zpugJs,zpugTag,zpugClass,zpugId,zpugDotBlock
      \ keepend

syntax region zpugStyleBlock
      \ start=/^\z(\s*\)style\%([.#][a-zA-Z0-9_-]\+\)*\.\s*$/
      \ end=/^\%(\z1\s\|\s*$\)\@!/
      \ contains=@zpugCss,zpugTag,zpugClass,zpugId,zpugDotBlock
      \ keepend

" Generic dot text block (`p.`, `div.`, `.box.`)
syntax region zpugTextDotBlock
      \ start=/^\z(\s*\)\%([a-zA-Z][a-zA-Z0-9-]*\)\?\%([.#][a-zA-Z0-9_-]\+\)*\.\s*$/
      \ end=/^\%(\z1\s\|\s*$\)\@!/
      \ contains=zpugTag,zpugClass,zpugId,zpugDotBlock,zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag
      \ keepend

syntax match zpugDotBlock /\.\s*$/ contained

" Filters (`:plain`, `:cdata`, `:escape`, `:custom`)
syntax region zpugFilterBlock
      \ start=/^\z(\s*\):[a-zA-Z_][a-zA-Z0-9_-]*\s*$/
      \ end=/^\%(\z1\s\|\s*$\)\@!/
      \ contains=zpugFilterName,zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag
      \ keepend
syntax match zpugFilterName /:[a-zA-Z_][a-zA-Z0-9_-]*/ contained

" Template directives (`extends`, `include`, `block`, `append`, `prepend`)
syntax match zpugTemplateDir /^\s*\<\%(extends\|include\)\>\%(:[a-zA-Z_][a-zA-Z0-9_-]*\)\?\s\+.*$/ contains=zpugTemplateKeyword,zpugFilterName,zpugPath
syntax keyword zpugTemplateKeyword extends include block append prepend contained
syntax match zpugPath /\s\+\zs\S\+$/ contained
syntax match zpugBlockDir /^\s*\<block\>\%(\s\+\<\%(append\|prepend\)\>\)\?\%(\s\+[a-zA-Z_][a-zA-Z0-9_-]*\)\?\s*$/ contains=zpugTemplateKeyword,zpugBlockName
syntax match zpugBlockModDir /^\s*\<\%(append\|prepend\)\>\s\+[a-zA-Z_][a-zA-Z0-9_-]*\s*$/ contains=zpugTemplateKeyword,zpugBlockName
syntax match zpugBlockName /\<\(block\|append\|prepend\)\@![a-zA-Z_][a-zA-Z0-9_-]*\>/ contained

" Mixin definitions & calls
syntax match zpugMixinDef /^\s*\<mixin\>\s\+[a-zA-Z_][a-zA-Z0-9_-]*/ contains=zpugMixinKeyword,zpugMixinName nextgroup=zpugMixinParams
syntax keyword zpugMixinKeyword mixin contained
syntax match zpugMixinName /[a-zA-Z_][a-zA-Z0-9_-]*/ contained
syntax region zpugMixinParams start=/(/ end=/)/ contained contains=@zpugJs

syntax match zpugMixinCall /^\s*+[a-zA-Z_][a-zA-Z0-9_-]*/ contains=zpugMixinPlus,zpugMixinName nextgroup=zpugAttrBlock,zpugClass,zpugId,zpugAndAttributes,zpugInlineCode
syntax match zpugMixinPlus /+/ contained

" Control flow (`if`, `else if`, `else`, `unless`, `each`, `for`, `while`, `case`, `when`, `default`)
syntax match zpugControlLine /^\s*\<\%(else\s\+if\|if\|unless\|while\|case\)\>\s\+.*$/ contains=zpugControlKeyword,zpugJsTail
syntax match zpugEachLine /^\s*\<\%(each\|for\)\>\s\+[a-zA-Z_$][a-zA-Z0-9_$]*\%(\s*,\s*[a-zA-Z_$][a-zA-Z0-9_$]*\)\?\s\+\<in\>\s\+.*$/ contains=zpugControlKeyword,zpugLoopVar,zpugInKeyword,zpugJsTail
syntax match zpugWhenLine /^\s*\<when\>\s\+.*$/ contains=zpugControlKeyword,zpugBlockExpansion,zpugJsTail
syntax match zpugElseDefaultLine /^\s*\<\%(else\|default\)\>.*$/ contains=zpugControlKeyword,zpugBlockExpansion
syntax keyword zpugControlKeyword if else unless each for while case when default contained
syntax keyword zpugInKeyword in contained
syntax match zpugLoopVar /\<\%(each\|for\|in\)\@![a-zA-Z_$][a-zA-Z0-9_$]*\>/ contained
syntax match zpugJsTail /\s\zs.*/ contained contains=@zpugJs,zpugBlockExpansion

" Multiline & single-line unbuffered/buffered code
syntax region zpugMultilineCode
      \ start=/^\z(\s*\)-\s*$/
      \ end=/^\%(\z1\s\|\s*$\)\@!/
      \ contains=@zpugJs,zpugCodeOp
      \ keepend
syntax match zpugStandaloneCode /^\s*\%(!=\|=\|-\)\s*.*$/ contains=zpugCodeOp,zpugJsTail
syntax match zpugCodeOp /!=\|=\|-/ contained

" Pipe text (`| ...`)
syntax match zpugPipeText /^\s*|.*$/ contains=zpugPipeOp,zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag
syntax match zpugPipeOp /|/ contained

" Tags, shorthands (`.class`, `#id`), self-closing `/`, block expansion `:`
syntax match zpugTagLine /^\s*[a-zA-Z][a-zA-Z0-9-]*/ contains=zpugTag nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText
syntax match zpugImplicitDiv /^\s*\%([.#][a-zA-Z0-9_-]\+\)\+/ contains=zpugClass,zpugId nextgroup=zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText

syntax match zpugTag /\<[a-zA-Z][a-zA-Z0-9-]*\>/ contained
syntax match zpugClass /\.[a-zA-Z0-9_-]\+/ contained nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText
syntax match zpugId /#[a-zA-Z0-9_-]\+/ contained nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText
syntax match zpugSelfClose /\/\ze\s*$/ contained

syntax match zpugBlockExpansion /:\s\+[a-zA-Z.#]/ contained contains=zpugExpansionColon,zpugTag,zpugClass,zpugId nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText
syntax match zpugExpansionColon /:/ contained

syntax match zpugInlineCode /\%(!=\|=\).*$/ contained contains=zpugCodeOp,zpugJsTail
syntax match zpugInlineText /\s\+.*$/ contained contains=zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag

" `&attributes(expr)` and multiline `(...)` attributes
syntax region zpugAndAttributes
      \ matchgroup=zpugAndAttrKeyword start=/&attributes(/
      \ matchgroup=zpugAttrDelim end=/)/
      \ contained contains=@zpugJs
      \ nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText

syntax region zpugAttrBlock
      \ matchgroup=zpugAttrDelim start=/(/
      \ matchgroup=zpugAttrDelim end=/)/
      \ contained contains=zpugAttrName,zpugAttrOp,zpugAttrStringDouble,zpugAttrStringSingle,zpugAttrStringTemplate,zpugAttrJsBrace,zpugAttrJsBracket,@zpugJs
      \ nextgroup=zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugSelfClose,zpugBlockExpansion,zpugInlineCode,zpugInlineText

syntax match zpugAttrName /[a-zA-Z_:@][a-zA-Z0-9_.:@-]*\ze\%(\s*!\?=\|\s*[,)\n]\)/ contained
syntax match zpugAttrOp /!=\|=/ contained
syntax region zpugAttrStringDouble start=/"/ skip=/\\./ end=/"/ contained contains=zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag
syntax region zpugAttrStringSingle start=/'/ skip=/\\./ end=/'/ contained contains=zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag
syntax region zpugAttrStringTemplate start=/`/ skip=/\\./ end=/`/ contained contains=zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag,@zpugJs
syntax region zpugAttrJsBrace start=/{/ end=/}/ contained contains=@zpugJs,zpugAttrJsBrace,zpugAttrJsBracket
syntax region zpugAttrJsBracket start=/\[/ end=/\]/ contained contains=@zpugJs,zpugAttrJsBrace,zpugAttrJsBracket

" Interpolations: `#{...}`, `!{...}`, nested `#[...]`
syntax region zpugInterpEscaped matchgroup=zpugInterpDelim start=/#{/ end=/}/ contains=@zpugJs
syntax region zpugInterpUnescaped matchgroup=zpugInterpDelim start=/!{/ end=/}/ contains=@zpugJs
syntax region zpugInlineTag matchgroup=zpugInterpDelim start=/#\[/ end=/\]/ contains=zpugTag,zpugClass,zpugId,zpugAttrBlock,zpugAndAttributes,zpugInterpEscaped,zpugInterpUnescaped,zpugInlineTag

" Link to standard Vim highlight groups
highlight default link zpugDoctypeKeyword    PreProc
highlight default link zpugDoctype           PreProc
highlight default link zpugDocComment        SpecialComment
highlight default link zpugUnbufferedComment Comment
highlight default link zpugBufferedComment   Comment
highlight default link zpugTag               Tag
highlight default link zpugClass             Type
highlight default link zpugId                Identifier
highlight default link zpugDotBlock          Operator
highlight default link zpugSelfClose         Operator
highlight default link zpugExpansionColon    Operator
highlight default link zpugFilterName        PreProc
highlight default link zpugTemplateKeyword   PreProc
highlight default link zpugPath              String
highlight default link zpugBlockName         Identifier
highlight default link zpugMixinKeyword      Keyword
highlight default link zpugMixinPlus         Operator
highlight default link zpugMixinName         Function
highlight default link zpugControlKeyword    Keyword
highlight default link zpugInKeyword         Operator
highlight default link zpugLoopVar           Identifier
highlight default link zpugCodeOp            Operator
highlight default link zpugPipeOp            Operator
highlight default link zpugAndAttrKeyword    Keyword
highlight default link zpugAttrDelim         Delimiter
highlight default link zpugAttrName          Identifier
highlight default link zpugAttrOp            Operator
highlight default link zpugAttrStringDouble  String
highlight default link zpugAttrStringSingle  String
highlight default link zpugAttrStringTemplate String
highlight default link zpugInterpDelim       Special

let b:current_syntax = "zpug"
let &cpo = s:cpo_save
unlet s:cpo_save
