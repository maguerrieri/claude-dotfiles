# Antigravity subscribe check: a foreign child woken by its own PR, with no spawner

**Date:** 2026-12-04
**Issue:** #398, the last child of epic #374's Antigravity slice
**Where:** the owner's Mac, as the macOS user the sessions run as (`<bot-user>` below), with
Antigravity `agy` 1.5.20, Claude Code as the coordinator's and the checking session's harness,
and `gh` signed in as the sessions' own GitHub account (`<bot-login>`)
**Status:** shown, in two windows. In the first, a probe child worked a throwaway issue to a
reviewed PR with **no spawner recorded**. The notifier woke it twice for its own review waits,
and it subscribed its PR at hand-back with its worktree, but no owner activity reached the PR
before the window closed. In the re-run (*The re-run*, below), the owner's review woke the
handed-back probe. Their reply in that review's thread didn't, which found a notifier bug as
old as the notifier (#451: the issue timeline leaves such a reply out). With the fix, the
notifier woke the probe for that reply, and the probe answered it on the PR. One caveat for
what lands: the probe's answer went through `gh api`, which this run's runner allowed and the
final runner doesn't yet (*The re-run*, *Which command answered*).

**Note, 2026-12-04, after PR #441 was restacked onto `epic-374-397` at `faba0bb5`:** both
windows ran under the older runner and message edge, #408's at `b8f92917`. There a child posted
each ping on its PR as a comment (`pushed:`, `done:` and the rest below), a spawner's lines went
down through the mailbox wake, and the runner allowed a bare `command(gh)`. On the landed base a
child pings by `pr-notifier ping`, a spawner's lines go down as a `pr-notifier wake`'s text,
and `gh api` is a child's only once #447's guard is installed, so until then a foreign child
can't reply in a review thread. It answers an owner's line comment with a top-level comment
instead (the foreign-implementer skill's *Your inputs*, item 1). Nothing here was re-run on the
new base, and the record below stays as observed.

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

## The first window (17:45Z to 18:40Z)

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

### What it showed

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

### What it didn't show

- **An owner comment waking the handed-back child, and its answer on the PR**: the acceptance
  leg. Nothing from the owner reached PR #448 between 18:02:27Z and 18:40:35Z.
- The `dir-gone` drop, live (`tests/test-agy-runner.sh` runs it against a stubbed `agy`).
- The launchd job delivering any of it (run 1's deviation 3 in #397's record still stands).
- How many of the child's calls went to agy's reviewers: agy's `cli.log` wasn't captured this
  time. Every turn ended `ok`, none `cutoff`, so none was refused.

## Between the windows

PR #448, #439, the probe's worktree, its role marker, its launch record and its conversation were
kept. The isolated state held the probe's subscription (since 18:41:24Z, starting 18:39:24Z),
with the loop stopped and nothing else reading that state, so no turn could start. A comment
posted meanwhile would have waited on GitHub for the first check after the loop restarted, which
is why the plugin had to be installed first.

## The re-run (2026-12-04, 20:11Z to 20:53Z)

- **The install was the planner's**, run at 20:11:52Z in its own session on the owner's word to
  it ("Can you do the plugin install?"), not as a relay of the checking session's refused call.
  Checked at 20:12:39Z: that one plugin, byte-identical to PR #441's worktree copy at `7dc8edeb`
  (which adds only this record to `a6bec867`), no `plugins.json`, no MCP servers, no global rule
  files. The probe was idle and subscribed. The loop restarted at 20:12:53Z, and the owner was
  told to comment at about 20:13Z.

| Time | What happened |
|---|---|
| 20:15:30 | The owner's review on PR #448, `COMMENTED`, with one line comment on `docs/live-run-398.md:1`: "Hello!" |
| 20:15:32 | Kept as the owner's (`key=review:<id> … verdict=keep reason="owner"`); `wake … how=antigravity`. Turn 4 starts 20:15:35, no spawner |
| 20:17:09 | Turn 4 ends `ok` with nothing posted: a greeting asks nothing, and `notifier.md`'s *Handle a wake* step 3 says not to answer one just to mark it |
| 20:20:24 | The owner's reply in that thread: "How's the probe going?", a line comment answering the first, in a review of its own |
| 20:20–20:38 | **Missed.** The feed matched the PR at 20:20:26, the direct poll saw it move three times, and each read logged no event at all |
| 20:38:30 | The loop stopped while the cause was found and fixed |
| 20:50:38 | The loop restarted on the fix. Its first check kept the reply as the owner's (`key=review_comment:<id> … verdict=keep reason="owner"`) and woke the probe. Turn 5 starts 20:50:41 |
| 20:52:14 | **The probe answers the owner's question on PR #448**, in the same thread |
| 20:52:18 | Its own reply dropped as `own login`: no self-wake |
| 20:52:46 | It subscribes again, at its hand-back after the wake |
| 20:53:22 | Turn 5 ends `ok` |
| 20:53:36 | `agy plugin uninstall ticket-workflow`, exit 0; post-checks clean (`[]`, plugins directory empty, no `plugins.json`, no MCP servers, no rule files) |
| 20:53:44 | The probe unsubscribed; the loop stops at 20:53:49 |

### Why the reply was missed, and the fix (#451)

The notifier read one source for a PR's items, its issue timeline
(`GET repos/<owner>/<repo>/issues/<n>/timeline`). Read by hand at 20:37Z, PR #448's timeline listed
the owner's first review as a `reviewed` event and held no `line-commented` item at all: neither
the reply's review nor the reply appeared anywhere in it. So the filter was never handed the
reply, which is why nothing was logged. The PR's review comments (`pulls/<n>/comments`) and reviews
(`pulls/<n>/reviews`) did list both. `main`'s notifier (0.8.1) reads only the same timeline, so it
has the same miss for a Claude Code session: an owner replying in a review thread woke nobody, in
any harness. Filed as #451.

The fix, `5f7084a6` on PR #441: `examine` also reads `pulls/<n>/comments` and adds each comment
the timeline lacks as a `line-commented` item. Its self-review then narrowed it, in the commit
after this record's, so that the comments are read before the timeline and a plain line comment
goes in only once its review shows there, which keeps a review from waking twice when it lands
between the two reads. A reply goes in as before, so the narrowing changes nothing this run
relied on. `lib/examine.jq` already makes one whose review
isn't on the timeline an event of its own, under the usual author rules, and leaves one whose
review is there to that review. The loop that woke the probe at 20:50:38Z ran that code from the
checking session's worktree, before it was committed. Its tests use this timeline: an owner's
reply in a thread wakes a Claude Code session and another harness's; the tree's own reply and a
stranger's don't, a configured bot's does; a reply read with its parent review is one wake with
two events; and one the timeline does list isn't counted twice.

### Which command answered

Nothing on GitHub records which command posted the probe's reply, and agy's `cli.log` was
overwritten by later `agy` calls before it was read. But `gh` has no command that replies in a
review thread except `gh api` (REST's `pulls/<n>/comments/<id>/replies`, or GraphQL's
`addPullRequestReviewThreadReply`), so it was `gh api` (inferred). This run's runner is #408's at
`b8f92917`, which allows a bare `command(gh)`. **#408's final head (`38c02673`) gives a foreign
child no `gh api` until the guard in #447 lands**, so on what lands the same reply would go to
agy's reviewers and, refused, end the turn as `cutoff`. That is a known gap with an owner decision
behind it. This run doesn't show a foreign child answering in a thread on that runner.

## Cleanup

- PR #448 closed unmerged and #439 closed as not planned, each with a comment saying why.
- The probe's role marker removed, by the checking session. Its worktree and its local and remote
  branch removed by the coordinator, which launched it.
- The isolated notifier state, with the probe's launch record: inert (the loop stopped, the probe
  unsubscribed), and left in the checking session's scratch directory, which goes with its job.
  Its `rm -rf` was refused by Claude Code's permission layer, and wasn't retried.
- Kept: the probe's conversation, for the owner to open; its ID is in the checking session's
  hand-back to the owner, not here.
