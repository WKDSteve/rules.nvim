---@module 'rules.report.task'
---@brief A task out of a finding of the report: hands it to tasks.nvim, whose form the person confirms.
---@description
--- The report of `:Rules check` and `:Rules gate` maps `t`. rules.nvim writes no task and knows no vault: it calls
--- `require("tasks_nvim").autocreate(ctx)`, the door tasks.nvim has for other plugins. tasks.nvim is optional; without it
--- (or with one that has no such door) the key says so and nothing else happens.

local notify = require("rules.util.notify")

local M = {}

---How many findings of one rule the text lists; the rest is a count.
M.MAX_LISTED = 50

---@param rule Rules.ParsedRule
---@return string
local function name_of(rule)
  -- the engine's title is the heading text, "`DEP-06` — the title": the id is named in front already
  local title = rule.title and (rule.title:gsub("^`" .. vim.pesc(rule.id) .. "`%s*—%s*", ""))
  return title and title ~= "" and ("%s: %s"):format(rule.id, title) or rule.id
end

---What tasks.nvim gets: one finding, or every finding of the rule.
---@param res Rules.Result
---@param finding? Rules.Finding  # nil: all of them
---@return table ctx
function M.context(res, finding)
  local rule = res.rule
  local head = ("Rule %s (%s)"):format(name_of(rule), rule.severity)
  if finding then
    return {
      plugin = "rules.nvim",
      title = name_of(rule),
      text = head .. "\n\n" .. finding.text,
      file = vim.fn.fnamemodify(finding.file, ":p"),
      line = finding.line >= 1 and finding.line or nil,
    }
  end
  local text = { ("%s: %d finding(s)"):format(head, #res.findings), "" }
  for i, f in ipairs(res.findings) do
    if i > M.MAX_LISTED then
      text[#text + 1] = ("... and %d more"):format(#res.findings - M.MAX_LISTED)
      break
    end
    text[#text + 1] = ("%s:%d: %s"):format(f.file, f.line, f.text)
  end
  local first = res.findings[1]
  return {
    plugin = "rules.nvim",
    title = name_of(rule),
    text = table.concat(text, "\n"),
    -- the place of a rule with several findings is its first one: the area of the task comes from the repository of the file
    file = first and vim.fn.fnamemodify(first.file, ":p") or nil,
    line = first and first.line >= 1 and first.line or nil,
  }
end

---Open the task form of tasks.nvim for it.
---@param res Rules.Result
---@param finding? Rules.Finding
---@return boolean handed_over
function M.create(res, finding)
  local ok, tasks = pcall(require, "tasks_nvim")
  if not ok or type(tasks) ~= "table" or type(tasks.autocreate) ~= "function" then
    notify.warn("a task out of a finding needs tasks.nvim (with `autocreate`)")
    return false
  end
  local done, err = tasks.autocreate(M.context(res, finding))
  if not done then
    notify.error("no task: " .. tostring(err))
    return false
  end
  return true
end

return M
