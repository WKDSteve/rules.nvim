-- The form of :Rules new as a person fills it in (docs/BINDINGS.md "The form"): `g?` lists the keys, <C-s> on an
-- unfinished form says what is missing, <Space> and <CR> tick the one severity, <C-s> shows what would be made and asks,
-- "Back to the form" is the answer the dialog starts on, and only "Create the rule" writes. On the fixture vault of
-- TESTS/sheets/_bindings.lua. The same dialog with the real ui.nvim is in rules-real-ui.sheet.lua.

local FILE = [[_G.fx.lua .. "/_rules/DEP/DEP-04.md"]]
local IN_FORM = [[vim.api.nvim_buf_get_name(0) == "rules://rule-new"]]

return {
  id = "rules.new-form",
  title = ":Rules new DEP: the form is filled in with its keys, <C-s> shows the rule and asks, then it is made",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 34, cols = 120 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")]],
      note = "rules.setup as in the nvim config, on a fixture vault; the cwd is the fixture project",
    },
    { keys = ":Rules new DEP<CR>", note = "the family only: the form opens" },
    {
      expect = IN_FORM .. [[ and _G.buftext():find("\nFamily: DEP\n", 1, true)
        and vim.api.nvim_get_current_line() == "Title: "]],
      note = "the family is filled in, the cursor stands on the free title",
    },

    -- g?
    { keys = "g?", note = "g? asks for the keys" },
    {
      wait = [[_G.said("<Space> / <CR>%s+tick or untick.*<C%-s>%s+check the form.*q / <C%-q>%s+cancel.*g%?%s+this help")]],
      note = "it lists the keys in force and what they do",
    },
    { lua = [[require("lib.nvim.notify.popup").dismiss()]], note = "close the help" },

    -- <C-s> on an unfinished form
    { keys = "<C-s>", note = "<C-s> too early" },
    {
      expect = IN_FORM .. [[ and not _G.dialog() and vim.fn.getline(1):sub(1, 1) == "!"
        and _G.buftext():lower():find("!%s[^\n]*title") and _G.buftext():lower():find("!%s[^\n]*severity")]],
      note = "the form names the missing title and the missing severity, nothing is asked",
    },

    -- <Space> and <CR> on the severities
    { lua = [[vim.fn.search("recommended$", "w")]], note = "the cursor on recommended" },
    { keys = "<Space>", note = "<Space> ticks it" },
    {
      expect = [[_G.buftext():find("- [ ] critical\n- [x] recommended\n- [ ] nice-to-have", 1, true) ~= nil]],
      note = "recommended is ticked",
    },
    { keys = "<Space>", note = "<Space> again" },
    { expect = [[_G.buftext():find("[x]", 1, true) == nil]], note = "takes the tick away" },
    { keys = "<Space>", note = "ticked once more" },
    { lua = [[vim.fn.search("critical$", "w")]], note = "the cursor on critical" },
    { keys = "<CR>", note = "<CR> ticks as well" },
    {
      expect = [[_G.buftext():find("- [x] critical\n- [ ] recommended\n- [ ] nice-to-have", 1, true) ~= nil]],
      note = "critical is ticked and recommended is not: one tick",
    },
    { lua = [[vim.fn.search("^Title:", "w"); vim.fn.cursor(0, 1)]], note = "the cursor on the title line" },
    { keys = "<Space>", note = "<Space> away from the severities" },
    {
      expect = [[vim.fn.col(".") == 2 and _G.buftext():find("- [x] critical", 1, true) ~= nil]],
      note = "is what it always is, one column to the right; the tick stays",
    },

    -- title and text, <C-s> from insert mode
    { keys = "AShip a lock file<Esc>", note = "type the title" },
    { lua = [[vim.fn.search("^Place:", "w")]], note = "the cursor on the place" },
    { keys = "Aafter DEP-01<Esc>", note = "type the place" },
    { input = "GoOne lock file per project.<C-s>", note = "type the text, then <C-s> while still inserting" },
    { wait = [[_G.dialog()]], note = "it asks" },
    {
      expect = [[(function()
          local t = _G.buftext()
          return t:find("Create this rule?", 1, true) and t:find("id%s+DEP%-04") and t:find("severity%s+critical")
            and t:find("title%s+Ship a lock file") and t:find("lua/_rules/DEP/DEP-04.md", 1, true)
            and t:find("place%s+Dependencies.md")
        end)() ~= nil]],
      note = "the question shows what would be made: id, severity, title, file and place",
    },
    { expect = "_G.read(" .. FILE .. ") == nil", note = "nothing is written yet" },
    { expect = [[(_G.focused() or ""):find("Back to the form", 1, true) ~= nil]], note = "the way back is focused" },
    { keys = "<CR>", note = "<CR> takes it" },
    {
      wait = "not _G.dialog() and " .. IN_FORM .. [[ and _G.said("rule not created: the form is still open", true)]],
      note = "back in the form",
    },
    {
      expect = [[_G.buftext():find("Title: Ship a lock file", 1, true)
        and _G.buftext():find("One lock file per project.", 1, true)
        and _G.buftext():find("- [x] critical", 1, true) and _G.buftext():sub(1, 1) ~= "!" and _G.read(]]
        .. FILE
        .. [[) == nil]],
      note = "everything typed is there, the old report is gone, no rule was made",
    },
    { input = "<C-s>", note = "<C-s> in normal mode" },
    { wait = [[_G.dialog()]], note = "it asks again" },
    { keys = "l<CR>", note = "the other button: Create the rule" },
    { wait = "not _G.dialog() and _G.read(" .. FILE .. ") ~= nil", note = "the rule is made" },
    {
      expect = [[(function()
          local t = _G.read(]] .. FILE .. [[)
          return t:find("severity: critical", 1, true) and t:find("Ship a lock file", 1, true)
            and t:find("One lock file per project.", 1, true)
        end)() ~= nil]],
      note = "with the severity, the title and the text of the form",
    },
    {
      expect = [[_G.read(_G.fx.lua .. "/_layouts/Dependencies.md"):find("{{rule DEP-04}}", 1, true)
        and _G.bufpath() == _G.real(]] .. FILE .. [[) and vim.fn.bufexists("rules://rule-new") == 0
        and _G.said("created DEP-04 in Dependencies.md", true)]],
      note = "it stands in the layout, its file is open and the form is gone",
    },
  },
}
