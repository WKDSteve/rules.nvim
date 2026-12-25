-- :RulesVault find and grep with the real pickers.nvim on snacks, as in the nvim config: the picker opens, it lists the
-- files (find) or the hits (grep) below the folder the word names and nothing beside it, and <CR> opens the row.
-- rules-bindings-vault.sheet.lua checks with a recorder which roots each word hands over.

return {
  id = "rules.real-pickers",
  title = ":RulesVault find and grep open the real pickers.nvim (snacks) on the ruleset or family they name",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 140 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("pickers.nvim", "snacks.nvim")]],
      reason = "pickers.nvim or snacks.nvim is not to be found ($PICKERS_NVIM_DIR / $SNACKS_NVIM_DIR unset)",
    },
    { lua = [[vim.fn.executable("rg") == 1]], reason = "ripgrep is not installed (the search of the picker)" },
  },
  steps = {
    {
      lua = [[assert(dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("pickers.nvim", "snacks.nvim"))
        _G.fx_real = { pickers = true }
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
        require("snacks").setup({ picker = { enabled = true } })
        require("pickers").setup({ engine = "snacks" })
        _G.shows = function(text) return _G.screen():find(text, 1, true) ~= nil end
        _G.open = function() return #Snacks.picker.get() end
        ---The files of the rows of the open picker, sorted, each by its name.
        _G.rows = function()
          local picker = Snacks.picker.get()[1]
          if not picker or picker:is_active() then return nil end
          local out = {}
          for _, item in ipairs(picker:items()) do out[#out + 1] = vim.fs.basename(item.file) end
          table.sort(out)
          return table.concat(out, " ")
        end]],
      note = "the real pickers.nvim on snacks, on a fixture vault",
    },

    { input = ":RulesVault find lua<CR>", note = ":RulesVault find lua" },
    {
      wait = [[_G.open() == 1 and _G.shows("lua>") and _G.rows() == "DEP-01.md DEP-02.md"]],
      timeout = 15000,
      note = "one picker with the prompt lua: the two rules of the ruleset, no retired one, no layout, no other ruleset",
    },
    { expect = [[_G.shows("DEP-01.md") and _G.shows("DEP-02.md") and not _G.shows("ERR-100")]], note = "on the screen" },
    { input = "DEP-02", note = "type a name" },
    { wait = [[_G.rows() == "DEP-02.md"]], timeout = 10000, note = "one row is left" },
    { input = "<CR>", note = "take it" },
    {
      wait = [[_G.open() == 0 and _G.bufpath() == _G.real(_G.fx.lua .. "/_rules/DEP/DEP-02.md")]],
      timeout = 10000,
      note = "the rule file is open",
    },

    { input = "<Esc>:RulesVault find ERR<CR>", note = ":RulesVault find ERR" },
    {
      wait = [[_G.open() == 1 and _G.shows("ERR>") and _G.rows() == "ERR-100.md"]],
      timeout = 15000,
      note = "the family of the other ruleset: its one rule",
    },
    { lua = [[Snacks.picker.get()[1]:close(); vim.cmd.stopinsert()]], note = "close it" },
    { wait = [[_G.open() == 0 and vim.api.nvim_get_mode().mode == "n"]], timeout = 5000 },

    { input = ":RulesVault grep DEP-01<CR>", note = ":RulesVault grep DEP-01" },
    {
      wait = [[_G.open() == 1 and _G.shows("DEP-01") and (_G.rows() or ""):find("DEP-01.md", 1, true) ~= nil
        and _G.rows():find("Dependencies.md", 1, true) ~= nil]],
      timeout = 15000,
      note = "the search runs for the id over the whole ruleset: the rule file and the layout that names it",
    },
    {
      expect = [[not _G.rows():find("ERR-100", 1, true) and not _G.rows():find("DEP-02", 1, true)]],
      note = "no file without the id",
    },
    { lua = [[Snacks.picker.get()[1]:close(); vim.cmd.stopinsert()]], note = "close it" },
    { wait = [[_G.open() == 0]], timeout = 5000 },
  },
  manual = {
    "In the real editor with the real config of snacks: the picker looks as its other pickers do",
  },
}
