---@module 'rules.engine.gate'
---@brief A gate runs several rule families together as one named bundle
--- (e.g. "release"), optionally scoped to a git diff.
---@description
--- Deliberately the one place in this plugin that runs more than one family
--- at once — `runner.check_family` stays one-family-at-a-time by design (see
--- its own doc comment), but a gate is by definition a curated bundle
--- someone chose on purpose, not the "whole catalog sweep" that produced the
--- unreadable multi-hour report this plugin is modeled against. Which
--- families make up a gate is entirely user config (`setup({ gates = {...} })`)
--- -- this plugin ships no opinion on what "release-ready" means, same as it
--- ships no bundled rules.

local runner = require("rules.engine.runner")
-- Which switches keep a reading git from starting a program the repository's own configuration names; a lib.nvim
-- without it leaves the command as it is.
local has_safe, safe = pcall(require, "lib.nvim.git.safe")

local M = {}

--- Run every family in `families` against `root` and concatenate the
--- results into one list.
---@param rules Rules.ParsedRule[]
---@param families string[]
---@param root string
---@param waivers Rules.Waivers|nil
---@param opts Rules.RunOpts|nil
---@return Rules.Result[]
function M.run(rules, families, root, waivers, opts)
  local results = {}
  for _, family in ipairs(families) do
    vim.list_extend(results, runner.check_family(rules, family, root, waivers, opts))
  end
  return results
end

