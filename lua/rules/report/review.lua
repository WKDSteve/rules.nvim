---@module 'rules.report.review'
---@brief `:Rules review`: the proposals of an agent run, one at a time, to accept, waive or discard.
---@description
--- A scratch buffer with one block per proposal. What a proposal is stays in words, not in colour: the first word of a
--- block is `violation`, `compliant` or `unclear`, and `PROPOSED` marks all of them as what they are -- not a pass,
--- not a fail, not a waiver. Beside it nothing of the check results is shown or changed.
---
--- Keys act on the proposal under the cursor, and on that one only; there is no key for all of them, on purpose:
---
---   a  accept   writes the verdict (`rules.engine.verdicts`, the only door to `.rules-verdicts.json`)
---   w  waive    a violation the person lives with: asks for the reason, then `:Rules waive` does the rest
---   x  discard  forget the proposal, write nothing
---   <CR> open the first finding
---   q  close
---
--- `unclear` is not acceptable: it is the absence of an answer, and the keys say so. The person who accepts is
--- `vim.g.rules_by`, else the user name of the machine, else asked.
---
--- `<RightMouse>` opens a menu of the same four (`lib.nvim.contextmenu.bind_buffer`, not `ui.contextmenu`: rules.nvim
--- already treats `lib.nvim` as a hard dependency and this must not add `ui.nvim` as a second one just for a menu),
--- on the proposal under the mouse pointer -- the handlers below are the exact functions `a`/`w`/`x`/`<CR>` call, so a
--- menu item can never drift from its key. No "act on every marked proposal" item, on purpose, same as the keys: there
--- is nothing to mark. `review_context_menu = false` (`setup()` only) disables the binding; every key still works.

local agent = require("rules.agent")
local notify = require("rules.util.notify")
local contextmenu = require("lib.nvim.contextmenu")

local M = {}

local BUF_NAME = "rules://review"

--- Text of the model (or of a file) as one line: `nvim_buf_set_lines` refuses a newline, and a control character
--- in a view is not what anyone meant to show.
---@param text any
---@return string
local function one_line(text)
  return (tostring(text):gsub("%c+", " "))
end

