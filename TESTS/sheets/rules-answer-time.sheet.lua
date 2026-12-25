-- :Rules stats, :Rules check --family=ERR and :Rules gate review answer within a few seconds on 120 rules (60 of ERR, 60 of
-- DEP, each with a grep check) and 100 Lua files, made in a temp folder.
-- The time is taken from the typed command until the report is there. What they report on a small ruleset is checked by
-- rules-bindings-read.sheet.lua; here the counts only prove that every rule and file was looked at.

local LIMIT_MS = 5000

local steps = {
  {
    lua = [[_G.fx_setup = {}
      dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
      local function write(path, text)
        local f = assert(io.open(path, "wb"))
        f:write(text)
        f:close()
      end
      vim.fn.mkdir(_G.fx.lua .. "/_rules/ERR", "p")
      for _, family in ipairs({ "ERR", "DEP" }) do
        for n = 201, 260 do
          local id = ("%s-%d"):format(family, n)
          write(("%s/_rules/%s/%s.md"):format(_G.fx.lua, family, id), table.concat({
            "---", "id: " .. id, "severity: recommended", "family: " .. family, "---", "",
            ("#### `%s` — Rule %d of %s"):format(id, n, family), "",
            "```rule", ('check = { type = "grep", pattern = "MARK_%s_%d_" },'):format(family, n), "```", "",
            "Text of the rule.", "",
          }, "\n"))
        end
      end
      local body = {}
      for i = 1, 80 do body[i] = ("local value_%d = compute(%d) -- an ordinary line"):format(i, i) end
      for n = 1, 100 do
        local dir = ("%s/lua/m%d"):format(_G.fx.project, n % 20)
        vim.fn.mkdir(dir, "p")
        -- the last file breaks the last rule of both families: only a full pass finds it
        body[40] = n == 100 and "-- MARK_ERR_260_ MARK_DEP_260_" or "-- nothing here"
        write(("%s/f%d.lua"):format(dir, n), table.concat(body, "\n") .. "\n")
      end
      require("rules.contract").clear_cache()
      _G.start = function() _G.t0 = vim.uv.hrtime() end
      _G.quick = function(limit)
        local ms = (vim.uv.hrtime() - _G.t0) / 1e6
        if ms > limit then error(("answered after %d ms, the limit is %d ms"):format(ms, limit), 0) end
        return true
      end]],
    note = "120 rules with a check and 100 files of 80 lines",
  },
}

local function add(step)
  steps[#steps + 1] = step
end

---Type `:cmd`, and expect `report` within the limit.
local function timed(cmd, report, note)
  add({ lua = "_G.start()" })
  add({ keys = ":" .. cmd .. "<CR>", timeout = 60000, note = ":" .. cmd })
  add({ expect = ("_G.quick(%d)"):format(LIMIT_MS), note = "answers within " .. LIMIT_MS / 1000 .. " s" })
  add({ expect = [[vim.bo.filetype == "rulesreport" and ]] .. report, note = note })
  add({ keys = ":tabclose<CR>", note = "close the report tab" })
end

timed("Rules stats", [[_G.buftext():find("122 rule(s) loaded", 1, true) ~= nil]], "over all rules")
timed(
  "Rules check --family=ERR",
  [[_G.buftext():find("ERR-260 -- 1 finding(s)", 1, true) and not _G.buftext():find("DEP-", 1, true)
    and _G.buftext():find("f100.lua:40:", 1, true) ~= nil]],
  "with the one finding of the family, in the last file"
)
timed(
  "Rules gate review",
  [[_G.buftext():find("DEP-260 -- 1 finding(s)", 1, true) and _G.buftext():find("DEP-01 -- 1 finding(s)", 1, true) ~= nil]],
  "with the findings of the gate's family"
)

return {
  id = "rules.answer-time",
  title = ":Rules stats, check and gate answer within seconds on 120 rules and 100 files",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  steps = steps,
}
