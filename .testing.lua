-- .testing.lua -- configuration of testing.nvim for this project.
-- Every key is optional; the keys are documented in testing.nvim's docs/CONFIG.md. Loading this
-- file executes it (same trust as running the specs).
return {
  -- Lua module root of the project.
  plugin = "rules",
  -- Dependencies (directory names) put on the runtimepath: $<NAME>_DIR, .deps/<name>, ../<name>,
  -- stdpath('data')/lazy/<name>.
  deps = { "lib.nvim" },
  -- One nvim per spec file, started from a -c command (v:vim_did_enter is 0): nothing leaks
  -- between spec files.
  isolated = "file",
  host = "c",
  -- The git specs (vault_behind, vault_ci_checkout, contract's scripts/rules.lua) spawn a dozen processes per
  -- case: the defaults of 10 s per case and 60 s per file are reached on the Windows leg under load
  -- (cdfbe8c, 2026-11-09, both attempts).
  timeouts = { case_ms = 30000, file_ms = 300000 },
  -- TESTS/vault_ci_spec.lua: the opt-in run against the real rulesets names its two folders in these variables.
  -- TESTS/contract_spec.lua: RULES_UPDATE_GOLDEN=1 rewrites the golden files of schemas/rules-export/1/golden.
  -- *_NVIM_DIR: where TESTS/sheets/_real.lua finds the real plugins of the rules-real-*.sheet.lua (a skip without them).
  env_allow = {
    "RULES_REAL_LUA",
    "RULES_REAL_NATIVE",
    "RULES_REAL_GO",
    "RULES_UPDATE_GOLDEN",
    "UI_NVIM_DIR",
    "PICKERS_NVIM_DIR",
    "SNACKS_NVIM_DIR",
    "FILETREE_NVIM_DIR",
    "TASKS_NVIM_DIR",
  },
  -- Guards (docs/GUARDS.md of testing.nvim). The suite is clean for these, so they raise errors.
  guards = {
    fs = "error",
    scheduled_error = "error",
    prompt = "error",
    deprecation = "error",
    -- The suite leaves no state behind (buffers, windows, autocmds, keymaps, user commands, options):
    -- report buffers wipe themselves when their tab closes, and specs delete what they create.
    -- (TESTS/usrcmds_write_spec.lua runs the real button dialog of lib.nvim, whose theme defines the Kit* highlight
    -- groups: the library's, not a leak of the plugin.)
    state = { mode = "error", ignore_highlights = { "Kit" } },
    -- Spawn net on: every process a spec starts must be listed in guard_allow.spawn below.
    process_net = "error",
  },
  guard_allow = {
    -- gate_spec.lua builds throwaway git repositories (git init/add/commit/diff) in a temp
    -- directory to test the diff-scoped gate; git is the real tool the plugin integrates.
    -- contract_spec.lua runs scripts/rules.lua in a headless nvim to prove the exit codes of the
    -- command line (0 an answer, 1 an error document, 2 wrong usage).
    -- launcher_spec.lua runs bin/rules (sh, and Git Bash's bash on Windows) and bin/rules.cmd (cmd) as a person does.
    spawn = { "git", "nvim", "sh", "cmd", "bash" },
  },
  -- gated: a failed conformance check makes `scripts/test.sh conformance` exit 1 (docs/CONFORMANCE.md of testing.nvim)
  conformance = {
    gate = true,
    waivers = {
      {
        check = "K15",
        rule = "NEW-08",
        file = "lua/rules/bindings",
        level = "warn",
        reason = "the plugin registers no keymaps or autocmds (user commands only); the files would be empty",
        expires = "2027-04-14",
      },
    },
  },
  -- The pipeline `scripts/ci.sh` (a shim for `testing ci`) and the workflow run; `--fast` is the pre-push profile.
  ci = {
    default = "full",
    profiles = {
      -- workflow-in-sync: .github/workflows/ci.yml is the one `workflow` below gives (testing init --workflow=public)
      fast = { "stylua", "luacheck", "workflow-in-sync" },
      full = { "fast", "suite", "conformance", "contracts" },
    },
    -- The GitHub workflow, generated: `testing init --workflow=public --force` writes it (testing.nvim
    -- docs/WORKFLOW-CI.md). Only what differs from the other public repositories is written here.
    workflow = {
      name = "rules.nvim",
      -- the steps that depend on the platform: the hosted windows and macOS legs run only these
      platform = { "suite", "conformance", "contracts" },
      publish = { why = "docmap.nvim checks this repository out to run the rules engine in its standalone gate." },
      -- `testing ci land`: a check branch ci/** runs the hosted legs, main moves only once it is green there (CI-05)
      land = { mac_later = true },
    },
    steps = {
      luacheck = { preset = "luacheck", args = { "lua", "TESTS" } },
      contracts = {
        run = { "nvim", "--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", "scripts/contract-dts.lua", "--check" },
      },
    },
  },
}
