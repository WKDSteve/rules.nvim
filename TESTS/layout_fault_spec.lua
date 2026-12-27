-- A layout that is damaged (an unclosed frontmatter, a merge left in it) is told and leaves every document as it is.

local catalog = require("rules.engine.catalog")
local loader = require("rules.engine.loader")

---@param path string
---@param lines string[]
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end

---A ruleset of two families, each with a layout into `gen/`, built once.
---@return string root
local function ruleset()
  local root = vim.fs.normalize(vim.fn.tempname())
  for _, family in ipairs({ "AAA", "BBB" }) do
    local id = family .. "-01"
    write(
      ("%s/_rules/%s/%s.md"):format(root, family, id),
      { "---", "id: " .. id, "severity: critical", "---", "", "## `" .. id .. "` — Title", "", "Text." }
    )
    write(("%s/_layouts/%s.md"):format(root, family:lower()), {
      "---",
      "kind: layout",
      "output: gen/" .. family .. ".md",
      "folder: gen",
      "---",
      "# T",
      "",
      "{{family " .. family .. "}}",
    })
  end
  catalog.build(root, { resolved = true })
  assert.are.equal(1, vim.fn.filereadable(root .. "/gen/BBB.md"))
  return root
end

---The layout of BBB is replaced by `lines`: the load and the build fail and `gen/` keeps what it had.
---@param lines string[]
local function refused(lines)
  local root = ruleset()
  local before = vim.fn.readfile(root .. "/gen/BBB.md")
  write(root .. "/_layouts/bbb.md", lines)

  local _, errors = loader.load({ root }, { resolved = true })
  assert.are.equal(1, #errors)
  assert.matches("_layouts/bbb%.md:%d+: ", errors[1])

  local results = catalog.build(root, { resolved = true })
  local failed = false
  for _, result in ipairs(results) do
    failed = failed or #result.problems > 0
    assert.are_not.equal("written", result.status)
    assert.are_not.equal("removed", result.status)
  end
  assert.is_true(failed)
  assert.are.same(before, vim.fn.readfile(root .. "/gen/BBB.md"))
  assert.are.equal(2, #vim.fn.readdir(root .. "/gen"))
end

describe("a damaged layout", function()
  it("is told when its frontmatter is not closed", function()
    refused({ "---", "kind: layout", "output: gen/BBB.md", "folder: gen", "# T", "", "{{family BBB}}" })
  end)

  it("is told when a merge left its markers in the frontmatter", function()
    refused({
      "---",
      "kind: layout",
      "<<<<<<< ours",
      "output: gen/BBB.md",
      "=======",
      "output: gen/CCC.md",
      ">>>>>>> theirs",
      "folder: gen",
      "---",
      "{{family BBB}}",
    })
  end)

  it("is told when the conflict starts in front of the frontmatter", function()
    refused({ "<<<<<<< ours", "---", "kind: layout", "output: gen/BBB.md", "=======", "---", ">>>>>>> theirs" })
  end)

  it("is told when a merge left its markers in its text", function()
    refused({
      "---",
      "kind: layout",
      "output: gen/BBB.md",
      "folder: gen",
      "---",
      "<<<<<<< ours",
      "{{family BBB}}",
      "=======",
      "# other",
      ">>>>>>> theirs",
    })
  end)

  it("may show a marker in fenced code", function()
    local root = ruleset()
    write(
      root .. "/_layouts/bbb.md",
      { "---", "kind: layout", "output: gen/BBB.md", "folder: gen", "---", "```", "<<<<<<< ours", "```", "{{family BBB}}" }
    )
    local _, errors = loader.load({ root }, { resolved = true })
    assert.are.same({}, errors)
  end)

  it("is not what a document with a thematic break and prose is", function()
    local root = ruleset()
    write(root .. "/notes.md", { "---", "", "A layout says", "kind: layout" })
    local _, errors = loader.load({ root }, { resolved = true })
    assert.are.same({}, errors)
  end)
end)
