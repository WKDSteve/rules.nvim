-- A folder of a ruleset that the listing of its files would pass over is a load error, never a silent gap.

local loader = require("rules.engine.loader")

---@param path string
---@param lines string[]
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end

---@return string root  a ruleset of one rule in `_rules/AAA` and one in `_rules/BBB`
local function ruleset()
  local root = vim.fs.normalize(vim.fn.tempname())
  for _, family in ipairs({ "AAA", "BBB" }) do
    write(("%s/_rules/%s/%s-01.md"):format(root, family, family), {
      "---",
      "id: " .. family .. "-01",
      "severity: critical",
      "---",
      "",
      "Text.",
    })
  end
  return root
end

describe("a folder of a ruleset", function()
  for _, name in ipairs({ "_rules/BBB", "_retired", "_layouts" }) do
    it(("that is a link, as %s, is told"):format(name), function()
      local root = ruleset()
      local outside = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(outside, "p")
      vim.fn.delete(root .. "/" .. name, "rf")
      vim.fn.mkdir(vim.fs.dirname(root .. "/" .. name), "p")
      if vim.uv.fs_symlink(outside, root .. "/" .. name, { dir = true, junction = true }) ~= true then
        print("n/a  no link can be made on this machine")
        return
      end
      local _, errors = loader.load({ root }, { resolved = true })
      assert.are.equal(1, #errors)
      assert.is_truthy(errors[1]:find(name .. ": a linked folder is not read", 1, true))
    end)
  end

  it("that is a link elsewhere in the ruleset is nobody's business", function()
    local root = ruleset()
    local outside = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(outside, "p")
    if vim.uv.fs_symlink(outside, root .. "/assets", { dir = true, junction = true }) ~= true then
      print("n/a  no link can be made on this machine")
      return
    end
    local _, errors = loader.load({ root }, { resolved = true })
    assert.are.same({}, errors)
  end)

  it("that cannot be read is told", function()
    local root = ruleset()
    local dir = root .. "/_rules/BBB"
    vim.uv.fs_chmod(dir, 0)
    if vim.uv.fs_scandir(dir) then
      vim.uv.fs_chmod(dir, tonumber("755", 8))
      print("n/a  this system or user reads a folder without permissions")
      return
    end
    local ok, rules, errors = pcall(loader.load, { root }, { resolved = true })
    vim.uv.fs_chmod(dir, tonumber("755", 8))
    assert.is_true(ok)
    assert.are.equal(1, #rules)
    assert.are.equal(1, #errors)
    assert.matches("_rules/BBB: the folder could not be read", errors[1])
  end)
end)
