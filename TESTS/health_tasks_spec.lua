-- `:checkhealth rules` says whether tasks.nvim, the optional home of a task out of a finding, is there.

local function health_lines()
  local lines = {}
  local real = vim.health
  local function add(msg)
    lines[#lines + 1] = tostring(msg)
  end
  vim.health = { start = add, ok = add, warn = add, error = add, info = add }
  local ok, err = pcall(function()
    package.loaded["rules.health"] = nil
    require("rules.health").check()
  end)
  vim.health = real
  assert(ok, err)
  return table.concat(lines, "\n")
end

describe("health: tasks.nvim", function()
  local real_get, loaded

  before_each(function()
    real_get, loaded = vim.api.nvim_get_runtime_file, package.loaded["tasks_nvim"]
    package.loaded["tasks_nvim"] = nil
  end)

  after_each(function()
    vim.api.nvim_get_runtime_file, package.loaded["tasks_nvim"] = real_get, loaded
  end)

  local function stub(found)
    vim.api.nvim_get_runtime_file = function(name, all)
      if name == "lua/tasks_nvim/init.lua" then
        return found and { "/x/lua/tasks_nvim/init.lua" } or {}
      end
      return real_get(name, all)
    end
  end

  it("says what is missing without it", function()
    stub(false)
    assert.is_truthy(health_lines():find("tasks.nvim not installed", 1, true))
  end)

  it("names it when it is on the runtimepath, without loading it", function()
    stub(true)
    assert.is_truthy(health_lines():find("tasks.nvim -- `t` in a report", 1, true))
    assert.is_nil(package.loaded["tasks_nvim"])
  end)
end)
