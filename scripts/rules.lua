-- scripts/rules.lua -- the headless command line of `rules-export/1`.
--
--   nvim --headless -u NONE -i NONE -n -l scripts/rules.lua call <method> [--params=<json>|-] [OPTIONS]
--   nvim --headless -u NONE -i NONE -n -l scripts/rules.lua list --format=json [--family=F] [--severity=S]
--                                                           [--limit=N] [--offset=N] [OPTIONS]
--
-- OPTIONS  --ruleset=<path>        a ruleset file or folder (repeatable; `@vault/<name>` is a ruleset of the vault);
--                                   default `$RULES_RULESETS`, else the project file, else the vault's rulesets
--          --gate=<name>=<FAM,FAM> a gate (repeatable); default `$RULES_GATES`, merged over the project/vault files
--          --vault=<dir>           the rules-vault; default `$RULES_VAULT`, then `vault` in the project's .rules.json
--          --project=<dir>         the root whose `.rules.json` is read; default `$RULES_PROJECT`, else no project file
--          --trust=<dir>           a folder whose rulesets are trusted (repeatable; also `$RULES_TRUST`): the rulesets a project
--                                  file names are not (their lua_predicate checks do not run); docs/CONFIG.md "A word on trust"
--
-- call   one method of the contract (`hello`, `snapshot`, `list`, `rule`, `next_id`, `sources`, `ops`); the document goes
--        to stdout. `--params` is the JSON of the method's parameters (`-` reads it from stdin).
-- locate `locate [--] <id>`: where the file of a rule is, as two plain lines (the file, then the ruleset it was loaded
--        from); not a document, since no document carries a path of this machine. Exit 1 for an id nobody holds.
-- intent `intent <file|-> [--family=F] [--severity=S] [--yes]`: an intent `wkd-intent/1` (docs/CONTRACT.md "Intents");
--        `rules.show` prints the rule document, `rules.new` is a dry run (`would_create`) unless `--yes` saves it.
-- attach `attach [--] <id> <file> [--name=N] [--kind=video|image|screenshot]`: copy a file to `assets/` of the ruleset of
--        the rule (`rules.attach`) and print one line, tab-separated: `attached`, the id, the copy inside the ruleset,
--        the Markdown link for the text of the rule. The rule is not changed. Exit 1 when nothing was attached.
-- list   `rules.list` with the parameters as flags; `--format=json` is the only format.
--
-- A flag belongs to the commands that list it (`--params` to call; `--format`, `--family`, `--severity`, `--limit`,
-- `--offset` to list; `--family`, `--severity`, `--yes` to intent; `--name`, `--kind` to attach); OPTIONS go with all.
-- Any other is wrong usage and nothing runs.
--
-- Exit code: 0 an answer, 1 an error document (also on stdout), 2 wrong usage or no lib.nvim.
-- lib.nvim is found through $LIB_NVIM_DIR, $LIB_NVIM_PATH, $REPOS_DIR/lib.nvim, .deps/lib.nvim, a sibling
-- checkout, then lazy.nvim's data folder.

-- The working directory can be a repository nobody trusts, so no module comes from there: the relative entries leave
-- the search paths before the first `require` (testing.module_path; the same lines in every script).
local search = { path = package.path, cpath = package.cpath }
do
  local windows = package.config:sub(1, 1) == "\\"
  local function absolute(entry)
    if windows then
      return entry:find("^%a:[/\\]") ~= nil or entry:find("^[/\\][/\\][^/\\]") ~= nil
    end
    return entry:sub(1, 1) == "/"
  end
  local function filter(text, separator)
    local kept, all = {}, true
    for entry in text:gmatch("[^" .. separator .. "]+") do
      if absolute(entry) then
        kept[#kept + 1] = entry
      else
        all = false
      end
    end
    return table.concat(kept, separator), all
  end
  package.path, package.cpath = filter(search.path, ";"), filter(search.cpath, ";")
  for _, option in ipairs({ "runtimepath", "packpath" }) do
    -- a comma in a directory name is written `\,`
    local text, all = filter(vim.o[option]:gsub("\\,", "\1"), ",")
    if not all then
      vim.o[option] = text:gsub("\1", "\\,")
    end
  end
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
local plugin_root = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(script)))
vim.opt.rtp:prepend(vim.fn.escape(plugin_root, ","))

