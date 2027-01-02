---@module 'rules.ui.vault_cmd'
---@brief The handlers behind `:RulesVault` -- open, copy, link, search and show the rules of the vault, and make a vault.
---@description
--- `:RulesVault <verb> [<ruleset>|<ID>|<FAMILY>] [<part>]`. The verb says what happens; the word says where (a ruleset of
--- the vault, a rule id, a family: the ruleset of the current buffer, the only one, or a pick when left out); the part
--- (`rules` default, `layouts`, `catalogs`, `all`) narrows a ruleset.
---
---   open       the rule file of an id, the folder of a family, or a part of a ruleset (a folder in the explorer,
---              a generated document in a buffer)
---   clipboard  the path to the + register (--rel: relative to the current file; --link: `[DEP-06](path)`)
---   link       a Markdown link at the cursor, relative to the current file
---   find|grep  a pickers.nvim picker rooted at the ruleset (an id: its ruleset, searching for the id), the family or
---              the part
---   tree       the ruleset as a tree: family, then rules, `[retired]` marked, counts per family
---   cdx        a prompt for an agent session to the + register (the same thin path as `:TasksVault cdx`: there is
---              no generic way here to start a session, so the prompt is copied)
---   create     a vault: lists first what happens and what is left to you, then asks (--yes skips the question)
---
--- With no vault every verb but `create` says so once and does nothing else (a stray word on the command line
--- included: the missing vault is what is reported). A vault that is named but not there is an error that says where it
--- was named. There is no `new` and no `paste`: `:Rules new` makes a rule, and this command writes nothing but the
--- scaffold of `create` and the missing files of `pull`.
---
--- Not its job: the paths (`rules.vault_ops`), the scaffold (`rules.vault_scaffold`), the grammar (`rules.ui.vault_routes`).

local notify = require("rules.util.notify")
local ops = require("rules.vault_ops")

local M = {}

