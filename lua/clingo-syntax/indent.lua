-- Indentation for clingo programs.
--
-- The lines of the current statement are lexed up to the line to indent while
-- keeping a stack of open brackets. This works for incomplete statements,
-- which tree-sitter can only parse as errors. The syntax tree is only used to
-- find where to start lexing.
--
-- Rules:
--
--   head :- a,          body literals are aligned after :- or :~, or
--           b.          indented by shiftwidth if :- ends the line
--   head :-
--     a.
--   p :- #count { x;    elements are aligned after an opening bracket, or
--                 y }.  indented by shiftwidth from where the construct
--   p :- #count {       starts if the bracket ends the line; the closing
--          x            bracket goes back to the start of the construct
--        }.
--   p :- q(X) : r(X),   conditions continue aligned after the colon until
--               s(X).   the next ;

local M = {}

local OPEN = { ["("] = ")", ["{"] = "}", ["["] = "]" }
local CLOSE = { [")"] = true, ["}"] = true, ["]"] = true }
local OPS = { ":-", ":~", "..", "!=", "<=", ">=", "<>", "==", "**" }

-- Lexer splitting lines into tokens while skipping comments and strings.
--
-- The state carried between lines is the depth of nested block comments,
-- whether a script is open, and whether a string is open.
local Lexer = {}
Lexer.__index = Lexer

function Lexer.new()
  return setmetatable({ comment = 0, script = false, string = nil }, Lexer)
end

-- Whether the lexer is inside a comment, string, or script.
function Lexer:verbatim()
  return self.comment > 0 or self.script or self.string ~= nil
end

-- Skip a string starting at position i. Returns the position after it.
function Lexer:skip_string(line, i)
  local s = self.string
  while i <= #line do
    local c = line:sub(i, i)
    if c == "\\" then
      i = i + 2
    elseif s.depth > 0 then
      -- inside an f-string field
      if c == "{" then
        s.depth = s.depth + 1
      elseif c == "}" then
        s.depth = s.depth - 1
      end
      i = i + 1
    elseif c == '"' then
      self.string = nil
      return i + 1
    elseif s.fstring and c == "{" then
      if line:sub(i + 1, i + 1) == "{" then
        i = i + 2
      else
        s.depth = 1
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  return i
end

