-- rules.engine.path_glob: the matcher made for Neovim 0.11 gives the answers of 0.12's `vim.glob`, which are written
-- out here, so the table holds on both and on 0.12 for both ways.
local path_glob = require("rules.engine.path_glob")

-- glob, what it matches, what it does not
local CASES = {
  { "*.md", { "a.md", ".md" }, { "a/b.md", "a.mdx" } },
  { "**", { "a", "a/b" }, {} },
  { "docs/**", { "docs/a", "docs/a/b" }, { "docs", "doc/a" } },
  { "docs/**/*.md", { "docs/a.md", "docs/a/b.md" }, { "a.md", "docs/a.txt" } },
  { "a/**/b", { "a/b", "a/x/y/b" }, { "a/xb", "ab" } },
  { "lib?", { "libs" }, { "lib", "lib/", "libss" } },
  { "[ab].md", { "a.md", "b.md" }, { "c.md", "[ab].md" } },
  { "[a-cx]", { "a", "c", "x" }, { "d", "-" } },
  { "[-a]", { "-", "a" }, { "b" } },
  { "[!a-c]", { "d" }, { "b", "/" } },
  { "a[+-9]b", { "a5b" }, { "a/b" } },
  { "a[]", { "a[]" }, { "a" } },
  { "[^\\]", { "^", "\\" }, { "a" } },
  { "*.{lua,txt}", { "a.lua", "a.txt" }, { "a.md", "a.{lua,txt}" } },
  { "{a,{b,c}}", { "a", "b", "c" }, { "{b" } },
  { "x{a,}", { "x", "xa" }, { "a" } },
  { "{lua/**,docs}/a", { "lua/a", "lua/x/y/a", "docs/a" }, { "a", "docs/x/a", "docsa" } },
  { "{**,b}/a", { "a", "x/a", "b/a" }, { "xa" } },
  { "a\\*", { "a*" }, { "ab" } },
  { "a.b+c~$", { "a.b+c~$" }, { "axb+c~$", "a.bbc~$" } },
  { "Ab", { "Ab" }, { "ab" } },
}

local BROKEN = { "[ab", "ab]", "{a,b", "a}", "{a}", "{}", "a**", "**a", "a/***", "[z-a]", "a\\", "a//b" }
-- half of the braces is broken: refused where the glob is read here, `vim.glob` of 0.12 takes some of them
local HALF_BROKEN = { "{a*,b}*", "{a,[b}", "{,a}**" }

describe("rules.engine.path_glob", function()
  for _, name in ipairs({ "compile", "compile_own" }) do
    it(name .. " matches whole paths", function()
      for _, case in ipairs(CASES) do
        local matches = assert(path_glob[name](case[1]), case[1])
        for _, path in ipairs(case[2]) do
          assert.is_true(matches(path), case[1] .. " matches " .. path)
        end
        for _, path in ipairs(case[3]) do
          assert.is_false(matches(path), case[1] .. " does not match " .. path)
        end
      end
    end)

    it(name .. " answers nil for a broken glob", function()
      for _, glob in ipairs(BROKEN) do
        assert.is_nil(path_glob[name](glob), glob)
      end
    end)
  end

  it("compile_own refuses braces with one broken branch", function()
    for _, glob in ipairs(HALF_BROKEN) do
      assert.is_nil(path_glob.compile_own(glob), glob)
    end
  end)

  it("does not depend on 'cpoptions' and 'ignorecase', and leaves them", function()
    local cpo, ignorecase = vim.o.cpoptions, vim.o.ignorecase
    vim.o.cpoptions, vim.o.ignorecase = cpo .. "l", true
    local matches = path_glob.compile_own("[ab].md")
    local after = vim.o.cpoptions
    local small, big = matches and matches("a.md"), matches and matches("A.md")
    vim.o.cpoptions, vim.o.ignorecase = cpo, ignorecase
    assert.are.equal(cpo .. "l", after)
    assert.is_true(small)
    assert.is_false(big)
  end)

  it("a glob full of wildcards takes no time that grows out of hand", function()
    local matches = assert(path_glob.compile_own(("{*a,b}"):rep(33)))
    local from = vim.uv.hrtime()
    assert.is_false(matches(("a"):rep(200) .. "c"))
    assert.is_true((vim.uv.hrtime() - from) / 1e6 < 5000)
  end)
end)
