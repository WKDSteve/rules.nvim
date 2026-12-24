---@module 'rules.report.window'
---@brief Shared "find or create" logic for rules.nvim's report windows.
---@description
--- UI-31/51/52: a repeated `:Rules check`/`gate`/`stats` used to pile up a
--- fresh tab every time, with no way to find a previous report again and
--- nothing to close the orphaned ones. This finds a still-open report
--- window (tagged via `vim.w`, not a module-global registry -- a stale
--- registry entry is a recurring, concrete bug source per UI-31) and
--- replaces its content in place; only opens a new tab when no tagged
--- window is still showing a report buffer.

local TAG = "rules_nvim_report"

local M = {}

---@return integer|nil win  a window still tagged and still showing a report
local function find_reusable_window()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.w[win][TAG] then
      local buf = vim.api.nvim_win_get_buf(win)
      -- The user may have navigated that window to something else since --
      -- a stale tag on a now-unrelated buffer must not hijack it.
      if vim.bo[buf].filetype == "rulesreport" then
        return win
      end
    end
  end
  return nil
end

--- Render `lines` into the tagged report window, reusing it (any tab) if
--- one is still open and still showing a report; opens a fresh tab
--- otherwise.
---@param lines string[]
---@param keys? table<string, { fn: fun(), desc: string }>  normal mode keys of this report; those of the one before are gone
---@return nil
function M.open(lines, keys)
  local win = find_reusable_window()
  local buf

  if win then
    vim.api.nvim_set_current_win(win)
    buf = vim.api.nvim_win_get_buf(win)
    vim.bo[buf].modifiable = true
  else
    buf = vim.api.nvim_create_buf(false, true)
    -- The report is a throwaway scratch buffer: closing its tab (or showing
    -- something else in its window) wipes it instead of leaving it hidden.
    vim.bo[buf].bufhidden = "wipe"
    vim.cmd.tabnew()
    win = vim.api.nvim_get_current_win()
    -- `:tabnew` opens an empty listed [No Name] buffer that the report
    -- replaces; wipe it so every report does not leave one behind in `:ls`.
    local placeholder = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)
    -- No `force`: the placeholder is unmodified here, so a failing delete
    -- means the assumptions changed and must surface instead of silently
    -- discarding content.
    if
      vim.api.nvim_buf_is_valid(placeholder)
      and vim.api.nvim_buf_get_name(placeholder) == ""
      and not vim.bo[placeholder].modified
    then
      vim.api.nvim_buf_delete(placeholder, {})
    end
    vim.w[win][TAG] = true
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "rulesreport"
  vim.bo[buf].modifiable = false

  -- The buffer is reused by the next report, which may be of another kind (`:Rules stats`): its keys go with it.
  for _, lhs in ipairs(vim.b[buf].rules_report_keys or {}) do
    pcall(vim.keymap.del, "n", lhs, { buffer = buf })
  end
  for lhs, key in pairs(keys or {}) do
    vim.keymap.set("n", lhs, key.fn, { buffer = buf, nowait = true, silent = true, desc = key.desc })
  end
  vim.b[buf].rules_report_keys = vim.tbl_keys(keys or {})
end

return M
