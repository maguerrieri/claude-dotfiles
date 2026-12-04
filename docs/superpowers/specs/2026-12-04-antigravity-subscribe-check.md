# Antigravity subscribe check: a foreign child woken by its own PR, with no spawner

**Date:** 2026-12-04
**Issue:** #398, the last child of epic #374's Antigravity slice
**Where:** the owner's Mac, as the macOS user the sessions run as (`<bot-user>` below), with
Antigravity `agy` 1.5.20, Claude Code as the coordinator's and the checking session's harness,
and `gh` signed in as the sessions' own GitHub account (`<bot-login>`)
**Status:** partial. A probe child worked a throwaway issue to a reviewed PR with **no spawner
recorded**. The notifier woke it twice for its own review waits, and it subscribed its PR at
hand-back with its worktree. The leg the issue's acceptance names, an owner comment waking the
handed-back child, which then answers it on the PR, **was not shown**: no owner activity reached
the PR while the window was open. It waits on a short re-run (*What a re-run needs*), with
everything it needs left in place.

Placeholders follow #397's record (`docs/superpowers/specs/2026-11-30-antigravity-live-run.md`):
`<handle>` is the runner's `agy-` and eight hex digits, `<conversation>` agy's conversation ID,
`<job-tmp>` the checking session's scratch directory, and `<checkout>` the bot's clone of this
repository. Times are UTC. The throwaway issue and PR are public: #439 and PR #448.

## What ran, and from where

- **The code under test** was PR #441's head `a6bec867` (pr-notifier 0.10.0, ticket-workflow
  0.62.0), on `epic-374-397` at `b7b3c57e`. Its runner is #408's at `b8f92917` with #398's
  change, which keeps the launch's `PATH` for every turn. The CLI and the runner ran from that
  checkout (`PR_NOTIFIER_ROOT`), not from an install.
- **The notifier's state was isolated**, as in #397's runs: `PR_NOTIFIER_HOME` was
  `<job-tmp>/live398/pn-home`. A stand-in for the launchd job ran `check` every 15 seconds. It
  ran detached, in a process session of its own (`POSIX::setsid` from `perl`), so it was nobody's
  background task and held no session busy. The launchd job wasn't part of the run.
- **The plugin was the global install**, run by the owner, not by the checking session. That
  session's own `agy plugin install <checkout>/.claude/worktrees/epic-374-398/plugins/ticket-workflow`,
  at about 17:42:40Z, was refused by Claude Code's auto-mode classifier before it ran:
  "Permission for this action was denied by the Claude Code auto mode classifier. Reason:
  [Unauthorized Access]." It wasn't retried in any form. The owner then ran the same install
  from a `<bot-user>` shell at about 17:45Z. Checked at 17:45:49Z: `agy plugin list --json`
  listed that one plugin (`ticket-workflow` 0.62.0, enabled, nine skills, one hook), `diff -rq`
  against PR #441's worktree copy printed nothing, and the plugins directory held no
  `plugins.json`. `agy mcp list` showed no servers, and none of agy's five global rule files
  existed (`~/.gemini/GEMINI.md`, `~/.gemini/AGENTS.md`, `~/.gemini/config/GEMINI.md`,
  `~/.gemini/config/AGENTS.md`, `~/.gemini/config/rules/AGENTS.md`). The same checks, all clean,
  came before the refused install, at 17:42:27Z.
- **The launch was the epic coordinator's.** #410's role guard denies a pinned implementer, as
  the checking session was, any `pr-notifier antigravity launch` whose prompt sends a child to
  the foreign-implementer skill. So the coordinator ran one statement the checking session had
  prepared. It read the launch directory (the main checkout), the name and the prompt from files
  in a private directory, set the isolated notifier state, and passed `--spawner ''`, so that no
  spawner was recorded, with `--plugin-root` at PR #441's copy. The prompt was SPAWN's form: read
  the global install's `foreign-implementer` `SKILL.md`, work issue 439, the profile's
  `SPAWN_CAP` with `Budget: rounds=5`, and `Role: implementer`. It printed the handle and exited
  0, with nothing on stderr.

## Timeline

