-- TESTS/cli_flags_spec.lua -- scripts/rules.lua refuses a flag its command does not read: wrong usage, nothing done.

local script = vim.fn.fnamemodify(vim.api.nvim_get_runtime_file("lua/rules/contract.lua", false)[1], ":p:h:h:h")
  .. "/scripts/rules.lua"

---@param path string
---@param text string
local function write_raw(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

---@return string root, string source
local function fixture()
  local base = vim.fs.normalize(vim.fn.tempname())
  write_raw(base .. "/set/_rules/DEP/DEP-01.md", "---\nid: DEP-01\nseverity: critical\n---\n\nText.\n")
  write_raw(base .. "/shot.png", "\137PNG\r\n\26\n\0x")
  return base .. "/set", base .. "/shot.png"
end

---@param args string[]
---@return vim.SystemCompleted
local function run(args)
  local cmd = { vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", script }
  vim.list_extend(cmd, args)
  return vim.system(cmd, { text = true, env = { LIB_NVIM_DIR = vim.env.LIB_NVIM_DIR } }):wait(20000)
end

describe("scripts/rules.lua and a flag of another command", function()
  local function ready()
    if not vim.env.LIB_NVIM_DIR or vim.env.LIB_NVIM_DIR == "" then
      print("n/a  LIB_NVIM_DIR is not set: the script cannot find lib.nvim")
      return false
    end
    return true
  end

  it("does nothing for `attach --yes`", function()
    if not ready() then
      return
    end
    local root, source = fixture()
    local done = run({ "attach", "DEP-01", source, "--yes", "--ruleset=" .. root })
    assert.are.equal(2, done.code, done.stderr)
    assert.are.equal("", done.stdout)
    assert.is_truthy(done.stderr:find("--yes does not apply to `attach`", 1, true), done.stderr)
    assert.are.equal(0, vim.fn.isdirectory(root .. "/assets"))
  end)

  it("refuses them for every command", function()
    if not ready() then
      return
    end
    local root = fixture()
    for _, args in ipairs({
      { "call", "hello", "--yes" },
      { "call", "hello", "--family=DEP" },
      { "call", "hello", "--format=json" },
      { "list", "--format=json", "--yes" },
      { "list", "--format=json", "--params={}" },
      { "locate", "DEP-01", "--severity=critical" },
      { "locate", "DEP-01", "--yes" },
      { "intent", "-", "--limit=1" },
      { "attach", "DEP-01", "x.png", "--params={}" },
    }) do
      args[#args + 1] = "--ruleset=" .. root
      local done = run(args)
      local what = table.concat(args, " ")
      assert.are.equal(2, done.code, what .. "\n" .. done.stderr)
      assert.are.equal("", done.stdout, what)
      assert.is_truthy(done.stderr:find("does not apply to", 1, true), what)
    end
  end)

  it("takes the options that say where the rules are with every command", function()
    if not ready() then
      return
    end
    local root = fixture()
    local empty = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(empty, "p")
    local places = {
      "--ruleset=" .. root,
      "--gate=release=DEP",
      "--vault=" .. empty,
      "--project=" .. empty,
      "--trust=" .. root,
    }
    for _, args in ipairs({ { "call", "hello" }, { "list", "--format=json" }, { "locate", "DEP-01" } }) do
      vim.list_extend(args, places)
      local done = run(args)
      assert.are.equal(0, done.code, table.concat(args, " ") .. "\n" .. done.stderr .. done.stdout)
    end
  end)
end)
