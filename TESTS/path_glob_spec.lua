-- The globs of a waiver's `paths` are read by `lib.nvim.fs.path_glob` (its own spec holds the syntax). Held here: what
-- rules.nvim takes and matches with them, also where the `vim.glob` of Neovim 0.12 alone is off.
local waivers = require("rules.engine.waivers")

describe("the globs of a waiver's paths", function()
  it("takes a `-` behind a class", function()
    assert.is_nil(waivers.path_error("v[0-9]-*.md"))
    assert.is_true(waivers.path_matches({ "v[0-9]-*.md" }, "v1-a.md"))
    assert.is_false(waivers.path_matches({ "v[0-9]-*.md" }, "v1a.md"))
  end)

  it("finds a name with a second run of `*`", function()
    assert.is_true(waivers.path_matches({ "*b*b" }, "bbab"))
    assert.is_false(waivers.path_matches({ "*b*b" }, "ba"))
  end)

  it("matches a file or a folder above it", function()
    assert.is_true(waivers.path_matches({ "src/{a,b}" }, "src/b/c.lua"))
    assert.is_true(waivers.path_matches({ "docs/[!a]*" }, "docs/b.md"))
    assert.is_false(waivers.path_matches({ "docs/[!a]*" }, "docs/a.md"))
  end)

  it("refuses a broken glob", function()
    for _, glob in ipairs({ "[ab", "{a,b", "a**", "[z-a]" }) do
      assert.are.equal("a path is not a valid glob", waivers.path_error(glob), glob)
    end
  end)

  it("reads them with the module of lib.nvim", function()
    assert.is_not_nil(package.loaded["lib.nvim.fs.path_glob"])
    assert.is_false((pcall(require, "rules.engine.path_glob")))
  end)
end)
