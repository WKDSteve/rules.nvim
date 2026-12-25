-- :RulesVault clipboard and cdx reach the system clipboard: the editor uses xclip, as on a real desktop, but the X server
-- is an Xvfb of this sheet (no window, no key of the machine, its own selection), and a second program (xclip -o)
-- reads it back. The clipboard of the person is never touched: $DISPLAY and $WAYLAND_DISPLAY are replaced before
-- anything copies. rules-bindings-vault.sheet.lua checks the texts with a recording provider on every system.

local ON_X = [[(function()
  local done = vim.system({ "xclip", "-o", "-selection", "clipboard" }, { text = true }):wait(5000)
  return done.code == 0 and done.stdout or "xclip: " .. (done.stderr or "no answer")
end)()]]

return {
  id = "rules.real-clipboard",
  title = ":RulesVault clipboard and cdx put their text into the system clipboard (xclip on an X server of its own)",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = [[vim.fn.has("linux") == 1 and vim.fn.executable("Xvfb") == 1 and vim.fn.executable("xclip") == 1
        and vim.fn.executable("timeout") == 1]],
      reason = "needs Linux with Xvfb and xclip (an X server of its own: the real clipboard is never used)",
    },
  },
  steps = {
    {
      -- `timeout`: the server ends with the editor (the job is stopped), and by itself should the editor be killed
      lua = [[vim.env.WAYLAND_DISPLAY = nil
        vim.env.DISPLAY = ":none"
        vim.g.clipboard = nil -- the recording provider of testing.nvim
        _G.display = ""
        _G.server = vim.fn.jobstart(
          { "timeout", "-k", "2", "90", "Xvfb", "-displayfd", "1", "-screen", "0", "320x200x24", "-nolisten", "tcp" },
          { on_stdout = function(_, data) _G.display = _G.display .. table.concat(data, "\n") end }
        )
        assert(_G.server > 0, "Xvfb did not start")]],
      note = "an X server for this sheet, on a free display",
    },
    { wait = [[_G.display:match("^%d+\n") ~= nil]], timeout = 20000, note = "it is up and says its number" },
    {
      lua = [[vim.env.DISPLAY = ":" .. vim.trim(_G.display)
        _G.fx_real = { clipboard = true }
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")]],
      note = "the editor on that display, without a provider of the sheet",
    },
    { expect = [[vim.fn["provider#clipboard#Executable"]() == "xclip"]], note = "the editor copies with xclip" },
    { keys = ":RulesVault clipboard DEP-01 --link<CR>", note = ":RulesVault clipboard DEP-01 --link" },
    {
      wait = ON_X .. [[ == "[DEP-01](" .. _G.real(_G.fx.lua .. "/_rules/DEP/DEP-01.md") .. ")"]],
      timeout = 10000,
      note = "another program reads the link from the clipboard",
    },
    { keys = ":RulesVault cdx DEP<CR>", note = ":RulesVault cdx DEP" },
    {
      wait = ON_X .. [[:find("Read " .. _G.real(_G.fx.lua .. "/_rules/DEP"), 1, true) == 1]],
      timeout = 10000,
      note = "and the prompt for an agent session",
    },
    {
      lua = [[vim.fn.jobstop(_G.server); assert(vim.fn.jobwait({ _G.server }, 5000)[1] ~= -1, "Xvfb still runs")]],
      note = "the X server is gone",
    },
  },
}
