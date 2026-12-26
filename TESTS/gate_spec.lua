local gate = require("rules.engine.gate")

---@return string
local function tmp_dir()
  local path = vim.fn.tempname()
  vim.fn.mkdir(path, "p")
  return path
end

describe("rules.engine.gate.run", function()
  local rules = {
    { id = "NEW-01", severity = "critical", check = { type = "grep", pattern = "vim%.loop%." } },
    { id = "REL-01", severity = "recommended", check = { type = "grep", pattern = "vim%.loop%." } },
    { id = "SEC-01", severity = "critical", check = { type = "grep", pattern = "does%.not%.occur" } },
  }

  it("runs every family in the list and concatenates the results", function()
    local dir = tmp_dir()
    vim.fn.writefile({ "vim.loop.new_timer()" }, dir .. "/a.lua")

    local results = gate.run(rules, { "NEW", "REL" }, dir)

    assert.are.equal(2, #results)
    local ids = { results[1].rule.id, results[2].rule.id }
    table.sort(ids)
    assert.are.same({ "NEW-01", "REL-01" }, ids)
  end)

  it("excludes families not named in the gate", function()
    local dir = tmp_dir()
    local results = gate.run(rules, { "NEW" }, dir)
    assert.are.equal(1, #results)
    assert.are.equal("NEW-01", results[1].rule.id)
  end)
end)

describe("rules.engine.gate.unknown_families", function()
  local rules = {
    { id = "NEW-01", severity = "critical" },
    { id = "REL-01", severity = "recommended" },
  }

  it("returns nothing when every configured family has a matching rule", function()
    assert.are.same({}, gate.unknown_families(rules, { "NEW", "REL" }))
  end)

  it("names a configured family with zero matching rules -- a typo or an unmigrated family", function()
    assert.are.same({ "LUA" }, gate.unknown_families(rules, { "NEW", "LUA" }))
  end)

  it("reports every unknown family, in the order they were configured", function()
    assert.are.same({ "ERR", "SEC" }, gate.unknown_families(rules, { "ERR", "NEW", "SEC" }))
  end)
end)

describe("rules.engine.gate.diff_files/scope_to_diff", function()
  ---@return string
  local function git_repo()
    local dir = tmp_dir()
    vim.fn.system({ "git", "-C", dir, "init", "-q" })
    vim.fn.system({ "git", "-C", dir, "config", "user.email", "test@test" })
    vim.fn.system({ "git", "-C", dir, "config", "user.name", "test" })
    vim.fn.writefile({ "unchanged" }, dir .. "/unchanged.lua")
    vim.fn.system({ "git", "-C", dir, "add", "-A" })
    vim.fn.system({ "git", "-C", dir, "commit", "-q", "-m", "base" })
    return dir
  end

  it("lists only files changed since the given ref", function()
    local dir = git_repo()
    vim.fn.writefile({ "changed" }, dir .. "/changed.lua")

    local changed, err = gate.diff_files(dir, "HEAD")

    assert.is_nil(err)
    assert.is_true(changed[vim.fs.normalize(vim.fn.fnamemodify(dir .. "/changed.lua", ":p"))])
    assert.is_nil(changed[vim.fs.normalize(vim.fn.fnamemodify(dir .. "/unchanged.lua", ":p"))])
  end)

  it("does not report the repo root itself when both a tracked change and an untracked file exist", function()
    local dir = git_repo()
    vim.fn.writefile({ "modified" }, dir .. "/unchanged.lua") -- tracked, now modified
    vim.fn.writefile({ "new" }, dir .. "/new_file.lua") -- untracked

    local changed, err = gate.diff_files(dir, "HEAD")

    assert.is_nil(err)
    assert.is_nil(changed[vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))])
    assert.is_true(changed[vim.fs.normalize(vim.fn.fnamemodify(dir .. "/unchanged.lua", ":p"))])
    assert.is_true(changed[vim.fs.normalize(vim.fn.fnamemodify(dir .. "/new_file.lua", ":p"))])
  end)

  ---@param dir string
  ---@param rel string
  ---@return string
  local function abs(dir, rel)
    return vim.fs.normalize(vim.fn.fnamemodify(dir .. "/" .. rel, ":p"))
  end

  it("reports a deleted, a renamed and an untracked file, and leaves an untouched one out", function()
    local dir = git_repo()
    vim.fn.writefile({ "x" }, dir .. "/gone.lua")
    vim.fn.writefile({ "same body, long enough to be seen as a rename by git" }, dir .. "/old_name.lua")
    vim.fn.system({ "git", "-C", dir, "add", "-A" })
    vim.fn.system({ "git", "-C", dir, "commit", "-q", "-m", "more" })
    vim.fn.delete(dir .. "/gone.lua")
    vim.fn.system({ "git", "-C", dir, "mv", "old_name.lua", "new_name.lua" })
    vim.fn.writefile({ "u" }, dir .. "/untracked.lua")

    local changed, err = gate.diff_files(dir, "HEAD")

    assert.is_nil(err)
    assert.is_true(changed[abs(dir, "gone.lua")])
    assert.is_true(changed[abs(dir, "new_name.lua")])
    assert.is_true(changed[abs(dir, "untracked.lua")])
    assert.is_nil(changed[abs(dir, "unchanged.lua")])
  end)

  it("resolves paths against a subfolder of the repo, not the repo top", function()
    local dir = git_repo()
    vim.fn.mkdir(dir .. "/sub", "p")
    vim.fn.writefile({ "a" }, dir .. "/sub/tracked.lua")
    vim.fn.system({ "git", "-C", dir, "add", "-A" })
    vim.fn.system({ "git", "-C", dir, "commit", "-q", "-m", "sub" })
    vim.fn.writefile({ "b" }, dir .. "/sub/tracked.lua")
    vim.fn.writefile({ "c" }, dir .. "/sub/fresh.lua")

    local changed, err = gate.diff_files(dir .. "/sub", "HEAD")

    assert.is_nil(err)
    assert.is_true(changed[abs(dir, "sub/tracked.lua")])
    assert.is_true(changed[abs(dir, "sub/fresh.lua")])
    assert.is_nil(changed[abs(dir, "sub/sub/tracked.lua")])
  end)

  it("keeps a file name with unusual characters intact", function()
    local dir = git_repo()
    vim.fn.writefile({ "x" }, dir .. "/sp\u{e4}ce name.lua")

    local changed = gate.diff_files(dir, "HEAD")

    assert.is_true(changed[abs(dir, "sp\u{e4}ce name.lua")])
  end)

  it("start_diff().collect() gives the same set as diff_files, with the work in between", function()
    local dir = git_repo()
    vim.fn.writefile({ "m" }, dir .. "/unchanged.lua")
    vim.fn.writefile({ "n" }, dir .. "/fresh.lua")

    local handle = gate.start_diff(dir, "HEAD")
    local later = handle.collect()

    assert.are.same(gate.diff_files(dir, "HEAD"), later)
    local _, err = gate.start_diff(dir, "not-a-real-ref").collect()
    assert.is_not_nil(err)
  end)

  it("reports an error, not a crash, for an invalid git ref", function()
    local dir = git_repo()
    local changed, err = gate.diff_files(dir, "not-a-real-ref")
    assert.is_nil(changed)
    assert.is_not_nil(err)
  end)

  it("downgrades a fail to pass when none of its findings are in the diff", function()
    local dir = tmp_dir()
    local changed_path = dir .. "/changed.lua"
    local untouched_path = dir .. "/untouched.lua"
    vim.fn.writefile({ "x" }, untouched_path) -- a finding names a file that is there
    local results = {
      { rule = { id = "X-01" }, status = "fail", findings = { { file = untouched_path, line = 1, text = "x" } } },
    }
    local changed = { [vim.fs.normalize(vim.fn.fnamemodify(changed_path, ":p"))] = true }

    local scoped = gate.scope_to_diff(results, changed)

    assert.are.equal("pass", scoped[1].status)
    assert.are.equal(0, #scoped[1].findings)
  end)

  it("keeps a fail (narrowed to just the diff'd findings) when some are in the diff", function()
    local dir = tmp_dir()
    local changed_path = dir .. "/changed.lua"
    local untouched_path = dir .. "/untouched.lua"
    local results = {
      {
        rule = { id = "X-01" },
        status = "fail",
        findings = {
          { file = changed_path, line = 1, text = "in diff" },
          { file = untouched_path, line = 2, text = "not in diff" },
        },
      },
    }
    local changed = { [vim.fs.normalize(vim.fn.fnamemodify(changed_path, ":p"))] = true }

    local scoped = gate.scope_to_diff(results, changed)

    assert.are.equal("fail", scoped[1].status)
    assert.are.equal(1, #scoped[1].findings)
    assert.are.equal("in diff", scoped[1].findings[1].text)
  end)

  it("leaves manual/pass/waived results untouched", function()
    local results = {
      { rule = { id = "X-01" }, status = "manual", findings = {} },
      { rule = { id = "X-02" }, status = "pass", findings = {} },
      { rule = { id = "X-03" }, status = "waived", findings = {}, waiver_reason = "tracked" },
    }

    local scoped = gate.scope_to_diff(results, {})

    assert.are.equal("manual", scoped[1].status)
    assert.are.equal("pass", scoped[2].status)
    assert.are.equal("waived", scoped[3].status)
  end)

  it("keeps an error: a check that could not run is never a pass, whatever the diff", function()
    local dir = tmp_dir()
    local finding = { file = dir, line = 1, text = "unknown check type: nope" }
    local results = { { rule = { id = "X-01" }, status = "error", findings = { finding } } }

    local scoped = gate.scope_to_diff(results, {})

    assert.are.equal("error", scoped[1].status)
    assert.are.same({ finding }, scoped[1].findings)
  end)

  it("keeps a finding about a folder the diff put files into", function()
    local dir = git_repo()
    vim.fn.mkdir(dir .. "/dist/deep", "p")
    vim.fn.writefile({ "x" }, dir .. "/dist/deep/a.js")
    vim.fn.mkdir(dir .. "/old", "p")
    local results = {
      { rule = { id = "X-01" }, status = "fail", findings = { { file = dir .. "/dist", line = 1, text = "d" } } },
      { rule = { id = "X-02" }, status = "fail", findings = { { file = dir .. "/old", line = 1, text = "o" } } },
    }

    local scoped = gate.scope_to_diff(results, assert(gate.diff_files(dir, "HEAD")), dir)

    assert.are.equal("fail", scoped[1].status)
    -- a folder the diff did not touch stays out
    assert.are.equal("pass", scoped[2].status)
  end)

  it("names a finding without a file instead of counting it as passed", function()
    local dir = tmp_dir()
    local repo_wide = { file = dir, line = 1, text = "repo wide" }
    local trailing_slash = { file = dir .. "/", line = 1, text = "repo wide" }
    local no_name = { file = "", line = 1, text = "no name" }
    local outside = { file = dir .. "/untouched.lua", line = 1, text = "old" }
    vim.fn.writefile({ "x" }, outside.file)
    local results = {
      { rule = { id = "X-01" }, status = "fail", findings = { repo_wide } },
      { rule = { id = "X-02" }, status = "fail", findings = { outside, trailing_slash } },
      { rule = { id = "X-03" }, status = "fail", findings = { no_name } },
      { rule = { id = "X-04" }, status = "fail", findings = {} },
      { rule = { id = "X-05" }, status = "fail", findings = { outside } },
    }

    local scoped = gate.scope_to_diff(results, {}, dir)

    assert.are.equal("fail", scoped[1].status)
    assert.are.same({ repo_wide }, scoped[1].findings)
    -- only the finding that has a file is judged by the diff
    assert.are.equal("fail", scoped[2].status)
    assert.are.same({ trailing_slash }, scoped[2].findings)
    assert.are.equal("fail", scoped[3].status)
    assert.are.same({ no_name }, scoped[3].findings)
    -- a predicate that only answers `false` names nothing, and is no pass either
    assert.are.equal("fail", scoped[4].status)
    assert.are.equal("pass", scoped[5].status)
  end)

  it("reports a rule whose findings name nothing that exists as not checked, not as passed", function()
    local dir = tmp_dir()
    vim.fn.writefile({ "x" }, dir .. "/untouched.md")
    local made_up = { file = "lua/*/bindings", line = 1, text = "no bindings folder" }
    local repo = { file = "other.nvim", line = 1, text = "another repository" }
    local there = { file = "untouched.md", line = 1, text = "a standing problem" }
    local results = {
      { rule = { id = "X-01" }, status = "fail", findings = { made_up, repo } },
      { rule = { id = "X-02" }, status = "fail", findings = { there, made_up } },
    }

    local scoped = gate.scope_to_diff(results, {}, dir)

    assert.are.equal("manual", scoped[1].status)
    assert.is_true(scoped[1].unjudged)
    assert.are.same({}, scoped[1].findings)
    assert.are.equal("pass", scoped[2].status)
    assert.is_nil(scoped[2].unjudged)
  end)

  it("looks a relative file up below the checked folder, not only below the cwd", function()
    local dir = tmp_dir()
    local changed_path = vim.fs.normalize(vim.fn.fnamemodify(dir .. "/area/note.md", ":p"))
    local touched = { file = "area/note.md", line = 1, text = "in the diff" }
    local other = { file = "area/other.md", line = 1, text = "not in the diff" }
    local results = { { rule = { id = "X-01" }, status = "fail", findings = { touched, other } } }

    local scoped = gate.scope_to_diff(results, { [changed_path] = true }, dir)

    assert.are.equal("fail", scoped[1].status)
    assert.are.same({ touched }, scoped[1].findings)
  end)

  it("refuses a value that is a path and no ref, instead of an empty diff", function()
    local dir = git_repo()
    vim.fn.mkdir(dir .. "/docs", "p")

    local changed, err = gate.diff_files(dir, "unchanged.lua")

    assert.is_nil(changed)
    assert.is_truthy(err:find("git diff failed", 1, true), err)
  end)

  ---What `diff_files` says when git ends as given.
  ---@param ends table<string, table|false> by git command; false: git does not even start
  ---@return table<string, true>|nil changed
  ---@return string|nil err
  local function answered(ends)
    local real = vim.system
    vim.system = function(argv)
      local res = ends[vim.tbl_contains(argv, "diff") and "diff" or "ls-files"]
      if res == false then
        error("ENOENT: git")
      end
      return {
        kill = function() end,
        wait = function()
          return vim.tbl_extend("keep", res or {}, { code = 0, signal = 0, stdout = "a.lua\0", stderr = "" })
        end,
      }
    end
    local ok, changed, err = pcall(gate.diff_files, tmp_dir(), "HEAD")
    vim.system = real
    assert(ok, changed)
    return changed, err
  end

  it("calls a git that was too slow too slow, not ended by a signal", function()
    for _, cmd in ipairs({ "diff", "ls-files" }) do
      local changed, err = answered({ [cmd] = { code = 124, signal = 9 } })
      assert.is_nil(changed)
      assert.matches("git " .. vim.pesc(cmd) .. " did not end within 10 s", err)
      assert.is_nil(err:find("signal", 1, true), err)
    end
  end)

  it("says so when the new files cannot be listed", function()
    local changed, err = answered({ ["ls-files"] = { code = 128, stdout = "", stderr = "fatal: index file corrupt\n" } })
    assert.is_nil(changed)
    assert.equals("git ls-files failed: fatal: index file corrupt: the new files are not known", err)

    changed, err = answered({ ["ls-files"] = false })
    assert.is_nil(changed)
    assert.matches("^git ls%-files failed: .*ENOENT.*the new files are not known$", err)

    assert.is_nil(select(2, answered({})))
  end)
end)
