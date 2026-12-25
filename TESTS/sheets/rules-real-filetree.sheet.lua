-- :RulesVault open with a folder and the real filetree.nvim (its own tree, adapter "native"), as in the nvim config:
-- `:Filetree open` is used, the open tree moves to the folder of the family. rules-bindings-vault.sheet.lua checks the same
-- command without :Filetree (the editor's own explorer).

return {
  id = "rules.real-filetree",
  title = ":RulesVault open DEP opens the folder of the family in the real filetree.nvim",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("filetree.nvim", "ui.nvim")]],
      reason = "filetree.nvim or ui.nvim is not beside this checkout ($FILETREE_NVIM_DIR / $UI_NVIM_DIR unset)",
    },
  },
  steps = {
    {
      lua = [[assert(dofile(vim.fn.getcwd() .. "/TESTS/sheets/_real.lua")("filetree.nvim", "ui.nvim"))
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
        vim.g.have_nerd_font = false
        require("filetree").setup({
          adapter = "native",
          native = { watch = false, group_empty_dirs = false },
          features = {
            file_watcher = { enabled = false },
            auto_reveal = { enabled = false },
            git_status = { enabled = false },
          },
        })
        _G.tree = require("filetree").adapter()
        ---The text of the tree window, "" while it is closed.
        _G.shown = function()
          local win = _G.tree.is_open() and _G.tree.get_winid()
          if not win then return "" end
          return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
        end
        _G.root = function() return _G.tree.is_open() and _G.real(_G.tree.get_root_path()) or nil end]],
      note = "the real filetree.nvim with its own tree; watcher, git and auto-reveal off",
    },
    { expect = [[vim.fn.exists(":Filetree") == 2 and not _G.tree.is_open()]], note = ":Filetree is there, no tree is open" },
    {
      lua = [[_G.edit = vim.api.nvim_get_current_win(); _G.buf = vim.api.nvim_get_current_buf(); _G.tree.open_cwd()]],
      note = "the tree of the person, on the project (see `manual`)",
    },
    { wait = [[_G.root() == _G.real(_G.fx.project)]], timeout = 10000, note = "it is open there" },
    { keys = ":RulesVault open DEP<CR>", note = ":RulesVault open DEP" },
    {
      wait = [[_G.root() == _G.real(_G.fx.lua .. "/_rules/DEP") and _G.shown():find("DEP-01.md", 1, true)
        and _G.shown():find("DEP-02.md", 1, true) ~= nil]],
      timeout = 10000,
      note = "the tree moves to the folder of the family and shows its rules",
    },
    {
      expect = [[_G.tree.get_winid() ~= _G.edit and vim.api.nvim_win_get_buf(_G.edit) == _G.buf]],
      note = "in its own window: the buffer the person had stays where it is (no `:edit` of the folder)",
    },
    { keys = ":RulesVault open lua layouts<CR>", note = ":RulesVault open lua layouts" },
    {
      wait = [[_G.root() == _G.real(_G.fx.lua .. "/_layouts") and _G.shown():find("Dependencies.md", 1, true) ~= nil]],
      timeout = 10000,
      note = "the tree moves to the layouts of the ruleset",
    },
  },
  manual = {
    "With no tree open: `:Filetree open <folder>` of filetree.nvim's own tree sets the root and opens no window, so "
      .. ":RulesVault open DEP shows nothing. Once filetree.nvim opens it, drop the step that opens the tree first",
  },
}
