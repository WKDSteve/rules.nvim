---@module 'rules.report.event'
---@brief `User RulesChecked`: tell the rest of the editor how a check or a gate went.
---@description
--- Sent by the two entry points that report to a person (`require("rules").check_family` and `run_gate`, so
--- `:Rules check` and `:Rules gate`). The forms for scripts and CI (`*_json`, `*_work_list`, the command line, the
--- contract) send nothing. The data is a contract, described in docs/BINDINGS.md.

local M = {}

---@class Rules.CheckedData
---@field root string  the checked folder, absolute, forward slashes
---@field kind "family"|"gate"
---@field name string  the family prefix, or the name of the gate
---@field verdict "green"|"red"  red when a critical rule failed or could not run (the exit code of the JSON form)
---@field failed integer  how many rules failed or could not run, whatever their severity
---@field diff? string  the git ref a gate was limited to

--- The data of one run.
---@param kind "family"|"gate"
---@param name string
---@param root string|nil  defaults to the working directory
---@param results Rules.Result[]
---@param diff string|nil
---@return Rules.CheckedData
function M.data(kind, name, root, results, diff)
  local failed = 0
  for _, res in ipairs(results) do
    if res.status == "fail" or res.status == "error" then
      failed = failed + 1
    end
  end
  local abs = vim.fs.normalize(vim.fn.fnamemodify(root or vim.fn.getcwd(), ":p"), { expand_env = false })
  return {
    root = (abs:gsub("([^/:])/+$", "%1")),
    kind = kind,
    name = name,
    verdict = require("rules.report.json").exit_code(results) == 0 and "green" or "red",
    failed = failed,
    diff = diff,
  }
end

--- Send the event, later on the main loop: the report is shown first, and an autocommand that raises cannot stop it.
---@param kind "family"|"gate"
---@param name string
---@param root string|nil
---@param results Rules.Result[]
---@param diff string|nil
function M.send(kind, name, root, results, diff)
  local data = M.data(kind, name, root, results, diff)
  vim.schedule(function()
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "RulesChecked", modeline = false, data = data })
  end)
end

return M
