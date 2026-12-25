-- TESTS/report_task_spec.lua -- `t` in the report of `:Rules check` / `:Rules gate`: a finding is handed to tasks.nvim.
--
-- tasks.nvim is a stand-in here: what is checked is what it gets, and that nothing happens without it.
---@diagnostic disable: need-check-nil
local buffer = require("rules.report.buffer")
local stats_window = require("rules.report.window")

---@param n integer
---@return Rules.Result
local function failed(n)
  local findings = {}
  for i = 1, n do
    findings[i] = { file = "lua/a.lua", line = i, text = "hit " .. i }
  end
  return {
    rule = { id = "DEP-01", title = "no hidden require", severity = "critical", source_file = "x.md", source_line = 1 },
    status = "fail",
    findings = findings,
  }
end

describe("a task out of a finding", function()
  local saved_notify, saved_tasks, notes, got

  ---Put the cursor on the line with `needle` and type `t`.
  ---@param needle string
  local function press(needle)
    for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if line:find(needle, 1, true) then
        vim.api.nvim_win_set_cursor(0, { i, 0 })
        vim.api.nvim_feedkeys("t", "xt", false)
        return
      end
    end
    error("no line with " .. needle)
  end

  before_each(function()
    notes, got = {}, nil
    saved_notify, saved_tasks = vim.notify, package.loaded["tasks_nvim"]
    vim.notify = function(msg)
      notes[#notes + 1] = msg
    end
    package.loaded["tasks_nvim"] = {
      autocreate = function(ctx)
        got = ctx
        return true
      end,
    }
  end)

  after_each(function()
    vim.notify = saved_notify
    package.loaded["tasks_nvim"] = saved_tasks
    pcall(vim.api.nvim_del_user_command, "Tasks")
    while vim.fn.tabpagenr("$") > 1 do
      vim.cmd("tabclose")
    end
  end)

  it("hands over the finding under the cursor: the rule as the title, its text and its place", function()
    buffer.open({ failed(3) })
    press("lua/a.lua:2:")
    assert.are.equal("rules.nvim", got.plugin)
    assert.are.equal("DEP-01: no hidden require", got.title)
    assert.are.equal("Rule DEP-01: no hidden require (critical)\n\nhit 2", got.text)
    assert.are.equal(vim.fn.fnamemodify("lua/a.lua", ":p"), got.file)
    assert.are.equal(2, got.line)
  end)

  it("names the id once: the title of a rule of the vault is its heading, the id in front", function()
    local res = failed(1)
    res.rule.title = "`DEP-01` — no hidden require"
    buffer.open({ res })
    press("lua/a.lua:1:")
    assert.are.equal("DEP-01: no hidden require", got.title)
    assert.is_truthy(got.text:find("Rule DEP-01: no hidden require (critical)", 1, true))
  end)

  it("hands over all findings of a rule from its own line, and lists no more than 50", function()
    buffer.open({ failed(52) })
    press("DEP-01 -- 52 finding(s)")
    assert.is_truthy(got.text:find("52 finding(s)", 1, true))
    assert.is_truthy(got.text:find("lua/a.lua:50: hit 50\n... and 2 more", 1, true))
    assert.are.equal(1, got.line)
  end)

  it("does nothing off a finding, and says where it works", function()
    buffer.open({ failed(1) })
    press("rules.nvim report")
    assert.is_nil(got)
    assert.is_truthy(table.concat(notes, "\n"):find("put the cursor on a finding", 1, true))
  end)

  it("says that tasks.nvim is missing, or too old, instead of raising", function()
    for _, stand_in in ipairs({ false, {} }) do
      notes = {}
      package.loaded["tasks_nvim"] = nil
      package.preload["tasks_nvim"] = function()
        return stand_in or error("not installed")
      end
      buffer.open({ failed(1) })
      press("lua/a.lua:1:")
      package.preload["tasks_nvim"] = nil
      assert.is_truthy(table.concat(notes, "\n"):find("needs tasks.nvim", 1, true))
    end
  end)

  it("shows what tasks.nvim refuses", function()
    package.loaded["tasks_nvim"].autocreate = function()
      return false, "there is no vault"
    end
    buffer.open({ failed(1) })
    press("lua/a.lua:1:")
    assert.is_truthy(table.concat(notes, "\n"):find("there is no vault", 1, true))
  end)

  it("names the key only where :Tasks exists and there is a finding", function()
    local function hint()
      return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("t  make a task", 1, true) ~= nil
    end
    buffer.open({ failed(1) })
    assert.is_false(hint())
    vim.api.nvim_create_user_command("Tasks", function() end, {})
    buffer.open({ failed(1) })
    assert.is_true(hint())
    buffer.open({})
    assert.is_false(hint())
  end)

  it("leaves no key behind when the window shows another report", function()
    buffer.open({ failed(1) })
    assert.are.equal(1, vim.fn.maparg("t", "n", false, true).buffer)
    stats_window.open({ "statistics" })
    assert.are.same({}, vim.fn.maparg("t", "n", false, true))
  end)
end)
