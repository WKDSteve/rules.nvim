local rules = require("rules")
local config = require("rules.config")

---@return string
local function tmp_dir()
  local path = vim.fn.tempname()
  vim.fn.mkdir(path, "p")
  return path
end

---@param dir string
---@param name string
---@param lines string[]
local function write_file(dir, name, lines)
  vim.fn.writefile(lines, dir .. "/" .. name)
end

describe("rules.find_rule", function()
  it("returns the rule with a matching id", function()
    local dir = tmp_dir()
    write_file(dir, "a.md", {
      "```rule",
      'id = "DEP-01",',
      'severity = "recommended",',
      "```",
    })
    config.setup({ rulesets = { dir } })

    local rule = rules.find_rule("DEP-01")

    assert.is_not_nil(rule)
    assert.are.equal("recommended", rule.severity)
  end)

  it("returns nil for an id nothing loaded", function()
    config.setup({ rulesets = { tmp_dir() } })
    assert.is_nil(rules.find_rule("DEP-99"))
  end)
end)

describe("rules.check_family_json", function()
  it("ERR-11: warns when --family matches zero loaded rules, distinct from a clean empty run", function()
    -- Regression: a typo'd/transposed `--family=` used to produce an empty
    -- result list with no signal anywhere, visually identical to a family
    -- that genuinely has no findings.
    local dir = tmp_dir()
    write_file(dir, "a.md", { "```rule", 'id = "DEP-01",', 'severity = "recommended",', "```" })
    config.setup({ rulesets = { dir } })

    ---@diagnostic disable-next-line: duplicate-set-field
    local original_notify = vim.notify
    local messages = {}
    vim.notify = function(msg, _)
      messages[#messages + 1] = msg
    end

    local _, _, results = rules.check_family_json("SCE", dir)
    vim.notify = original_notify

    assert.are.equal(0, #results)
    assert.is_true(#messages > 0)
    assert.matches("SCE", messages[#messages])
  end)
end)

describe("waivers in a run", function()
  local waivers = require("rules.engine.waivers")

  ---@return string dir  a project with one critical rule that fails (a grep for a word the project has)
  local function failing_project()
    local dir = tmp_dir()
    write_file(dir, "a.md", {
      "```rule",
      'id = "SEC-01",',
      'severity = "critical",',
      'check = { type = "grep", pattern = "FORBIDDEN" },',
      "```",
    })
    write_file(dir, "code.lua", { "local x = 'FORBIDDEN'" })
    config.setup({ rulesets = { dir }, gates = { all = { "SEC" } } })
    return dir
  end

  local saved_clock
  before_each(function()
    saved_clock = waivers.clock
  end)
  after_each(function()
    waivers.clock = saved_clock
  end)

  it("a waivers file that exists and cannot be used is an error of the run, never 'no waivers'", function()
    local dir = failing_project()
    write_file(dir, ".rules-waivers.json", { '{"SEC-01": {"reason": "r", "expires": "tomorrow"}}' })

    local json, code, results, err = rules.check_family_json("SEC", dir)
    local gjson, gcode, gresults, gerr = rules.run_gate_json("all", dir)

    assert.is_nil(json)
    assert.is_nil(code)
    assert.is_nil(results)
    assert.matches("YYYY%-MM%-DD", err)
    assert.is_nil(gjson)
    assert.is_nil(gcode)
    assert.is_nil(gresults)
    assert.matches("YYYY%-MM%-DD", gerr)
  end)

  it("a waiver that is still valid waives the finding: the exit code is 0", function()
    local dir = failing_project()
    write_file(dir, ".rules-waivers.json", { '{"SEC-01": {"reason": "tracked", "expires": "2026-10-15"}}' })
    waivers.clock = function()
      return "2026-10-15"
    end

    local _, code, results = rules.check_family_json("SEC", dir)

    assert.are.equal(0, code)
    assert.are.equal("waived", results[1].status)
    assert.are.equal("2026-10-15", results[1].waiver_expires)
  end)

  it("the day after, the finding flags again, the exit code is 1 and the result says the waiver expired", function()
    local dir = failing_project()
    write_file(dir, ".rules-waivers.json", { '{"SEC-01": {"reason": "tracked", "expires": "2026-10-15"}}' })
    waivers.clock = function()
      return "2026-10-16"
    end

    local json, code, results = rules.check_family_json("SEC", dir)
    local entries = vim.json.decode(json)

    assert.are.equal(1, code)
    assert.are.equal("fail", results[1].status)
    assert.are.same({ reason = "tracked", expires = "2026-10-15" }, results[1].expired_waiver)
    assert.are.equal("2026-10-15", entries[1].expired_waiver.expires)
    assert.are.equal("tracked", entries[1].expired_waiver.reason)
  end)

  it("a gate judges the waivers the same way", function()
    local dir = failing_project()
    write_file(dir, ".rules-waivers.json", { '{"SEC-01": {"reason": "tracked", "expires": "2026-10-15"}}' })
    waivers.clock = function()
      return "2026-10-16"
    end

    local _, code, results = rules.run_gate_json("all", dir)

    assert.are.equal(1, code)
    assert.are.equal("2026-10-15", results[1].expired_waiver.expires)
  end)

  it("a run tells that waivers expired, whatever family it was for", function()
    local dir = failing_project()
    write_file(dir, ".rules-waivers.json", { '{"SEC-01": {"reason": "tracked", "expires": "2026-10-15"}}' })
    waivers.clock = function()
      return "2026-10-16"
    end
    local original_notify = vim.notify
    local messages = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    local original_open = require("rules.report.buffer").open
    require("rules.report.buffer").open = function() end

    rules.check_family("SEC", dir)
    require("rules.report.buffer").open = original_open
    vim.notify = original_notify

    local said = table.concat(messages, "\n")
    assert.matches("1 waiver%(s%)", said)
    assert.matches("SEC%-01 %(2026%-10%-15%)", said)
    -- it points at the commands that deal with an expired waiver
    assert.is_truthy(said:find(":Rules renew <ID> expires=YYYY-MM-DD", 1, true))
    assert.is_truthy(said:find(":Rules unwaive <ID>", 1, true))
  end)
end)

describe("rules.stats", function()
  it("counts total rules, per-family checked/manual and severity", function()
    local dir = tmp_dir()
    write_file(dir, "a.md", {
      "```rule",
      'id = "DEP-01",',
      'severity = "recommended",',
      'check = { type = "grep", pattern = "x" },',
      "```",
      "```rule",
      'id = "DEP-02",',
      'severity = "critical",',
      "```",
      "```rule",
      'id = "SEC-01",',
      'severity = "nice-to-have",',
      "```",
    })
    config.setup({ rulesets = { dir } })

    local stats = rules.stats()

    assert.are.equal(3, stats.total)
    assert.are.equal(2, stats.families.DEP.total)
    assert.are.equal(1, stats.families.DEP.checked)
    assert.are.equal(1, stats.families.DEP.manual)
    assert.are.equal(1, stats.families.DEP.severity.recommended)
    assert.are.equal(1, stats.families.DEP.severity.critical)
    assert.are.equal(1, stats.families.SEC.total)
    assert.are.equal(0, stats.families.SEC.checked)
    assert.are.equal(1, stats.families.SEC.severity["nice-to-have"])
  end)

  it("returns zero total and no families for an empty ruleset", function()
    config.setup({ rulesets = { tmp_dir() } })
    local stats = rules.stats()
    assert.are.equal(0, stats.total)
    assert.are.same({}, stats.families)
  end)
end)

describe("a gate narrowed to a diff, with a git that is killed", function()
  local real_path

  after_each(function()
    vim.env.PATH = real_path
  end)
  before_each(function()
    real_path = vim.env.PATH
  end)

  ---A repository with a committed clean file `a.lua`, and a gate that fails on FORBIDDEN.
  ---@return string dir
  local function gated_repo()
    local dir = tmp_dir()
    write_file(dir, "a.md", {
      "```rule",
      'id = "SEC-01",',
      'severity = "critical",',
      'check = { type = "grep", pattern = "FORBIDDEN" },',
      "```",
    })
    write_file(dir, "a.lua", { "local a = 1" })
    write_file(dir, "z.lua", { "local z = 1" })
    config.setup({ rulesets = { dir }, gates = { all = { "SEC" } } })
    for _, args in ipairs({
      { "init", "-q" },
      { "config", "user.email", "test@test" },
      { "config", "user.name", "test" },
      { "add", "-A" },
      { "commit", "-q", "-m", "base" },
    }) do
      vim.fn.system(vim.list_extend({ "git", "-C", dir }, args))
      assert.are.equal(0, vim.v.shell_error)
    end
    write_file(dir, "a.lua", { "local a = 2" })
    return dir
  end

  ---From now on `git <command>` names `a.lua` only and is killed (on PATH; a real process).
  ---@param command string
  local function kill_git(command)
    local bin = tmp_dir()
    write_file(bin, "git", {
      "#!/bin/sh",
      'case " $* " in',
      ('  *" %s "*) printf "a.lua\\0"; kill -9 $$ ;;'):format(command),
      "esac",
      ('exec "%s" "$@"'):format(vim.fn.exepath("git")),
    })
    vim.uv.fs_chmod(bin .. "/git", 493)
    vim.env.PATH = bin .. ":" .. vim.env.PATH
  end

  -- on Windows a process that is ended has an exit code
  local posix_it = vim.fn.has("win32") == 0 and it or function() end

  posix_it("half a git diff is an error of the run, never a pass", function()
    local dir = gated_repo()
    write_file(dir, "z.lua", { "local z = 'FORBIDDEN'" })
    local _, control = rules.run_gate_json("all", dir, "HEAD")
    assert.are.equal(1, control)

    kill_git("diff")
    local json, code, results, err = rules.run_gate_json("all", dir, "HEAD")

    assert.is_nil(code)
    assert.is_nil(json)
    assert.is_nil(results)
    assert.matches("git diff was ended by signal 9", err)
  end)

  posix_it("half a list of the new files is one too", function()
    local dir = gated_repo()
    write_file(dir, "new.lua", { "local n = 'FORBIDDEN'" })
    local _, control = rules.run_gate_json("all", dir, "HEAD")
    assert.are.equal(1, control)

    kill_git("ls-files")
    local _, code, _, err = rules.run_gate_json("all", dir, "HEAD")

    assert.is_nil(code)
    assert.matches("git ls%-files was ended by signal 9", err)
  end)
end)

describe("rules.check_family_json and run_gate_json on a target that is no folder", function()
  it("says so instead of passing every rule", function()
    local dir = tmp_dir()
    write_file(dir, "a.md", {
      "```rule",
      'id = "SEC-01",',
      'severity = "critical",',
      'check = { type = "grep", pattern = "x" },',
      "```",
    })
    config.setup({ rulesets = { dir }, gates = { g = { "SEC" } } })

    for _, target in ipairs({ dir .. "/no-such-folder", dir .. "/a.md" }) do
      local json, code, results, err = rules.check_family_json("SEC", target)
      assert.is_nil(json)
      assert.is_nil(code)
      assert.is_nil(results)
      assert.is_truthy(err:find("is not a directory", 1, true), err)

      local gjson, gcode, _, gerr = rules.run_gate_json("g", target)
      assert.is_nil(gjson)
      assert.is_nil(gcode)
      assert.is_truthy(gerr:find("is not a directory", 1, true), gerr)
    end
  end)
end)
