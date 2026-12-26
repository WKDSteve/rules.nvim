---@module 'rules.attach'
---@brief Put a file (a screenshot, a video, a document) beside a ruleset, as evidence of one of its rules.
---@description
--- `<ruleset>/assets/<ID>-<name>`, or below it in the folder of the kind: `videos/`, `images/`, `screenshots/` (the
--- folders tasks.nvim uses). One folder for the whole ruleset, and not one beside each rule file: a relative link in the
--- text of a rule is read in the generated document (`regeln/X.md`), not in `_rules/<FAMILY>/<ID>.md`, so the link this
--- gives back is the one that holds there. The id in front of the name says whose file it is and keeps the names of two
--- rules apart; an id is never given twice, so a retired rule leaves its files where they are.
---
--- The rule itself is not changed: the caller puts the link into its text. A file that is there already is never replaced.
---
--- A Markdown file is refused: the loader reads every `.md` below a ruleset, so rule blocks in it would become rules.
---
--- `M.attach` takes a path of this machine: that is the command of `scripts/rules.lua`. The operation `attach` of
--- `rules-ops/1` never does: it names a file in the one folder its caller (the hub) keeps for this (`M.upload_source`).

local mkdirp = require("lib.nvim.fs.mkdirp")
local with_lock = require("lib.nvim.fs.with_lock")

local contract = require("rules.contract")
local catalog = require("rules.engine.catalog")
local layout_edit = require("rules.engine.layout_edit")

local uv = vim.uv

local M = {}

---The folder of a ruleset the files lie in.
M.DIR = "assets"

---The folder below `assets/` for each kind; a file without a kind lies in `assets/` itself.
---@type table<string, string>
M.KINDS = { video = "videos", image = "images", screenshot = "screenshots" }

---What `kind` may be, for a message.
M.KINDS_TEXT = "'video', 'image' or 'screenshot'"

---From this size on the file is taken and named: GitHub refuses a push with a file over 100 MB.
M.WARN_BYTES = 100 * 1024 * 1024

---@type table<string, boolean>
local IMAGE_EXT = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true, bmp = true }

---@type table<string, boolean>
local DEVICE_NAMES = { con = true, prn = true, aux = true, nul = true }
for i = 1, 9 do
  DEVICE_NAMES["com" .. i] = true
  DEVICE_NAMES["lpt" .. i] = true
end

---The name a file gets for `name` (trimmed, blanks as `-`), or nil and why no file may be called so: letters, digits,
---`_`, `.`, `-` and non-ASCII letters, no separator, no `..`, nothing Windows changes or reads as a device.
---@param name any
---@return string|nil name
---@return string|nil err
function M.file_name(name)
  if type(name) ~= "string" then
    return nil, "the name must be text"
  end
  local n = vim.trim(name):gsub("%s+", "-")
  if n == "" then
    return nil, "the name is empty"
  end
  -- The C1 controls (`\194\128` to `\194\159`) are no letters: some terminals act on them.
  if n:find("..", 1, true) or n:find("\194[\128-\159]") or not n:match("^[%w_\128-\255][%w_.%-\128-\255]*$") then
    return nil, "a name may only use letters, digits, _ . - (pass --name=)"
  end
  if n:sub(-1) == "." then
    return nil, "a name must not end with a dot (pass --name=)"
  end
  if DEVICE_NAMES[n:match("^([^.]*)"):lower()] then
    return nil, ("%s is a reserved Windows device name (pass --name=)"):format(n)
  end
  if n:lower():match("%.md$") then
    return nil, "a Markdown file would be read as a document of rules (attach it as .txt with --name=)"
  end
  return n, nil
end