---@param dir string|nil
---@return boolean
local function has_lib(dir)
  return dir ~= nil and dir ~= "" and vim.fn.isdirectory(dir .. "/lua/lib/nvim") == 1
end

---@return string|nil
local function find_lib()
  local repos = vim.env.REPOS_DIR
  local candidates = {
    LIB_NVIM_DIR = vim.env.LIB_NVIM_DIR,
    LIB_NVIM_PATH = vim.env.LIB_NVIM_PATH,
    REPOS_DIR = (repos and repos ~= "") and (repos .. "/lib.nvim") or nil,
    deps = plugin_root .. "/.deps/lib.nvim",
    sibling = vim.fs.dirname(plugin_root) .. "/lib.nvim",
    lazy = vim.fn.stdpath("data") .. "/lazy/lib.nvim",
  }
  for _, key in ipairs({ "LIB_NVIM_DIR", "LIB_NVIM_PATH", "REPOS_DIR", "deps", "sibling", "lazy" }) do
    if has_lib(candidates[key]) then
      return candidates[key]
    end
  end
  return nil
end

local lib = find_lib()
if not lib then
  io.stderr:write("error: lib.nvim not found (set LIB_NVIM_DIR, or REPOS_DIR with a lib.nvim checkout)\n")
  os.exit(2)
end
vim.opt.rtp:append(vim.fn.escape(lib, ","))

local function usage()
  io.stderr:write(
    "usage: rules.lua call <method> [--params=<json>|-] | locate [--] <id> | "
      .. "attach [--] <id> <file> [--name=NAME] [--kind=video|image|screenshot] | "
      .. "intent <file|-> [--family=F] [--severity=S] [--yes] | list --format=json [--family=F] [--severity=S] "
      .. "[--limit=N] [--offset=N]   (options: --ruleset=PATH --gate=NAME=FAM,FAM --vault=DIR --project=DIR --trust=DIR)\n"
  )
  os.exit(2)
end

local command = _G.arg[1]
if command ~= "call" and command ~= "list" and command ~= "locate" and command ~= "intent" and command ~= "attach" then
  usage()
end

