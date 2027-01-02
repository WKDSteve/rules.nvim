-- TESTS/pull_ops_spec.lua -- `pulls` and `pull_ruleset`: a plugin's public ruleset for a client without an editor.
---@diagnostic disable: need-check-nil
local api = require("rules.api")
local pull_ops = require("rules.pull_ops")

---@param path string
---@param text string
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

---@param path string
---@return string|nil
local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return text
end

---@param id string
---@return string
local function rule(id)
  return ("---\nid: %s\nseverity: recommended\n---\n\n# `%s` — one\n\nText.\n"):format(id, id)
end

describe("pull on the contract", function()
  local base, vault, plugin, beside

  before_each(function()
    base = vim.fs.normalize(vim.fn.tempname())
    vault, plugin = base .. "/vault", base .. "/plugins/demo.nvim"
    write(vault .. "/rulesets/own/_rules/OWN/OWN-01.md", rule("OWN-01"))
    write(plugin .. "/rules/ruleset.json", '{"public":true,"name":"demo"}')
    write(plugin .. "/rules/_rules/DEM/DEM-01.md", rule("DEM-01"))
    write(plugin .. "/rules/_rules/OWN/OWN-01.md", rule("OWN-01"))
    beside = pull_ops.beside
    pull_ops.beside = function()
      return base .. "/plugins"
    end
  end)

  after_each(function()
    pull_ops.beside = beside
  end)

  ---@return table opts
  local function opts()
    return { vault = vault, rulesets = { vault .. "/rulesets/own" } }
  end

  ---@return table entry
  ---@return string text
  local function offered()
    local text, code = api.call("pulls", nil, opts())
    assert.is_nil(code, text)
    local doc = vim.json.decode(text)
    for _, item in ipairs(doc.items) do
      if item.plugin == "demo.nvim" then
        return item, text
      end
    end
    error("demo.nvim is not offered: " .. text)
  end

  ---@param op table
  ---@param dry? boolean
  ---@return table entry
  local function send(op, dry)
    op.op = "pull_ruleset"
    local request = vim.json.encode({ ops = { op }, dry_run = dry })
    local text = api.call("ops", request, opts())
    local doc = vim.json.decode(text)
    assert.is_not_nil(doc.results, text)
    return doc.results[1]
  end

  it("finds the folders beside the engine's own", function()
    local here = vim.fs.normalize(debug.getinfo(pull_ops.document, "S").source:sub(2))
    assert.are.equal(here:match("^(.*)/[^/]+/lua/rules/pull_ops%.lua$"), beside())
  end)

  it("offers nothing of a hidden folder beside the engine", function()
    write(base .. "/plugins/.tmp-copy/rules/ruleset.json", '{"public":true,"name":"copy"}')
    for _, source in ipairs(pull_ops.sources()) do
      assert.are_not.equal(".tmp-copy", source.plugin)
    end
  end)

  it("shows the plan without writing and without a path of this machine", function()
    write(plugin .. "/rules/_rules/DEM/DEM-02.md", rule("DEM-02") .. "\nlua_predicate\n")
    local entry, text = offered()
    assert.are.equal("demo", entry.ruleset)
    assert.are.same({ 2, 0, 1 }, { entry.new, entry.differs, entry.taken })
    assert.is_true(entry.runs_lua)
    assert.is_true(entry.listed)
    local taken = vim.tbl_filter(function(file)
      return file.state == "taken"
    end, entry.files)
    assert.truthy(taken[1].why:find("OWN-01", 1, true))
    assert.is_nil(text:find(base, 1, true))
    assert.is_nil(vim.uv.fs_stat(vault .. "/rulesets/demo"))
  end)

  it("makes the files of the plan that was read, and of no other", function()
    local entry = offered()
    local dry = send({ plugin = "demo.nvim", if_match = entry.token }, true)
    assert.are.equal("would_pull", dry.outcome)
    assert.is_nil(vim.uv.fs_stat(vault .. "/rulesets/demo"))

    write(plugin .. "/rules/_rules/DEM/DEM-03.md", rule("DEM-03"))
    local stale = send({ plugin = "demo.nvim", if_match = entry.token })
    assert.are.equal("conflict", stale.error.code)
    assert.is_nil(vim.uv.fs_stat(vault .. "/rulesets/demo"))

    local done = send({ plugin = "demo.nvim", if_match = offered().token })
    assert.are.equal("pulled", done.outcome)
    assert.are.same({ op = "archive_ruleset", name = "demo" }, done.inverse)
    assert.are.equal(rule("DEM-03"), read(vault .. "/rulesets/demo/_rules/DEM/DEM-03.md"))
    assert.is_nil(read(vault .. "/rulesets/demo/_rules/OWN/OWN-01.md"))
  end)

  it("never writes over a file, and carries the difference", function()
    assert.are.equal("pulled", send({ plugin = "demo.nvim", if_match = offered().token }).outcome)
    write(vault .. "/rulesets/demo/_rules/DEM/DEM-01.md", "mine\n")
    local entry = offered()
    assert.are.same({ 0, 1 }, { entry.new, entry.differs })
    local diff = vim.tbl_filter(function(file)
      return file.state == "differs"
    end, entry.files)[1].diff
    assert.truthy(diff:find("-mine", 1, true))
    assert.are.equal("unchanged", send({ plugin = "demo.nvim", if_match = entry.token }).outcome)
    assert.are.equal("mine\n", read(vault .. "/rulesets/demo/_rules/DEM/DEM-01.md"))
  end)

  it("says when the vault's list leaves the set out, and why a folder of the vault's own is blocked", function()
    write(vault .. "/.rules.json", '{"rulesets":["rulesets/own"]}')
    assert.is_false(offered().listed)
    write(vault .. "/rulesets/demo/_rules/MIN/MIN-01.md", rule("MIN-01"))
    local entry, text = offered()
    assert.truthy(entry.blocked:find("<vault>", 1, true))
    assert.is_nil(entry.token)
    assert.is_nil(text:find(base, 1, true))
    assert.are.equal("conflict", send({ plugin = "demo.nvim", if_match = "x" }).error.code)
  end)

  it("takes a name and never a path", function()
    assert.are.equal("not_found", send({ plugin = plugin, if_match = "x" }).error.code)
    assert.are.equal("invalid_argument", send({ plugin = "demo.nvim" }).error.code)
    assert.are.equal("invalid_argument", send({ if_match = "x" }).error.code)
  end)
end)
