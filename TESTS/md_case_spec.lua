-- TESTS/md_case_spec.lua -- the extension of a Markdown file counts in any case: `X.MD` is read like `x.md` wherever a
-- ruleset or the views are read, and no command overwrites or removes it as a side effect.
---@diagnostic disable: need-check-nil
local api = require("rules.api")
local catalog = require("rules.engine.catalog")
local contract = require("rules.contract")
local loader = require("rules.engine.loader")
local migrate = require("rules.engine.migrate")
local ops = require("rules.ops")

---@param path string
---@param text string
local function write_raw(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

---@param path string
---@return string|nil
local function read_raw(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return text
end

---The names in a folder as the file system spells them.
---@param dir string
---@return string[]
local function names(dir)
  local out = {}
  for name in vim.fs.dir(dir) do
    out[#out + 1] = name
  end
  table.sort(out)
  return out
end

---@return string
local function tmp_dir()
  local path = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(path, "p")
  return path
end

---Whether `a.md` and `a.MD` are two files here (not on Windows or a default macOS volume).
---@return boolean
local function case_sensitive()
  local dir = tmp_dir()
  write_raw(dir .. "/a.md", "x")
  return vim.uv.fs_stat(dir .. "/a.MD") == nil
end

---@param id string
---@param title? string
---@return string
local function rule(id, title)
  return table.concat({
    "---",
    "id: " .. id,
    "severity: critical",
    "family: " .. id:match("^(%a+)%-"),
    "---",
    "",
    "#### `" .. id .. "` — " .. (title or ("title of " .. id)),
    "",
    "Text of " .. id .. ".",
    "",
    "---",
    "",
  }, "\n")
end

---@param output string
---@param tokens string[]
---@param folder? string
---@return string
local function layout(output, tokens, folder)
  local front = { "---", "kind: layout", "output: " .. output }
  if folder then
    front[#front + 1] = "folder: " .. folder
  end
  front[#front + 1] = "---"
  vim.list_extend(front, tokens)
  return table.concat(front, "\n") .. "\n"
end

---@param opts table
---@param op table
---@return table entry
local function one(opts, op)
  local result, err = ops.run({ ops = { op } }, opts)
  assert(result, vim.inspect(err))
  return result.results[1]
end

---@param rules Rules.Rule[]
---@return string[]
local function ids(rules)
  local out = {}
  for _, r in ipairs(rules) do
    out[#out + 1] = r.id
  end
  table.sort(out)
  return out
end

describe("a Markdown file with an upper-case extension: the loader", function()
  it("reads it once, in a folder, as a single file and as a retired rule", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    write_raw(root .. "/_rules/DEP/DEP-02.Md", rule("DEP-02"))
    write_raw(root .. "/_retired/DEP/DEP-03.MD", rule("DEP-03"))
    local rules, errs = loader.load({ root })
    assert.are.same({}, errs)
    assert.are.same({ "DEP-01", "DEP-02" }, ids(rules))
    local retired = loader.retired(root)
    assert.are.equal(1, #retired)
    assert.are.equal("DEP-03", retired[1].id)
    assert.are.same({}, retired[1].problems)

    local single, serrs = loader.load({ root .. "/_rules/DEP/DEP-01.MD" })
    assert.are.same({}, serrs)
    assert.are.same({ "DEP-01" }, ids(single))
  end)

  it("tells a file of `_rules` with no rule in it", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.MD", "")
    local _, errs = loader.load({ root })
    assert.is_truthy(table.concat(errs, "\n"):find("the file is empty", 1, true))
  end)

  it("tells the same id in `x.md` and `x.MD`", function()
    if not case_sensitive() then
      print("n/a  `x.md` and `x.MD` are one file on this file system")
      return
    end
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.md", rule("DEP-01"))
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    local _, errs = loader.load({ root })
    assert.is_truthy(table.concat(errs, "\n"):find("DEP-01", 1, true))
  end)
end)

describe("a Markdown file with an upper-case extension: the snapshot", function()
  it("is not kept when such a file changes", function()
    local root = tmp_dir()
    local file = root .. "/_rules/DEP/DEP-01.MD"
    ---@param title string
    ---@param age integer  seconds ago: an old file is one the scan may keep
    local function put(title, age)
      write_raw(file, rule("DEP-01", title))
      assert(vim.uv.fs_utime(file, os.time() - age, os.time() - age))
    end
    local function snapshot()
      local text, code = api.call("snapshot", nil, { rulesets = { root } })
      assert.is_nil(code, text)
      return text
    end
    contract.clear_cache()
    put("the first title", 200)
    assert.is_truthy(snapshot():find("the first title", 1, true))
    put("the second title", 100)
    assert.is_truthy(snapshot():find("the second title", 1, true))
  end)
end)

describe("a Markdown file with an upper-case extension: the catalog", function()
  it("builds a layout named `.MD` from rule files named `.MD`", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    write_raw(root .. "/_layouts/regeln/DEP.MD", layout("regeln/DEP.MD", { "{{family DEP}}" }))
    local results, errs = catalog.build(root)
    assert.are.same({}, errs)
    assert.are.equal(1, #results)
    assert.are.equal("written", results[1].status, vim.inspect(results[1].problems))
    assert.is_truthy(read_raw(root .. "/regeln/DEP.MD"):find("title of DEP-01", 1, true))
  end)

  it("does not let an output overwrite a rule file or a layout named `.MD`", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    write_raw(root .. "/_layouts/a.md", layout("_rules/DEP/DEP-01.MD", { "{{family DEP}}" }))
    write_raw(root .. "/_layouts/b.MD", layout("_layouts/b.MD", { "Text." }))
    local results = catalog.build(root, { adopt = true })
    local said = {}
    for _, r in ipairs(results) do
      assert.are.equal("error", r.status)
      vim.list_extend(said, r.problems)
    end
    said = table.concat(said, "\n")
    assert.is_truthy(said:find("is a rule file, it would be overwritten", 1, true), said)
    assert.is_truthy(said:find("is a layout, it would be overwritten", 1, true), said)
    assert.are.equal(rule("DEP-01"), read_raw(root .. "/_rules/DEP/DEP-01.MD"))
  end)

  it("does not overwrite a hand-written document named `.MD`", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.md", rule("DEP-01"))
    write_raw(root .. "/_layouts/a.md", layout("regeln/DEP.md", { "{{family DEP}}" }))
    write_raw(root .. "/regeln/DEP.MD", "# written by hand\n")
    catalog.build(root)
    assert.are.equal("# written by hand\n", read_raw(root .. "/regeln/DEP.MD"))
    assert.is_truthy(vim.tbl_contains(names(root .. "/regeln"), "DEP.MD"))
  end)

  it("never removes a document named `.MD` from a `folder`, and says why", function()
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.md", rule("DEP-01"))
    write_raw(root .. "/_layouts/a.md", layout("regeln/DEP.md", { "{{family DEP}}" }, "regeln"))
    local generated = catalog.header("_layouts/old.md") .. "\nold\n"
    write_raw(root .. "/regeln/OLD.MD", generated)
    write_raw(root .. "/regeln/GONE.md", generated)
    local results = catalog.build(root)
    local said = {}
    for _, r in ipairs(results) do
      said[#said + 1] = r.status .. " " .. table.concat(r.problems, " ")
    end
    said = table.concat(said, "\n")
    assert.are.equal(generated, read_raw(root .. "/regeln/OLD.MD"))
    assert.is_nil(read_raw(root .. "/regeln/GONE.md"), said)
    assert.is_truthy(said:find("it is not removed for you", 1, true), said)
  end)
end)

describe("a Markdown file with an upper-case extension: rules-ops/1", function()
  local function fixture()
    local root = tmp_dir() .. "/Checklists"
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    write_raw(root .. "/_rules/DEP/DEP-02.MD", rule("DEP-02"))
    write_raw(root .. "/_layouts/DEP.MD", layout("regeln/DEP.md", { "{{rule DEP-01}}", "{{rule DEP-02}}" }))
    contract.clear_cache()
    return root, { rulesets = { root }, today = "2026-10-15" }
  end

  it("retires a rule out of a layout named `.MD` and brings both back under their names", function()
    local root, opts = fixture()
    local retired = one(opts, { op = "retire", id = "DEP-02" })
    assert.is_true(retired.ok, vim.inspect(retired))
    assert.is_nil(read_raw(root .. "/_layouts/DEP.MD"):find("DEP-02", 1, true))
    local back = one(opts, { op = "reinstate", id = "DEP-02" })
    assert.is_true(back.ok, vim.inspect(back))
    assert.are.same({ "DEP-01.MD", "DEP-02.MD" }, names(root .. "/_rules/DEP"))
    assert.is_truthy(read_raw(root .. "/_layouts/DEP.MD"):find("{{rule DEP-02}}", 1, true))
  end)

  it("reinstates a retired file that is named `.MD`", function()
    local root, opts = fixture()
    write_raw(root .. "/_retired/DEP/DEP-03.MD", rule("DEP-03"))
    contract.clear_cache()
    local back = one(opts, { op = "reinstate", id = "DEP-03" })
    assert.is_true(back.ok, vim.inspect(back))
    assert.are.equal(rule("DEP-03"), read_raw(root .. "/_rules/DEP/DEP-03.md"))
  end)

  it("takes the id of a file named `.MD` as taken", function()
    local _, opts = fixture()
    local made = one(opts, { op = "new", family = "DEP", title = "next", severity = "critical" })
    assert.are.equal("DEP-03", made.id, vim.inspect(made))
  end)

  it("makes no file beside an unreadable one that has the name as `.MD`", function()
    local root, opts = fixture()
    write_raw(root .. "/_rules/DEP/DEP-03.MD", "")
    contract.clear_cache()
    local made = one(opts, { op = "new", family = "DEP", title = "next", severity = "critical" })
    assert.is_false(made.ok, vim.inspect(made))
    assert.are.equal("conflict", made.error.code, vim.inspect(made))
    assert.are.same({ "DEP-01.MD", "DEP-02.MD", "DEP-03.MD" }, names(root .. "/_rules/DEP"))
  end)

  it("writes no retired file beside one that has the name as `.MD`", function()
    local root, opts = fixture()
    write_raw(root .. "/_retired/DEP/DEP-02.MD", rule("DEP-02"))
    contract.clear_cache()
    local retired = one(opts, { op = "retire", id = "DEP-02" })
    assert.is_false(retired.ok, vim.inspect(retired))
    assert.are.same({ "DEP-02.MD" }, names(root .. "/_retired/DEP"))
    assert.are.equal(rule("DEP-02"), read_raw(root .. "/_rules/DEP/DEP-02.MD"))
  end)
end)

describe("a Markdown file with an upper-case extension: migrate", function()
  it("converts a document named `.MD` and keeps its name", function()
    local root = tmp_dir()
    write_raw(root .. "/DEP.MD", "# Doc\n\n```rule\nid = \"DEP-01\",\nseverity = \"critical\",\n```\n\nText.\n")
    local report = migrate.run(root, { write = true })
    assert.are.same({}, report.problems)
    assert.are.same({ "DEP.MD" }, names(root .. "/_layouts"))
    assert.is_truthy(read_raw(root .. "/DEP.MD"):find("GENERATED", 1, true))
  end)

  it("writes no rule file beside one that is there as `.MD`", function()
    if not case_sensitive() then
      print("n/a  `x.md` and `x.MD` are one file on this file system")
      return
    end
    local root = tmp_dir()
    write_raw(root .. "/DEP.md", "# Doc\n\n```rule\nid = \"DEP-01\",\nseverity = \"critical\",\n```\n\nText.\n")
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    local report = migrate.run(root, { write = true })
    assert.is_truthy(table.concat(report.problems, "\n"):find("already exists", 1, true))
    assert.are.same({ "DEP-01.MD" }, names(root .. "/_rules/DEP"))
  end)
end)

describe("a Markdown file with an upper-case extension: the views", function()
  local VIEW = { title = "By severity", display = "columns", group_by = "severity" }

  local function vault()
    local root = tmp_dir()
    write_raw(root .. "/rulesets/alpha/_rules/DEP/DEP-01.md", rule("DEP-01"))
    local made = one({ vault = root, today = "2026-01-01" }, { op = "view_save", view = VIEW })
    assert(made.ok, vim.inspect(made))
    assert(os.rename(root .. "/views/by-severity.md", root .. "/views/by-severity.MD"))
    return root, { vault = root, today = "2026-01-02" }
  end

  local function views_doc(root)
    local text, code = api.call("views", nil, { vault = root })
    assert.is_nil(code, text)
    return vim.json.decode(text)
  end

  it("lists, changes and deletes the file under the name it has", function()
    local root, opts = vault()
    local found = views_doc(root).views
    assert.are.equal(1, #found)
    assert.are.equal("by-severity", found[1].id)
    local changed = one(opts, {
      op = "view_save",
      id = "by-severity",
      if_match = found[1].etag,
      view = vim.tbl_extend("force", VIEW, { title = "Changed" }),
    })
    assert.is_true(changed.ok, vim.inspect(changed))
    assert.are.equal("changed", changed.outcome)
    assert.are.same({ "by-severity.MD" }, names(root .. "/views"))
    local gone = one(opts, { op = "view_delete", id = "by-severity", if_match = changed.etag_after })
    assert.is_true(gone.ok, vim.inspect(gone))
    assert.are.same({}, names(root .. "/views"))
  end)

  it("takes its name as taken", function()
    local root, opts = vault()
    local second = one(opts, { op = "view_save", view = VIEW })
    assert.are.equal("by-severity-2", second.id, vim.inspect(second))
    assert.are.equal(2, #views_doc(root).views)
  end)

  it("tells a second file of one view instead of listing the view twice", function()
    if not case_sensitive() then
      print("n/a  `x.md` and `x.MD` are one file on this file system")
      return
    end
    local root = vault()
    write_raw(root .. "/views/by-severity.md", read_raw(root .. "/views/by-severity.MD"))
    local doc = views_doc(root)
    assert.are.equal(1, #doc.views)
    assert.are.equal("views/by-severity.MD", doc.problems[1].file, vim.inspect(doc.problems))
  end)
end)

describe("a Markdown file with an upper-case extension: the scripts and the template", function()
  local plugin = vim.fn.fnamemodify(vim.api.nvim_get_runtime_file("lua/rules/contract.lua", false)[1], ":p:h:h:h")

  it("scripts/roundtrip.lua reads it", function()
    if not vim.env.LIB_NVIM_DIR or vim.env.LIB_NVIM_DIR == "" then
      print("n/a  LIB_NVIM_DIR is not set: the script cannot find lib.nvim")
      return
    end
    local root = tmp_dir()
    write_raw(root .. "/_rules/DEP/DEP-01.MD", rule("DEP-01"))
    local cmd = { vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", plugin .. "/scripts/roundtrip.lua", root }
    local done = vim.system(cmd, { text = true, env = { LIB_NVIM_DIR = vim.env.LIB_NVIM_DIR } }):wait(20000)
    local out = (done.stdout or "") .. (done.stderr or "")
    assert.is_truthy(out:find("rule files: 1,", 1, true), out)
  end)

  it("the CI of a vault looks for carriage returns in it", function()
    local text = read_raw(plugin .. "/templates/rules-vault-ci.yml")
    assert.is_nil(text:find("-name '*.md'", 1, true))
    assert.is_truthy(text:find("-iname '*.md'", 1, true))
  end)
end)
