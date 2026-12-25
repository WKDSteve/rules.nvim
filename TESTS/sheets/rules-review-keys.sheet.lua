-- The keys of :Rules review beside `a` (rules-review-accept.sheet.lua): <CR> opens the first finding, `w` waives a
-- violation after asking for the reason, `x` discards the proposal. Three manual rules get a proposal each from a stub of
-- ai.nvim's `ask`; each key acts on the one under the cursor only.

local steps = {
  {
    lua = [[_G.fx_setup = { agent = { scopes = { DEP = { include = { "**/*.lua" } } } } }
      dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
      for _, id in ipairs({ "DEP-05", "DEP-06" }) do
        local text = _G.read(_G.fx.lua .. "/_rules/DEP/DEP-02.md"):gsub("DEP%-02", (id:gsub("%-", "%%-")))
        local f = assert(io.open(_G.fx.lua .. "/_rules/DEP/" .. id .. ".md", "wb"))
        f:write((text:gsub("%%", "")))
        f:close()
      end
      package.loaded.ai = {
        ask = function(req, cb)
          vim.schedule(function()
            cb(true, { provider = req.provider, text = vim.json.encode({ results = { {
              rule = _G.asking,
              verdict = "violation",
              checked = { "main.lua" },
              findings = { { file = "main.lua", line = 2, quote = "return x", why = "the dependency is not pinned" } },
            } } }) })
          end)
        end,
      }
      _G.waivers = function() return _G.read(_G.fx.project .. "/.rules-waivers.json") or "" end
      _G.proposed = function()
        local out = {}
        for id in _G.buftext():gmatch("PROPOSED violation%s+(%S+)") do out[#out + 1] = id end
        table.sort(out)
        return table.concat(out, " ")
      end
      _G.on = function(id) return vim.fn.search("^PROPOSED .*" .. id, "w") > 0 end]],
    note = "two more manual rules in the fixture vault, and a model that answers a violation in main.lua line 2",
  },
}

local function add(step)
  steps[#steps + 1] = step
end

local ids = { "DEP-02", "DEP-05", "DEP-06" }
for i = 1, #ids do
  add({ lua = ("_G.asking = %q"):format(ids[i]) })
  add({ keys = ":Rules agent " .. ids[i] .. " --yes<CR>", note = "ask the model about " .. ids[i] })
  add({ wait = [[_G.said("1 proposal", true)]], timeout = 10000, note = "the answer is in" })
end

add({ keys = ":Rules review<CR>", note = "open the proposals" })
add({
  expect = [[vim.bo.filetype == "rules-review" and _G.proposed() == "DEP-02 DEP-05 DEP-06"]],
  note = "all three are there",
})

-- w
add({ expect = [[_G.on("DEP-05")]], note = "the cursor on the second proposal" })
add({ input = "w", note = "w: waive it" })
add({
  wait = [[vim.api.nvim_get_mode().mode == "c" and vim.fn.getcmdprompt():find("Waive DEP-05", 1, true) ~= nil]],
  note = "it asks for the reason",
})
add({ input = "<CR>", note = "no reason" })
add({
  wait = [[_G.said("not waived: a waiver needs a reason", true)]],
  note = "is no waiver, and it says so",
})
add({ expect = [[_G.waivers() == "" and _G.proposed() == "DEP-02 DEP-05 DEP-06"]], note = "nothing changed" })
add({ input = "w", note = "w again" })
add({ wait = [[vim.api.nvim_get_mode().mode == "c"]], note = "the question" })
add({ input = "vendored code<CR>", note = "a reason" })
add({
  wait = [[_G.waivers():find('"DEP-05"', 1, true) and _G.waivers():find("vendored code", 1, true) ~= nil]],
  note = "the waiver is in .rules-waivers.json with the reason",
})
add({
  expect = [[not _G.waivers():find("DEP-02", 1, true) and not _G.waivers():find("DEP-06", 1, true)
    and _G.proposed() == "DEP-02 DEP-06"]],
  note = "only that proposal left the list",
})
add({ lua = [[require("lib.nvim.notify.popup").clear("rules"); require("lib.nvim.notify.popup").dismiss()]] })

-- x
add({ expect = [[_G.on("DEP-06")]], note = "the cursor on the last proposal" })
add({ lua = [[_G.before = _G.waivers()]] })
add({ keys = "x", note = "x: discard it" })
add({
  expect = [[_G.proposed() == "DEP-02" and _G.said("DEP-06 discarded: nothing was written", true)]],
  note = "it left the list and the message says that nothing was written",
})
add({
  expect = [[_G.waivers() == _G.before and _G.read(_G.fx.project .. "/.rules-verdicts.json") == nil]],
  note = "no waiver and no verdict",
})

-- <CR>
add({ expect = [[_G.on("DEP-02")]], note = "the cursor on the proposal that is left" })
add({ keys = "<CR>", note = "<CR>: open the finding" })
add({
  expect = [[_G.bufpath() == _G.real(_G.fx.project .. "/main.lua") and vim.fn.line(".") == 2]],
  note = "main.lua is open at the line of the finding",
})

return {
  id = "rules.review-keys",
  title = "In :Rules review w waives with a reason, x discards and <CR> opens the finding, one proposal at a time",
  feature = "rules.review-accept",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  engine = "rpc",
  prompts = "real",
  sizes = { { rows = 30, cols = 120 } },
  steps = steps,
}