--- Family prefixes in `families` that match zero rules in `rules` -- almost
--- always a typo in `setup({ gates = {...} })` or a family that hasn't been
--- migrated into fenced `rule` blocks yet. A gate silently running fewer
--- families than configured is exactly the "no error, no warning, just a
--- smaller result" failure mode this plugin's own rules (e.g. `LLS-31`)
--- warn against -- so this is surfaced, not swallowed. Pure data, no
--- `vim.notify` here: engine modules report facts, `init.lua` decides how
--- to tell the user (same split as `loader.lua`/`waivers.lua`).
---@param rules Rules.ParsedRule[]
---@param families string[]
---@return string[] unknown  family prefixes with 0 matching rules, in input order
function M.unknown_families(rules, families)
  local present = {}
  for _, r in ipairs(rules) do
    present[runner.family_of(r.id)] = true
  end
  local unknown = {}
  for _, family in ipairs(families) do
    if not present[family] then
      unknown[#unknown + 1] = family
    end
  end
  return unknown
end

---Longest a collected git call may take before it is killed and reported as an error (ms).
local GIT_WAIT_MS = 10000

---NUL-separated git output -> a set of absolute normalized paths, each `rel` taken
---against `root` (both git calls below are `--relative`/cwd-relative to `root`).
---@param root string
---@param out string
---@param into table<string, true>
local function add_paths(root, out, into)
  for _, rel in ipairs(vim.split(out, "\0", { trimempty = true })) do
    into[vim.fs.normalize(vim.fn.fnamemodify(root .. "/" .. rel, ":p"), { expand_env = false })] = true
  end
end

---Why git's list is not the whole one, nil when it is. A git a signal ended has `code` 0 and a list that stops
---halfway: scoped to that, a finding in a file it did not get to would turn into a pass.
---@param what string  "git diff", "git ls-files"
---@param res vim.SystemCompleted
---@return string|nil
local function incomplete(what, res)
  -- `:wait(ms)` kills a git that is too slow, so that one carries a signal, too
  if res.code == 124 and (res.signal or 0) ~= 0 then
    return ("%s did not end within %d s"):format(what, GIT_WAIT_MS / 1000)
  end
  if (res.signal or 0) ~= 0 then
    return ("%s was ended by signal %d"):format(what, res.signal)
  end
  if res.code ~= 0 then
    return ("%s failed: %s"):format(what, vim.trim((res.stderr or "") .. (res.stdout or "")))
  end
  return nil
end

--- Start the two git calls behind `diff_files` WITHOUT waiting: they run in
--- parallel to each other and to whatever the caller does next (the gate's
--- checks); `collect()` waits for them only when the answer is needed. Both
--- use `-z` (no quoting of unusual names) and `--relative`, so every path is
--- relative to `root` even when `root` is a subfolder of the repository (a
--- plain `git diff --name-only` is relative to the repository top, which
--- `root .. "/" .. rel` got wrong there).
---@param root string
---@param git_ref string
---@return { collect: fun(): table<string, true>|nil, string|nil }
function M.start_diff(root, git_ref)
  local function spawn(args)
    args = vim.list_extend({ "-C", root }, args)
    if has_safe then
      args = safe.args("read", args)
    end
    local ok, obj = pcall(vim.system, require("rules.util.start_argv")(vim.list_extend({ "git" }, args)), { text = true })
    return ok and obj or nil, not ok and tostring(obj) or nil
  end
  -- "--" ends the revisions: a value that is no ref but a path (`--diff=docs`) would else limit the diff to that
  -- path and answer with an empty, successful list
  local diff, diff_spawn_err = spawn({ "diff", "--name-only", "--relative", "-z", git_ref, "--" })
  local untracked, untracked_spawn_err = spawn({ "ls-files", "--others", "--exclude-standard", "-z" })

  return {
    collect = function()
      if not diff then
        if untracked then
          untracked:kill(9)
        end
        return nil, "git diff failed: " .. diff_spawn_err
      end
      local res = diff:wait(GIT_WAIT_MS)
      local why = incomplete("git diff", res)
      if why then
        if untracked then
          untracked:kill(9)
        end
        return nil, why .. ((res.signal or 0) ~= 0 and ": the changed files are not known" or "")
      end
      local changed = {}
      add_paths(root, res.stdout or "", changed)
      -- Without this list the findings in new files would count as outside the diff, that is as passed.
      if not untracked then
        return nil, ("git ls-files failed: %s: the new files are not known"):format(untracked_spawn_err)
      end
      local ures = untracked:wait(GIT_WAIT_MS)
      why = incomplete("git ls-files", ures)
      if why then
        return nil, why .. ": the new files are not known"
      end
      add_paths(root, ures.stdout or "", changed)
      return changed, nil
    end,
  }
end

--- The set of files changed relative to `git_ref`, as absolute normalized
--- paths -- for scoping a gate to "just this diff" (`review`'s default).
--- Includes brand-new untracked files too (`git diff` alone omits them,
--- but a new file is exactly the kind of thing a review should look at).
--- Waits for git; a caller with work to do meanwhile uses `start_diff`.
---@param root string
---@param git_ref string
---@return table<string, true>|nil changed  nil on a git error
---@return string|nil error
function M.diff_files(root, git_ref)
  return M.start_diff(root, git_ref).collect()
end

---@param path string
---@return string
local function absolute(path)
  return (vim.fs.normalize(vim.fn.fnamemodify(path, ":p"), { expand_env = false }):gsub("([^/:])/+$", "%1"))
end

--- The folders between `root` (not itself: a verdict about the whole repository belongs to no file) and each
--- changed file.
---@param root string
---@param changed table<string, true>
---@return table<string, true>
local function folders_of(root, changed)
  local top = absolute(root)
  local folders = {}
  for file in pairs(changed) do
    local dir = vim.fs.dirname(file)
    while #dir > #top + 1 and dir:sub(1, #top + 1) == top .. "/" and not folders[dir] do
      folders[dir] = true
      dir = vim.fs.dirname(dir)
    end
  end
  return folders
end

--- Whether a finding's `file` is relative (no drive, no leading separator, no `~`).
---@param path string
---@return boolean
local function is_relative(path)
  return not (path:match("^%a:") or path:match("^[~/]") or path:byte() == 92)
end

--- Narrow a run's results to only the findings that touch a changed file.
--- A rule whose findings are all outside the diff reports "pass" instead --
--- deliberate: a diff-scoped review answers "did this change introduce a
--- problem", not "does this repo have any standing problems", which is what
--- an unscoped `:Rules check`/the `release` gate are for. An "error" stays
--- as it is: a check that could not run judged no file, so no diff can make
--- it a pass. So does a finding without a file (one about `root` itself, one
--- with an empty `file`, a fail that lists no finding at all): nobody can say
--- it lies outside the diff, so it is named instead of counted as passed.
--- A rule whose dropped findings name nothing that exists (a made-up path such
--- as `lua/*/bindings`, a missing folder, another repository by name) was not
--- judged either: it is `manual` with `unjudged = true`, never a pass.
---@param results Rules.Result[]
---@param changed table<string, true>
---@param root? string  the checked folder; with it, a finding about a folder below it counts as touched when a
---   changed file lies in that folder (a `file_absent` on a directory the diff brought in), and a finding about the
---   checked folder itself is known to be one without a file, and a relative `file` is also looked up below it
---@return Rules.Result[]
function M.scope_to_diff(results, changed, root)
  local folders = root and folders_of(root, changed) or {}
  local top = root and absolute(root)
  local function inside(path)
    return path == top or changed[path] or folders[path]
  end
  --- Whether one of `findings` names something that is there, as given or below the checked folder.
  local function names_something(findings)
    for _, f in ipairs(findings) do
      if vim.uv.fs_stat(absolute(f.file)) or (top and is_relative(f.file) and vim.uv.fs_stat(top .. "/" .. f.file)) then
        return true
      end
    end
    return false
  end
  local scoped = {}
  for _, res in ipairs(results) do
    if res.status == "fail" then
      local kept = {}
      for _, f in ipairs(res.findings) do
        -- a predicate may name its file relative to the checked folder, which need not be the cwd
        if
          f.file == ""
          or inside(absolute(f.file))
          or (top and is_relative(f.file) and inside(absolute(top .. "/" .. f.file)))
        then
          kept[#kept + 1] = f
        end
      end
      if #kept > 0 or #res.findings == 0 then
        scoped[#scoped + 1] = vim.tbl_extend("force", res, { findings = kept })
      else
        local judged = names_something(res.findings)
        -- the note of an expired waiver stays: it is a fact about the waiver file, not about the diff
        scoped[#scoped + 1] = {
          rule = res.rule,
          status = judged and "pass" or "manual",
          unjudged = not judged or nil,
          findings = {},
          expired_waiver = res.expired_waiver,
        }
      end
    else
      scoped[#scoped + 1] = res
    end
  end
  return scoped
end

return M
