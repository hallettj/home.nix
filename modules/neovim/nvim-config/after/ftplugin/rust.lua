-- Rust-specific mini.pairs customizations, in the same spirit as
-- after/ftplugin/typescript.lua:
--
--   * "<" is paired, because it opens generics (`Vec<`) and the turbofish
--     (`collect::<`), not just comparisons.
--   * "'" is *not* paired when it starts a lifetime (`&'a`, `impl<'a>`,
--     `T: 'static`), where mini.pairs' default would leave a stray quote.
local MiniPairs = require "mini.pairs"

-- Angle brackets -------------------------------------------------------------

-- Words that cannot end an expression, so a "<" after one of them opens
-- generics or the qualified path syntax `<Type as Trait>::Assoc` rather than
-- being a comparison. Keywords that *can* end an expression are deliberately
-- absent: `self`, `Self`, `super`, `crate`, `true`, `false`, and `await` all
-- appear to the left of a real `<`.
--
-- The list is short because almost every Rust generic is written tight against
-- the name it parameterizes (`Vec<u8>`, `fn f<T>`), which the no-space case
-- below already covers. These are the keywords after which a space and then a
-- "<" still opens something.
local non_expression_keywords = {
  ["as"] = true,
  ["break"] = true,
  ["for"] = true, -- `for <'a> fn(&'a str)`
  ["if"] = true,
  ["impl"] = true,
  ["in"] = true,
  ["match"] = true,
  ["mut"] = true,
  ["return"] = true,
  ["where"] = true,
  ["while"] = true,
}

-- Should a "<" typed at the cursor open a "<>" pair?
local function angle_opens_pair()
  local col = vim.fn.col "." - 1
  local before = vim.api.nvim_get_current_line():sub(1, col)

  -- Turbofish, `iter.collect::<`
  if before:match "::$" then
    return true
  end

  -- The second "<" of a shift. Generics nest without a space (`Vec<Vec<`), so
  -- a "<" that follows a space-separated "<" is `a << b`.
  if before:match "%s<$" then
    return false
  end

  -- No space before the cursor: the generic case, `Vec<`. Also covers operator
  -- positions with no space, like `(<` or `=<`. The only space-free text that
  -- ends an expression is a closing bracket or `?`, as in `f()<n`, `a[i]<n`, or
  -- `f()?<n`.
  --
  -- NOTE: this is where the heuristic knowingly guesses wrong: a space-free
  -- comparison like `i<n` looks exactly like a generic.
  if not before:match "%s$" then
    return before:match "[%)%]%?]$" == nil
  end

  -- There is a space before the cursor, so look at the token before the space.
  -- An inequality test or a shift has a complete expression there; a generic
  -- parameter list or a qualified path appears after a keyword, an operator, or
  -- nothing at all (start of line).
  local trimmed = (before:gsub("%s+$", ""))
  local word = trimmed:match "[%w_]+$"
  if word ~= nil then
    return non_expression_keywords[word] == true
  end
  return trimmed:match "[%)%]%?\"']$" == nil
end

-- `neigh_pattern` only sees one character on either side of the cursor, which is
-- not enough context for the heuristics above, so the "<" mapping has to be
-- written by hand. `map_buf` still runs first because it is what registers "<>"
-- with <BS>, so that backspacing over a "<" that was just paired deletes the
-- ">" too; the hand-written mapping then replaces the one it created.
MiniPairs.map_buf(0, "i", "<", {
  action = "open",
  pair = "<>",
  register = { bs = true, cr = true },
})
vim.keymap.set("i", "<", function() return angle_opens_pair() and MiniPairs.open "<>" or "<" end, {
  buffer = 0,
  expr = true,
  replace_keycodes = false, -- MiniPairs.open returns terminal codes
  desc = "MiniPairs <>",
})

-- Maps ">" to type over an existing ">" instead of inserting a second one.
MiniPairs.map_buf(0, "i", ">", {
  action = "close",
  pair = "<>",
  register = { bs = true, cr = true },
})

-- Lifetimes ------------------------------------------------------------------

-- Words after which a "'" starts a lifetime or a loop label rather than a
-- character literal.
local lifetime_keywords = {
  ["break"] = true, -- `break 'outer`
  ["continue"] = true, -- `continue 'outer`
  ["where"] = true, -- `where 'a: 'b`
}

-- Is the cursor inside an unclosed "<" on this line, that is, in a generic
-- parameter or argument list? Lifetimes live there (`Foo<'a>`, `impl<'a, 'b>`),
-- while a character literal has to be braced to appear there at all
-- (`Grid<{ 'x' }>`, a const generic argument).
local function in_generics(before)
  local depth = 0
  for bracket in before:gmatch "[<>]" do
    depth = depth + (bracket == "<" and 1 or -1)
  end
  return depth > 0
end

-- Should a "'" typed at the cursor open a "''" pair?
local function quote_opens_pair()
  local col = vim.fn.col "." - 1
  local before = vim.api.nvim_get_current_line():sub(1, col)

  -- A reference with an explicit lifetime, `&'a str`. `&mut` cannot intervene
  -- because the lifetime comes first, as in `&'a mut T`.
  if before:match "&$" then
    return false
  end

  -- A lifetime parameter or argument, `fn f<'a>`, `Foo<'a, 'b>`.
  if in_generics(before) then
    return false
  end

  -- A lifetime bound, `T: 'a`, `'a: 'b`, `Box<dyn Error + 'static>`. Addition
  -- is not defined for `char`, so a "+" is never followed by a character
  -- literal.
  --
  -- NOTE: a knowing wrong guess - the `:` of a struct literal field looks the
  -- same, so `Point { label: 'x' }` does not pair.
  if before:match "[:+]%s*$" then
    return false
  end

  -- `break 'outer`, `where 'a: 'b`. A label in its *defining* position,
  -- `'outer: loop {`, is not detectable this way: it sits at the start of a
  -- line, which is also where the character literal of a match arm (`'a' =>`)
  -- sits, and match arms are the more common of the two.
  local word = (before:gsub("%s+$", "")):match "[%w_]+$"
  if word ~= nil and lifetime_keywords[word] == true then
    return false
  end

  return true
end

-- mini.pairs maps "'" globally, so unlike "<" the `''` pair is already
-- registered with <BS> and only the insert-mode mapping needs replacing. The
-- fallback to `MiniPairs.closeopen` keeps the default behavior everywhere the
-- heuristic above sees a character literal, including typing over the closing
-- quote of a pair and the default refusal to pair after a letter (which is what
-- makes `don't` in a comment work).
local quote_neigh_pattern = "^[^%a\\]" -- mini.pairs' own default for "'"
vim.keymap.set(
  "i",
  "'",
  function() return quote_opens_pair() and MiniPairs.closeopen("''", quote_neigh_pattern) or "'" end,
  {
    buffer = 0,
    expr = true,
    replace_keycodes = false, -- MiniPairs.closeopen returns terminal codes
    desc = "MiniPairs ''",
  }
)
