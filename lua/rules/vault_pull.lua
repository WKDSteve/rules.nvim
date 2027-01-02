---@module 'rules.vault_pull'
---@brief Take the public ruleset a plugin ships into the rules vault: only what is missing, never over a file.
---@description
--- A plugin offers a ruleset with the folder `rules/` at its root and the manifest `rules/ruleset.json` in it:
---
---     { "public": true, "name": "my-plugin" }
---
--- `public` must be `true`: a folder of rules nobody marked as meant for others is never offered. The files beside the
--- manifest become `rulesets/<name>/` of the vault. The folder there is the plugin's own: one that is there already and
--- was not made by a pull from the same plugin is left alone altogether, so nothing a plugin ships can join the rules a
--- person wrote (a ruleset of their own of the same name included).
---
--- A file that is missing is made. A file that differs is not touched: the plan carries the difference, to be read and
--- taken over by hand.
---
--- A file that is missing and holds a rule id the vault has already (in another ruleset, or in the same one under
--- another path: the plugin moved the rule) is not made either: an id is unique across the vault, and the second one
--- would be an error of every later check.
---
--- Not its job: asking, showing (`rules.ui.vault_cmd`).

local M = {}

--- Where a plugin says what it offers, relative to its root.
M.MANIFEST = "rules/ruleset.json"

--- The note in a pulled ruleset folder of where it came from.
M.MARKER = ".pulled.json"

--- More files than this are no ruleset.
local MAX_FILES = 2000

--- So many of them are named in the plan; the rest is counted.
local MAX_LISTED = 30

---@class Rules.Pull.Source
---@field plugin string # The name of the plugin folder.
---@field dir string    # Its `rules/` folder.
---@field name string   # The ruleset name in the vault.

---@class Rules.Pull.Item
---@field rel string                  # Below `rulesets/<name>/`.
---@field state "new"|"same"|"differs"|"taken"
---@field content string              # What the plugin ships.
---@field diff? string                # Vault to plugin, unified.
---@field why? string                 # For "taken": which id is where already.

---@class Rules.Pull.Plan
---@field source Rules.Pull.Source
---@field root string      # The vault.
---@field items Rules.Pull.Item[]
---@field new integer
---@field differs integer
---@field taken integer    # Files not made because an id of theirs is in the vault already.
---@field runs_lua boolean # A file that is new or differs holds a `lua_predicate` check.

---@param path string
---@return string|nil
local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return text
end

--- The offer of the plugin in `root`.
---@param root string
---@return Rules.Pull.Source|nil source
---@return string|nil err
function M.source(root)
  root = vim.fs.normalize(root):gsub("(.)/+$", "%1")
  local manifest = root .. "/" .. M.MANIFEST
  local text = read(manifest)
  if not text then
    return nil, ("%s offers no ruleset (no %s)"):format(root, M.MANIFEST)
  end
  local ok, doc = pcall(vim.json.decode, text)
  if not ok or type(doc) ~= "table" then
    return nil, manifest .. " is not a JSON object"
  end
  if doc.public ~= true then
    return nil, manifest .. ' does not say "public": true, so it is not meant to be taken'
  end
  local fine, why = require("rules.vault_scaffold").check_name(doc.name)
  if not fine then
    return nil, manifest .. ": " .. tostring(why)
  end
  return { plugin = vim.fs.basename(root), dir = root .. "/rules", name = doc.name }, nil
end

