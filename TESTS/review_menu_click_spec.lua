-- TESTS/review_menu_click_spec.lua -- the right-click menu of `:Rules review`: it acts on the proposal under the
-- pointer, and there is none below the last line, though the last line belongs to a proposal.
--
-- A headless run has no pointer, so an embedded Neovim with an attached screen gets real clicks (`nvim_input_mouse`).
-- `contextmenu.open` is a stand-in there that keeps the items.

describe(":Rules review, right click", function()
  it("acts on the clicked proposal, and on none below the last line", function()
    local tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    local env = {}
    for _, name in ipairs({ "STATE", "DATA", "CACHE", "CONFIG" }) do
      env["XDG_" .. name .. "_HOME"] = tmp .. "/" .. name:lower()
    end
    local chan = vim.fn.jobstart({ vim.v.progpath, "--embed", "--clean", "-n", "-i", "NONE" }, { rpc = true, env = env })
    assert(chan > 0, "could not start an embedded Neovim")

    local function lua(code, ...)
      return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
    end

    ---Right-click a screen cell (1-based). Answers the names of the menu, one string, "" when none opened.
    ---@param row integer
    ---@param col integer
    ---@return string
    local function click(row, col)
      lua("_G.ITEMS, _G.SEEN = {}, false")
      vim.rpcrequest(chan, "nvim_command", "redraw")
      vim.rpcrequest(chan, "nvim_input_mouse", "right", "press", "", 0, row - 1, col - 1)
      vim.rpcrequest(chan, "nvim_input_mouse", "right", "release", "", 0, row - 1, col - 1)
      vim.wait(3000, function()
        return lua("return _G.SEEN")
      end, 5)
      assert(lua("return _G.SEEN"), "the click was not read")
      return lua([[
        return table.concat(vim.tbl_map(function(item) return item.name end, _G.ITEMS), ", ")
      ]])
    end

    local done, err = pcall(function()
      vim.rpcrequest(chan, "nvim_ui_attach", 120, 30, {})
      lua("vim.o.runtimepath = ...", vim.o.runtimepath)
      lua([[
        vim.o.mouse, vim.o.mousemodel, vim.o.mousetime = "a", "extend", 0
        vim.notify = function() end
        local contextmenu = require("lib.nvim.contextmenu")
        contextmenu.open = function(items) _G.ITEMS = items end
        -- a lib.nvim whose bind_buffer does not tell the provider what was clicked is older than this spec
        local bind = contextmenu.bind_buffer
        contextmenu.bind_buffer = function(buf, provider, opts)
          return bind(buf, function(...)
            _G.TOLD = select("#", ...) > 0
            return provider(...)
          end, opts)
        end
        vim.on_key(function(key)
          if vim.fn.keytrans(key):find("RightRelease") then
            vim.schedule(function() _G.SEEN = true end)
          end
        end)
      ]])
      lua([[
        local function proposal(id)
          return {
            rule = { id = id },
            result = { status = "compliant", findings = {}, checked = { "a.lua" }, unchecked = {}, dropped = {} },
          }
        end
        require("rules.agent").list = function() return { proposal("DEP-01"), proposal("DEP-02") } end
        require("rules.report.review").open("/project")
      ]])
      local at = lua([[
        vim.cmd("redraw") -- the review opens a tab page: the tabline takes a row from here on
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        for i, line in ipairs(lines) do
          if line:find("DEP-02", 1, true) then
            return { second = vim.fn.screenpos(0, i, 1).row, below = vim.fn.screenpos(0, #lines, 1).row + 2 }
          end
        end
      ]])

      assert.are.equal("DEP-02", click(at.second, 5):match("^[^,]+"))
      if not lua("return _G.TOLD") then
        print("n/a  lib.nvim's contextmenu.bind_buffer does not tell what was clicked (older checkout)")
        return
      end
      assert.are.equal("", click(at.below, 5))
    end)
    vim.fn.jobstop(chan)
    vim.fn.jobwait({ chan }, 3000)
    vim.fn.delete(tmp, "rf")
    if not done then
      error(err, 0)
    end
  end)
end)
