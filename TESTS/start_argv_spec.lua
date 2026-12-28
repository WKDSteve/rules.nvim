-- The git of `:Rules check --diff` gets its argv from `lib.nvim.cross.executable.argv`: Windows would take a git.exe
-- of the current folder, the project that is checked, before the installed one.
describe("rules.engine.gate.start_diff", function()
  it("starts the resolved git", function()
    local name = "lib.nvim.cross.executable"
    local real, system, started = require(name), vim.system, {}
    local gate = require("rules.engine.gate")
    package.loaded[name] = setmetatable({
      argv = function(argv)
        local out = vim.list_extend({}, argv)
        out[1] = "resolved/" .. argv[1]
        return out
      end,
    }, { __index = real })
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(cmd)
      started[cmd[1]] = true
      return {
        wait = function()
          return { code = 0, signal = 0, stdout = "", stderr = "" }
        end,
      }
    end
    local ok, err = pcall(gate.start_diff, ".", "HEAD")
    vim.system = system
    package.loaded[name] = real
    assert(ok, err)
    assert.are.same({ ["resolved/git"] = true }, started)
  end)
end)
