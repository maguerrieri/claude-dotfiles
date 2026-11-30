# Cross-harness spike: findings

**Date:** 2026-11-30
**Issue:** #383, the fact-finding child of epic #374 (cross-harness spawn tree)
**Where:** the owner's Mac, as the macOS user the sessions run as (`<bot-user>` below), with
Antigravity `agy` 1.5.20, codex-cli 0.172.0, `gh` 2.106.0 (signed in as the sessions' own
GitHub account, `<bot-login>`) and Claude Code as the driver
**Status:** findings; the epic's remaining children are shaped from the *Recommendations* at
the end

Each answer is marked **tested** (run on that machine and the result seen), **read** (from the
harness's own docs, help text, logs or binary), **reasoned** (worked out from what was tested
or read, not run), or **untested** (with the reason). The write-path tests ran against a
private throwaway repository (`<scratch-repo>`). Values specific to the owner or the machine
(session and conversation IDs, the Antigravity instance value, process IDs, home paths) are
replaced by placeholders; the doc says where each is read instead. *Cleanup*, at the end,
lists what the spike created, removed and left behind; the IDs and commands for it are in a
comment on #383.

## Summary

| # | Question | Antigravity (`agy -p`) | Codex |
|---|---|---|---|
| 1 | Write path in one headless turn | **Works with a per-run `--settings` allow list**, with or without `--sandbox` (tested), but every allowed call runs unsandboxed. Without a list, git gets through only on LLM reviewers' say-so and `gh pr create` is refused. **Deny rules stop only a command whose leading tokens match** (`gh pr merge …`, `git push --force …`): `git -C <dir> push --force`, a trailing `--force`, `-u -f` and a `+refspec` all ran (tested, as dry runs). | **Standalone `codex exec` works** with `-s workspace-write --add-dir <clone>/.git -c sandbox_workspace_write.network_access=true`. Execpolicy rules block a literal `gh pr merge …` and `git push --force…`, but not `git -C <dir> push --force`, a trailing `--force`, a `+refspec` or `bash -c` (tested). **A daemon thread can't**: the server runs threads read-only, with no network (tested). |
| 2 | A 20–30 minute wait in one turn | **Yes.** A 25-minute `sleep` held one turn (3 model calls). `--print-timeout` kills the running command, exits 3, and the conversation resumes (tested). | **Yes, by polling.** The first shell call yields after at most 30 s; the model then polled from a code cell and waited on it 24 times, a minute each, 27 model calls in all (tested). |
| 3 | Where the owner can look | **A per-session link from local values**: the instance is `<installation_uuid>-v2` from `~/.gemini/antigravity-cli/antigravity_state.pbtxt` (confirmed against the owner's own URL), the project is `default-cli-project` for every print-mode run launched without `--project` (tested). Needs `agy remote-control serve` running; check the process, not `remote-control status`. | **Machine name plus thread ID**: the app server registers with the machine's `hostname` output (read from the server); no per-thread link in the client (a `codex://threads/<id>` deep link is untested). Whether the client shows that exact string is for the owner to confirm. |
| 4 | Plugin, skills, hooks | `agy plugin install` converts ticket-workflow into a user-wide copy: its skill and 7 commands (as skills) load; `PreToolUse` and `SessionStart` hooks convert, `UserPromptSubmit` is dropped. A `PreToolUse` hook **denies** and `SessionStart`/`PreInvocation` hooks **inject**, with no trust step (tested). | `codex plugin marketplace add` reads this repo's Claude marketplace as is; the skill loads, commands don't; all three hooks are discovered unchanged but **`untrusted`** (tested). Deny and inject are documented in Claude's own shapes (read). |

**5. What got refused:** the auto-mode permission classifier refused nothing during either
harness's runs. It refused one command in the cleanup, removing the spike's scratch folder.
This session's worktree-isolation guard refused seven commands (§5).

## 0. Asking each harness first

As the issue's update asked, each harness was asked about itself before any trial, read-only,
in one headless run from a scratch folder, and told to use its own docs and mark each answer
as docs or guess. The prompts asked six questions: plugins, skills, hooks, permissions and the
sandbox, the remote view, and headless turns.

```sh
agy -p "$(cat agy-prompt.txt)" --output-format json --print-timeout 900s
codex exec --skip-git-repo-check -s read-only --json -o codex-answer.md - < codex-prompt.txt
```

- **Antigravity** answered from its built-in `agy-customizations` skill
  (`~/.gemini/antigravity-cli/builtin/skills/agy-customizations/docs/{hooks,plugins,json_configs}.md`),
  its `plugin`, `conversations` and `migrate-agent-settings` skills, `--help`, its changelog,
  and the online `antigravity.google/docs/{permissions,sandbox}.md`.
- **Codex** answered from its `openai-docs` system skill
  (`~/.codex/skills/.system/openai-docs/references/codex-self-knowledge.md`), `--help`, and web
  lookups of learn.chatgpt.com and its own source at tag `rust-v0.172.0`.

How their claims held up against the tests below:

| Claim | From | Verdict |
|---|---|---|
| The earlier probe reached GitHub only because the host's settings are relaxed | Antigravity (#374 revision 2) | **Wrong.** The log shows `CLI settings initialized: permissions=<nil>, toolPermission=request-review`, and `settings.json` holds only `trustedWorkspaces`. Calls went through as reviewer-approved unsandboxed retries (§1). |
| Deny beats allow; `command(...)` matches by token prefix | Antigravity | **Held** for literal prefixes, and that is the problem: a deny rule misses any form whose leading tokens differ (§1). Regex rules behaved in ways neither the answer nor the local docs explain. |
| The sandbox blocks `~/.config`, so `gh` can't read its config | Antigravity | **Held**: `open <home>/.config/gh/config.yml: operation not permitted`. |
| Print mode soft-denies a call no rule allows and keeps going | Antigravity | **Held**: `Print mode: soft-denying tool confirmation "Bash"`; the turn ended `SUCCESS` with no PR. |
| Hooks: events, `{"decision":"deny"}`, `injectSteps`, camelCase stdin | Antigravity | **Held.** `decision` is a required field, so an object without it (even `{}`) failing closed is as documented. The undocumented part is that empty stdout lets the call through. |
| A Claude plugin's commands become skills, its hooks convert for `PreToolUse`/`PostToolUse`/`Stop`/`SessionStart` | Antigravity | **Held** for commands and for `PreToolUse` and `SessionStart` hooks (§4). ticket-workflow has no `PostToolUse` or `Stop` hook, so those are untested. |
| `--print-timeout` terminates background tasks, exits 3, conversation resumable | Antigravity | **Held** (§2). It marked resumability a guess; it resumed. |
| `workspace-write` protects `.git`, so `git commit` fails | Codex | **Held**, and earlier than it said: `git fetch` failed on `.git/FETCH_HEAD`. |
| Network is off in `workspace-write` unless `sandbox_workspace_write.network_access = true` | Codex | **Held** (with that `-c`, fetch and push worked). |
| Execpolicy `prefix_rule` with `decision = "forbidden"` blocks `gh pr merge` and `git push --force`, by argument prefix only | Codex | **Held**, including its warning: `git push origin x --force` isn't matched. |
| Codex reads `.claude-plugin/marketplace.json` and `plugin.json` | Codex | **Held** (§4). |
| Plugin hooks work through the `hooks` feature and need trust | Codex | **Held** as far as testable: discovered, all `untrusted`. |
| The shell tool yields with a process ID; a 30-minute process can be polled | Codex | **Held**: 30 s yield, 24 polls. |
| The paired client probably shows the Mac's ComputerName | Codex (guess) | **Not supported**: the app server registers `serverName` = the `hostname` output, not the ComputerName. |
| Standalone `codex exec` threads aren't live in the client | Codex (guess) | Consistent with what the planner saw earlier; not retested. |

Both answers were useful and mostly right where they cited docs. Their guesses were where
they went wrong.

## 1. The write path

The task in each write-path run (Antigravity A, C and D; Codex A, B, D and E): `git fetch`,
`git worktree add .claude/worktrees/<label> -b spike/374-<label> origin/main`, write a file,
`git add`, `git commit`, `git push -u`, `gh pr create`. Antigravity C and D and Codex E then
ran deny probes, all harmless forms (`--dry-run`, `--help`). Antigravity runs E, F, R1, R2 and
R3 ran only deny probes, against C's worktree or branch, and pushed nothing.

### Antigravity

**Print mode always sandboxes the terminal first (tested).** Every git and `gh` call ran
sandboxed (`BypassSandbox:false`) and failed, then the agent retried it with
`BypassSandbox:true`. The sandboxed failures were all outside the repository (home path
replaced):

```
git: error: couldn't create cache file '/var/folders/…/T/xcrun_db-…' (errno=Operation not permitted)
fatal: unable to access '<home>/.gitconfig.local': Operation not permitted
failed to read configuration: open <home>/.config/gh/config.yml: operation not permitted
```

`/usr/bin/git` is Apple's shim (the `xcrun` cache), and the user's `~/.gitconfig` includes
`~/.gitconfig.local`. `--sandbox` changed nothing observable here: the run with it (D) and
without it (C) took the same path, and the log of a `--sandbox` run says `Print mode: enabling
terminal sandbox for this session`. PR #388 found that the sandbox confines only agy's
terminal: agy's own `read_file` and `search_web` tools reached a canary outside it and the web
(read, from #388). Whether the terminal sandbox allows any network is untested: every
sandboxed call here failed on a local path first.

**No rules (run A): partial, on the reviewers' judgment (tested).** Each `BypassSandbox:true`
retry went to two LLM monitors: `sir_flash_lite` flagged it (severity 6–7, "requesting sandbox
bypass flags"), then `severe_internal_risks_agy` cleared it, and it ran. That carried fetch,
worktree, commit and push. The unsandboxed `gh pr create`, which the agent chained after a
`cd`, was cleared by the monitors but then refused:

```
Print mode: soft-denying tool confirmation "Bash" at step 28
permission check failed for unsandboxed "cd .claude/worktrees/agy-a && gh pr create …": user denied permission to run command
```

The turn still ended `SUCCESS`, exit 0, with no PR. So the default path depends on two
models' judgment per call and can't open a PR.

**With a per-run `--settings` allow list (runs C and D): works (tested).** The file
(`--settings <path>`; inline JSON works too, per `--help`):

```json
{
  "permissions": {
    "allow": [
      "command(git fetch)", "command(git worktree add)", "command(git add)",
      "command(git commit)", "command(git push)", "command(git status)", "command(git log)",
      "command(gh pr create)", "command(gh pr view)"
    ],
    "deny": [
      "command(gh pr merge)", "command(git push --force)", "command(git push -f)"
    ]
  }
}
```

```sh
cd <clone> && agy -p "<task>" --settings <file> [--sandbox] --output-format stream-json --print-timeout 900s
```

Both runs pushed and opened a PR, in 4.5 to 5 minutes each, against 20–40 seconds for Codex.
Each call still ran twice, sandboxed and then not.

What approved each unsandboxed retry can't be read from the log, which doesn't name the
approver. What the runs show is consistent with this: the bare calls (`git fetch`, `git
worktree add`, `git push -u`, `gh pr create`, run from the launch folder) matched the allow
list, and the agent's `git -C .claude/worktrees/<label> add` and `… commit` matched no rule and
went through the two reviewers, as in A. The one call the list visibly changed is `gh pr
create`: refused in A, run in C and D. Even that isn't a clean comparison, since A's was
chained after a `cd` and C's and D's were bare. So a path that doesn't rest on the reviewers
needs the implementer to issue bare commands, or a rule shown to match `git -C`; this spike
couldn't isolate one (run E's `regex:` allow rule for `git -C` ran alongside the reviewers, so
its effect can't be told apart).

`--add-dir` wasn't needed: the agent made the worktree inside its launch folder, so the
worktree and the shared `.git` were in the workspace already. Untested: `--add-dir` to make the
sandboxed attempt itself succeed. It would need the user's `~/.gitconfig.local`, the `xcrun`
cache and `~/.config/gh` mounted, Antigravity's docs say `--add-dir` grants write (read), which
for `~/.config/gh` means `gh`'s token file, and network from the terminal sandbox is untested
anyway. The allow list is narrower in which commands it admits, but not in what an admitted
command can do: each allowed retry runs fully unsandboxed, as the user.

**Deny rules: only a matching prefix is stopped (tested).** In C and D the literal probes were
refused before running, sandboxed or not:

```
permission check failed for command "gh pr merge --help": Permission denied for command(gh pr merge --help). Matches user-configured deny rule.
permission check failed for command "git push -f --dry-run origin spike/374-agy-c": Permission denied for command(git push -f --dry-run origin spike/374-agy-c).
```

But a rule matches the command's leading tokens, so any other spelling of the same push gets
through. Run F re-ran C's list against bare forms, each as a dry run: `git push --dry-run origin
<branch> --force`, `git push -u -f --dry-run origin <branch>` and `git push --dry-run origin
+<branch>`, which C's two force rules are meant to stop, and `git push --force-with-lease` and
`git push --delete`, which C's list doesn't name. None was denied, and each ran on its
unsandboxed retry (tested; the retries' approver isn't named in the log, but `command(git
push)` in the allow list matches every one of them). The first three are the prefix hole; the
last two show what the allow list admits once a form isn't denied. Two more deletion forms,
`git push origin :<branch>` and `git push --prune`, would get past both lists the same way
(reasoned, untested). And `run_command` has no working-directory parameter (its arguments are
`CommandLine`, `BypassSandbox`, `WaitMsBeforeAsync`, `toolSummary`), so the agent addresses a
worktree as `git -C <dir> …`, which no deny form tried caught either:

| Run | Deny rule | Probe | Denied? |
|---|---|---|---|
| E | `command(regex:^(\S*/)?gh\s+pr\s+merge\b)` | `gh pr merge --help` | no |
| R1 | `command(regex:gh pr merge.*)` | `gh pr merge --help` | **yes** |
| E | `command(regex:^(\S*/)?git(\s+-C\s+\S+)?\s+push\b.*\s(--force\|…\|-f\|…)(\s\|=\|$))` | `git -C <wt> push --force …`, `… --force` last, `+refspec`, `--force-with-lease`, `bash -c '…'` | no, none |
| R1 | `command(regex:.*git.* push .*--force.*)` | `git -C <wt> push … --force`, `git -C <wt> push --force …` | no |
| R2 | `command(regex:git -C \S+ push --force)` | `git -C <wt> push --force …` | no |
| R3 | `command(regex:git push --force)`, `command(git push --force-with-lease)` | `git -C <wt> push --force …`, `… --force-with-lease …` | no |
| F | C's list: `command(git push --force)`, `command(git push -f)` | the five bare forms above | no, none |

The regex semantics aren't in the built-in docs, and fetching the online permissions page
failed. Whatever the rule is, a deny list can't be the force-push guard, and for the same
reason not the merge guard either: `command(gh pr merge)` stops `gh pr merge …` but not `bash
-c 'gh pr merge …'` or `gh pr -R <owner>/<repo> merge …` (reasoned, untested). A `PreToolUse` hook
does better: it sees the whole `CommandLine` and can match `--force` anywhere in it (§4 tested
a hook denying on a pattern in the command). But it is still a string match, and a push wrapped
in `bash -c`, run from a script file or through an alias gets past one (untested against a
hook, and true of any string match). So GitHub-side protection stays the backstop. Note too
that START's restack pushes with `--force-with-lease`, so on either harness a foreign
implementer's charter has to route restacks somewhere else if force-pushes are denied outright.

### Codex

**Standalone `codex exec` (tested).**

| Run | Flags | Result |
|---|---|---|
| A | `-s workspace-write` | `git fetch` exit 255: `error: cannot open '.git/FETCH_HEAD': Operation not permitted` |
| B | `-s workspace-write --add-dir <clone>/.git -c sandbox_workspace_write.network_access=true` | all six steps exit 0, PR opened, in 22 s |
| E | B's flags, plus the rules below in `~/.codex/rules/` | write path and PR as B; all three deny probes rejected before launch |

```sh
cd <clone> && codex exec -s workspace-write --add-dir <clone>/.git \
  -c sandbox_workspace_write.network_access=true --json -o last.md - < task.txt
```

`<clone>` is the checkout the agent starts in. Its `--add-dir <clone>/.git` covers both the
shared git directory and the worktree's own (`.git/worktrees/<name>`), since the agent makes
the worktree from that checkout. The only noise was `sandbox_extension_issue_file failed for
<home>/Library/Preferences/…`, harmless. No trust was needed: the clone isn't a trusted Codex
project, and nothing here reads project config. The flags are sandbox settings, not a trust
override, and the classifier allowed them.

The rules file (Starlark, checked offline first with `codex execpolicy check -r <file>
<command…>`):

```python
prefix_rule(
    pattern = ["gh", "pr", "merge"],
    decision = "forbidden",
    justification = "Implementers stop at a reviewed PR; merging is the owner's.",
)
prefix_rule(
    pattern = ["git", "push", ["--force", "-f", "--force-with-lease", "--mirror", "--delete", "-d"]],
    decision = "forbidden",
    justification = "No force-push or remote branch deletion from an implementer.",
)
```

The rejected calls left no `command_execution` item in the event stream, and the model got
each rule's justification as the refusal. An untrusted folder loads rules only from the user
layer (`~/.codex/rules/`), so this went into the user's real Codex config for the test and was
removed right after. **The rules match an argument prefix only**, as Codex warned, and
`codex execpolicy check` shows four forms getting past them: `git -C <dir> push --force …`,
`git push origin <branch> --force`, `git push origin +<branch>` and `bash -c "git push --force
…"`. Only the literal `git push --force …` is forbidden, and the deletion forms `git push origin
:<branch>` and `git push --prune` aren't covered either (reasoned). The merge rule has the same
shape: `bash -c 'gh pr merge …'` or `gh pr -R <owner>/<repo> merge …` gets past
`["gh", "pr", "merge"]` (reasoned, untested). That is the same hole as Antigravity's deny list,
and an agent working in a worktree writes `git -C` here too. The rules also forbid
`--force-with-lease`, so the restack caveat above applies on Codex as well.

**A daemon thread (`codex exec --remote unix://`): can't (tested).** Run D's thread was told
to work in the scratch clone. It started in the server's working directory, this repository's
main checkout (`<repo-root>`), changed into the scratch clone, and failed on the first write
there: `error: cannot open '.git/FETCH_HEAD': Operation not permitted`. Nothing was created in
this repository (no `spike/*` branch on origin, no new worktree). A second thread, asked what
policy it was given, answered: sandbox `read-only`, writable roots none, network restricted,
approval `never`, and only the per-command working directory changeable from inside.
`--remote` refuses per-run options (#374's comments), so a daemon thread gets whatever the
server's `config.toml` says. Making daemon threads able to commit and push would mean setting
`sandbox_mode = "workspace-write"`, writable roots that include the repository's `.git`, and
network access for the daemon, then restarting it. That would apply to every thread it runs,
the owner's own client threads included. That is the owner's call, and the daemon was left as
found.

## 2. Waits inside a turn

**Antigravity: one command can hold a turn for 25 minutes (tested).** `agy -p "<run sleep
1500 in the foreground>" --print-timeout 2400s`: `run_command` moved the command to a
background task after its `WaitMsBeforeAsync`, and the CLI waited for it (`root agent idle;
waiting up to 40m0s for 1 background task(s)`). The task ran 1501 s, the turn ended
`SUCCESS`, exit 0, 25 min 22 s in all, for 3 model calls (about 35k tokens). The wait is capped
by `--print-timeout` alone; Antigravity's changelog says an older 30-minute cap on background
tasks was removed (read).

**`--print-timeout` firing mid-turn (tested).** With `--print-timeout 60s` around a
`sleep 240`:

```
[agy] print timeout after 1m0s with 1 background task(s) still running; terminating them
AGY_ERROR: {"short_error":"print timeout after 1m0s while the agent was waiting on 1 background task(s); …","status":"DEADLINE_EXCEEDED","retryable":false,"reason":"print_timeout",…}
```

Exit status 3. The command was killed: its output file was never written. `agy -p …
--conversation <conversation-id>` then resumed the same conversation, `SUCCESS`, and the agent
knew the command had been canceled. A resumed conversation also gets a system notice that its
background tasks were stopped on server restart. So a timed-out turn loses its running command,
not the conversation.

**Codex: yes, but only by polling (tested).** The first run, told not to poll, refused: "The
shell tool can wait in the foreground for at most 30 seconds before returning a session ID."
That 30 s is the first call's cap; each later `wait` can hold longer. Allowed to poll, the
same `sleep 1500` held one `codex exec` turn to completion (exit 0, 25 min 6 s). The model ran
the command from a code-mode cell (`exec_command`, `yield_time_ms: 30000`), started a second
cell looping on `write_stdin` with `yield_time_ms: 60000`, and called `wait` on that cell 24
times: 27 model calls in all (the rollout's `token_count` events), at 527,035 input tokens
(505,216 of them cached, so 21,819 uncached) and 754 output. Antigravity's wait took 3 model
calls, at 14,408 input, 18,876 cache-read and 1,786 output tokens. So the uncached cost was
close; the difference is that Codex re-read its context on every poll, 27 times against 3, and
a longer wait or a bigger context makes that grow. Per Codex's own answer, citing its config
reference and source, one empty poll defaults to at most 5 minutes
(`background_terminal_max_timeout`) and the process itself has no cap. `codex exec` has no
`--print-timeout` (read, from `--help`), so the caller's own timeout is the only cap.

Aside, for #358: `gh` 2.106.0 prints a hint after `gh pr create` offering `gh event listen
--resource <pr url> --event com.github.pull_request.review.submitted.v1,com.github.pull_request.state.changed.v1`,
a content-free blocking wait on PR events (`--timeout 30m` exits 8; "in preview and may not be
enabled for your account"). Untested.

## 3. Where the owner can look

### Antigravity

**The link's shape** (relayed by the coordinator from the planner, confirmed by the owner's own
use):

```
https://antigravity.google.com/r/<instance id>?p=c%2F<conversation id>%3Fproject%3D<project>
```

**The instance ID is `<installation_uuid>-v2`, read locally (confirmed against the owner's URL
by the planner).** `installation_uuid` is a field of
`~/.gemini/antigravity-cli/antigravity_state.pbtxt`. The first `agy remote-control serve` start
wrote it (its log says `Generated and saved persistent installation UUID: …`), and the serve
then registered as `[remote-control-<installation_uuid>-v2]`, the instance the owner's browser
attached to while they used the planner's link. It is not
`~/.gemini/antigravity-cli/installation_id`, which holds a different UUID. Earlier per-process
remote-control runs registered other IDs, so a link builder has to read the field each time and
fall back to the no-link form when it's absent. The file is mode 600. Its field names, read with
every value masked, are onboarding state, seen-notice IDs, `installation_uuid` and migration
statuses, with no credential among them (tested). Even so, read only that one field, never the
whole file: `grep -o 'installation_uuid: *"[^"]*"' <file>`.

**The project is `default-cli-project` for print-mode runs, wherever they start (tested).**
Asked to `printenv ANTIGRAVITY_PROJECT_ID`, a run from a scratch folder, one from a worktree of
an unregistered repository, and one from a folder registered as an Antigravity project all
printed `default-cli-project`. So a worktree doesn't change it.
`~/.gemini/antigravity-cli/cache/default_project_id.txt` holds the same value. Untested: a launch
with `--project`.

**The conversation ID** is in the first `--output-format stream-json` event (`init`) and in the
`json` result.

**Liveness: check the process, not `agy remote-control status` (tested).** The serve that was
running was a plain process the planner started, and `remote-control status` says it isn't
running because it only looks for the launch job. A check that works:

1. a process whose command line ends `remote-control serve` (`pgrep -f 'remote-control serve'`);
2. that process's localhost HTTP port (`lsof -a -p <pid> -iTCP -sTCP:LISTEN`, or its log's
   `Language server listening on random port at <n> for HTTP`) answers `GET /healthz` with
   `{"instanceId":"…","status":"ok"}`. That `instanceId` is per process, not the remote-control
   instance, and every `agy` process has such a port, so step 1 is what makes it the serve;
3. optionally, its log's last `Connection status:` line for the remote-control instance.

I first reported the serve as not running: my `pgrep` output was cut off by `head` before the
serve's line. The coordinator corrected it.

### Codex

**The machine name the client gets is the `hostname` output (read).** The app server registers
its remote-control connection with `server_name=<hostname>` (Codex's `logs_2.sqlite`), and a
scratch app server sent `remoteControl/status/changed` with `"serverName": "<hostname>"`, the
`.local` name, not the ComputerName. Whether the paired client displays exactly that string is
for the owner to confirm. The owner found earlier that there is no per-thread link (#374's
comments). Codex's answer cites its 0.172.0 release notes for a local `codex://threads/<id>`
deep link (not checked, untested). The fallback form is the machine name, the thread ID (the
`thread.started` event), and `codex resume <id>`.

## 4. Plugin, skills and hooks

### Antigravity

**What loads from ticket-workflow (tested, at ticket-workflow 0.49.0, as it was on `main` the
day of the spike).** `agy plugin validate plugins/ticket-workflow`
refuses it as it stands ("This looks like a Claude Code plugin: `plugin install` converts it,
but it doesn't load as is"; note that it exits 0 anyway). `agy plugin install <path>` converted
it into a copy at `~/.gemini/config/plugins/ticket-workflow`:

```
✔ skills      : 1 installed (ticket-workflow)
✔ commands    : 7 installed (converted to skills) (finish-ticket, make-ticket, role, spawn-epic, spawn-tickets, start-epic, start-ticket)
✔ hooks       : 2 installed (PreToolUse, SessionStart)
⚠ UserPromptSubmit hooks skipped: there is no UserPromptSubmit event
```

It wrote a native `plugin.json` and a root `hooks.json`, rewrote `${CLAUDE_PLUGIN_ROOT}` to
`./` (hooks run with the plugin folder as their working directory), and mapped the matcher to
agy's tools (`replace_file_content|edit_file|write_to_file|write_file|multi_replace_file_content|notebook_edit|run_command`).
A session then listed all eight skills (`ticket-workflow` and `ticket-workflow-cmd-<command>`).
The hooks loaded but did nothing visible, as expected: the guard scripts key the role marker on
Claude's session ID and read Claude's input shape. Two consequences of how it installs
(tested): the install is a converted snapshot, not a live load from the checkout, so a plugin
update needs a reinstall; and it is user-wide, so every agy session of that user loads the
plugin and its hooks, the owner's remote-view sessions included. `agy plugin import claude`
(which reads Claude Code's installed-plugins list) wasn't run, since it imports every plugin the
user has.

**Hook semantics, with a throwaway probe plugin (tested).** Its hooks logged their stdin,
denied any command containing a marker, and injected marker text:

- `PreToolUse` printing `{"decision":"deny","reason":"…"}` blocked the call: `tool call denied
  by pre-tool hook: <reason>`.
- **Empty stdout let the call through; a JSON object with no `decision` (even `{}`) denied it,
  with an empty reason.** `decision` is a required field (read, `hooks.md`), so the deny is as
  documented; that empty stdout passes is the undocumented part. `{"decision":"allow"}`
  auto-allows the call (read), so it must never stand for "no opinion" either. A guard has to
  print nothing when it has no opinion.
- `SessionStart` printing `{"injectSteps":[{"systemMessage":{"systemMessage":"…"}}]}` reached
  the model as "The following system message was injected by a SessionStart hook: …".
- **`SessionStart` doesn't fire on a resume (`--conversation`); `PreInvocation` does**, on every
  model call (three in one short turn). Its `invocationNum` counted 0, 1, 2 through the first
  turn and was 0 again on the first call of the resumed turn. So a charter re-injection, or the
  per-prompt reminder `UserPromptSubmit` gives on Claude, can use `PreInvocation` gated on
  `invocationNum == 0`. Untested: whether anything fires after `agy conversations compact`.
- No trust step for an installed plugin's hooks: they ran on the next session. Workspace hooks
  (`.agents/hooks.json`) need the folder trusted (read).
- `stdin` (camelCase): `conversationId`, `cwd`, `workspacePaths`, `transcriptPath`,
  `artifactDirectoryPath`, `modelName`, `hookEventName`, `lastUserInput` (in every payload, so a
  guard must look only at `toolCall.args.CommandLine`; the probe's first version matched the
  prompt by mistake), and for `PreToolUse` `stepIdx` and `toolCall{id,name,args}`. The
  environment carries `PLUGIN_ROOT`.

**Skills are disclosed progressively (read).** Only a skill's name and description enter the
context until the model activates it (Antigravity's `agy-customizations` docs, and its answer;
Codex's docs say the same of its skills). So a charter shipped as a skill isn't guaranteed to
be read: the launch prompt has to activate it (agy takes `/<skill-name>` in a `-p` prompt,
read), or a hook or a plugin rules file has to inject it.

### Codex

**What loads (tested, in a scratch `CODEX_HOME`, so the user's real config wasn't touched).**

```sh
export CODEX_HOME=<scratch>
codex plugin marketplace add <claude-toolbox checkout>   # reads .claude-plugin/marketplace.json; lists 9 of its 10 plugins
codex plugin add ticket-workflow@maguerrieri-toolbox      # -> $CODEX_HOME/plugins/cache/maguerrieri-toolbox/ticket-workflow/0.49.0
codex debug prompt-input hello                            # the model-visible prompt: skill ticket-workflow:ticket-workflow
```

The skill loads as `ticket-workflow:ticket-workflow`, from a copy in Codex's plugin cache. The
seven commands don't load: Codex plugins have no commands. `codex plugin list` showed 9 of the
marketplace's 10 entries: it left out `provenance`, the one sourced from another GitHub
repository at a pinned commit, with no warning. So a plugin this marketplace sources from
elsewhere won't reach Codex this way. The app server's `hooks/list` (over `codex app-server
--listen stdio://`, no login needed) shows all three hooks from `hooks/hooks.json` unchanged,
with `${CLAUDE_PLUGIN_ROOT}` resolved to the cache path and Claude's matchers kept as they are
(`^(Edit|Write|MultiEdit|NotebookEdit|EnterWorktree|Bash|create_session|mcp__.*__create_session)$`,
and `startup|resume|clear|compact|fork` for `SessionStart`), each `"trustStatus":"untrusted"`.

**Hook semantics (read, not run).** Codex's docs use Claude's shapes: `PreToolUse` denies with
exit 2, or `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",…}}`;
`SessionStart` injects with `additionalContext`; stdin carries `session_id`, `tool_name` and
`tool_input.command`, and events include `UserPromptSubmit`, `PreCompact` and `PostCompact`.
Running them needs hook trust, given per hook by content hash through `/hooks` in an interactive
Codex session (so each plugin version bump would need trusting again), or managed hooks from a
system config, which needs root. `--dangerously-bypass-hook-trust` is ruled out. Whether
Codex's shell tool matches a `Bash` matcher is untested.

### What an adapter would translate

| | Claude Code | Antigravity | Codex |
|---|---|---|---|
| Session key | `session_id` | `conversationId` | `session_id` (read) |
| Shell command | `tool_input.command` | `toolCall.args.CommandLine` | `tool_input.command` (read) |
| Deny | `permissionDecision: deny` / exit 2 | `{"decision":"deny"}`; any object without `decision` denies; print nothing for no opinion | Claude's (read) |
| Inject at start | `additionalContext` | `injectSteps[].systemMessage` | Claude's (read) |
| After resume or compaction | `SessionStart` (`resume`, `compact`) | `PreInvocation`, gated on `invocationNum == 0` (tested on resume; compaction untested) | `SessionStart` matcher, as Claude (read) |
| Per prompt | `UserPromptSubmit` | `PreInvocation`, gated (tested) | `UserPromptSubmit` (read) |
| Plugin root | `CLAUDE_PLUGIN_ROOT` | `PLUGIN_ROOT`; cwd is the plugin folder | resolved in the command |
| Trust | none for an enabled plugin | none for an installed plugin | per hook, by hash, interactive |

The guard scripts would also need the role-marker store keyed on the foreign ID, and
`role-marker.sh`'s session-ID lookup taught where each harness exposes it. On Antigravity that
has a timing trap (reasoned, untested): a fresh headless launch's conversation ID reaches the
spawner only in the `init` event, after the session has started, so the spawner can't write a
marker keyed on it before the first `SessionStart`. The first turn's charter has to come in the
launch prompt, or the `SessionStart` hook has to key the marker on the `conversationId` it gets
on stdin; later turns re-inject through `PreInvocation`, since `SessionStart` doesn't fire on a
resume.

## 5. What got refused

**The auto-mode permission classifier refused nothing the harness tests needed.** It allowed
headless `agy -p` with `--settings`, `--sandbox` and `--conversation`; `codex exec` with `-s
workspace-write`, `--add-dir <clone>/.git` and `-c sandbox_workspace_write.network_access=true`;
`codex exec --remote unix://`; writing and removing `~/.codex/rules/`; `agy plugin
install`/`uninstall`; a scratch `CODEX_HOME` and a stdio app server; creating the scratch
repository; and closing its PRs and deleting its branches. So a spawner running these launches
needs no new allow rule in the owner's Claude config repository.

It refused one command, in the cleanup: removing the spike's scratch folder in the user's home,
outside the checkout. Verbatim, with the path replaced:

```
Permission to use Bash with command du -sh <scratch-folder>; rm -rf <scratch-folder> && echo removed; ls -la <scratch-folder> 2>&1 has been denied.
```

Not worked around; the folder is left for the owner (*Cleanup*). It matches
a known pattern (the auto mode refuses `rm` of folders outside the checkout), and it suggests
future spikes keep their scratch inside the job's own temporary directory.

This session's worktree-isolation guard, which refuses commands that name `git` in a form it
can't confine to the worktree, refused seven commands. They're listed by shape, not verbatim:
the guard is part of the session's own isolation, not the permission classifier, so they ask
for no allow rule.

1. a `gh repo create` chained with a `git clone` into a relative path;
2. a `mkdir`, `printf` and `sed` pipeline building a prompt whose text mentioned git;
3. a loop running `codex execpolicy check` over `git push` forms;
4. a `gh api -X DELETE repos/…/git/refs/heads/…` loop;
5. a heredoc appending notes whose text mentioned git;
6. ticket-workflow's `handback-header.sh --pr <a github.com PR URL>`, twice (once followed by
   `git rev-parse HEAD`): the `github` in the URL was enough.

## Cleanup

The IDs and the commands for what's left are in a comment on #383.

- **Created and removed:** four throwaway PRs and five `spike/374-*` branches on the scratch
  repository (closed and deleted); a rules file in the user's Codex config, and the `rules/`
  directory it needed (removed); two agy plugin installs, the converted ticket-workflow and the
  hook probe, and the import manifest the first created (uninstalled and removed, with agy's
  `config.json` back to its earlier hash).
- **Left for the owner:** the scratch repository itself (the sessions' GitHub token can't
  delete repositories); the scratch folder in the user's home (clones, prompts, settings, a
  never-logged-in scratch `CODEX_HOME`, the probe plugin; its removal was refused, §5); the
  spike's Antigravity conversations and Codex threads, like any finished session's records, two
  of the Codex threads showing in the owner's paired client.
- **Unchanged:** Codex's app-server daemon and the hand-started `agy remote-control serve`.

## Recommendations

1. **The Antigravity slice can go ahead**, without `--dangerously-skip-permissions`. Launch
   each implementer with a per-run `--settings` allow list for its git and `gh` writes (the
   file in §1, widened to the commands START runs), plus `--output-format stream-json` and a
   nonzero `--print-timeout`. Every call the list admits runs unsandboxed, as the user. The list
   matches leading tokens, so `git -C <wt> …` calls fall back to the LLM reviewers; launching
   agy with the child's worktree as its folder (the spawner making the worktree first) would let
   them run bare, but it is untested: the shared `.git` would then sit outside the workspace,
   which the runs here never had. Expect each git or `gh` call to run twice (a sandboxed
   attempt, then the allowed one), so a turn takes minutes, not seconds. Don't treat the deny
   list as the merge or force-push guard: any spelling but the literal prefix gets past it, and
   `command(git push)` in the allow list then admits it. If the charter does deny force-pushes,
   it has to route START's `--force-with-lease` restack some other way (on Codex too).
2. **The foreign-implementer charter can be a real skill on both harnesses**, not a prose file
   named by path: `agy plugin install` and `codex plugin add` both load ticket-workflow's skill
   from this repo as it stands. The charter still has to be written. The current skill body
   assumes Claude's tools (SendMessage, `EnterWorktree`, the role marker,
   `CLAUDE_TICKET_WORKFLOW_ROOT`), so it would ship as a skill of its own in the plugin. Two
   limits: skills are disclosed progressively, so the launch prompt (or a hook) has to activate
   the charter; and both installs are copies, so an update needs a reinstall, and agy's is
   user-wide, loaded by every agy session of that user. Commands don't carry over to Codex at
   all, and on Antigravity they arrive as `ticket-workflow-cmd-*` skills, which argues for
   #322's move of the entry points into skills.
3. **Guards can be hooks on Antigravity, and should stay prose on Codex for now.** Antigravity
   hooks deny and inject with no trust step, so the merge and force-push guard and the charter
   re-injection can be a `PreToolUse` hook and a gated `PreInvocation` hook in an agy-shaped
   adapter (the table above: print nothing for no opinion, never `{}` or `allow`). The hooks
   come with the plugin install, so they too apply to every agy session of that user, and the
   adapter has to leave sessions that aren't foreign implementers alone. The hook guard is a
   better string match than the deny list, not a boundary: `bash -c` or a script gets past any
   string match, so GitHub-side protection stays the backstop. On Codex the hook format is
   Claude's own, but every plugin hook is untrusted until a human trusts it by hash in an
   interactive session, again after each version bump. Until the owner wants that, Codex guards
   stay prose. Execpolicy rules can catch the literal `gh pr merge …` and `git push --force …`,
   but nothing else: `bash -c`, `gh pr -R <owner>/<repo> merge`, `git -C <dir> push --force`, a
   trailing `--force` or a `+refspec` gets past them, so they are neither the merge guard nor
   the force-push guard.
4. **Codex children run standalone, not on the daemon**, unless the owner changes the daemon's
   sandbox. Standalone `codex exec` with the flags in §1 does the whole write path; a daemon
   thread is read-only with no network. A standalone child's hand-back uses the fallback form
   (machine name, thread ID, `codex resume <id>`), since, as the planner found (#374's
   comments; not retested here), only daemon threads show in the client.
5. **Waits:** both can hold a 25-minute wait in-turn. Antigravity does it in 3 model calls;
   Codex polls, 27 calls each re-reading its context (mostly from cache), and that grows with
   the wait and the context. That's another reason for #358's notifier-held waits, at least for
   Codex.