--- The lines of the view and which proposal each belongs to.
---@param proposals Rules.Agent.Proposal[]
---@return string[] lines
---@return table<integer, Rules.Agent.Proposal> owner  line number -> proposal
function M.render(proposals)
  local lines = {
    "rules.nvim review -- what an agent PROPOSED, not what was checked",
    "a accept   w waive (violation)   x discard   <CR> open the finding   q close      (one at a time; there is no accept-all)",
    "",
  }
  local owner = {}
  if #proposals == 0 then
    lines[#lines + 1] = "no proposals: run :Rules agent <ID> first"
    return lines, owner
  end
  for _, proposal in ipairs(proposals) do
    local result = proposal.result
    local head = ("PROPOSED %-9s %s"):format(result.status, proposal.rule.id)
    -- the engine's title is the heading text, "`DEP-06` — the title": the id is named in front already
    local title = proposal.rule.title and (proposal.rule.title:gsub("^`" .. vim.pesc(proposal.rule.id) .. "`%s*—%s*", ""))
    if title and title ~= "" then
      head = head .. " -- " .. one_line(title)
    end
    local first = #lines + 1
    lines[#lines + 1] = head
    for _, finding in ipairs(result.findings) do
      lines[#lines + 1] = ("    %s:%d  %s"):format(one_line(finding.file), finding.line, one_line(finding.quote))
      if finding.why and finding.why ~= "" then
        lines[#lines + 1] = "        " .. one_line(finding.why)
      end
    end
    if result.status == "compliant" then
      lines[#lines + 1] = ("    looked at: %s"):format(one_line(table.concat(result.checked, ", ")))
      if #result.unchecked > 0 then
        lines[#lines + 1] = ("    NOT looked at (%d sent): %s"):format(
          #result.unchecked,
          one_line(table.concat(result.unchecked, ", "))
        )
      end
    end
    if result.status == "unclear" and result.reason then
      lines[#lines + 1] = "    " .. one_line(result.reason)
    end
    if #result.dropped > 0 then
      lines[#lines + 1] = ("    %d claim(s) of the model did not hold up against the files"):format(#result.dropped)
    end
    lines[#lines + 1] = ""
    for n = first, #lines do
      owner[n] = proposal
    end
  end
  return lines, owner
end

--- Who accepts: the person, never the proposal.
---@return string|nil
function M.by()
  local named = vim.g.rules_by
  if type(named) == "string" and vim.trim(named) ~= "" then
    return named
  end
  local user = vim.env.USERNAME or vim.env.USER
  if user and user ~= "" then
    return user
  end
  return nil
end

--- The commit the tree is at, or nil outside a repository (then the verdict is kept without one). Read from the `.git`
--- files (`lib.nvim.git.files.head`, no process on the UI loop); git is asked only where the files do not answer the way
--- git would (a reftable repository, an unusual HEAD).
---@param root string
---@return string|nil
local function head_commit(root)
  local head, unsure = require("lib.nvim.git.files").head(root)
  if not unsure then
    return head and head.sha or nil
  end
  local done = require("lib.nvim.git").run({ "rev-parse", "HEAD" }, { dir = root, timeout_ms = 3000 })
  local sha = done.ok and vim.trim(done.stdout or "") or nil
  return sha and sha:match("^%x+$") and sha or nil
end

---@param root string
---@param proposal Rules.Agent.Proposal
---@param opts? { by?: string, model?: string }
---@return boolean ok
function M.accept(root, proposal, opts)
  opts = opts or {}
  local by = opts.by or M.by()
  if not by then
    notify.error("who accepts? set vim.g.rules_by to your name (the verdict records it)")
    return false
  end
  local ok, err = require("rules.engine.verdicts").accept(
    root,
    proposal.result,
    { by = by, model = proposal.model, commit = head_commit(root) }
  )
  if not ok then
    notify.error(("%s was not accepted: %s"):format(proposal.rule.id, err))
    return false
  end
  agent.drop(root, proposal.rule.id)
  notify.info(("%s accepted as %s by %s: %s"):format(proposal.rule.id, proposal.result.status, by, ".rules-verdicts.json"))
  return true
end

--- Waive the violation: asks for the reason, then the door of `:Rules waive` writes it.
---@param root string
---@param proposal Rules.Agent.Proposal
---@param reason? string  given by a caller that already asked (a spec); default: asks
---@param after? fun()
function M.waive(root, proposal, reason, after)
  if proposal.result.status ~= "violation" then
    notify.warn(("%s is %s: only a violation can be waived"):format(proposal.rule.id, proposal.result.status))
    return
  end
  local function write(text)
    if not text or vim.trim(text) == "" then
      notify.info("not waived: a waiver needs a reason")
      return
    end
    -- the project of the review, not the working directory of the moment the reason was given
    local op = { op = "waive", id = proposal.rule.id, reason = text }
    local door = require("rules.write")
    local result = door.run({ op }, { contract = require("rules.contract").editor_opts({ project = root }) })
    -- the message names the file as the request names the project: by its folder, once the working directory is another
    local elsewhere = not require("lib.nvim.fs.same_path")(root, vim.fn.getcwd())
    door.say(result, { elsewhere and vim.tbl_extend("force", op, { project = root }) or op })
    if result.ok then
      agent.drop(root, proposal.rule.id)
      -- a waiver is applied to a failing check; this rule has none, so its result stays `manual`
      notify.warn(
        (
          "%s has no check: the waiver is recorded, but :Rules check still lists it as manual."
          .. " Accept (a) records the violation"
        ):format(proposal.rule.id)
      )
    end
    if after then
      after()
    end
  end
  if reason then
    write(reason)
    return
  end
  vim.ui.input({ prompt = ("Waive %s -- reason: "):format(proposal.rule.id) }, write)
end

---@param root string
---@param proposal Rules.Agent.Proposal
function M.discard(root, proposal)
  agent.drop(root, proposal.rule.id)
  notify.info(("%s discarded: nothing was written"):format(proposal.rule.id))
end

--- Open the review of the proposals of `root`.
---@param root? string
---@return integer buf
function M.open(root)
  root = root or vim.fn.getcwd()
  local buf = vim.fn.bufnr(BUF_NAME)
  if buf == -1 then
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, BUF_NAME)
  end
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "rules-review"

  ---@type table<integer, Rules.Agent.Proposal>
  local owner = {}

  local function refresh()
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local lines
    lines, owner = M.render(agent.list(root))
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
  end

  local function current()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local proposal = owner[line]
    if not proposal then
      notify.info("put the cursor on a proposal")
    end
    return proposal
  end

  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = buf, nowait = true, silent = true, desc = "rules review: " .. desc })
  end

  -- Named, not inline: `<RightMouse>`'s menu items below call these same functions, so a menu entry can never drift
  -- from what its key does.
  local function do_accept()
    local proposal = current()
    if proposal and M.accept(root, proposal) then
      refresh()
    end
  end
  local function do_waive()
    local proposal = current()
    if proposal then
      M.waive(root, proposal, nil, refresh)
    end
  end
  local function do_discard()
    local proposal = current()
    if proposal then
      M.discard(root, proposal)
      refresh()
    end
  end
  local function do_open_finding()
    local proposal = current()
    local finding = proposal and proposal.result.findings[1]
    if finding then
      require("lib.nvim.buffer.open_literal")(root .. "/" .. finding.file)
      pcall(vim.api.nvim_win_set_cursor, 0, { finding.line, 0 })
    end
  end

  map("a", do_accept, "accept the proposal under the cursor")
  map("w", do_waive, "waive the violation under the cursor")
  map("x", do_discard, "discard the proposal under the cursor")
  map("<CR>", do_open_finding, "open the first finding")
  map("q", function()
    vim.cmd.close()
  end, "close")

  if require("rules.config").get().review_context_menu then
    contextmenu.bind_buffer(buf, function(click)
      -- No line was hit (below the last one): every entry is about one proposal. An older lib.nvim passes nothing.
      if click and not click.line then
        return {}
      end

      -- Moves the cursor to the proposal under the mouse pointer first (not wherever it was left), so `do_accept`/
      -- `do_waive`/`do_discard`/`do_open_finding` -- which all act on "the proposal under the cursor" via `current()`
      -- -- end up acting on the one the user actually pointed at.
      local ok, pos = pcall(vim.fn.getmousepos)
      if ok and type(pos) == "table" and pos.winid == vim.api.nvim_get_current_win() then
        pcall(vim.api.nvim_win_set_cursor, pos.winid, { pos.line, 0 })
      end

      -- A silent peek, unlike `current()`: building the menu must not itself notify "put the cursor on a proposal"
      -- for every right-click that lands off a proposal block (the header, a blank line).
      local proposal = owner[vim.api.nvim_win_get_cursor(0)[1]]
      if not proposal then
        return {}
      end

      local items = {}
      contextmenu.group(
        items,
        contextmenu.heading(proposal.rule.id),
        contextmenu.entry(true, "Accept", do_accept, "a"),
        contextmenu.entry(true, "Waive", do_waive, "w"),
        contextmenu.entry(true, "Discard", do_discard, "x"),
        contextmenu.entry(#proposal.result.findings > 0, "Open finding", do_open_finding, "<CR>")
      )
      return items
    end, { desc = "rules review: right-click context menu" })
  end

  refresh()
  vim.cmd("tabnew")
  vim.api.nvim_win_set_buf(0, buf)
  return buf
end

return M
