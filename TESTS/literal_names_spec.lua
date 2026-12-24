-- TESTS/literal_names_spec.lua -- a folder whose real name is `$NAME`, with NAME set in the environment: it is that
-- folder, never the one the variable points at. What the user types or configures is still expanded, exactly once.
--
-- Every spec makes both folders, the literal one and the one of the value, and looks at the other one afterwards.
-- The working directory is changed with `vim.uv.chdir`: `nvim_set_current_dir` would expand the name itself.
---@diagnostic disable: need-check-nil
local catalog = require("rules.engine.catalog")
local config = require("rules.config")
local contract = require("rules.contract")
local gate = require("rules.engine.gate")
local loader = require("rules.engine.loader")
local migrate = require("rules.engine.migrate")
local ops = require("rules.ops")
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

  it("the write door: a rule is made in the ruleset of the project", function()
    write(literal .. "/.rules.json", '{"rulesets": ["rs"]}')
    write(other .. "/.rules.json", '{"rulesets": ["rs"]}')
    make_ruleset(literal .. "/rs")
    make_ruleset(other .. "/rs")
    local before = tree(other)
    vim.uv.chdir(literal)

    local doc, err = ops.run({ ops = { { op = "retire", id = "DEP-01", reason = "gone" } } }, contract.editor_opts())

    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/rs/_retired/DEP/DEP-01.md"))
    assert.is_false(exists(literal .. "/rs/_rules/DEP/DEP-01.md"))
  end)

  it("the write door: a waiver goes into the project", function()
    write(literal .. "/.rules.json", '{"rulesets": ["../rs"]}')
    make_ruleset(base .. "/rs")
    vim.uv.chdir(literal)

    local doc, err = ops.run({ ops = { { op = "waive", id = "DEP-01", reason = "later" } } }, contract.editor_opts())

    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.are.same({}, tree(other))
    assert.is_true(exists(literal .. "/.rules-waivers.json"))
  end)

  it("the vault: a ruleset is archived in the vault, not in the other one", function()
    for _, root in ipairs({ literal, other }) do
      make_ruleset(root .. "/rulesets/a")
      write(root .. "/rulesets/b/_rules/ERR/ERR-01.md", rule_text("ERR-01"))
    end
    local before = tree(other)
    vim.uv.chdir(literal)
    write(literal .. "/.rules.json", '{"vault": "."}')

    local doc, err = ops.run({ ops = { { op = "archive_ruleset", name = "b" } } }, contract.editor_opts())

    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/archive/rulesets/b/_rules/ERR/ERR-01.md"))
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

  it("gate: a finding about a changed file of the folder is kept", function()
    local changed = {}
    changed[literal .. "/a.lua"] = true
    local finding = { status = "fail", rule = { id = "DEP-01" }, findings = { { file = literal .. "/a.lua", line = 1 } } }
    local scoped = gate.scope_to_diff({ finding }, changed, literal)
    assert.are.equal("fail", scoped[1].status)
  end)

  it("gate: git's list of changed files names the files of the folder @spawn", function()
    local function git(...)
      local res = vim.system({ "git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-C", literal, ... }):wait()
      assert.are.equal(0, res.code, res.stderr)
    end
    git("init", "-q")
    write(literal .. "/a.lua", "a\n")
    git("add", ".")
    git("commit", "-q", "-m", "a")
    write(literal .. "/a.lua", "b\n")
    write(literal .. "/new.lua", "n\n")

    local changed, err = gate.diff_files(literal, "HEAD")

    assert.is_nil(err)
    local want = {}
    want[literal .. "/a.lua"], want[literal .. "/new.lua"] = true, true
    assert.are.same(want, changed)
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

  it("the vault: a new one is made in the folder, and looked at there", function()
    vim.uv.chdir(base)
    vim.env[INNER] = literal
    write(other .. "/rulesets/a/_rules/.gitkeep", "")
    write(literal .. "/rulesets/old/_rules/.gitkeep", "")
    local scaffold = require("rules.vault_scaffold")
    local target = assert(scaffold.check_target("$" .. INNER, "a"))
    local before = tree(other)
    local plan, perr = scaffold.plan(target)
    assert(plan, perr)
    assert.are.same({ "old" }, plan.rules_json.others)
    local made, err = scaffold.create(plan)
    assert(made, err)
    assert.are.same(before, tree(other))
    assert.is_true(exists(literal .. "/rulesets/a/_rules/.gitkeep"))
  end)

  it("the vault: a list that names a ruleset by a path is read against its own folder", function()
    write(literal .. "/rulesets/a/_rules/ERR/ERR-01.md", rule_text("ERR-01"))
    write(literal .. "/rulesets/b/_rules/DEP/DEP-01.md", rule_text("DEP-01"))
    write(literal .. "/.rules.json", '{"rulesets": ["rulesets/a", "rulesets/b"]}')
    vim.env.RULES_VAULT = "$" .. INNER
    vim.env[INNER] = literal
    vim.uv.chdir(base)

    local listing = assert(require("rules.vault_scaffold").plan({ root = literal, name = "a" })).rules_json.listing
    assert.are.equal("listed", listing)
    local doc, err = ops.run({ ops = { { op = "archive_ruleset", name = "b" } } }, contract.editor_opts())
    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.are.same({ rulesets = { "rulesets/a" } }, vim.json.decode(tree(literal)[".rules.json"]))
  end)

  it("an open buffer of a changed rule shows the text of its own file", function()
    write(literal .. "/.rules.json", '{"rulesets": ["rs"]}')
    make_ruleset(literal .. "/rs")
    make_ruleset(other .. "/rs")
    vim.uv.chdir(literal)
    local file = literal .. "/rs/_rules/DEP/DEP-01.md"
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)

    local res = require("rules.write").run({ { op = "set", id = "DEP-01", patch = { severity = "recommended" } } })

    assert.is_true(res.ok, vim.inspect(res))
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.is_truthy(text:find("severity: recommended", 1, true))
  end)

  it("a project below the working directory is found by its real name", function()
    vim.fn.mkdir(literal .. "/sub/.git", "p")
    local buf = vim.fn.bufadd(literal .. "/sub/a.lua")
    local found = require("rules.ui.project").of_buffer(buf, literal)
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.are.equal("sub", found)
  end)

  it("both folders configured: each is a ruleset of its own, and a write stays in the one it is about", function()
    make_ruleset(literal .. "/rs")
    write(other .. "/rs/_rules/DEP/DEP-01.md", rule_text("ERR-01"))
    write(base .. "/.rules.json", vim.json.encode({ rulesets = { "$" .. INNER .. "/rs", "val/rs" } }))
    vim.env[INNER] = literal
    vim.uv.chdir(base)
    local before = tree(other)

    local ids = {}
    for _, rule in ipairs(rules.load_rules()) do
      ids[#ids + 1] = rule.id
    end
    table.sort(ids)
    assert.are.same({ "DEP-01", "ERR-01" }, ids)
    assert.are.same({ literal .. "/rs", other .. "/rs" }, (contract.rulesets(contract.editor_opts())))

    local copts = contract.editor_opts()
    assert.are.equal(literal .. "/rs/_rules/DEP/DEP-01.md", assert(contract.locate("DEP-01", copts)).file)
    local entry = assert(contract.view(copts)).rules[1]
    assert.are.equal("$" .. NAME .. "/rs/_rules/DEP/DEP-01.md", entry.source)

    local mine = vim.fn.bufadd(literal .. "/rs/_rules/DEP/DEP-01.md")
    local foreign = vim.fn.bufadd(other .. "/rs/_rules/DEP/DEP-01.md")
    vim.fn.bufload(mine)
    vim.fn.bufload(foreign)
    vim.api.nvim_buf_set_lines(foreign, 0, 0, false, { "unsaved" })
    local set = require("rules.write").run({ { op = "set", id = "DEP-01", patch = { severity = "recommended" } } })
    assert.is_true(set.ok, vim.inspect(set))
    assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(mine, 0, -1, false), "\n"):find("recommended", 1, true))
    assert.are.equal("unsaved", vim.api.nvim_buf_get_lines(foreign, 0, 1, false)[1])
    assert.are.same({}, set.buffers.stale)
    assert.are.same({}, set.buffers.conflicts)
    vim.api.nvim_buf_delete(mine, { force = true })
    vim.api.nvim_buf_delete(foreign, { force = true })

    local doc, err = ops.run({ ops = { { op = "retire", id = "DEP-01", reason = "gone" } } }, contract.editor_opts())
    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.is_truthy((tree(literal)["rs/_retired/DEP/DEP-01.md"] or ""):find("was: _rules/DEP/DEP-01.md", 1, true))
    assert.are.same(before, tree(other))
    contract.clear_cache()
    local view = assert(contract.view(contract.editor_opts()))
    assert.are.equal("DEP-01", view.retired[1] and view.retired[1].id)
  end)

  it("a path that is shown or copied is the real one", function()
    assert.are.equal(literal .. "/a.md", require("rules.vault_ops").display_path(literal .. "/a.md"))
  end)

  it("a report names the folder that was checked", function()
    assert.are.equal(literal, require("rules.report.event").data("family", "DEP", literal, {}).root)
    local list = require("rules.report.work_list").build({}, { target = literal, scope = { kind = "family", family = "DEP" } })
    assert.are.equal(literal, list.target.path)
  end)

  it("a checked folder that is not the working directory is read with its own settings file", function()
    for dir, id in pairs({ [literal] = "DEP-01", [other] = "DEP-02" }) do
      write(dir .. "/app/.rules.json", '{"rulesets": ["rs"], "gates": {"release": ["DEP"]}}')
      write(dir .. "/app/rs/_rules/DEP/" .. id .. ".md", rule_text(id))
    end
    write(other .. "/app/.rules.json", '{"rulesets": ["rs"], "gates": {"other": ["DEP"]}}')
    ---@param results Rules.Result[]
    local function ids(results)
      return vim.tbl_map(function(result)
        return result.rule.id
      end, results)
    end
    vim.uv.chdir(base)

    for _, target in ipairs({ literal .. "/app", literal .. "/app/", "$" .. NAME .. "/app" }) do
      local _, _, swept, err = rules.check_family_json("DEP", target)
      assert.is_nil(err)
      assert.are.same({ "DEP-01" }, ids(swept), target)
      local _, _, gated, gate_err = rules.run_gate_json("release", target)
      assert.is_nil(gate_err)
      assert.are.same({ "DEP-01" }, ids(gated), target)
      assert.are.equal(literal .. "/app", settings.resolve({ project = target }).project.dir)
    end
  end)

  -- ── the other direction ─────────────────────────────────────────────────────────

  it("a configured path is expanded, and exactly once", function()
    -- the value of the variable is a folder whose own name holds the name of another variable
    local inner = base .. "/$" .. INNER
    local wrong = base .. "/inner"
    make_ruleset(inner .. "/rs")
    make_ruleset(wrong .. "/rs")
    vim.env[NAME], vim.env[INNER] = inner, "inner"
    local before = tree(wrong)
    config.setup({ rulesets = { "$" .. NAME .. "/rs" } })
    vim.uv.chdir(base)

    local _, errors, code = rules.catalog()
    assert.are.same({}, errors)
    assert.are.equal(0, code)
    assert.is_true(exists(inner .. "/rs/out/DOC.md"))

    local doc, err = ops.run({ ops = { { op = "retire", id = "DEP-01", reason = "gone" } } }, contract.editor_opts())
    assert(doc, vim.inspect(err))
    assert.is_true(doc.results[1].ok, vim.inspect(doc.results[1]))
    assert.is_true(exists(inner .. "/rs/_retired/DEP/DEP-01.md"))
    assert.are.same(before, tree(wrong))
  end)

  it("a typed project that is no folder as written is expanded, and exactly once", function()
    local inner = base .. "/$" .. INNER
    vim.fn.mkdir(inner, "p")
    vim.fn.mkdir(base .. "/inner", "p")
    vim.env[NAME], vim.env[INNER] = inner, "inner"
    vim.uv.chdir(other)
    assert.are.equal(inner, settings.resolve({ project = "$" .. NAME }).project.dir)
    local home = (vim.uv.os_homedir():gsub("\\", "/"))
    vim.fn.mkdir(other .. "/~", "p")
    assert.are.equal(home, settings.resolve({ project = "~" }).project.dir)
  end)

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

  it("a leading tilde of a configured path is the home folder", function()
    local home = (vim.uv.os_homedir():gsub("\\", "/"))
    config.setup({ rulesets = { "~/rules-nvim-literal-spec" }, vault = "~/rules-nvim-literal-spec-vault" })
    local res = settings.resolve({ project = base })
    assert.are.equal(home .. "/rules-nvim-literal-spec", res.entries[1].folder)
    assert.are.equal(home .. "/rules-nvim-literal-spec-vault", res.vault.root)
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

  it("a typed vault folder is expanded, and exactly once", function()
    local inner = base .. "/$" .. INNER
    vim.env[NAME], vim.env[INNER] = inner, "inner"
    local target, err = require("rules.vault_scaffold").check_target("$" .. NAME .. "/vault", "a")
    assert(target, err)
    assert.are.equal(inner .. "/vault", target.root)
  end)
end)
