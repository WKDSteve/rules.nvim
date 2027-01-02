---@module 'rules.pull_ops'
---@brief A plugin's public ruleset on the contract: the document `rules.pulls` and the operation `pull_ruleset`.
---@description
--- What `rules.vault_pull` does for `:RulesVault pull`, for a client that has no editor: first the plans, then the
--- operation that makes the missing files of one of them.
---
--- A request names a plugin and never a path. The plugins are the ones the engine finds itself: on the runtimepath,
--- and the folders beside the engine's own (where a plugin manager installs them, and where a developer has their
--- checkouts).
---
---  - `pulls` (read): for each plugin that offers a ruleset, the plan (what is new, what differs and how, what is not
---    taken and why, whether a check is Lua code) and a `token` of it.
---  - `pull_ruleset` { plugin, if_match }: makes the missing files, only if the plan is still the one `if_match` names:
---    what is agreed to is what was shown. `inverse`: `archive_ruleset`, when the pull made the ruleset.

local json = require("lib.nvim.json.canonical")
local with_lock = require("lib.nvim.fs.with_lock")
local errors = require("lib.nvim.contract.errors")

local contract = require("rules.contract")
local pull = require("rules.vault_pull")
local vault = require("rules.vault")

local M = {}

local uv = vim.uv or vim.loop

---The most text of differences one plugin's entry carries.
M.MAX_DIFF_BYTES = 200 * 1024

---The folder that holds the engine's own folder.
---@return string
function M.beside()
  local here = vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))
  -- <beside>/<engine>/lua/rules/pull_ops.lua
  return vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(here))))
end

---Every plugin that offers a ruleset, by name; a name found twice counts once (the runtimepath wins).
---@return Rules.Pull.Source[]
function M.sources()
  local out = pull.sources()
  local seen = {}
  for _, source in ipairs(out) do
    seen[source.plugin] = true
  end
  local dir = M.beside()
  local handle = uv.fs_scandir(dir)
  while handle do
    local name = uv.fs_scandir_next(handle)
    if not name then
      break
    end
    -- a hidden folder (a cache, a temporary worktree) is no installed plugin
    if not seen[name] and name:sub(1, 1) ~= "." and uv.fs_stat(dir .. "/" .. name .. "/" .. pull.MANIFEST) then
      local source = pull.source(dir .. "/" .. name)
      if source then
        seen[name] = true
        out[#out + 1] = source
      end
    end
  end
  table.sort(out, function(a, b)
    return json.bytes_less(a.plugin, b.plugin)
  end)
  return out
end

---What identifies a plan: the files, their state and the text the plugin ships.
---@param plan Rules.Pull.Plan
---@return string
local function token_of(plan)
  local parts = { plan.source.plugin, plan.source.name }
  for _, item in ipairs(plan.items) do
    parts[#parts + 1] = ("%s\t%s\t%s"):format(item.rel, item.state, vim.fn.sha256(item.content))
  end
  return vim.fn.sha256(table.concat(parts, "\n"))
end

---A message of the planner without the places of this machine.
---@param message string
---@param source Rules.Pull.Source
---@param root string
---@return string
local function without_paths(message, source, root)
  local function swap(text, path, by)
    local from, to = text:find(path, 1, true)
    while from do
      text = text:sub(1, from - 1) .. by .. text:sub(to + 1)
      from, to = text:find(path, from + #by, true)
    end
    return text
  end
  message = swap(message, source.dir, source.plugin .. "/rules")
  return swap(message, root, "<vault>")
end

---@param source Rules.Pull.Source
---@param root string
---@return table entry
local function describe(source, root)
  local entry = {
    plugin = source.plugin,
    ruleset = source.name,
    listed = require("rules.ruleset_ops").lists(root, source.name),
    new = 0,
    differs = 0,
    taken = 0,
    runs_lua = false,
  }
  local plan, err = pull.plan(source, root)
  if not plan then
    entry.blocked = without_paths(tostring(err), source, root)
    entry.files = json.array({})
    return entry
  end
  entry.new, entry.differs, entry.taken, entry.runs_lua = plan.new, plan.differs, plan.taken, plan.runs_lua
  entry.token = token_of(plan)
  local files, bytes = {}, 0
  for _, item in ipairs(plan.items) do
    if item.state ~= "same" then
      local file = { path = item.rel, state = item.state, why = item.why }
      if item.diff then
        bytes = bytes + #item.diff
        if bytes <= M.MAX_DIFF_BYTES then
          file.diff = item.diff
        else
          entry.diff_cut = true
        end
      end
      files[#files + 1] = json.object(file)
    end
  end
  entry.files = json.array(files)
  return entry
end

---`rules.pulls`.
---@param opts Rules.Contract.Opts|nil
---@return table|nil doc
---@return Lib.Contract.Error|nil err
function M.document(opts)
  local root, why = vault.root({ vault = opts and opts.vault, project = opts and opts.project })
  if not root then
    return nil, errors.fail("not_found", why or "no vault is configured")
  end
  local items, parts = {}, { "pulls" }
  for _, source in ipairs(M.sources()) do
    local entry = describe(source, root)
    parts[#parts + 1] = ("%s\t%s\t%s"):format(entry.plugin, entry.token or entry.blocked, tostring(entry.listed))
    items[#items + 1] = json.object(entry)
  end
  local d = contract.doc
  local doc = d.head(d.kind("pulls"), root)
  doc.items = json.array(items)
  return d.seal(doc, d.rev_of(parts)), nil
end

---@param op table
---@param ctx Rules.OpsCtx
---@param door table
---@return table
function M.pull(op, ctx, door)
  if not op.plugin then
    return door.refuse("invalid_argument", "pull_ruleset needs plugin")
  end
  if not op.if_match then
    return door.refuse("invalid_argument", "pull_ruleset needs if_match, the token of the plan that was read")
  end
  local root, why = vault.root({ vault = ctx.opts.vault, project = ctx.opts.project })
  if not root then
    return door.refuse("not_found", why or "no vault is configured")
  end
  local source
  for _, candidate in ipairs(M.sources()) do
    if candidate.plugin == op.plugin then
      source = candidate
      break
    end
  end
  if not source then
    return door.refuse("not_found", "no plugin of that name offers a public ruleset")
  end

  local function run()
    -- planned again here, under the lock: what is made is what `if_match` names
    local plan, err = pull.plan(source, root)
    if not plan then
      return door.refuse("conflict", without_paths(tostring(err), source, root))
    end
    if token_of(plan) ~= op.if_match then
      return door.refuse("conflict", "the plan is not the one that was read: read it again")
    end
    local entry = { ok = true, ruleset = source.name, changed_ids = {} }
    if plan.new == 0 then
      entry.outcome = "unchanged"
      return entry
    end
    if ctx.dry then
      entry.outcome = "would_pull"
      return entry
    end
    local fresh = uv.fs_lstat(root .. "/rulesets/" .. source.name) == nil
    local made, werr = pull.apply(plan)
    contract.clear_cache()
    if not made then
      return door.failure(ctx.root, without_paths(tostring(werr), source, root))
    end
    entry.outcome = "pulled"
    if fresh then
      entry.inverse = json.object({ op = "archive_ruleset", name = source.name })
    end
    return entry
  end

  local entry, err, info = with_lock(root .. "/.rules-vault-ops", run, { wait_ms = 2000 })
  if entry == nil then
    return door.failure(ctx.root, err or "the vault could not be locked", info)
  end
  return entry
end

return M
