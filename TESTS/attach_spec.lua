-- TESTS/attach_spec.lua -- `rules attach`: where the file lands, the link that holds in the document, what is refused.
---@diagnostic disable: need-check-nil
local attach = require("rules.attach")
local contract = require("rules.contract")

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

---The names in a folder, sorted.
---@param dir string
---@return string[]
local function names_in(dir)
  local names = {}
  for name in vim.fs.dir(dir) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

---@param id string
---@return string
local function rule_text(id)
  return table.concat({
    "---",
    "id: " .. id,
    "severity: recommended",
    "family: " .. id:match("^(%a+)%-"),
    "---",
    "",
    "#### `" .. id .. "` — a title",
    "",
    "text",
    "",
  }, "\n")
end

---@param output string
---@param tokens string
---@return string
local function layout_text(output, tokens)
  return "---\nkind: layout\noutput: " .. output .. "\n---\n\n# X\n\n## A\n\n" .. tokens .. "\n"
end

---A ruleset with DEP-01 in `regeln/X.md`, DEP-02 in a document two folders deep and DEP-03 in none, and a source file.
local function setup()
  local base = vim.fs.normalize(vim.fn.tempname())
  local root = base .. "/set"
  for _, id in ipairs({ "DEP-01", "DEP-02", "DEP-03" }) do
    write_raw(("%s/_rules/DEP/%s.md"):format(root, id), rule_text(id))
  end
  write_raw(root .. "/_layouts/regeln/X.md", layout_text("regeln/X.md", "{{rule DEP-01}}"))
  write_raw(root .. "/_layouts/deep/Y.md", layout_text("deep/er/Y.md", "{{rule DEP-02}}"))
  local src = base .. "/shot one.png"
  write_raw(src, "\137PNG\r\n\26\n\0bytes")
  return root, src, { rulesets = { root } }, base
end