---The way from the document that shows the rule back to its ruleset: `../` for `regeln/X.md`. Of several documents the
---first by name, one with the whole text before one with the short form (`brief`). `../` for a rule in no layout, since
---every document of the known rulesets lies one folder deep.
---@param root string
---@param id string
---@param file string  the file of the rule: the document itself, when the ruleset has many rules in one
---@return string up
local function way_up(root, id, file)
  local whole, short
  for _, layout in ipairs(require("rules.ops").layouts(root)) do
    local held = layout_edit.carried(layout.text, id)
    local token = held and catalog.parse_token(held.token)
    if layout_edit.has(layout.text, id) or (token and token.kind == "family" and not token.brief) then
      whole = (whole and whole < layout.output) and whole or layout.output
    elseif held and held.kind ~= "refer" then
      short = (short and short < layout.output) and short or layout.output
    end
  end
  local shown = whole or short
  if not shown then
    local rel = contract.doc.relative(root, file)
    if not rel or ("/" .. rel):find("/_rules/", 1, true) then
      return "../"
    end
    shown = rel
  end
  local _, depth = shown:gsub("/", "")
  return ("../"):rep(depth)
end

---Copy a file so that the target is whole or not there: first to a `.part` file beside it, then into place without
---replacing. The `.part` name is this call's own (process and clock): with one fixed name a second session removed the
---first one's and wrote its own there, and the first then linked the other's bytes to its target.
---@param from string
---@param to string
---@return boolean ok
---@return string|nil err  "exists" when the target is there already
local function copy_whole(from, to)
  if uv.fs_lstat(to) then
    return false, "exists"
  end
  local part = ("%s.%d-%.0f.part"):format(to, uv.os_getpid(), uv.hrtime())
  local copied, err = uv.fs_copyfile(from, part, { excl = true })
  if not copied then
    -- what was there before the copy is not this call's to remove
    if not tostring(err):match("^EEXIST") then
      uv.fs_unlink(part)
    end
    return false, tostring(err)
  end
  -- A hard link never replaces what came meanwhile; a file system without links gets a rename after one more look
  -- (a rename does replace: between the two a target can still appear).
  local linked, lerr = uv.fs_link(part, to)
  if linked then
    uv.fs_unlink(part)
    return true, nil
  end
  local taken = tostring(lerr):match("^EEXIST") ~= nil or uv.fs_lstat(to) ~= nil
  if not taken then
    local renamed, rerr = uv.fs_rename(part, to)
    if renamed then
      return true, nil
    end
    lerr = rerr
  end
  uv.fs_unlink(part)
  return false, taken and "exists" or tostring(lerr)
end

---The file `name` in the folder `dir` a caller keeps for its uploads, or nil and why it is not taken. The name is a
---plain file name, and the file is one of that folder after every link is resolved: a link in the folder, or a folder
---that is reached through one, leads nowhere else.
---@param dir any
---@param name any
---@return string|nil path
---@return string|nil err
---@return string|nil code
function M.upload_source(dir, name)
  if type(dir) ~= "string" or dir == "" then
    return nil, "the caller named no folder for uploads (upload_dir)", "invalid_argument"
  end
  if type(name) ~= "string" or name == "" or name == "." or name:find("[/\\:%c]") or name:find("..", 1, true) then
    return nil, "upload must be a plain file name", "invalid_argument"
  end
  local real_dir = uv.fs_realpath(dir)
  if not real_dir then
    return nil, "the folder for uploads is not there", "not_found"
  end
  local path = real_dir .. "/" .. name
  local entry = uv.fs_lstat(path)
  if not entry then
    return nil, "the upload is not there", "not_found"
  end
  if entry.type ~= "file" then
    return nil, "the upload is not a plain file (a link or a folder)", "forbidden"
  end
  local real = uv.fs_realpath(path)
  local function same(a, b)
    a, b = vim.fs.normalize(a, { expand_env = false }), vim.fs.normalize(b, { expand_env = false })
    if vim.fn.has("win32") == 1 then
      a, b = a:lower(), b:lower()
    end
    return a == b
  end
  if not real or not same(vim.fs.dirname(real), real_dir) then
    return nil, "the upload does not lie in the folder for uploads", "forbidden"
  end
  return real, nil, nil
end

---@class Rules.Attached
---@field id string
---@field file string      the copy, absolute
---@field rel string       the copy inside the ruleset: `assets/images/DEP-06-a.png`
---@field link string      the Markdown for the text of the rule
---@field warning? string  the file is attached, but larger than GitHub takes

