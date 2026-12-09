# Clingo Syntax

Syntax highlighting and indentation for clingo code in neovim using
treesitter.

Indentation aligns continuation lines after `:-`, `:~`, condition colons, and
opening brackets. If a line ends with an opening bracket, the elements are
indented by `shiftwidth` from where the construct starts:

```
p :- #count { X: q(X);
              Y: r(Y) } > 2,
     #sum {
       X: s(X)
     } > 3.
```

## Dependencies

- nvim-treesitter
- C compiler
- git

## Installation (LazyVim)

Put in the code below in `<nvim-config>/lua/plugins/clingo.lua`:

```lua
return  {
  { "rkaminsk/clingo-syntax.nvim" }
}
```

To update the parser run:

```vim
TSUpdate clingo
```