-- Call fn(col, text) for each token of the line (col is 0-based).
function Lexer:lex(line, fn)
  local i = 1
  while i <= #line do
    if self.string then
      i = self:skip_string(line, i)
    elseif self.comment > 0 then
      local a, b = line:find("%%%*", i), line:find("%*%%", i)
      if not a and not b then
        return
      end
      if a and (not b or a < b) then
        self.comment = self.comment + 1
        i = a + 2
      else
        self.comment = self.comment - 1
        i = b + 2
      end
    elseif self.script then
      local a = line:find("#end", i, true)
      if not a then
        return
      end
      self.script = false
      fn(a - 1, "#end")
      i = a + 4
    else
      local c = line:sub(i, i)
      if c:match("%s") then
        i = i + 1
      elseif c == "%" then
        if line:sub(i + 1, i + 1) ~= "*" then
          return
        end
        self.comment = 1
        i = i + 2
      elseif c == '"' or (c == "f" and line:sub(i + 1, i + 1) == '"') then
        fn(i - 1, '"')
        self.string = { fstring = c == "f", depth = 0 }
        i = self:skip_string(line, i + (c == "f" and 2 or 1))
      elseif c:match("[%w_'#]") then
        local j = line:find("[^%w_']", i + 1) or #line + 1
        local word = line:sub(i, j - 1)
        fn(i - 1, word)
        if word == "#script" then
          self.script = true
          -- the language in parentheses is part of the script header
          local k = line:find(")", j, true)
          j = k and k + 1 or #line + 1
        end
        i = j
      else
        local tok = c
        for _, op in ipairs(OPS) do
          if line:sub(i, i + #op - 1) == op then
            tok = op
            break
          end
        end
        fn(i - 1, tok)
        i = i + #tok
      end
    end
  end
end

-- A frame on the stack of open constructs.
--
-- The bottom frame is the statement; the other frames are open brackets.
--   col:     column of the statement or bracket
--   anchor:  column where the bracketed construct starts
--   base:    column of elements
--   cont:    column of continuation lines (changes in conditions)
--   item:    column of the first token of the current element
--   pending: what to do with the next token (open, neck, colon)
local function frame(kind, row, col, anchor)
  return { kind = kind, row = row, col = col, anchor = anchor, pending = kind ~= "stmt" and "open" or nil }
end

-- Compute the indent of the line at row (0-based) given the lines of the
-- buffer, the row where a statement starts, and the shiftwidth.
--
-- Returns -1 if the line is inside a comment, string, or script.
function M.compute(lines, start, row, sw)
  local lexer = Lexer.new()
  local stack = { frame("stmt", start, 0) }
  local ended = false

  local function on_token(r, col, tok)
    local f = stack[#stack]
    -- a statement ends with a dot, which might be followed by brackets
    if ended and #stack == 1 then
      if tok == "[" then
        ended = false
        f.annotation = true
      else
        stack = { frame("stmt", r, col) }
        f = stack[1]
        ended = false
      end
    end
    if #stack == 1 and f.base == nil and f.item == nil and f.pending == nil then
      f.col, f.row = col, r
      f.base, f.cont = col, col
    end
    -- resolve what depends on the position of this token
    if f.pending == "open" then
      f.base = r == f.row and col or f.anchor + sw
      f.cont = f.base
      f.hanging = r ~= f.row
    elseif f.pending == "neck" then
      f.base = r == f.pending_row and col or f.col + sw
      f.cont = f.base
    elseif f.pending == "colon" then
      f.cont = r == f.pending_row and col or f.pending_item + sw
    end
    f.pending = nil

    if tok == "," or tok == "|" then
      f.item = nil
    elseif tok == ";" then
      f.item = nil
      f.cont = f.base
    elseif tok == ":" then
      f.pending, f.pending_row, f.pending_item = "colon", r, f.item or col
      f.item = nil
    elseif (tok == ":-" or tok == ":~") and #stack == 1 then
      f.pending, f.pending_row = "neck", r
      f.item = nil
    elseif tok == "." and #stack == 1 then
      ended = true
    else
      if f.item == nil then
        f.item = col
      end
      if OPEN[tok] then
        table.insert(stack, frame(tok, r, col, f.item))
      elseif CLOSE[tok] and #stack > 1 then
        table.remove(stack)
        if #stack == 1 and stack[1].annotation then
          -- closing the brackets after the dot ends the statement again
          ended = true
        end
      end
    end
  end

  for r = start, row - 1 do
    local line = lines[r + 1] or ""
    -- columns are display columns, which differ from byte offsets if there
    -- are tabs or multibyte characters
    local plain = not line:find("[\t\128-\255]")
    lexer:lex(line, function(col, tok)
      on_token(r, plain and col or vim.fn.strdisplaywidth(line:sub(1, col)), tok)
    end)
  end
  if lexer:verbatim() then
    return -1
  end

  local first
  lexer:lex(lines[row + 1] or "", function(_, tok)
    first = first or tok
  end)

  local f = stack[#stack]
  if #stack == 1 and (ended or f.base == nil and f.pending == nil) then
    return 0
  end
  if f.pending == "open" then
    return CLOSE[first] and f.anchor or f.anchor + sw
  elseif f.pending == "neck" then
    return f.col + sw
  elseif f.pending == "colon" then
    return f.pending_item + sw
  end
  if CLOSE[first] and #stack > 1 then
    return f.hanging and f.anchor or f.col
  end
  return f.cont
end

-- Find a row before the given one where lexing can start. This is the start
-- of the last complete statement before the row.
local function start_row(buf, row)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "clingo")
  if not ok or not parser then
    return 0
  end
  local tree = (parser:trees() or {})[1] or parser:parse()[1]
  if not tree then
    return 0
  end
  -- the top-level node on the closest non-blank line before the row
  local root, node = tree:root(), nil
  for r = row - 1, 0, -1 do
    node = root:descendant_for_range(r, 0, r, 0)
    if node and node ~= root then
      break
    end
    node = nil
  end
  while node and node:parent() and node:parent() ~= root do
    node = node:parent()
  end
  while node and (node:has_error() or node:type():find("comment")) do
    node = node:prev_sibling()
  end
  return node and node:start() or 0
end

-- The indent of the line lnum (1-based) in the current buffer.
function M.get_indent(lnum)
  local buf = vim.api.nvim_get_current_buf()
  local row = lnum - 1
  local start = start_row(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, start, row + 1, false)
  -- shift rows so that lines[1] is the start row
  local shifted = {}
  for i, line in ipairs(lines) do
    shifted[start + i] = line
  end
  return M.compute(shifted, start, row, vim.fn.shiftwidth())
end

function M.indentexpr()
  return M.get_indent(vim.v.lnum)
end

return M
