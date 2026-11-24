{
  perSystem =
    { pkgs, self', ... }:
    let
      # Tests for the angle bracket and lifetime pairing set up in rust.lua.
      # These run against my actual neovim package, so they also check that
      # mini.pairs is enabled and that this ftplugin is part of the installed
      # configuration.
      #
      # NOTE: the expected results are built up from a `quote` variable instead
      # of being written out, because two adjacent single quotes end a nix
      # indented string.
      test-script = pkgs.writeText "rust-pairs-test.lua" /* lua */ ''
        -- The configuration starts language servers on FileType. The tests do
        -- not need them, and the servers are not reachable in the build sandbox.
        pcall(vim.api.nvim_del_augroup_by_name, "nvim.lsp.enable")

        vim.o.showmode = false -- keeps "-- INSERT --" out of the test output

        assert(package.loaded["mini.pairs"] ~= nil, "mini.pairs is not loaded")

        local quote = "'"
        local quote_pair = quote .. quote

        local function termcodes(keys) return vim.api.nvim_replace_termcodes(keys, true, false, true) end

        -- Put `pre` in a buffer of filetype `ft`, then type `keys` in insert
        -- mode at `col` (0-based byte column, defaults to the end of the line).
        --
        -- NOTE: each case has to pre-fill the text that precedes the cursor and
        -- type only the trigger key. Typing a whole line in one `feedkeys` call
        -- does not work, because the characters are fed faster than they are
        -- flushed into the buffer, so the mappings end up testing a stale line.
        -- mini.pairs' own built-in rules misbehave the same way under batched
        -- `feedkeys`, so this is an artifact of the test, not of the mappings.
        local function typed(ft, pre, keys, col)
          vim.cmd "enew!"
          vim.bo.filetype = ft
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { pre })
          local enter_insert = "A"
          if col ~= nil then
            vim.api.nvim_win_set_cursor(0, { 1, col })
            enter_insert = "i"
          end
          vim.api.nvim_feedkeys(enter_insert .. termcodes(keys) .. termcodes "<Esc>", "tx", false)
          return vim.api.nvim_get_current_line()
        end

        local failures = 0
        local function check(label, got, want)
          if got ~= want then
            failures = failures + 1
            print(string.format("FAIL %s -> %q (expected %q)", label, got, want))
          end
        end

        -- Typing "<" where a generic parameter list, a turbofish, or the
        -- qualified path syntax `<Type as Trait>::Assoc` can start pairs it
        local angle_pairing_cases = {
          "Vec",
          "let x: HashMap",
          "fn longest",
          "impl",
          "let v = nums.iter().collect::",
          "Vec<Vec",
          "    return ",
          "    match ",
          "where ",
          "    let n = x as ",
          "foo(",
          "    ",
        }
        for _, pre in ipairs(angle_pairing_cases) do
          check(string.format('%q + "<"', pre), typed("rust", pre, "<"), pre .. "<>")
        end

        -- Typing "<" after a complete expression is a comparison or a shift,
        -- which must not pair. In the two cases with no space it is only the
        -- closing bracket that distinguishes the comparison from a generic.
        local angle_comparison_cases = {
          { "rust", "    if a " },
          { "rust", "    if a.b " },
          { "rust", "    while i " },
          { "rust", "    if 1 " },
          { "rust", '    if name == "a" ' },
          { "rust", "    if c == " .. quote .. "a" .. quote .. " " },
          { "rust", "    if f() " },
          { "rust", "    if arr[i] " },
          { "rust", "    if read()? " },
          { "rust", "    if f()" },
          { "rust", "    if arr[i]" },
          { "rust", "    let mask = 1 <" }, -- the second "<" of a shift
          -- "<" is not mapped outside of Rust and TypeScript
          { "lua", "if a " },
          { "lua", "local t = x" },
        }
        for _, case in ipairs(angle_comparison_cases) do
          local label = string.format('[%s] %q + "<"', case[1], case[2])
          check(label, typed(case[1], case[2], "<"), case[2] .. "<")
        end

        -- ">" types over the ">" of a pair instead of adding a second one
        check("type over >", typed("rust", "Vec<>", ">", 4), "Vec<>")

        -- <BS> in a "<>" pair deletes both characters
        check("<BS> in <> pair", typed("rust", "Vec<>", "<BS>", 4), "Vec")

        -- Typing "'" where a lifetime or a loop label can start does not pair
        local lifetime_cases = {
          "    let r: &",
          "fn longest<",
          "struct Foo<",
          "impl<" .. quote .. "a, ",
          "where T: ",
          "    fn f<T: Debug + ",
          "where " .. quote .. "a: ",
          "where ",
          "        break ",
          "        continue ",
        }
        for _, pre in ipairs(lifetime_cases) do
          check(string.format("%q + %q", pre, quote), typed("rust", pre, quote), pre .. quote)
        end

        -- Typing "'" where a character literal can start still pairs
        local char_literal_cases = {
          { "rust", "    let c = " },
          { "rust", "    if c == " },
          { "rust", "    matches!(c, " },
          { "rust", "    s.split(" },
          { "rust", "    let cs = vec![" },
          { "rust", "        " }, -- a match arm, `'a' => ...`
          -- The Rust mapping is buffer-local, so other filetypes keep pairing
          -- after characters that start a Rust lifetime
          { "lua", "local mask = x &" },
        }
        for _, case in ipairs(char_literal_cases) do
          local label = string.format("[%s] %q + %q", case[1], case[2], quote)
          check(label, typed(case[1], case[2], quote), case[2] .. quote_pair)
        end

        -- mini.pairs' default refusal to pair after a letter is preserved, which
        -- is what keeps an apostrophe in a comment from being paired
        check("after a letter", typed("rust", "    // don", quote), "    // don" .. quote)

        -- Typing the closing quote of a character literal types over it
        local literal = "    let c = " .. quote .. "a" .. quote
        check("type over " .. quote, typed("rust", literal, quote, #literal - 1), literal)

        -- <BS> in a pair of single quotes deletes both characters
        check("<BS> in " .. quote_pair .. " pair", typed("rust", quote_pair, "<BS>", 1), "")

        if failures > 0 then
          print(failures .. " failure(s)")
          os.exit(1)
        end
        print "all tests passed"
        os.exit(0)
      '';
    in
    {
      checks.neovim-rust-pairs =
        pkgs.runCommand "neovim-rust-pairs-test"
          {
            nativeBuildInputs = [ self'.packages.neovim ];
          }
          ''
            set -o pipefail
            # Neovim writes state (shada is off, but not everything is) under
            # $HOME, which does not exist in the build sandbox.
            export HOME="$(mktemp -d)"
            nvim -i NONE --headless -c 'luafile ${test-script}' -c 'qa!' 2>&1 | tee "$out"
          '';
    };
}
