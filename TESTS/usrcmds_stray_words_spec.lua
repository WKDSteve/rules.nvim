-- A word a command has no place for stops it: nothing is built, asked or checked for the words before it.

local no_toast = dofile(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))) .. "/helpers/no_toast.lua")

describe("a surplus word", function()
  local rules = require("rules")
  local agent = require("rules.agent")
  local cmd = require("rules.ui.cmd")
  local saved, calls, errors, notify

  before_each(function()
    pcall(vim.api.nvim_del_user_command, "Rules")
    pcall(vim.api.nvim_del_user_command, "RulesVault")
    require("rules.bindings.usrcmds").setup()
    calls, errors = {}, {}
    saved = {
      catalog = rules.catalog,
      check_family = rules.check_family,
      run_gate = rules.run_gate,
      run = agent.run,
      intent = cmd.intent,
    }
    local function seen(name)
      return function()
        calls[#calls + 1] = name
        return {}, {}, 0
      end
    end
    rules.catalog, rules.check_family, rules.run_gate = seen("catalog"), seen("check"), seen("gate")
    agent.run, cmd.intent = seen("agent"), seen("intent")
    no_toast.block()
    notify = vim.notify
    vim.notify = function(message, level)
      if level == vim.log.levels.ERROR then
        errors[#errors + 1] = message
      end
    end
  end)

  after_each(function()
    vim.notify = notify
    no_toast.restore()
    rules.catalog, rules.check_family, rules.run_gate = saved.catalog, saved.check_family, saved.run_gate
    agent.run, cmd.intent = saved.run, saved.intent
    pcall(vim.api.nvim_del_user_command, "Rules")
    pcall(vim.api.nvim_del_user_command, "RulesVault")
  end)

  for _, line in ipairs({
    "Rules catalog . extra",
    "Rules catalog --check . extra",
    "Rules agent DEP-01 extra",
    "Rules agent --intent=finding.json extra",
    "Rules check --family=DEP . extra",
    "Rules gate release . extra",
  }) do
    it(("stops `:%s`"):format(line), function()
      vim.cmd(line)
      assert.are.same({}, calls)
      assert.are.equal(1, #errors)
      assert.is_truthy(errors[1]:find("unexpected argument: extra", 1, true))
    end)
  end

  it("is not a blank written as a backslash and a blank", function()
    local dir = vim.fs.normalize(vim.fn.tempname()) .. "/a b"
    vim.fn.mkdir(dir, "p")
    vim.cmd("Rules catalog " .. dir:gsub(" ", "\\ "))
    assert.are.same({ "catalog" }, calls)
    assert.are.same({}, errors)
  end)
end)
