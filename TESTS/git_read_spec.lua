-- TESTS/git_read_spec.lua -- `--diff` only reads the repository: the two git calls behind it start no program its own
-- configuration names (the switches of `lib.nvim.git.safe`). Each program of the throwaway repository only leaves a
-- file named after itself in a temporary folder.

local gate = require("rules.engine.gate")

describe("rules.engine.gate.diff_files", function()
  local box = vim.fn.tempname()
  local root, marks = box .. "/repo", box .. "/marks"

  ---@param name string
  ---@return string path
  local function program(name)
    local path = box .. "/" .. name
    vim.fn.writefile({ "#!/bin/sh", ('echo x > "%s/%s"'):format(marks, name), "exit 1" }, path)
    vim.uv.fs_chmod(path, 493) -- 0755
    return path
  end
  ---The programs that ran since the last call.
  ---@return string
  local function ran()
    local names = {}
    for name in vim.fs.dir(marks) do
      names[#names + 1] = name
    end
    for _, name in ipairs(names) do
      vim.uv.fs_unlink(marks .. "/" .. name)
    end
    table.sort(names)
    return table.concat(names, " ")
  end

  it("starts no program the repository names", function()
    if not pcall(require, "lib.nvim.git.safe") then
      print("n/a  this lib.nvim has no lib.nvim.git.safe: the commands stay as they were")
      return
    end
    if vim.fn.has("win32") == 1 then
      print("n/a  the programs of the fixture are shell scripts")
      return
    end
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(marks, "p")
    local function git(args)
      local cmd = { "git", "-C", root, "-c", "user.name=t", "-c", "user.email=t@example.org" }
      local res = vim.system(vim.list_extend(cmd, args), { text = true }):wait()
      assert(res.code == 0, table.concat(args, " ") .. ": " .. tostring(res.stderr))
    end
    git({ "init", "-q" })
    vim.fn.writefile({ "one" }, root .. "/a.lua")
    vim.fn.writefile({ "one" }, root .. "/same.lua")
    git({ "add", "." })
    git({ "commit", "-q", "-m", "one" })
    vim.fn.writefile({ "two" }, root .. "/a.lua")
    vim.fn.writefile({ "new" }, root .. "/new.lua")
    git({ "config", "core.fsmonitor", program("fsmonitor") })
    vim.uv.fs_symlink(program("post-index-change"), root .. "/.git/hooks/post-index-change")

    -- another time stamp, so that git looks at the file again and writes its index
    vim.uv.fs_utime(root .. "/same.lua", 1600000000, 1600000000)
    git({ "diff", "--name-only", "HEAD", "--" })
    assert.are.equal("fsmonitor", ran():match("fsmonitor"), "control: plain git runs it")

    vim.uv.fs_utime(root .. "/same.lua", 1500000000, 1500000000)
    local changed, err = gate.diff_files(root, "HEAD")
    assert.is_nil(err)
    local names = {}
    for path in pairs(assert(changed)) do
      names[#names + 1] = vim.fs.basename(path)
    end
    table.sort(names)
    assert.are.same({ "a.lua", "new.lua" }, names)
    assert.are.equal("", ran())
  end)
end)
