# Local reviews: `scripts/local-review.sh`

The review step can also have another model on this machine review each
head, as an additional pass beside the cloud bot (the default profile's
`REVIEW_BOT`, *Local reviewer*, opt-in by a `Local review:` line; #379). Its
findings are handled as the self-review's are. The profile's completion
gate still applies with Copilot on or off. Making local review a gate is #432. It's one
synchronous call per review, and the reviewer's rules are its charter,
`roles/reviewer.md`, which the script quotes into every prompt. What the
reviewer may reach was settled by test on 2026-11-30, with codex-cli 0.172.0
and agy 1.5.20 (see also the [Antigravity plugin checks](antigravity.md)):

- Codex's `read-only` sandbox still lets its commands read anything this
  user can (a canary file outside the workspace, `~/.config`). A permission
  profile narrows reads: `default_permissions` naming a
  `permissions.<name>.filesystem` table. Its `:cwd` entry didn't grant the
  workspace, so name the workspace's real path, and also Codex's own install
  directories, since its sandbox helper re-runs the binary
  (`sandbox-exec: execvp() … Operation not permitted` otherwise).
- Tools that run outside Codex's sandbox are separate from it: MCP servers
  from the user's config (`--ignore-user-config` leaves them out, and auth
  still works) and the account's connectors, browser, plugins, hooks and web
  search (`--disable <feature>`, `-c web_search="disabled"`).
  `--strict-config` makes an unknown `-c` key an error rather than a no-op.
- `agy --sandbox` confines only its terminal: its own `read_file` read a file
  outside the workspace and `search_web` reached the web. A `PreToolUse` hook
  in the workspace's `.agents/hooks.json` can deny them (`"decision":
  "deny"`), and agy reads that file once at start, so rewriting it mid-run
  changes nothing. A `.agents/` in a parent directory isn't read. Deny a
  `run_command` whose `BypassSandbox` is true too: agy retries a blocked
  command that way. The sandboxed terminal can't read the home directory but
  can read and write `/tmp`, so keep the gate inline in `hooks.json`, not in a
  script file there, run its `jq` by an absolute path under a fixed `PATH`,
  and keep agy's output out of `/tmp`: there the reviewer could swap an output
  file for a symlink to a home file, which the unsandboxed script would read
  (Codex's review of #388 found this). agy has no per-run switch for MCP
  servers or plugins.
  `-p` takes the prompt as its value, so the flags may go before it.
- `codex review` and `codex exec review` refuse a prompt together with
  `--base`, `--commit` or `--uncommitted`, so a scoped review's range travels
  in the prompt.
- Never pass Codex `--trust`: it persists into the owner's Codex config. The
  script's scratch bundle sits outside every git work tree, so Codex finds no
  project config to trust.

Its tests stub both CLIs: `bash plugins/ticket-workflow/tests/test-local-review.sh`.
