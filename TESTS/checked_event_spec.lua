-- `User RulesChecked`: what it says after a check and a gate, that the report comes first, and that the forms for
-- scripts and a run that could not start send nothing.

local config = require("rules.config")
local event = require("rules.report.event")
local rules = require("rules")

---@return string
local function tmp_dir()
  local path = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(path, "p")
  return path
end

---@param id string
---@param severity string
---@param pattern string
---@return string[]
local function rule(id, severity, pattern)
  return {
    "```rule",
    ("id = %q,"):format(id),
    ("severity = %q,"):format(severity),
    ('check = { type = "grep", pattern = %q },'):format(pattern),
    "```",
  }
end

describe("User RulesChecked", function()
  local group, got, project, tabs
  local original_notify = vim.notify

  ---Everything that was scheduled has run.
  local function settle()
    local through = false
    vim.schedule(function()
      through = true
    end)
    vim.wait(2000, function()
      return through
    end, 5)
  end

  before_each(function()
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end
    local ruleset = tmp_dir()
    local lines = rule("NEW-01", "critical", "vim%.loop%.")
    vim.list_extend(lines, rule("REL-01", "recommended", "vim%.loop%."))
    vim.list_extend(lines, rule("SEC-01", "critical", "never%.there"))
    vim.fn.writefile(lines, ruleset .. "/a.md")
    config.setup({ rulesets = { ruleset }, gates = { all = { "NEW", "REL", "SEC" }, soft = { "REL", "SEC" } } })
    project = tmp_dir()
    vim.fn.writefile({ "vim.loop.new_timer()" }, project .. "/a.lua")
    got, tabs = {}, #vim.api.nvim_list_tabpages()
    group = vim.api.nvim_create_augroup("RulesCheckedSpec", { clear = true })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "RulesChecked",
      callback = function(ev)
        got[#got + 1] = ev.data
      end,
    })
  end)

  after_each(function()
    vim.notify = original_notify
    vim.api.nvim_del_augroup_by_id(group)
    while #vim.api.nvim_list_tabpages() > tabs do
      vim.cmd("tabclose")
    end
    vim.cmd("silent! only | cclose")
    vim.fn.setqflist({}, "f")
    config.setup({})
  end)

  it("says what a family check found, after the report is shown", function()
    local results = rules.check_family("NEW", project .. "/")
    assert.are.equal(1, #results)
    assert.are.same({}, got)
    settle()
    assert.are.same({ { root = project, kind = "family", name = "NEW", verdict = "red", failed = 1 } }, got)
  end)

  it("a gate: only a critical rule makes it red, every failed one counts", function()
    rules.run_gate("all", project)
    rules.run_gate("soft", project)
    settle()
    assert.are.same({
      { root = project, kind = "gate", name = "all", verdict = "red", failed = 2 },
      { root = project, kind = "gate", name = "soft", verdict = "green", failed = 1 },
    }, got)
  end)

  it("the forms for scripts and an unknown gate send nothing", function()
    rules.check_family_json("NEW", project)
    rules.check_family_work_list("NEW", project)
    rules.run_gate_json("all", project)
    rules.run_gate_work_list("all", project)
    assert.is_nil(rules.run_gate("nope", project))
    settle()
    assert.are.same({}, got)
  end)

  it("names the ref of a diff, counts a check that could not run, and defaults to the working directory", function()
    local results = {
      { rule = { id = "A-01", severity = "critical" }, status = "error", findings = {} },
      { rule = { id = "A-02", severity = "critical" }, status = "waived", findings = {} },
      { rule = { id = "A-03", severity = "critical" }, status = "manual", findings = {} },
    }
    local cwd = vim.fs.normalize(vim.fn.getcwd()):gsub("([^/:])/+$", "%1")
    assert.are.same(
      { root = cwd, kind = "gate", name = "g", verdict = "red", failed = 1, diff = "main" },
      event.data("gate", "g", nil, results, "main")
    )
    assert.are.equal(cwd, event.data("gate", "g", ".", results).root)
    assert.are.equal(cwd .. "/lua", event.data("gate", "g", "lua/", results).root)
  end)
end)
