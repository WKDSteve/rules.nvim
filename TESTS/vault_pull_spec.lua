-- TESTS/vault_pull_spec.lua -- `rules.vault_pull`: a plugin's public ruleset into the vault, only what is missing.
---@diagnostic disable: need-check-nil
local pull = require("rules.vault_pull")
local no_toast = dofile(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))) .. "/helpers/no_toast.lua")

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

describe("vault pull", function()
  local plugin, vault

  ---@param manifest string|nil
  local function offer(manifest)
    write(plugin .. "/rules/ruleset.json", manifest or '{"public":true,"name":"demo"}')
    write(plugin .. "/rules/_rules/DEM/DEM-01.md", "one\n")
    write(plugin .. "/rules/README.md", "read\n")
  end

  before_each(function()
    local base = vim.fs.normalize(vim.fn.tempname())
    plugin, vault = base .. "/demo.nvim", base .. "/vault"
    vim.fn.mkdir(vault .. "/rulesets", "p")
  end)

  it("takes only what says it is public, under a usable name", function()
    assert.is_nil(pull.source(plugin))
    offer('{"name":"demo"}')
    local source, err = pull.source(plugin)
    assert.is_nil(source)
    assert.truthy(err:find('"public": true', 1, true))
    offer('{"public":true,"name":"../out"}')
    assert.is_nil(pull.source(plugin))
    offer("[1")
    assert.is_nil(pull.source(plugin))
    offer()
    assert.are.same({ plugin = "demo.nvim", dir = plugin .. "/rules", name = "demo" }, pull.source(plugin))
  end)

  it("makes the missing files, and never writes over one", function()
    offer()
    local plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.equal(2, plan.new)
    assert.are.equal(0, plan.differs)
    assert.is_false(plan.runs_lua)
    assert.is_nil(read(vault .. "/rulesets/demo/README.md"), "a plan writes nothing")
    assert.are.same({ "README.md", "_rules/DEM/DEM-01.md" }, pull.apply(plan))
    assert.are.equal("one\n", read(vault .. "/rulesets/demo/_rules/DEM/DEM-01.md"))
    assert.is_nil(read(vault .. "/rulesets/demo/ruleset.json"), "the manifest stays with the plugin")

    write(vault .. "/rulesets/demo/_rules/DEM/DEM-01.md", "mine\n")
    write(plugin .. "/rules/_rules/DEM/DEM-02.md", "```lua\n-- lua_predicate\n```\n")
    plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.equal(1, plan.new)
    assert.are.equal(1, plan.differs)
    assert.is_true(plan.runs_lua)
    local diff = table.concat(pull.diff_lines(plan), "\n")
    assert.truthy(diff:find("-mine", 1, true))
    assert.truthy(diff:find("+one", 1, true))
    assert.are.same({ "_rules/DEM/DEM-02.md" }, pull.apply(plan))
    assert.are.equal("mine\n", read(vault .. "/rulesets/demo/_rules/DEM/DEM-01.md"))
  end)

  it("takes no dot file, and names only so many in the plan", function()
    offer()
    write(plugin .. "/rules/.git/config", "x\n")
    write(plugin .. "/rules/.pulled.json", "x\n")
    for i = 1, 40 do
      write(("%s/rules/_rules/DEM/DEM-%02d.md"):format(plugin, i), "r\n")
    end
    local plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.equal(41, plan.new)
    local lines = pull.describe(plan)
    assert.are.equal("  ... and 11 more", lines[#lines])
  end)

  it("takes other line ends for the same text", function()
    offer()
    assert(pull.apply(assert(pull.plan(pull.source(plugin), vault))))
    write(vault .. "/rulesets/demo/README.md", "read\r\n")
    local plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.equal(0, plan.new + plan.differs)
  end)

  it("leaves a ruleset alone that it did not make", function()
    offer()
    write(vault .. "/rulesets/demo/own.md", "my rules\n")
    local plan, err = pull.plan(pull.source(plugin), vault)
    assert.is_nil(plan)
    assert.truthy(err:find("left alone", 1, true))

    -- also one another plugin made
    write(vault .. "/rulesets/demo/" .. pull.MARKER, '{"plugin":"other.nvim"}')
    assert.is_nil((pull.plan(pull.source(plugin), vault)))
  end)

  it("does not take a rule whose id the vault has in another ruleset, also a retired one", function()
    offer()
    local function rule(id)
      return ("---\nid: %s\nseverity: recommended\n---\n\n# `%s` — one\n\nText.\n"):format(id, id)
    end
    for _, id in ipairs({ "DEM-01", "DEM-02", "DEM-03" }) do
      write(("%s/rules/_rules/DEM/%s.md"):format(plugin, id), rule(id))
    end
    write(vault .. "/rulesets/arbeit/_rules/DEM/DEM-01.md", rule("DEM-01"))
    write(vault .. "/rulesets/alt/_retired/DEM-02.md", rule("DEM-02"))
    local plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.equal(2, plan.taken)
    local said = table.concat(pull.describe(plan), "\n")
    assert.truthy(said:find("DEM-01 is in 'arbeit' already", 1, true), said)
    assert.truthy(said:find("DEM-02 is in 'alt' already", 1, true), said)
    assert.are.same({ "README.md", "_rules/DEM/DEM-03.md" }, pull.apply(plan))

    -- its own files are no clash the next time
    plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.same({ 0, 0, 2 }, { plan.new, plan.differs, plan.taken })

    -- a rule the plugin moved would be there twice
    write(plugin .. "/rules/_retired/DEM-03.md", rule("DEM-03"))
    plan = assert(pull.plan(pull.source(plugin), vault))
    assert.are.same({ 0, 3 }, { plan.new, plan.taken })
  end)

  it("finds the offers of the plugins on the runtimepath", function()
    offer()
    vim.opt.rtp:append(plugin)
    local names = vim.tbl_map(function(s)
      return s.plugin
    end, pull.sources())
    vim.opt.rtp:remove(plugin)
    assert.is_true(vim.tbl_contains(names, "demo.nvim"))
  end)
end)

describe(":RulesVault pull", function()
  it("asks nothing with --yes, makes what is missing and shows where the vault differs", function()
    local base = vim.fs.normalize(vim.fn.tempname())
    local plugin, vault = base .. "/demo.nvim", base .. "/vault"
    write(plugin .. "/rules/ruleset.json", '{"public":true,"name":"demo"}')
    write(plugin .. "/rules/a.md", "a\n")
    vim.fn.mkdir(vault .. "/rulesets", "p")
    local cmd = require("rules.ui.vault_cmd")
    local before, notify, shown = vim.env.RULES_VAULT, vim.notify, nil
    vim.env.RULES_VAULT = vault
    local said = ""
    vim.notify = function(text)
      said = said .. tostring(text) .. "\n"
    end
    no_toast.block()
    cmd.show = function(lines)
      shown = lines
    end
    local function run()
      cmd.pull({ args = { plugin = plugin }, flags = { yes = true }, rest = {} })
    end
    local ok, err = pcall(function()
      run()
      assert.are.equal("a\n", read(vault .. "/rulesets/demo/a.md"))
      assert.is_nil(shown)
      assert.is_nil(said:find("leaves it out", 1, true), said)
      write(vault .. "/rulesets/demo/a.md", "mine\n")
      run()
      assert.are.equal("mine\n", read(vault .. "/rulesets/demo/a.md"))
      assert.is_true(vim.tbl_contains(assert(shown), "-mine"))

      -- a list in the vault's own settings leaves the new folder out
      write(vault .. "/rulesets/own/b.md", "b\n")
      write(vault .. "/.rules.json", '{"rulesets":["rulesets/own"]}')
      write(plugin .. "/rules/c.md", "c\n")
      require("rules.settings").reset()
      said = ""
      run()
      assert.are.equal("c\n", read(vault .. "/rulesets/demo/c.md"))
      assert.truthy(said:find('add "rulesets/demo"', 1, true), said)
    end)
    no_toast.restore()
    vim.env.RULES_VAULT, vim.notify, cmd.show = before, notify, nil
    assert(ok, err)
  end)
end)
