-- `:Rules check --family=CI` reports the pushes without a full run (CI-02) as a person sees them in the real editor:
-- the real rule CI-02 of the rules-vault (not a copy) runs on a throwaway ruleset, with a stand-in for the `testing
-- stats --pushes` it asks (a script in a throwaway $REPOS_DIR that prints what the real one prints). So the sheet
-- reads what the rule makes of an answer -- which repositories it names, how the report and the quickfix list show
-- them -- and not the metrics of this machine. The rules in the vault are only read, never changed.
-- What stays with a person: whether the report reads well, and the real answer of `testing stats --pushes`.
-- the vault is the sibling `rules-vault` of the repository (or of the checkout the worktree belongs to): the child
-- sees no $RULES_VAULT, and handing it on would change what the suite's command-line specs run against
local FIND_VAULT = [[(function()
  for dir in vim.fs.parents(vim.fn.getcwd()) do
    local p = dir .. "/rules-vault/rulesets/arbeit/_rules/CI/CI-02.md"
    if vim.uv.fs_stat(p) then return p end
  end
end)()]]

local steps = {
  {
    lua = "local src = " .. FIND_VAULT .. [[

      local tmp = vim.fs.normalize(vim.uv.fs_realpath(vim.fn.tempname()) or vim.fn.tempname())
      _G.ci_tmp = tmp
      local set = tmp .. "/ruleset"
      vim.fn.mkdir(set .. "/_rules/CI", "p")
      vim.fn.writefile(vim.fn.readfile(src), set .. "/_rules/CI/CI-02.md")
      -- the stand-in for testing.nvim: `-l scripts/testing.lua stats --pushes --json` answers from a file
      vim.fn.mkdir(tmp .. "/repos/testing.nvim/scripts", "p")
      vim.fn.writefile({
        'local f = assert(io.open(os.getenv("CI_PUSH_ANSWER"), "rb"))',
        "io.write(f:read('*a'))",
        "f:close()",
      }, tmp .. "/repos/testing.nvim/scripts/testing.lua")
      _G.ci_answer = function(list)
        local f = assert(io.open(tmp .. "/answer.json", "wb"))
        f:write(vim.json.encode({ runs = 12, push_check = { list = list } }))
        f:close()
      end
      vim.env.CI_PUSH_ANSWER = tmp .. "/answer.json"
      vim.env.REPOS_DIR = tmp .. "/repos"
      vim.env.NVIM_MACHINE_ROLE = "default"
      -- two repositories others build on without a full run, one the twice-a-day run covers
      _G.ci_answer({
        { repo = "lib.nvim", sha = "0123456789abcdef0123456789abcdef01234567", ts = "2026-12-22T10:00:00Z" },
        { repo = "appkit", sha = "fedcba9876543210fedcba9876543210fedcba98", ts = "2026-12-22T11:30:00Z" },
        { repo = "tasks-desktop", sha = "1111111111111111111111111111111111111111", ts = "2026-12-22T12:00:00Z" },
      })
      _G.fx_setup = { rulesets = { set } }
      dofile(vim.fn.getcwd() .. "/TESTS/sheets/_bindings.lua")
    ]],
    note = "the real CI-02 on a throwaway ruleset, the answer of `testing stats --pushes` from a file",
  },
  { keys = ":Rules check --family=CI<CR>", note = ":Rules check --family=CI" },
  {
    expect = [[vim.bo.filetype == "rulesreport" and #vim.api.nvim_list_tabpages() == 2]],
    note = "the report opens in a tab of its own",
  },
  {
    expect = [[_G.buftext():find("CI-02 -- 2 finding(s)", 1, true) ~= nil]],
    note = "CI-02 names two findings: the two repositories others build on",
  },
  {
    expect = [[_G.buftext():find("lib.nvim:1: push 012345678 (2026-12-22T10:00:00Z) without a full run before it", 1, true)
      and _G.buftext():find("appkit:1: push fedcba987 (2026-12-22T11:30:00Z) without a full run before it", 1, true)]],
    note = "each finding reads repository, line 1 and the commit with its time",
  },
  {
    expect = [[not _G.buftext():find("tasks-desktop", 1, true)]],
    note = "a repository the twice-a-day run covers is not named",
  },
  {
    expect = [[#vim.fn.getqflist() == 2 and _G.qftext():find("[CI-02] push 012345678", 1, true) ~= nil
      and _G.qftext():find("[CI-02] push fedcba987", 1, true) ~= nil]],
    note = "the quickfix list holds both findings",
  },
  { keys = ":tabclose<CR>", note = "close the report tab" },
  {
    lua = [[_G.ci_answer({
      { repo = "tasks-desktop", sha = "1111111111111111111111111111111111111111", ts = "2026-12-22T12:00:00Z" },
    })
    _G.json = vim.json.decode(vim.trim(vim.fn.execute("Rules check --family=CI --format=json")))]],
    note = "now only a repository the twice-a-day run covers has a push",
  },
  {
    expect = [[#_G.json == 1 and _G.json[1].id == "CI-02" and _G.json[1].status == "pass"]],
    note = "CI-02 passes: nothing to name",
  },
  {
    lua = [[_G.ci_answer({})
    vim.fn.writefile({ "this is no json" }, _G.ci_tmp .. "/answer.json")
    _G.json = vim.json.decode(vim.trim(vim.fn.execute("Rules check --family=CI --format=json")))]],
    note = "an answer that is no JSON",
  },
  {
    expect = [[_G.json[1].status == "fail" and vim.inspect(_G.json[1].findings):find("gave no answer", 1, true) ~= nil]],
    note = "CI-02 fails and says the stats gave no answer, instead of passing silently",
  },
}

return {
  id = "rules.check-ci-push",
  title = ":Rules check --family=CI names the pushes without a full run (CI-02) with repository and commit",
  task = "rules.nvim/abnahme-bindings-testblaetter",
  requires = {
    {
      lua = FIND_VAULT .. " ~= nil",
      reason = "needs the rule CI-02 in the rules-vault beside the repositories (rulesets/arbeit)",
    },
  },
  steps = steps,
  judge = { "the report reads well: repository, line and commit are easy to take in" },
  manual = {
    "in the real vault `:Rules check --family=CI` runs through and names real pushes of the last days"
      .. " (needs this machine's metrics and testing.nvim)",
  },
}
