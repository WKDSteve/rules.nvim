---@module 'rules.report.buffer'
---@brief Human-readable report: one line per checked rule, plus a worklist
--- section for rules with no automated check.
---@description
--- A "manual" rule never gets a pass/fail line here — that would be exactly
--- the fake verdict this plugin's whole concept exists to avoid. It gets a
--- worklist entry instead, pointing back at its source file and line.

local notify = require("rules.util.notify")
local window = require("rules.report.window")

local M = {}

---@type table<string, string>
local ICON = { critical = "🔴", recommended = "🟡", ["nice-to-have"] = "🟢" }

--- Render a run's results as plain text lines.
---@param results Rules.Result[]
---@return string[] lines
---@return table<integer, { result: Rules.Result, finding?: Rules.Finding }> owner  the failed rule or finding of a line
function M.render(results)
  local owner = {}
  local lines = { "rules.nvim report", "" }
  local manual = {}

  for _, res in ipairs(results) do
    local icon = ICON[res.rule.severity] or "?"
    if res.status == "manual" then
      manual[#manual + 1] = res
    elseif res.status == "pass" then
      lines[#lines + 1] = ("%s %s -- ok"):format(icon, res.rule.id)
    elseif res.status == "waived" then
      local scope = ""
      if res.waiver_expires then
        scope = scope .. (", until %s"):format(res.waiver_expires)
      end
      if res.waiver_paths then
        scope = scope .. (", only in %s"):format(table.concat(res.waiver_paths, ", "))
      end
      lines[#lines + 1] = ("⚪ %s -- waived (%s%s): %d finding(s) suppressed"):format(
        res.rule.id,
        res.waiver_reason,
        scope,
        #res.findings
      )
    elseif res.status == "error" then
      local msg = res.findings[1] and res.findings[1].text or "?"
      lines[#lines + 1] = ("%s %s -- check errored (%s)"):format(icon, res.rule.id, msg)
    else
      lines[#lines + 1] = ("%s %s -- %d finding(s)"):format(icon, res.rule.id, #res.findings)
      owner[#lines] = { result = res }
      for _, f in ipairs(res.findings) do
        lines[#lines + 1] = ("      %s:%d: %s"):format(f.file, f.line, f.text)
        owner[#lines] = { result = res, finding = f }
      end
    end
    local partial = res.partial_waiver
    if partial then
      lines[#lines + 1] = ("      %d more finding(s) waived in %s (%s)"):format(
        partial.suppressed,
        table.concat(partial.paths, ", "),
        partial.reason
      )
    end
    local expired = res.expired_waiver
    if expired then
      lines[#lines + 1] = ("      waiver expired on %s (%s): renew it or remove it"):format(expired.expires, expired.reason)
    end
  end

  ---@param title string
  ---@param unjudged boolean
  local function by_hand(title, unjudged)
    local head = false
    for _, res in ipairs(manual) do
      if (res.unjudged == true) == unjudged then
        if not head then
          head = true
          lines[#lines + 1] = ""
          lines[#lines + 1] = title
        end
        local icon = ICON[res.rule.severity] or "?"
        lines[#lines + 1] = ("%s %s (%s:%d)"):format(icon, res.rule.id, res.rule.source_file, res.rule.source_line)
      end
    end
  end
  by_hand("-- not checked: the findings name no file that could be in the diff --", true)
  by_hand("-- no automated check, review by hand --", false)

  -- `nvim_buf_set_lines` refuses a newline inside a line. A finding can carry one: a `lua_predicate` that lists
  -- several things in its text, or a grep hit on a line with a NUL byte (`readfile` hands the NUL over as a newline).
  for i, line in ipairs(lines) do
    lines[i] = (line:gsub("[\r\n]+", " "))
  end

  return lines, owner
end

--- Open the report as a scratch buffer -- reuses a still-open report
--- window if one exists (see `rules.report.window`), opens a new tab
--- otherwise. `t` makes a task of the finding under the cursor, or of all findings on the line of a rule
--- (`rules.report.task`); the last line says so where `:Tasks` exists.
---@param results Rules.Result[]
---@return nil
function M.open(results)
  local lines, owner = M.render(results)
  if next(owner) and vim.fn.exists(":Tasks") == 2 then
    vim.list_extend(lines, { "", "t  make a task of the finding (or of the rule) under the cursor" })
  end
  window.open(lines, {
    t = {
      desc = "rules report: make a task of the finding under the cursor",
      fn = function()
        local at = owner[vim.api.nvim_win_get_cursor(0)[1]]
        if at then
          require("rules.report.task").create(at.result, at.finding)
        else
          notify.info("put the cursor on a finding or a failed rule")
        end
      end,
    },
  })
end

return M
