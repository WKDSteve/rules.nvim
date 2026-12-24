-- TESTS/open_literal_spec.lua -- `:Rules show` and <CR> in `:Rules review` open the file itself, whatever a folder on
-- the way is called: a blank, a `$NAME` with that variable set, a line break, a leading `+`, `%`, `#`, `|`.
---@diagnostic disable: duplicate-set-field, need-check-nil
local agent = require("rules.agent")
local review = require("rules.report.review")
local rules = require("rules")

local NAME = "RULES_NVIM_OPEN_SPEC"
local MARK = "let rules_open_spec = 1" -- a global variable; without `g:`, as Windows takes no `:` in a name
local names = { "a b", "$" .. NAME, "+" .. MARK, "50%", "a#b", "a'b" }
if vim.fn.has("win32") == 0 then
  -- the last one: `:edit` reads "`=" in its argument as the start of an expression, escaped or not
  vim.list_extend(names, { "a\n" .. MARK, "a|" .. MARK, "`=(`" })
end

describe("a file is opened by its name, by the letter", function()
  local base, origin, home
  local saved_find, saved_list = rules.find_rule, agent.list

  ---Back to the one window and the buffer the spec started in.
  local function clear()
    vim.api.nvim_set_current_win(home)
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if buf ~= origin then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
  end

  before_each(function()
    origin, home = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
    base = vim.fn.tempname()
    vim.env[NAME] = "val"
    for _, name in ipairs(vim.list_extend({ "val" }, names)) do
      vim.fn.mkdir(base .. "/" .. name, "p")
      local f = assert(io.open(base .. "/" .. name .. "/a.txt", "wb"))
      f:write("one\ntwo\n")
      f:close()
    end
    base = vim.fs.normalize(assert(vim.uv.fs_realpath(base)), { expand_env = false })
    pcall(vim.api.nvim_del_user_command, "Rules")
    pcall(vim.api.nvim_del_user_command, "RulesVault")
    rules.setup({ rulesets = {} })
  end)

  after_each(function()
    rules.find_rule, agent.list = saved_find, saved_list
    vim.env[NAME] = nil
    vim.g.rules_open_spec = nil
    clear()
    pcall(vim.api.nvim_del_user_command, "Rules")
    pcall(vim.api.nvim_del_user_command, "RulesVault")
    vim.fn.delete(base, "rf")
  end)

  ---@param open fun(dir: string)
  local function each(open)
    local bad = {}
    for _, name in ipairs(names) do
      clear()
      vim.cmd.tabnew() -- `:edit` would take the empty buffer of the spec for the file
      local dir = base .. "/" .. name
      local ok, err = pcall(open, dir)
      local shown, line = vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0)[1]
      if not ok or vim.fs.normalize(shown, { expand_env = false }) ~= dir .. "/a.txt" or line ~= 2 then
        bad[#bad + 1] = ("%s: %s, shown %s:%d"):format(vim.inspect(name), ok and "opened" or tostring(err), shown, line)
      end
      assert.is_nil(vim.g.rules_open_spec, "nothing of the name is run: " .. name)
    end
    assert.are.same({}, bad)
  end

  it(":Rules show", function()
    each(function(dir)
      rules.find_rule = function(id)
        return { id = id, source_file = dir .. "/a.txt", source_line = 2 }
      end
      vim.cmd("Rules show DEP-01")
    end)
  end)

  it("<CR> in the review", function()
    each(function(dir)
      agent.list = function()
        return {
          {
            rule = { id = "DEP-01" },
            result = { status = "violation", findings = { { file = "a.txt", line = 2, quote = "two" } }, dropped = {} },
          },
        }
      end
      local buf = review.open(dir)
      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      vim.api.nvim_buf_call(buf, function()
        vim.fn.maparg("<CR>", "n", false, true).callback()
      end)
    end)
  end)
end)