---Seam for the clipboard (`nil`: lib.nvim's `cross.copy_to_clipboard`); specs replace it.
---@type (fun(text: string): boolean)|nil
M.copy = nil

---Seam for a pick from a list (`nil`: `vim.ui.select`); specs replace it.
---@type (fun(items: string[], opts: table, cb: fun(choice: string|nil, index: integer|nil)))|nil
M.select = nil

---Seam for the explorer (`nil`: `:Filetree open` when there is one, else the editor's own); specs replace it.
---@type (fun(dir: string))|nil
M.explorer_open = nil

---Seam for the picker backend: `command, engine` of pickers.nvim, or nothing (`nil`: asks pickers.nvim).
---@type (fun(): table|nil, table|nil)|nil
M.pickers_backend = nil

---Seam for the window the tree is shown in (`nil`: the report window `rules.report.window`).
---@type (fun(lines: string[]))|nil
M.show = nil

---@param text string
---@return boolean
local function copy(text)
  if M.copy then
    return M.copy(text)
  end
  return require("lib.nvim.cross.copy_to_clipboard")(text) and true or false
end

---Whether there is a screen to ask on.
---@return boolean
local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

---The vault and its rulesets, or the one message of why there is none.
---@return Rules.Vault.Ctx|nil
local function vault_ctx()
  local ctx, kind, message = ops.context()
  if ctx then
    return ctx
  end
  if kind == "none" then
    notify.warn(("%s -- :RulesVault create <dir> makes one"):format(tostring(message)))
  else
    -- named, but not there or not usable: the message says where it was named
    notify.error(tostring(message))
  end
  return nil
end

---Report words after the arguments a verb does not take (the command line splits at spaces).
---@param ctx table
---@return boolean ok
local function no_stray_words(ctx)
  if ctx.rest and #ctx.rest > 0 then
    notify.error("unexpected argument: " .. table.concat(ctx.rest, " "))
    return false
  end
  return true
end

---Settle the vault and the words of a verb that takes no free text: the vault first, so a missing vault is the one
---thing reported.
---@param ctx table
---@return Rules.Vault.Ctx|nil
local function prepare(ctx)
  local vctx = vault_ctx()
  if not vctx then
    return nil
  end
  if not no_stray_words(ctx) then
    return nil
  end
  return vctx
end

---Where a verb was typed. A picker stays open while another window is visited, so what a verb writes, and what `--rel`
---is relative to, is this place and not the window that is current when the answer comes.
---@class Rules.VaultCmd.Asked
---@field win integer
---@field buf integer
---@field folder string         where relative paths start
---@field cursor integer[]|nil  (1,0)-based; nil: the line was replaced or deleted since, or the buffer is gone or was read again

---@return Rules.VaultCmd.Asked
local function asked_here()
  return {
    win = vim.api.nvim_get_current_win(),
    buf = vim.api.nvim_get_current_buf(),
    folder = ops.base_dir(),
    cursor = vim.api.nvim_win_get_cursor(0),
  }
end

local asked_ns = vim.api.nvim_create_namespace("rules.vault_cmd.asked")

---Hold the line of `asked` while a question is open. The returned function lets go of it and brings `asked.cursor`
---up to date: the line may have moved or been typed in, but not have been replaced, and not have been read again.
---(A copy of `lib.nvim.buffer.hold`, for a place only; that one replaces it as soon as lib's ci-verified has it.)
---@param asked Rules.VaultCmd.Asked
---@return fun()
local function hold_line(asked)
  local buf, row, col = asked.buf, asked.cursor[1] - 1, asked.cursor[2]
  local length = #(vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "")
  local place = vim.api.nvim_buf_set_extmark(buf, asked_ns, row, math.min(col, length), {})
  -- A mark without length is not removed with the text around it, so a second one covers the line. An empty line has
  -- no text to cover: 0.12 removes a mark over its line break only with the line, 0.11 one over nothing.
  local line_end = { row, length }
  if length == 0 and vim.fn.has("nvim-0.12") == 1 then
    line_end = { row + 1, 0 }
  end
  local line = vim.api.nvim_buf_set_extmark(buf, asked_ns, row, 0, {
    end_row = line_end[1],
    end_col = line_end[2],
    right_gravity = false,
    end_right_gravity = true,
    invalidate = true,
    undo_restore = false,
  })
  -- Marks outlive a buffer that is read again (`:edit!`, `:checktime`), at places that mean nothing any more.
  local released, read_again = false, false
  local function on_reload()
    read_again = true
  end
  vim.api.nvim_buf_attach(buf, false, {
    on_reload = on_reload,
    on_detach = on_reload,
    on_lines = function()
      return released -- true detaches
    end,
  })
  return function()
    released, asked.cursor = true, nil
    if not vim.api.nvim_buf_is_loaded(buf) then
      return
    end
    local at = vim.api.nvim_buf_get_extmark_by_id(buf, asked_ns, place, {})
    local covered = vim.api.nvim_buf_get_extmark_by_id(buf, asked_ns, line, {})
    vim.api.nvim_buf_del_extmark(buf, asked_ns, place)
    vim.api.nvim_buf_del_extmark(buf, asked_ns, line)
    if not read_again and at[1] and covered[1] then
      asked.cursor = { at[1] + 1, at[2] }
    end
  end
end

---A pick from a list: the seam, or `vim.ui.select`; without a screen to ask on, the choice is told as an error.
---@param items string[]
---@param prompt string
---@param cb fun(index: integer)
---@param asked? Rules.VaultCmd.Asked  the place to keep track of until the answer
local function choose(items, prompt, cb, asked)
  if not M.select and not has_ui() then
    notify.error(("%s: there is nobody to ask. Name one: %s"):format(prompt:gsub("[>%s]+$", ""), table.concat(items, ", ")))
    return
  end
  local let_go = asked and hold_line(asked)
  local select = M.select or vim.ui.select
  select(items, { prompt = prompt }, function(choice, index)
    if let_go then
      let_go()
    end
    if choice == nil then
      return
    end
    cb(index or vim.fn.index(items, choice) + 1)
  end)
end

---Settle which ruleset a word-less target means: the one of the current buffer, the only one, else a pick.
---@param vctx Rules.Vault.Ctx
---@param asked Rules.VaultCmd.Asked
---@param cb fun(rs: Rules.Vault.Ruleset)
local function settle_ruleset(vctx, asked, cb)
  local rs = ops.ruleset_of_buffer(vctx)
  if rs then
    return cb(rs)
  end
  if #vctx.rulesets == 0 then
    notify.warn("The vault has no ruleset yet: :RulesVault create <dir> <name> makes one")
    return
  end
  if #vctx.rulesets == 1 then
    return cb(vctx.rulesets[1])
  end
  choose(ops.ruleset_names(vctx), "Ruleset> ", function(index)
    cb(vctx.rulesets[index])
  end, asked)
end

---Resolve the vault, the words and the ruleset, then hand over.
---@param ctx table
---@param cb fun(vctx: Rules.Vault.Ctx, target: Rules.Vault.Target, rs: Rules.Vault.Ruleset|nil, asked: Rules.VaultCmd.Asked)
local function with_target(ctx, cb)
  local vctx = prepare(ctx)
  if not vctx then
    return
  end
  local target, err = ops.resolve(vctx, ctx.args.target, ctx.args.part)
  if not target then
    notify.error(tostring(err))
    return
  end
  local asked = asked_here()
  if target.kind ~= "none" then
    return cb(vctx, target, nil, asked)
  end
  settle_ruleset(vctx, asked, function(rs)
    cb(vctx, target, rs, asked)
  end)
end

---The files and folders the target points at, or a warning why there are none.
---@param vctx Rules.Vault.Ctx
---@param target Rules.Vault.Target
---@param rs Rules.Vault.Ruleset|nil
---@return Rules.Vault.Subject[]|nil
local function subjects(vctx, target, rs)
  local list, err = ops.subjects(vctx, target, rs)
  if not list then
    notify.warn(tostring(err))
    return nil
  end
  return list
end

-- ── the places a path goes to ────────────────────────────────────────────────────────

---Go back to the window the verb was typed in, to open `path` there. False, and said, when it is closed or shows
---another buffer: `path` would replace one nobody asked about.
---@param asked Rules.VaultCmd.Asked
---@param path string
---@return boolean
local function back_to(asked, path)
  if not vim.api.nvim_win_is_valid(asked.win) or vim.api.nvim_win_get_buf(asked.win) ~= asked.buf then
    notify.warn(("not opened, the window it was asked in is closed or shows another buffer: %s"):format(path))
    return false
  end
  if vim.api.nvim_get_current_win() ~= asked.win then
    vim.api.nvim_set_current_win(asked.win)
  end
  return true
end

---@param path string
---@param line integer|nil
---@param asked Rules.VaultCmd.Asked
local function open_file(path, line, asked)
  if not back_to(asked, path) then
    return
  end
  -- the path reaches `:edit` as one word: no `%` or `#` of it is expanded (a folder called `a#b`)
  local ok, err = require("rules.util.edit").path(path)
  if not ok then
    notify.error(("cannot open %s: %s"):format(path, err))
    return
  end
  if line and line > 1 then
    pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
  end
end

---@param dir string
---@param asked Rules.VaultCmd.Asked
local function open_explorer(dir, asked)
  if M.explorer_open then
    M.explorer_open(dir)
    return
  end
  if vim.fn.exists(":Filetree") == 2 then
    -- the argument reaches the command as one word, and its `%` and `#` are not expanded
    local ok = pcall(vim.cmd, require("rules.util.edit").spec("Filetree", { "open", dir }))
    if ok then
      return
    end
  end
  if not back_to(asked, dir) then
    return
  end
  local ok, err = require("rules.util.edit").path(dir)
  if not ok then
    notify.error(("cannot open %s: %s"):format(dir, err))
  end
end

---The paths of subjects as a verb writes them.
---@param list Rules.Vault.Subject[]
---@param rel boolean|nil
---@param folder? string  where `rel` starts, default the folder of the current file
---@return string[]
local function shown(list, rel, folder)
  local out = {}
  for _, subject in ipairs(list) do
    out[#out + 1] = ops.display_path(subject.path, rel, folder)
  end
  return out
end

---Put the lines at the cursor of the place the verb was typed in, without taking the focus there. A buffer that cannot
---take them, or whose line is not the same any more, gets the clipboard instead.
---@param lines string[]
---@param what string
---@param asked Rules.VaultCmd.Asked
local function insert_at_cursor(lines, what, asked)
  local buf, cursor = asked.buf, asked.cursor
  local why = "This buffer cannot take text"
  if not cursor then
    why = "The line this was asked for has changed or is gone"
  elseif vim.bo[buf].buftype ~= "terminal" then
    local placed = false
    local function put()
      local win, view = vim.api.nvim_get_current_win(), vim.fn.winsaveview()
      local waiting_here = win == asked.win and view.lnum == cursor[1]
      vim.api.nvim_win_set_cursor(win, cursor)
      placed = require("lib.nvim.markdown.link_cursor").insert_links(buf, win, lines, { startinsert = false })
      if not (placed and waiting_here) then
        vim.fn.winrestview(view)
      end
    end
    if vim.api.nvim_win_is_valid(asked.win) and vim.api.nvim_win_get_buf(asked.win) == buf then
      vim.api.nvim_win_call(asked.win, put)
    else
      vim.api.nvim_buf_call(buf, put)
    end
    if placed then
      return
    end
  end
  local text = table.concat(lines, "\n")
  if copy(text) then
    notify.warn(("%s; %s is in the + register instead"):format(why, what))
  else
    notify.error(("%s and the clipboard is not available: %s"):format(why, text))
  end
end

-- ── verbs ────────────────────────────────────────────────────────────────────────────

---`:RulesVault open [<ruleset>|<ID>|<FAMILY>] [<part>]`
---@param ctx table
function M.open(ctx)
  with_target(ctx, function(vctx, target, rs, asked)
    local list = subjects(vctx, target, rs)
    if not list then
      return
    end
    local function go(subject)
      if subject.dir then
        open_explorer(subject.path, asked)
      else
        open_file(subject.path, subject.line, asked)
      end
    end
    if #list == 1 then
      return go(list[1])
    end
    choose(shown(list), "Open> ", function(index)
      go(list[index])
    end)
  end)
end

---The label of a subject in a Markdown link: the id, the family, or the ruleset and part.
---@param subject Rules.Vault.Subject
---@return string
local function link_label(subject)
  return subject.label
end

---`:RulesVault clipboard [<ruleset>|<ID>|<FAMILY>] [<part>] [--rel] [--link]`
---@param ctx table
function M.clipboard(ctx)
  with_target(ctx, function(vctx, target, rs, asked)
    local list = subjects(vctx, target, rs)
    if not list then
      return
    end
    local paths = shown(list, ctx.flags and ctx.flags.rel, asked.folder)
    local lines = {}
    for i, path in ipairs(paths) do
      lines[i] = (ctx.flags and ctx.flags.link) and ops.markdown_link(link_label(list[i]), path) or path
    end
    local text = table.concat(lines, "\n")
    if copy(text) then
      notify.info("Copied " .. text)
    else
      notify.error("Could not write to the clipboard")
    end
  end)
end

---`:RulesVault link [<ruleset>|<ID>|<FAMILY>] [<part>]` -- `[DEP-06](../rulesets/lua/_rules/DEP/DEP-06.md)`.
---@param ctx table
function M.link(ctx)
  with_target(ctx, function(vctx, target, rs, asked)
    local list = subjects(vctx, target, rs)
    if not list then
      return
    end
    local links = {}
    for i, path in ipairs(shown(list, true, asked.folder)) do
      links[i] = ops.markdown_link(link_label(list[i]), path)
    end
    insert_at_cursor(links, "the link", asked)
  end)
end

---The command and engine of pickers.nvim, when it is there.
---@return table|nil command
---@return table|nil engine
local function pickers_backend()
  if M.pickers_backend then
    return M.pickers_backend()
  end
  local safe = require("lib.nvim.require").safe
  local ok, command = safe("pickers.command")
  if not (ok and type(command) == "table" and command.dispatch) then
    return nil, nil
  end
  local found, engines = safe("pickers.engines")
  if not (found and type(engines) == "table" and engines.load) then
    return nil, nil
  end
  local engine = engines.load()
  if not engine then
    return nil, nil
  end
  return command, engine
end

---The shared body of `find` and `grep`.
---@param ctx table
---@param action "files"|"grep"
local function pick(ctx, action)
  with_target(ctx, function(vctx, target, rs, asked)
    local roots, query, err = ops.search_roots(vctx, target, rs)
    if not roots then
      notify.warn(tostring(err))
      return
    end
    local command, engine = pickers_backend()
    if not command then
      notify.warn("pickers.nvim is not available: opening the folder in the explorer instead")
      open_explorer(roots[1], asked)
      return
    end
    local name = target.name or (target.ruleset and target.ruleset.name) or (rs and rs.name) or "rules"
    command.dispatch(action, { roots = roots, prompt = ("%s> "):format(name), query = query }, engine)
  end)
end

---`:RulesVault find [<ruleset>|<ID>|<FAMILY>] [<part>]`
---@param ctx table
function M.find(ctx)
  pick(ctx, "files")
end

---`:RulesVault grep [<ruleset>|<ID>|<FAMILY>] [<part>]`
---@param ctx table
function M.grep(ctx)
  pick(ctx, "grep")
end

---`:RulesVault tree [<ruleset>|<ID>|<FAMILY>]`
---@param ctx table
function M.tree(ctx)
  with_target(ctx, function(vctx, target, rs)
    if target.part_given then
      notify.error(("tree shows the rules of a ruleset family by family: it takes no part (%s)"):format(target.part))
      return
    end
    ---@type { ruleset?: Rules.Vault.Ruleset, family?: string }
    local scope
    if target.kind == "family" then
      scope = { family = target.name }
    elseif target.kind == "id" then
      scope = { family = target.entry.family }
    else
      scope = { ruleset = target.ruleset or rs }
    end
    local lines, err = ops.tree_lines(vctx, scope)
    if not lines then
      notify.warn(tostring(err))
      return
    end
    if #lines == 0 then
      notify.info("no rules to show")
      return
    end
    (M.show or require("rules.report.window").open)(lines)
  end)
end

---`:RulesVault cdx [<ruleset>|<ID>|<FAMILY>] [<part>] [--rel]`
---@param ctx table
function M.cdx(ctx)
  with_target(ctx, function(vctx, target, rs, asked)
    local list = subjects(vctx, target, rs)
    if not list then
      return
    end
    local ruleset = target.ruleset or rs
    local text = ops.cdx_prompt(target, ruleset and ruleset.name, shown(list, ctx.flags and ctx.flags.rel, asked.folder))
    if copy(text) then
      notify.info(
        ("Copied a prompt for %s"):format(target.name or (ruleset and (ruleset.name .. " " .. target.part)) or "the vault")
      )
    else
      notify.error("Could not write to the clipboard")
    end
  end)
end

-- ── create ───────────────────────────────────────────────────────────────────────────

---A folder word as typed: the line is read from the argument string, so a UNC path (`\\server\share`) keeps both
---backslashes; only a backslash before a blank (how a folder with a blank is typed) is undone.
---@param word string
---@return string
local function typed_path(word)
  return (word:gsub("\\ ", " "))
end

---Whether a backslash is a path separator here (Windows). The specs set it to test both readings.
---@type boolean
M.BACKSLASH_SEPARATOR = vim.fn.has("win32") == 1

---Whether a typed folder word names a folder that is there.
---@param typed string
---@return boolean
local function is_folder(typed)
  if vim.trim(typed) == "" then
    return false
  end
  local ok, expanded = pcall(require("lib.nvim.cross.fs.expand_path"), vim.trim(typed))
  local stat = ok and (vim.uv or vim.loop).fs_stat(expanded) or nil
  return stat ~= nil and stat.type == "directory"
end

---Where the last `\ ` (a backslash before a blank, as the command line writes a blank in a word) starts in a word as
---typed, or nil. A pair of backslashes is no escape: `\\ ` is a backslash and then a blank between two words.
---@param text string
---@return integer|nil
local function last_escaped_blank(text)
  local at, i = nil, 1
  while i <= #text do
    if text:sub(i, i) == "\\" and text:sub(i + 1, i + 1) ~= "" then
      if text:sub(i + 1, i + 1) == " " then
        at = i
      end
      i = i + 2
    else
      i = i + 1
    end
  end
  return at
end

---Tab completion of a folder on Windows ends the word with the separator (`sub\`), and the blank typed after it for the next
---word (`create sub\ lua`) reads as an escaped blank: one folder, `sub lua`. A backslash is a separator there and the
---folder before it is there while the folder with the blank is not: that is the separator, and `lua` is the next word. In
---every other case the line is read as typed: `\ ` is a blank in the name (`my\ vault`), also where both folders are there,
---and on a system where a backslash is no separator.
---What follows the blank is a word of its own, or nothing (`create sub\ ` and then the end), or a flag that the blank
---glued to the folder (`create sub\ --yes`): that one is returned as a flag.
---@param words Rules.Word[]
---@param flags table  the flags of the line
---@return Rules.Word[] words
---@return table flags
local function split_folder_word(words, flags)
  local first = words[1]
  if not (M.BACKSLASH_SEPARATOR and first) then
    return words, flags
  end
  local at = last_escaped_blank(first.text)
  if not at then
    return words, flags
  end
  local folder = first.text:sub(1, at - 1)
  if folder:match("^%a:$") or is_folder(typed_path(first.text)) or not is_folder(typed_path(folder)) then
    return words, flags
  end
  local out = { { text = folder, sep = first.sep } }
  local rest = first.text:sub(at + 2)
  local flag = rest:match("^%-%-(%a+)$")
  local known = false
  for _, spec in ipairs(require("rules.ui.vault_routes").FLAGS.create) do
    known = known or (spec.bool and spec.name == flag)
  end
  if known then
    flags = vim.tbl_extend("force", flags, { [flag] = true })
  elseif rest ~= "" then
    out[#out + 1] = { text = rest, sep = " " }
  end
  for i = 2, #words do
    out[#out + 1] = words[i]
  end
  return out, flags
end

---`:RulesVault create [<dir>] [<name>] [--git] [--yes] [--force]`
---
---Says first what will happen and what is left to the user (confirmation; `--yes` skips it), makes the folder and the
---files that are missing, and never overwrites one. What lets rules.nvim find the vault afterwards is the `vault` option
---of `setup()` (or `$RULES_VAULT`): the plan names that step before and the result names it again.
---@param ctx table
function M.create(ctx)
  local routes = require("rules.ui.vault_routes")
  local words, werr = require("rules.ui.cmd").words(ctx, routes.FLAGS.create)
  if not words then
    notify.error(tostring(werr))
    return
  end
  local flags
  words, flags = split_folder_word(words, ctx.flags or {})
  if #words > 2 then
    local extra = {}
    for i = 3, #words do
      extra[#extra + 1] = words[i].text
    end
    notify.error("unexpected argument: " .. table.concat(extra, " "))
    return
  end
  local dir = words[1] and typed_path(words[1].text) or (ctx.args and ctx.args.dir)
  local name = words[2] and words[2].text or (ctx.args and ctx.args.name)

  local scaffold = require("rules.vault_scaffold")

  local function make(target)
    -- planned again, now: the question may have been open for a while
    local plan, perr = scaffold.plan(target, { git = flags.git })
    if not plan then
      notify.error(tostring(perr))
      return
    end
    local res, err = scaffold.create(plan)
    if not res then
      notify.error(tostring(err))
      return
    end
    local copied = copy(scaffold.setup_line(res.root))
    notify.warn(scaffold.created_message(res, copied))
  end

  local function plan_and_make(chosen)
    -- checked before the question, so a folder or a name that is refused is not first offered
    local target, terr = scaffold.check_target(chosen, name)
    if not target then
      notify.error(tostring(terr))
      return
    end
    local current = require("rules.vault").root()
    -- another vault is in use: asked in the confirmation below; with --yes (no question) or nobody to ask, --force is
    -- the only way, as it always was
    local switching = current ~= nil and not flags.force and not ops.same_path(current, target.root)
    if switching and (flags.yes or not has_ui()) then
      notify.warn(("A vault is in use already (%s). :RulesVault create --force <dir> makes another one"):format(current))
      return
    end
    local plan, perr = scaffold.plan(target, { git = flags.git })
    if not plan then
      notify.error(tostring(perr))
      return
    end
    if flags.yes then
      return make(target)
    end
    if not has_ui() then
      notify.error("create asks before it writes, and there is nobody to ask: run it with --yes")
      return
    end
    local question = scaffold.plan_text(plan)
    if switching then
      local note = "A vault is in use already (%s). This makes another one; the one in use stays until setup() or"
        .. " $RULES_VAULT points to the new one.\n\n"
      question = note:format(current) .. question
    end
    require("rules.ui.confirm").yesno(question, switching and "make another vault" or "create it", function(accepted)
      if accepted then
        make(target)
      else
        notify.info("the vault was not created")
      end
    end)
  end

  if dir and dir ~= "" then
    return plan_and_make(dir)
  end
  if not has_ui() then
    notify.error("create needs a folder when there is nobody to ask: :RulesVault create <dir> --yes")
    return
  end
  vim.ui.input({
    prompt = "Vault folder (name and location): ",
    default = vim.fs.joinpath(vim.fn.expand("~"), "rules-vault"),
    completion = "dir",
  }, function(input)
    if input and vim.trim(input) ~= "" then
      plan_and_make(vim.trim(input))
    end
  end)
end

-- ── pull ─────────────────────────────────────────────────────────────────────────────

---Whether the vault in use offers the ruleset `name`: a list in its `.rules.json` replaces the discovery of the
---folders, so a new folder can be there and not be read. `true` also when the vault cannot tell.
---@param name string
---@return boolean
local function offers_ruleset(name)
  local ctx = ops.context()
  if not ctx then
    return true
  end
  for _, rs in ipairs(ctx.rulesets) do
    if ops.same_path(rs.dir, ctx.root .. "/rulesets/" .. name) then
      return true
    end
  end
  return false
end

---`:RulesVault pull [<plugin>|<dir>] [--yes]`
---
---Takes the public ruleset a plugin ships (`rules.vault_pull`) into the vault. Says first what would happen and asks;
---where the vault differs, the difference is shown and the file stays as it is.
---@param ctx table
function M.pull(ctx)
  local vctx = vault_ctx()
  if not vctx or not no_stray_words(ctx) then
    return
  end
  local pull = require("rules.vault_pull")
  local yes = ctx.flags and ctx.flags.yes

  local function run(source)
    local plan, err = pull.plan(source, vctx.root)
    if not plan then
      notify.error(tostring(err))
      return
    end
    local function show_diff()
      if plan.differs > 0 then
        (M.show or require("rules.report.window").open)(pull.diff_lines(plan))
      end
    end
    if plan.new == 0 then
      if plan.differs + plan.taken == 0 then
        notify.info(("%s: the vault has every file of %s already"):format(source.name, source.plugin))
        return
      end
      notify.info(table.concat(pull.describe(plan), "\n"))
      return show_diff()
    end
    local function make()
      local made, werr = pull.apply(plan)
      if not made then
        notify.error(tostring(werr))
        return
      end
      local lines = pull.describe(plan)
      lines[#lines + 1] = ("%d file(s) made. Nothing is committed."):format(#made)
      if not offers_ruleset(source.name) then
        lines[#lines + 1] = ('The `rulesets` list in %s/.rules.json leaves it out: add "rulesets/%s" there to use it.'):format(
          vctx.root,
          source.name
        )
      end
      notify.info(table.concat(lines, "\n"))
      show_diff()
    end
    if yes then
      return make()
    end
    if not has_ui() then
      notify.error("pull asks before it writes, and there is nobody to ask: run it with --yes")
      return
    end
    require("rules.ui.confirm").yesno(table.concat(pull.describe(plan), "\n"), "make the new files", function(accepted)
      if accepted then
        make()
      else
        notify.info("nothing was pulled")
      end
    end)
  end

  local word = ctx.args and ctx.args.plugin
  if word and word ~= "" then
    local typed = typed_path(word)
    if is_folder(typed) then
      local source, err = pull.source(require("lib.nvim.cross.fs.expand_path")(typed))
      if not source then
        notify.error(tostring(err))
        return
      end
      return run(source)
    end
    for _, source in ipairs(pull.sources()) do
      if source.plugin == word then
        return run(source)
      end
    end
    notify.error(("no installed plugin '%s' ships a public ruleset (%s)"):format(word, pull.MANIFEST))
    return
  end

  local sources = pull.sources()
  if #sources == 0 then
    notify.info(("no installed plugin ships a public ruleset (%s)"):format(pull.MANIFEST))
    return
  end
  local names = {}
  for i, source in ipairs(sources) do
    names[i] = source.plugin
  end
  choose(names, "Plugin> ", function(index)
    run(sources[index])
  end)
end

-- ── bare command ─────────────────────────────────────────────────────────────────────

---The `:RulesVault` that waits for `git status` (a newer call replaces it: the table is its token) and its git.
---@type { job: { stop: fun() }|nil }|nil
local status_pending

---Whether a `:RulesVault` still waits for git (for specs and sheets: the message comes when this is false).
---@return boolean
function M.status_pending()
  return status_pending ~= nil
end

---`:RulesVault`: the vault in use. The message comes when `git status` has answered (`rules.vault.git_state_async`):
---the editor never waits for git. A second `:RulesVault` before that replaces the first (its git is stopped, its
---message is not given), so one message answers the last question.
---@param ctx table
function M.status(ctx)
  local vctx = prepare(ctx)
  if not vctx then
    return
  end
  local where = require("rules.settings").VAULT_WHERE[vctx.source or ""] or "?"
  local lines = { ("Vault: %s (from %s)"):format(vctx.root, where) }
  local names = ops.ruleset_names(vctx)
  lines[#lines + 1] = #names > 0 and ("rulesets: " .. table.concat(names, ", ")) or "no ruleset yet"
  if status_pending then
    local old = status_pending
    status_pending = nil
    if old.job then
      old.job.stop()
    end
  end
  local mine = {}
  status_pending = mine
  local function say(state)
    if status_pending ~= mine then
      return
    end
    status_pending = nil
    if state then
      if not state.repo then
        lines[#lines + 1] = "git: not a repository of its own"
      elseif state.clean then
        lines[#lines + 1] = "git: clean"
      elseif state.error then
        lines[#lines + 1] = "git: " .. state.error
      else
        lines[#lines + 1] = ("git: %d uncommitted path(s)"):format(state.changes)
      end
    end
    lines[#lines + 1] =
      ":RulesVault open|clipboard|link|find|grep|tree|cdx [<ruleset>|<ID>|<FAMILY>] [rules|layouts|catalogs|all]"
    lines[#lines + 1] = ":RulesVault pull [<plugin>] takes the ruleset a plugin ships"
    notify.info(table.concat(lines, "\n"))
  end
  local job = require("rules.vault").git_state_async(vctx.root, say)
  if status_pending == mine then
    mine.job = job
  end
end

return M
