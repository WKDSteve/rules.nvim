-- TESTS/literal_names_spec.lua -- a folder whose real name is `$NAME`, with NAME set in the environment: it is that
-- folder, never the one the variable points at. What the user types or configures is still expanded, exactly once.
--
-- Every spec makes both folders, the literal one and the one of the value, and looks at the other one afterwards.
-- The working directory is changed with `vim.uv.chdir`: `nvim_set_current_dir` would expand the name itself.
---@diagnostic disable: need-check-nil
local catalog = require("rules.engine.catalog")
local config = require("rules.config")
local contract = require("rules.contract")
local loader = require("rules.engine.loader")
local migrate = require("rules.engine.migrate")
local rules = require("rules")
local settings = require("rules.settings")

local NAME = "RULES_NVIM_LITERAL_SPEC"
local INNER = "RULES_NVIM_LITERAL_SPEC_INNER"
local SAVED = { "RULES_VAULT", "RULES_PROJECT", "RULES_RULESETS", "RULES_TRUST" }

---@param path string
---@param text string
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

---Every file and folder below `root` with its content. `vim.fs.dir` would expand the name.
---@param root string
---@return table<string, string>
local function tree(root)
  local out = {}
  local function walk(dir, rel)
    for name, kind in
      function(handle)
        return vim.uv.fs_scandir_next(handle)
      end,
      assert(vim.uv.fs_scandir(dir))
    do
      if kind == "directory" then
        out[rel .. name] = "<folder>"
        walk(dir .. "/" .. name, rel .. name .. "/")
      else
        local f = assert(io.open(dir .. "/" .. name, "rb"))
        out[rel .. name] = f:read("*a")
        f:close()
      end
    end
  end
  walk(root, "")
  return out
end

---@param id string
---@return string
local function rule_text(id)
  return ("---\nid: %s\nseverity: critical\n---\n\n#### `%s` — Pin it\n\nPin it.\n"):format(id, id)
end

local MIGRATED = "# Doc\n\n## S\n\n#### `DEP-01` — Pin it\n\n```rule\n"
  .. 'id = "DEP-01",\nseverity = "critical",\n```\n\nText.\n'

local LAYOUT = "---\nkind: layout\noutput: out/DOC.md\nfolder: out\n---\n# Doc\n\n{{rule DEP-01}}\n"

---A ruleset with one rule, one layout and a generated document that no layout makes any more.
---@param root string
---@return string stale
local function make_ruleset(root)
  write(root .. "/_rules/DEP/DEP-01.md", rule_text("DEP-01"))
  write(root .. "/_layouts/DOC.md", LAYOUT)
  local stale = root .. "/out/OLD.md"
  write(stale, catalog.header("_layouts/OLD.md") .. "\n\n# Old\n")
  return stale
end

---@param path string
---@return boolean
local function exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

