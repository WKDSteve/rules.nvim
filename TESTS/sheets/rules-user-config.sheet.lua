-- The read-only commands of `:Rules` and `:RulesVault` in the installed config, on the real rules vault: each one
-- answers within 10 s, the pickers (snacks), the explorer and the + register show what was named. Local only: a sheet
-- on the user's config is a skip on CI. What the commands report on fixtures is checked by rules-bindings-read and
-- rules-bindings-vault, the time on 120 rules by rules-answer-time.
--
-- Nothing is written: no command of the sheet changes the vault or the checkout, and the `+` register goes to a
-- provider that records (the system clipboard is not touched).

local LIMIT_MS = 10000

local steps = {
  {
    lua = [[_G.clip = {}
      local function copy(lines) _G.clip[#_G.clip + 1] = table.concat(lines, "\n") end
      local function paste() return vim.split(_G.clip[#_G.clip] or "", "\n"), "v" end
      vim.g.clipboard = { name = "sheet", copy = { ["+"] = copy, ["*"] = copy }, paste = { ["+"] = paste, ["*"] = paste } }
      if vim.g.loaded_clipboard_provider then
        vim.g.loaded_clipboard_provider = nil
        vim.cmd("runtime autoload/provider/clipboard.vim")
      end
      vim.o.swapfile = false
      local vault = vim.env.RULES_VAULT or (vim.env.REPOS_DIR .. "/rules-vault")
      _G.vault = vim.fs.normalize(vim.uv.fs_realpath(vault) or vault)
      _G.real = function(path) return vim.fs.normalize(vim.uv.fs_realpath(path) or path) end
      _G.bufpath = function() return _G.real(vim.api.nvim_buf_get_name(0)) end
      _G.start = function() _G.t0 = vim.uv.hrtime() end
      _G.quick = function()
        local ms = (vim.uv.hrtime() - _G.t0) / 1e6
        if ms > ]] .. LIMIT_MS .. [[ then error(("answered after %d ms"):format(ms), 0) end
        return true
      end
      _G.buftext = function() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
      _G.screen = function()
        vim.cmd("redraw")
        local rows = {}
        for row = 1, vim.o.lines do
          local cells = {}
          for col = 1, vim.o.columns do cells[#cells + 1] = vim.fn.screenstring(row, col) end
          rows[#rows + 1] = table.concat(cells)
        end
        return table.concat(rows, "\n")
      end
      _G.pickers_open = function() return package.loaded["snacks"] and #require("snacks").picker.get() or 0 end
      ---The names of the files in the rows of the open picker, nil while it still searches.
      _G.picker_rows = function()
        local picker = require("snacks").picker.get()[1]
        if not picker or picker:is_active() then return nil end
        local out = {}
        for _, item in ipairs(picker:items()) do out[#out + 1] = vim.fs.basename(item.file) end
        return table.concat(out, " ")
      end]],
    note = "the clipboard records, the vault is the real one",
  },
}

local function add(step)
  steps[#steps + 1] = step
end

---Type `:cmd`, wait for `answer` and expect it within the limit.
local function timed(cmd, answer, note)
  add({ lua = "_G.start()" })
  add({ input = ":" .. cmd .. "<CR>", note = ":" .. cmd })
  add({ wait = answer, timeout = 60000, note = note })
  add({ expect = "_G.quick()", note = "within " .. LIMIT_MS / 1000 .. " s" })
end

local REPORT = [[vim.bo.filetype == "rulesreport" and ]]

timed("Rules stats", REPORT .. [[(tonumber(_G.buftext():match("(%d+) rule%(s%) loaded")) or 0) > 100
    and _G.buftext():find("ERR", 1, true) ~= nil]], "the overview over the rules of the vault")
add({ input = ":tabclose<CR>" })

timed(
  "Rules check --family=ERR",
  REPORT .. [[_G.buftext():find("ERR-", 1, true) ~= nil]],
  "the report of the family over this checkout"
)
add({ input = ":tabclose<CR>" })

timed("Rules gate review", REPORT .. [[_G.buftext():find("ERR-", 1, true) ~= nil]], "the report of the review gate")
add({ input = ":tabclose<CR>" })

timed(
  "RulesVault find lua",
  [[_G.pickers_open() == 1 and (_G.picker_rows() or ""):find("%u+%-%d+%.md") ~= nil]],
  "a snacks picker that lists rule files"
)
add({ lua = [[require("snacks").picker.get()[1]:close(); vim.cmd.stopinsert()]] })
add({ wait = [[_G.pickers_open() == 0 and vim.api.nvim_get_mode().mode == "n"]], timeout = 5000 })

timed(
  "RulesVault grep DEP-01",
  [[_G.pickers_open() == 1 and (_G.picker_rows() or ""):find("DEP-01.md", 1, true) ~= nil]],
  "a snacks picker with the hits, the rule file among them"
)
add({ lua = [[require("snacks").picker.get()[1]:close(); vim.cmd.stopinsert()]] })
add({ wait = [[_G.pickers_open() == 0 and vim.api.nvim_get_mode().mode == "n"]], timeout = 5000 })

add({ expect = [[not _G.screen():find("DEP-02.md", 1, true)]], note = "nothing shows the family yet" })
timed(
  "RulesVault open DEP",
  [[_G.screen():find("DEP-01.md", 1, true) ~= nil and _G.screen():find("DEP-02.md", 1, true) ~= nil]],
  "the explorer shows the rules of the family"
)

timed(
  "RulesVault clipboard DEP-01",
  [[_G.real(vim.fn.getreg("+")) == _G.vault .. "/rulesets/lua/_rules/DEP/DEP-01.md"]],
  "the path of the rule file is in +"
)

return {
  id = "rules.user-config",
  title = ":Rules and :RulesVault (read only) answer within 10 s in the installed config on the real rules vault",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  config = "user",
  sizes = { { rows = 40, cols = 160 } },
  requires = {
    {
      lua = [[(vim.env.REPOS_DIR or "") ~= ""]],
      reason = "$REPOS_DIR is not set (the config names its rulesets from it)",
    },
    { lua = [[vim.fn.executable("rg") == 1]], reason = "ripgrep is not installed (the search of the picker)" },
  },
  steps = steps,
}