local KNOWN = {
  params = "value",
  format = "value",
  family = "value",
  severity = "value",
  limit = "value",
  offset = "value",
  ruleset = "value",
  gate = "value",
  vault = "value",
  project = "value",
  trust = "value",
  yes = "switch",
  name = "value",
  kind = "value",
}
local flags, rulesets, gates, trust, positional = {}, {}, {}, {}, {}
local flags_done = false
for i = 2, #_G.arg do
  local a = _G.arg[i]
  if not flags_done and a == "--" then
    -- the end of the flags: what follows is positional, whatever it looks like (a rule id may start with `--`)
    flags_done = true
  elseif not flags_done and a:sub(1, 2) == "--" then
    local key, value = a:match("^%-%-([^=]+)=(.*)$")
    if not key and KNOWN[a:sub(3)] == "switch" then
      key, value = a:sub(3), "true"
    end
    if not key or not KNOWN[key] or value == "" then
      usage()
    end
    if key == "ruleset" then
      rulesets[#rulesets + 1] = value
    elseif key == "gate" then
      gates[#gates + 1] = value
    elseif key == "trust" then
      trust[#trust + 1] = value
    else
      flags[key] = value
    end
  else
    positional[#positional + 1] = a
  end
end

-- a flag the command does not read would be dropped without a word: nothing runs. The options that say where the
-- rules are (`rulesets`, `gates`, `trust` above, `vault`, `project`) go with every command.
local APPLIES = {
  call = { params = true },
  list = { format = true, family = true, severity = true, limit = true, offset = true },
  locate = {},
  intent = { family = true, severity = true, yes = true },
  attach = { name = true, kind = true },
}
local stray = {}
for key in pairs(flags) do
  if key ~= "vault" and key ~= "project" and not APPLIES[command][key] then
    stray[#stray + 1] = "--" .. key
  end
end
if #stray > 0 then
  table.sort(stray)
  io.stderr:write("error: ", table.concat(stray, ", "), " does not apply to `", command, "`\n")
  usage()
end

local env = require("rules.env")
local opts = env.opts()
if #rulesets > 0 then
  opts.rulesets = rulesets
end
if #gates > 0 then
  opts.gates = env.parse_gates(table.concat(gates, ";"))
end
opts.vault = flags.vault
if #trust > 0 then
  opts.trust = trust
end
if flags.project then
  opts.project = flags.project
end

if command == "locate" then
  -- `locate <id>`: the absolute file of a rule and the ruleset it came from, one per line. Plain text, not a
  -- document: a path of this machine is never part of `rules-export/1`. Exit 1 (reason on stderr) for an id no
  -- loaded ruleset holds.
  if #positional ~= 1 then
    usage()
  end
  local found, err = require("rules.contract").locate(positional[1], opts)
  if not found then
    io.stderr:write("error: ", type(err) == "table" and tostring(err.code or "failed") or tostring(err), "\n")
    os.exit(1)
  end
  io.stdout:write(found.file, "\n", found.root or "", "\n")
  io.stdout:flush()
  os.exit(0)
end

if command == "attach" then
  if #positional ~= 2 then
    usage()
  end
  local attached, err =
    require("rules.attach").attach(positional[1], positional[2], { name = flags.name, kind = flags.kind }, opts)
  if not attached then
    io.stderr:write("error: ", tostring(err), "\n")
    os.exit(1)
  end
  io.stdout:write(("attached\t%s\t%s\t%s\n"):format(attached.id, attached.rel, attached.link))
  if attached.warning then
    io.stderr:write("warning: ", attached.warning, "\n")
  end
  io.stdout:flush()
  os.exit(0)
end

if command == "intent" then
  -- `intent <file|->`: one intent `wkd-intent/1` from a file or stdin. The document goes to stdout; exit 1 and an
  -- error line on stderr for an intent the engine refuses.
  if #positional ~= 1 then
    usage()
  end
  local raw
  if positional[1] == "-" then
    raw = io.stdin:read("*a")
  else
    local file = io.open(positional[1], "rb")
    if not file then
      io.stderr:write("error: cannot read ", positional[1], "\n")
      os.exit(1)
    end
    raw = file:read("*a")
    file:close()
  end
  local intent_mod = require("rules.intent")
  local intent, ierr = intent_mod.parse(raw)
  if not intent then
    io.stderr:write("error: ", ierr.code, ": ", ierr.message, "\n")
    os.exit(1)
  end
  opts.family, opts.severity, opts.yes = flags.family, flags.severity, flags.yes == "true"
  local result, rerr = intent_mod.run(intent, opts)
  if not result then
    io.stderr:write("error: ", rerr.code, ": ", rerr.message, "\n")
    os.exit(1)
  end
  io.stdout:write(vim.json.encode(result), "\n")
  io.stdout:flush()
  os.exit(0)
end

local method, request
if command == "call" then
  if #positional ~= 1 then
    usage()
  end
  method = positional[1]
  local params = flags.params
  if params == "-" then
    params = io.stdin:read("*a")
  end
  if params ~= nil and params ~= "" then
    -- a write method carries its fields at the top of the request, a read method under `params`
    local def = require("rules.api").METHODS[method]
    request = (def and def.flat) and params or ('{"params":' .. params .. "}")
  end
else
  if #positional ~= 0 or flags.format ~= "json" then
    usage()
  end
  method = "list"
  local params = { family = flags.family, severity = flags.severity }
  for _, key in ipairs({ "limit", "offset" }) do
    if flags[key] ~= nil then
      local number = tonumber(flags[key]) or usage()
      -- `inf` and `nan` read as numbers but no JSON carries them: the text goes to the contract, which refuses it
      -- as a document (a whole number is the only thing it takes)
      local whole = number == number and number > -math.huge and number < math.huge and number % 1 == 0
      params[key] = whole and number or flags[key]
    end
  end
  request = vim.json.encode({ params = params })
end

local text, code = require("rules.api").call(method, request, opts)
io.stdout:write(text, "\n")
io.stdout:flush()
os.exit(code == nil and 0 or 1)