---Copy the file `src` to the files of the rule `id`.
---@param id string
---@param src string|nil  nil only in a dry run with a `name`: the file is not there yet
---@param opts { name?: string, kind?: string, dry_run?: boolean }|nil  `dry_run`: everything is checked, nothing copied
---@param copts Rules.Contract.Opts|nil  which rulesets are loaded
---@return Rules.Attached|nil result
---@return string|nil err
---@return string|nil code  the error code of the contract for `err`
---@return string|nil rel   with `conflict`: the file that is there already
function M.attach(id, src, opts, copts)
  opts = opts or {}
  local sub = opts.kind ~= nil and M.KINDS[opts.kind] or nil
  if opts.kind ~= nil and not sub then
    return nil, "the kind must be " .. M.KINDS_TEXT, "invalid_argument"
  end
  local stat
  if src ~= nil or not (opts.dry_run and opts.name) then
    src = vim.fs.normalize(tostring(src), { expand_env = false })
    stat = uv.fs_stat(src)
    if not stat or stat.type ~= "file" then
      return nil, "not a file: " .. src, "not_found"
    end
  end
  local given = opts.name or vim.fs.basename(src)
  local name, nerr = M.file_name(given)
  if not name then
    return nil, nerr, "invalid_argument"
  end
  if name:sub(1, #id + 1) ~= id .. "-" then
    name, nerr = M.file_name(id .. "-" .. name)
    if not name then
      return nil, ("the id %s cannot be part of a file name: %s"):format(id, nerr), "invalid_argument"
    end
  end

  local found, lerr = contract.locate(id, copts)
  if not found then
    local told = type(lerr) == "table"
    return nil, told and tostring(lerr.message or lerr.code) or tostring(lerr), told and lerr.code or "not_found"
  end
  local root = found.root
  if not root or vim.fn.isdirectory(root) ~= 1 then
    return nil, ("the ruleset of %s is a single file: only a folder has %s/"):format(id, M.DIR), "invalid_argument"
  end

  local dir = M.DIR .. (sub and "/" .. sub or "")
  -- a link would put the file outside the ruleset
  for _, part in ipairs({ M.DIR, dir }) do
    local entry = uv.fs_lstat(root .. "/" .. part)
    if entry and entry.type ~= "directory" then
      return nil, ("%s in the ruleset is not a folder (a link or a file): nothing attached"):format(part), "forbidden"
    end
  end
  local rel = dir .. "/" .. name
  local target = root .. "/" .. rel
  local code
  -- the lock of the operations: no rule is retired and no ruleset archived while a file is put in
  local done, err = with_lock(root .. "/.rules-ops", function()
    if opts.dry_run then
      if uv.fs_lstat(target) then
        code = "conflict"
        return nil, ("%s is there already (pass --name=)"):format(rel)
      end
      return true
    end
    local made, merr = mkdirp(root .. "/" .. dir)
    if not made then
      code = "io"
      return nil, tostring(merr)
    end
    local ok, cerr = copy_whole(src, target)
    if not ok then
      code = cerr == "exists" and "conflict" or "io"
      return nil, cerr == "exists" and ("%s is there already (pass --name=)"):format(rel) or cerr
    end
    return true
  end, { wait_ms = 2000 })
  if not done then
    return nil, tostring(err), code or "locked", code == "conflict" and rel or nil
  end

  local ext = name:match("%.(%w+)$")
  local mark = ext ~= nil and IMAGE_EXT[ext:lower()] and "!" or ""
  return {
    id = id,
    file = target,
    rel = rel,
    link = ("%s[%s](%s%s)"):format(mark, name, way_up(root, id, found.file), rel),
    warning = stat ~= nil
        and stat.size > M.WARN_BYTES
        and ("%s has %d MB: GitHub refuses a push with a file over 100 MB"):format(name, math.floor(stat.size / (1024 * 1024)))
      or nil,
  },
    nil
end

return M
