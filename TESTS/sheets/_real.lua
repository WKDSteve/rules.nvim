-- TESTS/sheets/_real.lua -- the real plugins beside rules.nvim for the sheets that need them (rules-real-*.sheet.lua).
-- Not a sheet (`testing.sheet` only reads *.sheet.lua): it returns a function, `add("ui.nvim", ...)`, that puts the named
-- plugins on the runtimepath and says whether all were found. A sheet calls it in `requires` and in its first step. Each
-- is looked up in $<NAME>_DIR (ui.nvim -> $UI_NVIM_DIR), .deps/<name>, ../<name> and the lazy.nvim folder of the real
-- editor (only read). Where one is missing (the CI provides none) the sheet is a reported skip, never green; so these
-- sheets name no `feature`.

-- luacheck: globals vim

local MARKERS = {
  ["ui.nvim"] = "lua/ui",
  ["pickers.nvim"] = "lua/pickers",
  ["snacks.nvim"] = "lua/snacks",
  ["filetree.nvim"] = "lua/filetree",
  ["tasks.nvim"] = "lua/tasks_nvim",
}

local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2)))))

---@param name string
---@return string|nil
local function find(name)
  local dirs = { root .. "/.deps/" .. name, vim.fs.dirname(root) .. "/" .. name }
  local env = vim.env[(name:upper():gsub("[^%w]", "_")) .. "_DIR"]
  if env and env ~= "" then
    dirs = { env }
  elseif vim.env.LOCALAPPDATA then
    dirs[#dirs + 1] = vim.env.LOCALAPPDATA .. "/nvim-data/lazy/" .. name
  elseif vim.env.HOME then
    dirs[#dirs + 1] = vim.env.HOME .. "/.local/share/nvim/lazy/" .. name
  end
  for _, dir in ipairs(dirs) do
    if vim.fn.isdirectory(dir .. "/" .. MARKERS[name]) == 1 then
      return vim.fs.normalize(dir)
    end
  end
end

---@param ... string
---@return boolean found  false when one is missing: then nothing was added
return function(...)
  local found = {}
  for _, name in ipairs({ ... }) do
    found[#found + 1] = find(name)
  end
  if #found < select("#", ...) then
    return false
  end
  for _, dir in ipairs(found) do
    vim.opt.rtp:append(dir)
  end
  return true
end