| Time | What happened |
|---|---|
| 17:42:27 | Pre-checks, all clean |
| ~17:42:40 | The checking session's install refused by the classifier; nothing installed (`[]` at 17:42:57) |
| ~17:45 | The owner's install; confirmed at 17:45:49 |
| 17:46:06 | Launch; `init` at 17:46:08. Launch record: `spawner: null`, `plugin.state: match` (0.62.0 both), the launch `PATH` recorded |
| 17:46–17:56 | Turn 1: self-pin (a marker keyed on `<conversation>`), worktree `439-live-run-probe-for-398` under the main checkout, commit, push, PR #448, `pushed:` at 17:56:14 |
| 17:56:44 | The child's own review wait (`pr-notifier wait … --for review --harness antigravity --session <handle>`) |
| 17:56:49 | Turn 1 ends `ok`, `spawner-wake=none` |
| 17:56:50 | The stand-in loop reads the wait: `outcome=unable` (Copilot's quota). `wake … how=antigravity`; turn 2 starts 17:56:53 |
| 17:58:16 | `Copilot could not review …; re-requested once` |
| 17:58:39 | Its second review wait; read `unable` at 17:58:42 while turn 2 still ran: held (`hold … reason=busy (antigravity)`), the runner told a wake came (`pending`) |
| 17:58:46 | Delivered as turn 3 by the `check` turn 2's runner ran as it ended, with no spawner to carry it (turn 2's end logged after it, at 17:58:50, `pending=yes`) |
| 18:00:13 | The no-bot fallback comment |
| 18:01:14 | `subscribe maguerrieri/claude-toolbox#448 … --harness antigravity --session <handle> --dir <its worktree>`, recorded with the worktree as `dir` |
| 18:02:09 | `done: #439 → PR #448 · <PR url>` |
| 18:02:27 | Turn 3 ends `ok`, `spawner-wake=none`; the child handed back, subscribed, nothing held |
| ~18:03 | The coordinator asks, through the planner, for the owner's comment |
| 18:02–18:40 | No comment, review or line comment from anyone but `<bot-login>` reaches PR #448 |
| 18:40:41 | `agy plugin uninstall ticket-workflow`: `Uninstalled plugin "ticket-workflow"`, exit 0 |
| 18:40:46 | Post-checks: `[]`, plugins directory empty, no `plugins.json`, no MCP servers, no rule files |
| 18:41:06 | The probe unsubscribed, so that a comment couldn't start a turn with no plugin loaded; the loop told to stop |
| 18:41:17 | The loop stops; its last check ran at 18:41:02 |
| 18:41:24 | The probe re-subscribed for the re-run, its start two minutes back (18:39:24), before the unsubscribe |

The window ran from 17:45Z to 18:40:41Z, about 55 minutes against the 25 planned. The extension
was the coordinator's, waiting on the owner's comment, not on the probe, which had handed back
at 18:02:27Z.

## What it showed

- **A launch with no spawner.** Every turn's end recorded `spawner-wake=none`, and nothing
  anywhere was woken for one.
- **Waits wake a child with no spawner alive.** Both of the child's review waits ended in the
  stand-in loop's `check`. The first started the next turn at once. The second ended while a turn
  ran: the notifier held it (75), the runner marked the conversation pending, and at that turn's
  end the runner, with no spawner to wake, ran a `check` itself, which delivered it as the next
  turn. That is the path #398's delivery takes with no spawner to carry a held wake.
- **Subscribe at hand-back**, as the `foreign-implementer` skill's *Subscribe* says: the child
  ran it after its sweep and before `done:`, inside its own turn (its `PR_NOTIFIER_AGY_TURN` guard
  admits only its own handle), with its worktree as `--dir`.
- **The child's own comments wake nobody**: `pushed:`, the fallback and `done:` were dropped as
  `own login`.
- **The launch `PATH` is recorded and used** (the launch record's `path`). Every turn here was
  started by the stand-in loop or by the launch itself, under the same environment, so the run
  can't show a `PATH` difference.

## What it didn't show

- **An owner comment waking the handed-back child, and its answer on the PR**: the acceptance
  leg. Nothing from the owner reached PR #448 between 18:02:27Z and 18:40:35Z.
- The `dir-gone` drop, live (`tests/test-agy-runner.sh` runs it against a stubbed `agy`).
- The launchd job delivering any of it (run 1's deviation 3 in #397's record still stands).
- How many of the child's calls went to agy's reviewers: agy's `cli.log` wasn't captured this
  time. Every turn ended `ok`, none `cutoff`, so none was refused.

## Left in place for the re-run

- PR #448 and #439 are open. The probe's worktree, its role marker, its launch record and its
  conversation are kept.
- The isolated notifier state holds the probe's subscription to PR #448 (since 18:41:24Z,
  starting 18:39:24Z). The loop is stopped, and nothing else reads that state: the machine's
  launchd job runs `main`'s notifier on its own state. So no turn can start before the re-run.
- **A comment the owner posts meanwhile isn't lost.** The subscription reports what comes after
  its start, and the first check after the loop restarts reads PR #448's timeline from there: it
  finds the comment, checks its author, and wakes the probe. So the plugin has to be installed
  before the loop restarts, or that wake would start a turn with no plugin loaded.

## What a re-run needs

1. **The owner installs the plugin** as `<bot-user>`, in a `<bot-user>` shell, from PR #441's
   worktree at its head then: `agy plugin install
   <checkout>/.claude/worktrees/epic-374-398/plugins/ticket-workflow`. The checking session's
   own install is refused by its classifier, so it runs only the checks.
2. **The checking session** checks that the plugin list shows exactly that plugin, byte for byte
   the worktree's, with no `plugins.json`, no MCP servers and no global rule files, then restarts
   its stand-in loop.
3. **The owner posts one comment on PR #448**, a question or a small request about the file.
4. **The checking session watches** the probe's next turn, until it has answered on the PR (and,
   for a request, pushed it with its `Owner request:` record), then uninstalls the plugin and runs
   the post-checks in the same step.
5. **Then the cleanup**: PR #448 closed unmerged, #439 closed as not planned, the probe's
   worktree, branch, role marker, launch record and the isolated state removed, the loop stopped,
   and the probe's conversation kept for the owner.
