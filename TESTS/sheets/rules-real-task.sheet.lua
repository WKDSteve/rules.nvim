-- `t` in the report of :Rules check with the real tasks.nvim (docs/BINDINGS.md "A task out of a finding"): on a finding
-- its form opens with the rule as the title, the finding quoted and its place; on the line of the rule it takes all
-- findings. Nothing is written before the person confirms there. TESTS/report_task_spec.lua checks the hand-over with a
-- stand-in, and what the key says without tasks.nvim.

local FORM = [[vim.api.nvim_buf_get_name(0):find("^tasks://task%-new") ~= nil]]
local FILES = [[#vim.fn.glob(_G.tasks_vault .. "/**/*.md", true, true)]]

return {
  id = "rules.real-task",
  title = "t in the report of :Rules check opens the form of the real tasks.nvim, filled in from the finding",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 34, cols = 140 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("tasks.nvim")]],
      reason = "tasks.nvim is not beside this checkout ($TASKS_NVIM_DIR unset)",
    },
  },
  steps = {
    {
      lua = [[assert(dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("tasks.nvim"))
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
        vim.fn.writefile({ "", "-- FIXME: the second place" }, _G.fx.project .. "/main.lua", "a")
        _G.tasks_vault = _G.fx.tmp .. "/tasks"
        vim.fn.mkdir(_G.tasks_vault .. "/project/ROADMAP", "p")
        vim.fn.mkdir(_G.tasks_vault .. "/project/Backlog/TASKS", "p")
        vim.cmd.runtime("plugin/tasks_nvim.lua")
        require("tasks_nvim").setup({ vault = _G.tasks_vault, reminders = { on_start = false } })
        _G.files = ]] .. FILES,
      note = "the real tasks.nvim on an empty vault in a temp folder; main.lua has two findings of DEP-01",
    },
    { keys = ":Rules check --family=DEP<CR>", note = ":Rules check" },
    {
      expect = [[vim.bo.filetype == "rulesreport" and _G.buftext():find("DEP-01 -- 2 finding(s)", 1, true)
        and _G.buftext():find("t  make a task of the finding", 1, true) ~= nil]],
      note = "the report has both findings and names the key",
    },
    {
      lua = [[_G.report = vim.api.nvim_get_current_buf(); assert(vim.fn.search("main.lua:4:", "w") > 0)]],
      note = "on the second",
    },
    { keys = "t", note = "t" },
    {
      wait = FORM .. [[ and _G.buftext():find("\nTitle: DEP-01: No FIXME left\n", 1, true) ~= nil]],
      timeout = 10000,
      note = "the form of tasks.nvim opens with the rule as the title",
    },
    {
      expect = [[_G.buftext():find("FIXME: the second place", 1, true) and _G.buftext():find("main.lua:4", 1, true)
        and not _G.buftext():find("name it", 1, true)]],
      note = "it quotes this finding and its place, not the other one",
    },
    { expect = "_G.files == " .. FILES, note = "no task is written" },
    {
      lua = [[vim.cmd("bwipeout!")
        vim.api.nvim_set_current_win(vim.fn.win_findbuf(_G.report)[1])
        assert(vim.fn.search("DEP-01 -- 2 finding", "w") > 0)]],
      note = "back in the report, on the line of the rule",
    },
    { keys = "t", note = "t" },
    {
      wait = FORM .. [[ and _G.buftext():find("2 finding(s)", 1, true) and _G.buftext():find("FIXME: the second place", 1, true)
        and _G.buftext():find("name it", 1, true) ~= nil]],
      timeout = 10000,
      note = "the form quotes both findings",
    },
  },
}
