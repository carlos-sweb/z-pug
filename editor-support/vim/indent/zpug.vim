" Vim indent file
" Language: z-pug (.zpug)

if exists("b:did_indent")
  finish
endif
let b:did_indent = 1

setlocal indentexpr=GetZpugIndent()
setlocal indentkeys=o,O,*<Return>,),=else,=when,=default

if exists("*GetZpugIndent")
  finish
endif

function! GetZpugIndent()
  let lnum = prevnonblank(v:lnum - 1)
  if lnum == 0
    return 0
  endif

  let prevline = getline(lnum)
  let currline = getline(v:lnum)
  let ind = indent(lnum)

  " Inside multiline attribute parentheses `(` ... `)`
  let opens = len(substitute(prevline, '[^(]', '', 'g'))
  let closes = len(substitute(prevline, '[^)]', '', 'g'))
  if opens > closes
    return ind + shiftwidth()
  endif

  if currline =~ '^\s*)'
    return max([0, ind - shiftwidth()])
  endif

  " Dedent on `else`, `when`, `default`
  if currline =~ '^\s*\<\%(else\|when\|default\)\>'
    return max([0, ind - shiftwidth()])
  endif

  " Increase indent after block-introducing lines
  if prevline =~ '^\s*\%(\<\%(if\|else\|unless\|each\|for\|while\|case\|when\|default\|mixin\|block\|append\|prepend\)\>\|:\w\+\|-\s*$\|//-\?\s*$\|[a-zA-Z0-9_#.-]\+\.\s*$\)'
    return ind + shiftwidth()
  endif

  " Increase indent after bare tag / shorthand lines without inline text or self-closing `/`
  if prevline =~ '^\s*\%([a-zA-Z][a-zA-Z0-9-]*\|[.#][a-zA-Z0-9_-]\+\)\%([.#][a-zA-Z0-9_-]\+\)*\%((.*)\)\?\s*$'
    if prevline !~ '/\s*$' && prevline !~ '^\s*\<\%(doctype\|extends\|include\)\>'
      return ind + shiftwidth()
    endif
  endif

  return ind
endfunction
