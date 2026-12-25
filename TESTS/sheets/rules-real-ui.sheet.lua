-- The questions and messages of rules.nvim with the real ui.nvim, as in the nvim config: :Rules retire, reinstate and
-- unwaive ask in ui.nvim's button dialog with No focused, `n` and `y` as keys, and :RulesVault in a vault that is a git
-- repository answers shortly after the command with a toast that tells what git says. rules-bindings-write and
-- rules-vault-status check the same commands without ui.nvim.

local steps = {
  {
    lua = [[assert(dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("ui.nvim"))
      dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
      -- which kit asked: ui.nvim's own `confirm`, called through
      _G.asked = 0
      local kit = require("ui.kit")
      local confirm = kit.confirm
      kit.confirm = function(...)
        _G.asked = _G.asked + 1
        return confirm(...)
      end
      _G.gone = function(id) return _G.read(_G.fx.lua .. "/_rules/DEP/" .. id .. ".md") == nil end
      _G.waivers = function() return _G.read(_G.fx.project .. "/.rules-waivers.json") or "" end]],
    note = "the real ui.nvim beside rules.nvim, on a fixture vault",
  },
}

local function add(step)
  steps[#steps + 1] = step
end

local count = 0
---Type `:line`, check the dialog, answer it with `key` and wait for `expect`.
local function ask(line, key, expect, note)
  count = count + 1
  add({ input = ":" .. line .. "<CR>", note = ":" .. line })
  add({ wait = [[_G.dialog() and _G.asked == ]] .. count, note = "ui.nvim's button dialog asks" })
  add({ expect = [[(_G.focused() or ""):find("^%W*No%W*$") ~= nil]], note = "No is the focused button" })
  add({ keys = key, note = "answer " .. key })
  add({ wait = "not _G.dialog() and (" .. expect .. ")", note = note })
end

ask("Rules retire DEP-02", "<CR>", [[not _G.gone("DEP-02")]], "<CR> is the focused No: the rule stays")
ask("Rules retire DEP-02", "n", [[not _G.gone("DEP-02")]], "n: the rule stays")
ask("Rules retire DEP-02", "y", [[_G.gone("DEP-02") and _G.said("retired DEP-02", true)]], "y: the rule is retired")
ask("Rules reinstate DEP-02", "n", [[_G.gone("DEP-02")]], "n: it stays retired")
ask("Rules reinstate DEP-02", "y", [[not _G.gone("DEP-02") and _G.said("reinstated DEP-02", true)]], "y: it is back")
add({ keys = ":Rules waive DEP-01 reason=legacy<CR>", note = "a waiver to remove" })
add({ expect = [[_G.waivers():find("DEP-01", 1, true) ~= nil]] })
ask("Rules unwaive DEP-01", "n", [[_G.waivers():find("DEP-01", 1, true) ~= nil]], "n: the waiver stays")
ask(
  "Rules unwaive DEP-01",
  "y",
  [[not _G.waivers():find("DEP-01", 1, true) and _G.said("removed the waiver of DEP-01", true)]],
  "y: the waiver is gone"
)

-- ---------- the toast of :RulesVault ----------
add({
  lua = [[_G.git(_G.fx.vault, { "init", "-q" })
    _G.git(_G.fx.vault, { "add", "-A" })
    _G.git(_G.fx.vault, { "commit", "-q", "-m", "rules" })
    local f = assert(io.open(_G.fx.lua .. "/_rules/DEP/DEP-02.md", "ab"))
    f:write("One more line.\n")
    f:close()
    require("lib.nvim.notify.popup").clear("rules")
    require("ui.kit.toast").clear()
    vim.cmd("messages clear")]],
  note = "the vault is a git repository with one change that is not committed; no toast is left on the screen",
})
add({ expect = [[not _G.screen():find("uncommitted", 1, true)]] })
add({ keys = ":RulesVault<CR>", note = "the person asks which vault is in use" })
add({
  wait = [[(function()
      local screen = _G.screen()
      if not (screen:find("Vault: ", 1, true) and screen:find("git: 1 uncommitted path(s)", 1, true)) then return false end
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
        if text:find("git: 1 uncommitted path(s)", 1, true) then
          return vim.api.nvim_win_get_config(win).relative ~= "" and text:find("rulesets: lua, native", 1, true) ~= nil
        end
      end
      return false
    end)()]],
  timeout = 5000,
  note = "within seconds a toast shows the vault, its rulesets and the uncommitted path",
})
add({
  expect = [[not _G.dialog() and vim.api.nvim_get_mode().mode == "n"
    and vim.fn.execute("messages"):find("Vault:", 1, true) == nil]],
  note = "it takes no focus, asks for no <CR> and does not go to :messages",
})

return {
  id = "rules.real-ui",
  title = "With the real ui.nvim the questions of :Rules are its button dialog and :RulesVault answers in a toast",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("ui.nvim")]],
      reason = "ui.nvim is not beside this checkout ($UI_NVIM_DIR unset)",
    },
  },
  steps = steps,
}