describe("rules.attach", function()
  it("copies the bytes into the folder of the kind, with the id in front of the name", function()
    local root, src, copts = setup()
    for kind, folder in pairs({ video = "videos", image = "images", screenshot = "screenshots" }) do
      local res, err = attach.attach("DEP-01", src, { kind = kind }, copts)
      assert.is_nil(err)
      assert.are.equal("assets/" .. folder .. "/DEP-01-shot-one.png", res.rel)
      assert.are.equal(read_raw(src), read_raw(root .. "/" .. res.rel))
      assert.is_nil(vim.uv.fs_stat(root .. "/" .. res.rel .. ".part"))
      assert.is_nil(res.warning)
    end
    assert.are.equal("assets/DEP-01-shot-one.png", attach.attach("DEP-01", src, nil, copts).rel)
  end)

  -- Two sessions attach different files of one name to one place. The other one is played by a double of `fs_link`
  -- that writes where a fixed `.part` name would be, right before this call links its own.
  it("links its own bytes, whatever another session does with a .part file meanwhile", function()
    local root, src, copts = setup()
    local target = root .. "/assets/images/DEP-01-a.png"
    local other = target .. ".part"
    local link = vim.uv.fs_link
    vim.uv.fs_link = function(from, to)
      vim.uv.fs_unlink(other)
      write_raw(other, "the other session's bytes")
      return link(from, to)
    end
    local done, res, err = pcall(attach.attach, "DEP-01", src, { name = "a.png", kind = "image" }, copts)
    vim.uv.fs_link = link
    assert(done, res)
    assert.is_nil(err)
    assert.is_truthy(res)
    assert.are.equal(read_raw(src), read_raw(target))
    assert.are.equal("the other session's bytes", read_raw(other))
    assert.are.same({ "DEP-01-a.png", "DEP-01-a.png.part" }, names_in(vim.fs.dirname(target)))
  end)

  it("does not replace a target that appears while a system without hard links is on the way", function()
    local root, src, copts = setup()
    local target = root .. "/assets/images/DEP-01-a.png"
    local link = vim.uv.fs_link
    vim.uv.fs_link = function()
      write_raw(target, "came meanwhile")
      return nil, "ENOTSUP: operation not supported on socket"
    end
    local done, res, _, code = pcall(attach.attach, "DEP-01", src, { name = "a.png", kind = "image" }, copts)
    vim.uv.fs_link = link
    assert(done, res)
    assert.is_nil(res)
    assert.are.equal("conflict", code)
    assert.are.equal("came meanwhile", read_raw(target))
    assert.are.same({ "DEP-01-a.png" }, names_in(vim.fs.dirname(target)))
  end)

  it("gives the link that holds in the document that shows the rule", function()
    local _, src, copts = setup()
    local function link(id, name)
      return attach.attach(id, src, { name = name, kind = "image" }, copts).link
    end
    assert.are.equal("![DEP-01-a.png](../assets/images/DEP-01-a.png)", link("DEP-01", "a.png"))
    assert.are.equal("![DEP-02-a.png](../../assets/images/DEP-02-a.png)", link("DEP-02", "a.png"))
    assert.are.equal("![DEP-03-a.png](../assets/images/DEP-03-a.png)", link("DEP-03", "a.png"))
    assert.are.equal("[DEP-01-a.pdf](../assets/images/DEP-01-a.pdf)", link("DEP-01", "a.pdf"))
  end)

  it("goes by the document with the whole text, not by one with the short form", function()
    for _, token in ipairs({ "{{brief DEP-01}}", "{{family DEP brief}}" }) do
      local root, src, copts = setup()
      write_raw(root .. "/_layouts/a.md", layout_text("a/b/short.md", token))
      assert.are.equal("![DEP-01-a.png](../assets/DEP-01-a.png)", attach.attach("DEP-01", src, { name = "a.png" }, copts).link)
      -- the only document of DEP-03 has the short form at most: better its link than none
      local up = token:find("family", 1, true) and "../../" or "../"
      local link = attach.attach("DEP-03", src, { name = "a.png" }, copts).link
      assert.are.equal("![DEP-03-a.png](" .. up .. "assets/DEP-03-a.png)", link)
    end
  end)

  it("gives the link from the document itself when that holds the rules", function()
    local _, src, _, base = setup()
    local root = base .. "/docs"
    write_raw(root .. "/a.md", '# x\n\n### `DOC-01` — t\n\n```rule\nid = "DOC-01",\nseverity = "recommended",\n```\n')
    local res = attach.attach("DOC-01", src, { name = "a.png" }, { rulesets = { root } })
    assert.are.equal("![DOC-01-a.png](assets/DOC-01-a.png)", res.link)
    local single = attach.attach("DOC-01", src, nil, { rulesets = { root .. "/a.md" } })
    assert.is_nil(single)
  end)

  it("does not say the id twice", function()
    local _, src, copts = setup()
    assert.are.equal("assets/DEP-01-a.png", attach.attach("DEP-01", src, { name = "DEP-01-a.png" }, copts).rel)
  end)

  it("never replaces a file, and leaves the rule and the loaded rules as they were", function()
    local root, src, copts, base = setup()
    local rule = root .. "/_rules/DEP/DEP-01.md"
    local before = read_raw(rule)
    local first = attach.attach("DEP-01", src, { name = "a.png" }, copts)
    write_raw(base .. "/other.png", "other")
    local again, err = attach.attach("DEP-01", base .. "/other.png", { name = "a.png" }, copts)
    assert.is_nil(again)
    assert.is_truthy(err:find("there already", 1, true))
    assert.are.equal(read_raw(src), read_raw(first.file))
    assert.are.equal(before, read_raw(rule))
    contract.clear_cache()
    local doc = contract.snapshot(copts)
    assert.are.equal(3, doc.counts.rules)
    assert.are.equal(0, #doc.load_errors)
  end)

  it("refuses the names that leave the folder, change on Windows or would be read as rules", function()
    local root, src, copts = setup()
    local bad = { "../a.png", "a/b.png", "a\\b.png", "..", ".hidden", "a.", "nul", "COM1.txt", "a:b", "a\27[1m", "", " " }
    vim.list_extend(bad, { "a.md", "A.MD", "a\194\155b.png", "a[1](x).png" })
    for _, name in ipairs(bad) do
      local res, err = attach.attach("DEP-01", src, { name = name }, copts)
      assert.is_nil(res, name)
      assert.are.equal("string", type(err), name)
    end
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
    assert.are.equal("assets/DEP-01-übersicht.png", attach.attach("DEP-01", src, { name = "übersicht.png" }, copts).rel)
  end)

  it("refuses an unknown rule, an unknown kind and what is no file, and makes no folder", function()
    local root, src, copts, base = setup()
    assert.is_nil(attach.attach("DEP-99", src, nil, copts))
    assert.is_nil(attach.attach("DEP-01", src, { kind = "../x" }, copts))
    assert.is_nil(attach.attach("DEP-01", base, nil, copts))
    assert.is_nil(attach.attach("DEP-01", base .. "/none.png", nil, copts))
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
  end)

  it("does not follow a link out of the ruleset", function()
    local root, src, copts, base = setup()
    vim.fn.mkdir(base .. "/outside/images", "p")
    -- a junction needs no rights on Windows; elsewhere the flag is ignored
    assert(vim.uv.fs_symlink(base .. "/outside", root .. "/assets", { junction = true }))
    local res, err = attach.attach("DEP-01", src, { kind = "image" }, copts)
    assert.is_nil(res)
    assert.is_truthy(err:find("not a folder", 1, true))
    assert.are.same({}, vim.fn.readdir(base .. "/outside/images"))
    assert(vim.uv.fs_unlink(root .. "/assets"))
    vim.fn.mkdir(root .. "/assets", "p")
    assert(vim.uv.fs_symlink(base .. "/outside", root .. "/assets/images", { junction = true }))
    assert.is_nil(attach.attach("DEP-01", src, { kind = "image" }, copts))
    assert(vim.uv.fs_unlink(root .. "/assets/images"))
  end)

  it("takes a file over the limit of GitHub and says so", function()
    local _, src, copts = setup()
    local limit = attach.WARN_BYTES
    attach.WARN_BYTES = 4
    local res = attach.attach("DEP-01", src, nil, copts)
    attach.WARN_BYTES = limit
    assert.is_truthy(res.warning:find("GitHub", 1, true))
    assert.are.equal(100 * 1024 * 1024, limit)
  end)
end)

describe("rules attach on the command line", function()
  it("prints the copy and the link, and 1 or 2 when nothing was attached", function()
    if not vim.env.LIB_NVIM_DIR or vim.env.LIB_NVIM_DIR == "" then
      print("n/a  LIB_NVIM_DIR is not set: the script cannot find lib.nvim")
      return
    end
    local module = vim.fn.fnamemodify(vim.api.nvim_get_runtime_file("lua/rules/attach.lua", false)[1], ":p")
    local script = vim.fn.fnamemodify(module, ":h:h:h") .. "/scripts/rules.lua"
    local root, src = setup()
    local function run(args)
      local cmd = { vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", script }
      vim.list_extend(cmd, args)
      cmd[#cmd + 1] = "--ruleset=" .. root
      return vim.system(cmd, { text = true, env = { LIB_NVIM_DIR = vim.env.LIB_NVIM_DIR } }):wait(20000)
    end
    local ok = run({ "attach", "DEP-01", src, "--kind=screenshot", "--name=a.png" })
    assert.are.equal(0, ok.code, ok.stderr)
    assert.are.equal(
      "attached\tDEP-01\tassets/screenshots/DEP-01-a.png\t![DEP-01-a.png](../assets/screenshots/DEP-01-a.png)",
      vim.trim(ok.stdout)
    )
    local again = run({ "attach", "DEP-01", src, "--kind=screenshot", "--name=a.png" })
    assert.are.equal(1, again.code)
    assert.is_truthy(again.stderr:find("there already", 1, true))
    assert.are.equal(1, run({ "attach", "DEP-01", src, "--kind=film" }).code)
    assert.are.equal(2, run({ "attach", "DEP-01" }).code)
    assert.are.equal(2, run({ "locate", "DEP-01", "--kind=image" }).code)
  end)
end)

describe("rules-ops/1 attach", function()
  local ops = require("rules.ops")
  local api = require("rules.api")

  ---The ruleset of `setup` and a folder of uploads with one file in it.
  local function with_uploads()
    local root, _, copts, base = setup()
    local dir = base .. "/uploads"
    write_raw(dir .. "/u-1", "\137PNG\r\n\26\n\0upload")
    return root, dir, copts, base
  end

  ---@param dir string|nil
  ---@param copts table
  ---@param op table
  ---@param dry? boolean
  ---@return table entry
  local function run(dir, copts, op, dry)
    local doc, err = ops.run(
      { ops = { op }, dry_run = dry or false, upload_dir = dir },
      { rulesets = copts.rulesets, today = "2026-01-01" }
    )
    assert(doc, vim.inspect(err))
    return doc.results[1]
  end

  it("copies the upload to the files of the rule and answers the link, the rule untouched", function()
    local root, dir, copts = with_uploads()
    local before = read_raw(root .. "/_rules/DEP/DEP-01.md")
    local entry = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-1", name = "crash.png", kind = "screenshot" })
    assert.is_true(entry.ok, vim.inspect(entry))
    assert.are.equal("attached", entry.outcome)
    assert.are.equal("assets/screenshots/DEP-01-crash.png", entry.attached.file)
    assert.are.equal("![DEP-01-crash.png](../assets/screenshots/DEP-01-crash.png)", entry.attached.link)
    assert.are.same({}, entry.changed_ids)
    assert.is_nil(entry.inverse)
    assert.are.equal(read_raw(dir .. "/u-1"), read_raw(root .. "/" .. entry.attached.file))
    assert.are.equal(before, read_raw(root .. "/_rules/DEP/DEP-01.md"))
    -- the upload is the caller's: it stays where it was
    assert.is_truthy(vim.uv.fs_stat(dir .. "/u-1"))
  end)

  it("says in a dry run what it would do and makes nothing", function()
    local root, dir, copts = with_uploads()
    local entry = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png", kind = "image" }, true)
    assert.is_true(entry.ok, vim.inspect(entry))
    assert.are.equal("would_attach", entry.outcome)
    assert.are.equal("assets/images/DEP-01-a.png", entry.attached.file)
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
    -- asked before the transfer: the upload, and the folder for it, need not be there yet
    local early = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-later", name = "a.png" }, true)
    assert.are.equal("would_attach", early.outcome, vim.inspect(early))
    local no_folder = run(dir .. "-none", copts, { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png" }, true)
    assert.are.equal("would_attach", no_folder.outcome, vim.inspect(no_folder))
    -- but what a write refuses it refuses too
    local gone = run(dir, copts, { op = "attach", id = "DEP-99", upload = "u-later", name = "a.png" }, true)
    assert.are.equal("not_found", gone.error.code)
    local out = run(dir, copts, { op = "attach", id = "DEP-01", upload = "../u-later", name = "a.png" }, true)
    assert.are.equal("invalid_argument", out.error.code)
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
  end)

  it("never replaces a file: a second one of the name is a conflict that names it, also in a dry run", function()
    local root, dir, copts = with_uploads()
    local op = { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png" }
    assert.is_true(run(dir, copts, op).ok)
    write_raw(dir .. "/u-2", "other bytes")
    for _, dry in ipairs({ false, true }) do
      local again = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-2", name = "a.png" }, dry)
      assert.is_false(again.ok)
      assert.are.equal("conflict", again.error.code)
      assert.are.equal("assets/DEP-01-a.png", again.error.details.file)
    end
    assert.are.equal(read_raw(dir .. "/u-1"), read_raw(root .. "/assets/DEP-01-a.png"))
  end)

  it("takes a file only from the folder its caller named, by a plain name", function()
    local root, dir, copts, base = with_uploads()
    write_raw(base .. "/secret.png", "not for a rule")
    local none = run(nil, copts, { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png" })
    assert.are.equal("invalid_argument", none.error.code)
    for _, upload in ipairs({ "../secret.png", "..", ".", "", "sub/u-1", "sub\\u-1", "C:u-1", base .. "/secret.png" }) do
      local entry = run(dir, copts, { op = "attach", id = "DEP-01", upload = upload, name = "a.png" })
      assert.is_false(entry.ok, upload)
      assert.are.equal("invalid_argument", entry.error.code, upload)
    end
    local missing = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-9", name = "a.png" })
    assert.are.equal("not_found", missing.error.code)
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
  end)

  it("does not follow a link in the folder of uploads", function()
    local root, dir, copts, base = with_uploads()
    vim.fn.mkdir(base .. "/elsewhere", "p")
    write_raw(base .. "/elsewhere/secret.png", "not for a rule")
    -- a junction needs no rights on Windows; elsewhere the flag is ignored
    assert(vim.uv.fs_symlink(base .. "/elsewhere", dir .. "/u-dir", { junction = true }))
    local folder = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-dir", name = "a.png" })
    assert.are.equal("forbidden", folder.error.code)
    assert(vim.uv.fs_unlink(dir .. "/u-dir") or vim.uv.fs_rmdir(dir .. "/u-dir"))
    if vim.uv.fs_symlink(base .. "/elsewhere/secret.png", dir .. "/u-link") then
      local link = run(dir, copts, { op = "attach", id = "DEP-01", upload = "u-link", name = "a.png" })
      assert.are.equal("forbidden", link.error.code)
      assert(vim.uv.fs_unlink(dir .. "/u-link"))
    else
      -- the junction above is judged everywhere; the link to a file is what this machine cannot make
      print("n/a  a link to a file cannot be made here (Windows without the right to create symbolic links)")
    end
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
  end)

  it("takes the folder of uploads when it is reached through a link itself", function()
    local root, dir, copts, base = with_uploads()
    assert(vim.uv.fs_symlink(dir, base .. "/through", { junction = true }))
    local entry = run(base .. "/through", copts, { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png" })
    assert.is_true(entry.ok, vim.inspect(entry))
    assert.is_truthy(vim.uv.fs_stat(root .. "/assets/DEP-01-a.png"))
    assert(vim.uv.fs_unlink(base .. "/through") or vim.uv.fs_rmdir(base .. "/through"))
  end)

  it("refuses what rules attach refuses, without the hints of the command line and without a path", function()
    local root, dir, copts, base = with_uploads()
    local cases = {
      { { name = "notes.md" }, "invalid_argument" },
      { { name = "con.png" }, "invalid_argument" },
      { { name = "a.png." }, "invalid_argument" },
      { { name = "a:b.png" }, "invalid_argument" },
      { { name = "a.png", kind = "audio" }, "invalid_argument" },
      { { name = "a.png", id = "DEP-99" }, "not_found" },
      { {}, "invalid_argument" },
    }
    for _, case in ipairs(cases) do
      local op = vim.tbl_extend("force", { op = "attach", id = "DEP-01", upload = "u-1" }, case[1])
      local entry = run(dir, copts, op)
      assert.is_false(entry.ok, vim.inspect(case))
      assert.are.equal(case[2], entry.error.code, vim.inspect(entry.error))
      assert.is_nil(entry.error.message:find("--name", 1, true), entry.error.message)
      assert.is_nil(entry.error.message:find(base, 1, true), entry.error.message)
    end
    assert.is_nil(vim.uv.fs_stat(root .. "/assets"))
  end)

  it("takes the folder as a field of the request only, and only an absolute one", function()
    local _, dir, copts = with_uploads()
    local op = { op = "attach", id = "DEP-01", upload = "u-1", name = "a.png" }
    local doc, err = ops.run({ ops = { op }, upload_dir = "uploads" }, { rulesets = copts.rulesets })
    assert.is_nil(doc)
    assert.are.equal("invalid_argument", err.code)
    -- an operation cannot name the folder itself
    local text, code = api.call(
      "ops",
      { ops = { vim.tbl_extend("force", { upload_dir = dir }, op) } },
      { rulesets = copts.rulesets }
    )
    assert.are.equal("invalid_argument", code, text)
    -- the door of the contract takes the field
    local ok_text, ok_code = api.call("ops", { ops = { op }, upload_dir = dir }, { rulesets = copts.rulesets })
    assert.is_nil(ok_code, ok_text)
    assert.is_true(vim.json.decode(ok_text).results[1].ok)
  end)
end)