--- The plugins on the runtimepath that offer a ruleset, by name; a plugin found twice counts once (the first wins, as
--- the runtimepath does).
---@return Rules.Pull.Source[]
function M.sources()
  local out, seen = {}, {}
  for _, manifest in ipairs(vim.api.nvim_get_runtime_file(M.MANIFEST, true)) do
    local source = M.source(vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(manifest))))
    if source and not seen[source.plugin] then
      seen[source.plugin] = true
      out[#out + 1] = source
    end
  end
  table.sort(out, function(a, b)
    return a.plugin < b.plugin
  end)
  return out
end

--- The regular files below `dir`, relative, sorted. Links are passed over (what a pull copies is in the plugin), and so
--- is every name that starts with a dot: no rule does, and a `.git/` has no business in a vault.
---@param dir string
---@return string[]|nil rels
---@return string|nil err
local function files(dir)
  local uv = vim.uv or vim.loop
  local out = {}
  local function walk(prefix)
    local handle = uv.fs_scandir(prefix == "" and dir or (dir .. "/" .. prefix))
    while handle do
      local name = uv.fs_scandir_next(handle)
      if not name then
        break
      end
      local rel = prefix == "" and name or (prefix .. "/" .. name)
      local stat = name:sub(1, 1) ~= "." and uv.fs_lstat(dir .. "/" .. rel) or nil
      if stat and stat.type == "directory" then
        if not walk(rel) then
          return false
        end
      elseif stat and stat.type == "file" and rel ~= "ruleset.json" then
        out[#out + 1] = rel
        if #out > MAX_FILES then
          return false
        end
      end
    end
    return true
  end
  if not walk("") then
    return nil, ("%s holds more than %d files"):format(dir, MAX_FILES)
  end
  table.sort(out)
  return out, nil
end

--- The rule ids below the ruleset folder `dir`, the retired ones too (theirs stay taken), each with its file.
---@param dir string
---@return { id: string, file: string }[]
local function ids_of(dir)
  local loader = require("rules.engine.loader")
  local out = {}
  for _, rule in ipairs((loader.load({ dir }, { resolved = true }))) do
    out[#out + 1] = { id = rule.id, file = vim.fs.normalize(rule.source_file, { expand_env = false }) }
  end
  for _, rule in ipairs(loader.retired(dir, { resolved = true })) do
    out[#out + 1] = { id = rule.id, file = vim.fs.normalize(rule.file, { expand_env = false }) }
  end
  return out
end

--- The files of `source` that hold an id a ruleset of the vault has, and which id that is.
---@param source Rules.Pull.Source
---@param root string
---@return table<string, string> why # By the path below `rules/`.
local function taken_ids(source, root)
  local offered = ids_of(source.dir)
  if #offered == 0 then
    return {}
  end
  local owner = {}
  for name, kind in vim.fs.dir(root .. "/rulesets") do
    if name:sub(1, 1) ~= "." and (kind == "directory" or kind == "link") then
      for _, rule in ipairs(ids_of(root .. "/rulesets/" .. name)) do
        owner[rule.id] = owner[rule.id] or name
      end
    end
  end
  local out = {}
  for _, rule in ipairs(offered) do
    if owner[rule.id] then
      local rel = rule.file:sub(#source.dir + 2)
      out[rel] = out[rel] or ("%s is in '%s' already"):format(rule.id, owner[rule.id])
    end
  end
  return out
end

--- What a pull of `source` into the vault at `root` would do; writes nothing.
---@param source Rules.Pull.Source
---@param root string
---@return Rules.Pull.Plan|nil plan
---@return string|nil err
function M.plan(source, root)
  local uv = vim.uv or vim.loop
  local rels, err = files(source.dir)
  if not rels then
    return nil, err
  end
  if #rels == 0 then
    return nil, source.dir .. " holds no file beside the manifest"
  end
  local base = "rulesets/" .. source.name
  local target = root .. "/" .. base
  if uv.fs_lstat(target) then
    local marker = read(target .. "/" .. M.MARKER)
    local ok, doc = pcall(vim.json.decode, marker or "")
    if not (ok and type(doc) == "table" and doc.plugin == source.plugin) then
      local why = "%s is there already and was not pulled from %s, so it is left alone. "
        .. "Rename it, or take the files over by hand from %s"
      return nil, why:format(target, source.plugin, source.dir)
    end
  end
  local wanted = {}
  for _, rel in ipairs(rels) do
    wanted[#wanted + 1] = base .. "/" .. rel
  end
  local layout_err = require("rules.vault_scaffold").check_layout(root, wanted)
  if layout_err then
    return nil, layout_err
  end

  ---@type Rules.Pull.Plan
  local plan = { source = source, root = root, items = {}, new = 0, differs = 0, taken = 0, runs_lua = false }
  local taken = taken_ids(source, root)
  for _, rel in ipairs(rels) do
    local content = read(source.dir .. "/" .. rel)
    if not content then
      return nil, "cannot read " .. source.dir .. "/" .. rel
    end
    local item = { rel = rel, content = content, state = "new" }
    if uv.fs_lstat(target .. "/" .. rel) then
      local have = read(target .. "/" .. rel) or ""
      -- a checkout with other line ends is the same text
      local a, b = have:gsub("\r\n", "\n"), content:gsub("\r\n", "\n")
      if a == b then
        item.state = "same"
      else
        item.state = "differs"
        -- `vim.text.diff` from 0.12 on, `vim.diff` before
        local diff = (vim.text and vim.text.diff) or vim.diff
        item.diff = diff(a, b, { result_type = "unified", ctxlen = 3 })
      end
    elseif taken[rel] then
      item.state, item.why = "taken", taken[rel]
    end
    if item.state ~= "same" then
      plan[item.state] = plan[item.state] + 1
      plan.runs_lua = plan.runs_lua or item.state ~= "taken" and content:find("lua_predicate", 1, true) ~= nil
    end
    plan.items[#plan.items + 1] = item
  end
  return plan, nil
end

--- Make the files of `plan` that are missing. Never writes over one.
---@param plan Rules.Pull.Plan
---@return string[]|nil made
---@return string|nil err
function M.apply(plan)
  local create = require("lib.nvim.fs.create_exclusive")
  local mkdirp = require("lib.nvim.fs.mkdirp")
  local base = "rulesets/" .. plan.source.name
  local todo = { { rel = M.MARKER, content = vim.json.encode({ plugin = plan.source.plugin }) .. "\n" } }
  for _, item in ipairs(plan.items) do
    if item.state == "new" then
      todo[#todo + 1] = item
    end
  end
  local rels = {}
  for i, item in ipairs(todo) do
    rels[i] = base .. "/" .. item.rel
  end
  -- asked again: a link that came since the plan must not be written through
  local layout_err = require("rules.vault_scaffold").check_layout(plan.root, rels)
  if layout_err then
    return nil, layout_err
  end
  local made = {}
  for i, item in ipairs(todo) do
    local path = plan.root .. "/" .. rels[i]
    local ok, err = mkdirp(vim.fs.dirname(path))
    if ok then
      ok, err = create(path, item.content)
    end
    if ok then
      if item.rel ~= M.MARKER then
        made[#made + 1] = item.rel
      end
    elseif not create.is_exists(err) then
      return nil, ("cannot write %s: %s"):format(path, tostring(err))
    end
  end
  return made, nil
end

--- The plan in words, for the question before it writes and for the report.
---@param plan Rules.Pull.Plan
---@return string[]
function M.describe(plan)
  local lines = {
    ("Ruleset '%s' of %s into %s/rulesets/%s"):format(plan.source.name, plan.source.plugin, plan.root, plan.source.name),
    ("%d new file(s), %d differing (kept as they are in the vault)"):format(plan.new, plan.differs),
  }
  if plan.taken > 0 then
    lines[#lines + 1] = ("%d file(s) not taken: a rule id is unique across the vault"):format(plan.taken)
  end
  local listed = 0
  for _, item in ipairs(plan.items) do
    if item.state ~= "same" then
      listed = listed + 1
      if listed <= MAX_LISTED then
        local line = ("  %-7s %s"):format(item.state, item.rel)
        lines[#lines + 1] = item.why and ("%s (%s)"):format(line, item.why) or line
      end
    end
  end
  if listed > MAX_LISTED then
    lines[#lines + 1] = ("  ... and %d more"):format(listed - MAX_LISTED)
  end
  if plan.runs_lua then
    lines[#lines + 1] = "Some of these rules check with Lua: in your vault that code runs with :Rules check."
  end
  return lines
end

--- The differences, vault against plugin, as one unified text.
---@param plan Rules.Pull.Plan
---@return string[]
function M.diff_lines(plan)
  local lines = {}
  for _, item in ipairs(plan.items) do
    if item.state == "differs" then
      lines[#lines + 1] = ("--- vault  %s"):format(item.rel)
      lines[#lines + 1] = ("+++ %s  %s"):format(plan.source.plugin, item.rel)
      vim.list_extend(lines, vim.split(item.diff or "", "\n", { plain = true, trimempty = true }))
    end
  end
  return lines
end

return M