describe("a folder that is really called $NAME", function()
  local base, literal, other, cwd, saved

  before_each(function()
    base = assert(vim.uv.fs_realpath((function()
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      return dir
    end)())):gsub("\\", "/")
    literal, other = base .. "/$" .. NAME, base .. "/val"
    vim.fn.mkdir(literal, "p")
    vim.fn.mkdir(other, "p")
    saved = {}
    for _, name in ipairs(SAVED) do
      saved[name] = vim.env[name]
      vim.env[name] = nil
    end
    vim.env[NAME] = "val"
    cwd = assert(vim.uv.cwd())
    config.setup({})
    contract.clear_cache()
  end)

  after_each(function()
    vim.uv.chdir(cwd)
    vim.env[NAME], vim.env[INNER] = nil, nil
    for _, name in ipairs(SAVED) do
      vim.env[name] = saved[name]
    end
    config.setup({})
    contract.clear_cache()
  end)

  it("catalog: builds and removes in the ruleset of the working directory, not in the other one", function()
    write(literal .. "/.rules.json", '{"rulesets": ["rs"]}')
    write(other .. "/.rules.json", '{"rulesets": ["rs"]}')
    local stale = make_ruleset(literal .. "/rs")
    make_ruleset(other .. "/rs")
    local before = tree(other)
    vim.uv.chdir(literal)

    local _, errors, code = rules.catalog()

    assert.are.same({}, errors)
    assert.are.equal(0, code)
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/rs/out/DOC.md"))
    assert.is_false(exists(stale))
  end)

  it("catalog: a ruleset that is missing in the project is not looked for in the other one", function()
    write(literal .. "/.rules.json", '{"rulesets": ["rs"]}')
    make_ruleset(other .. "/rs")
    local before = tree(other)
    vim.uv.chdir(literal)

    local _, errors, code = rules.catalog()

    assert.are.equal(1, code)
    assert.is_truthy(errors[1]:find("is not a folder", 1, true))
    assert.are.same(before, tree(other))
  end)

  it("catalog: a ruleset of the vault is built in the vault", function()
    make_ruleset(literal .. "/rulesets/a")
    make_ruleset(other .. "/rulesets/a")
    local before = tree(other)
    vim.uv.chdir(literal)
    write(literal .. "/.rules.json", '{"vault": "."}')

    local _, errors, code = rules.catalog("@vault/a")

    assert.are.same({}, errors)
    assert.are.equal(0, code)
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/rulesets/a/out/DOC.md"))
  end)

  it("catalog.build takes a finished path as it is", function()
    make_ruleset(literal)
    local stale = make_ruleset(other)
    local before = tree(other)

    local results, errors = catalog.build(literal, { resolved = true })

    assert.are.same({}, errors)
    assert.are.equal("written", results[1].status)
    assert.are.same(before, tree(other))
    assert.is_true(exists(stale))
    assert.is_false(exists(literal .. "/out/OLD.md"))
  end)

  it("migrate: converts the documents of the folder it was given", function()
    write(literal .. "/DOC.md", MIGRATED)
    write(other .. "/DOC.md", MIGRATED)
    local before = tree(other)

    local report = migrate.run(literal, { write = true, resolved = true })

    assert.are.same({}, report.problems)
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/_rules/DEP/DEP-01.md"))
  end)

  it("migrate: the folder for the layouts is the name that was given (it stands in the generated documents)", function()
    write(literal .. "/DOC.md", MIGRATED)
    local report = migrate.run(literal, { write = true, resolved = true, layouts_dir = "$" .. NAME .. "/l" })
    assert.are.same({}, report.problems)
    assert.is_true(exists(literal .. "/$" .. NAME .. "/l/DOC.md"))
    assert.are.same({}, tree(other))
  end)

  it("the vault: its rulesets are those of its own folder", function()
    make_ruleset(literal .. "/rulesets/mine")
    make_ruleset(other .. "/rulesets/foreign")
    vim.uv.chdir(literal)
    write(literal .. "/.rules.json", '{"vault": "."}')

    local ctx, _, message = require("rules.vault_ops").context()

    assert(ctx, message)
    assert.are.equal(literal, ctx.root)
    assert.are.same({ { name = "mine", dir = literal .. "/rulesets/mine" } }, ctx.rulesets)
    local view = assert(require("rules.vault_ops").view(ctx))
    assert.are.equal(literal .. "/rulesets/mine/_rules/DEP/DEP-01.md", view.abs["DEP-01"])
  end)

  it("trust: a ruleset in the folder is not trusted because the other one is", function()
    write(literal .. "/.rules.json", '{"rulesets": ["rs"]}')
    make_ruleset(literal .. "/rs")
    make_ruleset(other .. "/rs")
    config.setup({ trust = { other } })
    vim.uv.chdir(literal)

    local res = settings.resolve({ project = vim.fn.getcwd() })

    assert.are.equal(literal .. "/rs", res.entries[1].folder)
    assert.is_false(res.entries[1].trusted)
    assert.is_false(settings.trust_check(res)(literal .. "/rs/_rules/DEP/DEP-01.md"))
  end)

  it("scripts/ruleset.lua works on the ruleset of its project @spawn", function()
    for _, root in ipairs({ literal, other }) do
      make_ruleset(root .. "/rs")
      write(root .. "/.rules.json", '{"rulesets": ["rs"]}')
    end
    local before = tree(other)
    local plugin = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
    plugin = vim.fn.fnamemodify(plugin, ":p"):gsub("/$", "")
    local function run(...)
      local cmd = { vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-l", plugin .. "/scripts/ruleset.lua", ... }
      return vim.system(cmd, { cwd = base, text = true, env = { [NAME] = "val" } }):wait(20000)
    end
    -- the value the project is typed with leads to the literal folder, and is expanded once
    vim.env[INNER] = "$" .. NAME
    local res = run("catalog", "--project=$" .. INNER)
    assert.are.equal(0, res.code, (res.stdout or "") .. (res.stderr or ""))
    assert.is_true(exists(literal .. "/rs/out/DOC.md"))
    assert.are.same(before, tree(other))
    write(literal .. "/m/DOC.md", MIGRATED)
    write(other .. "/m/DOC.md", MIGRATED)
    before = tree(other)
    res = run("migrate", "$" .. INNER .. "/m", "--write")
    assert.are.equal(0, res.code, (res.stdout or "") .. (res.stderr or ""))
    assert.is_true(exists(literal .. "/m/_rules/DEP/DEP-01.md"))
    assert.are.same(before, tree(other))
    -- the other ruleset does not load: a check that read it would fail
    write(other .. "/rs/_rules/DEP/DEP-02.md", "")
    before = tree(other)
    res = run("check", "--project=$" .. INNER, "--strict-gaps")
    assert.are.equal(0, res.code, (res.stdout or "") .. (res.stderr or ""))
    assert.are.same(before, tree(other))
  end)

  it("a path that is shown or copied is the real one", function()
    assert.are.equal(literal .. "/a.md", require("rules.vault_ops").display_path(literal .. "/a.md"))
  end)

  -- ── the other direction ─────────────────────────────────────────────────────────

  it("a configured vault is expanded, and exactly once", function()
    local inner = base .. "/$" .. INNER
    make_ruleset(inner .. "/rulesets/a")
    make_ruleset(base .. "/inner/rulesets/b")
    vim.env[NAME], vim.env[INNER] = inner, "inner"
    config.setup({ vault = "$" .. NAME })
    vim.uv.chdir(base)

    local ctx, _, message = require("rules.vault_ops").context()

    assert(ctx, message)
    assert.are.equal(inner, ctx.root)
    assert.are.same({ { name = "a", dir = inner .. "/rulesets/a" } }, ctx.rulesets)
  end)

  it("the engine still expands a path that is not said to be finished", function()
    make_ruleset(other)
    vim.env[NAME] = other
    local loaded, errors = loader.load({ "$" .. NAME })
    assert.are.same({}, errors)
    assert.are.equal(1, #loaded)
    local results = catalog.build("$" .. NAME)
    assert.are.equal(other .. "/out/DOC.md", results[1].output)
    assert.are.equal("written", results[1].status)
  end)
end)
