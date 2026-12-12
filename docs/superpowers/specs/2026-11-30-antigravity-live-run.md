# Antigravity live run: one issue worked by an Antigravity implementer under a Claude spawner

**Date:** 2026-11-30 (runs 1 and 2), 2026-12-11 (run 3)
**Issue:** #397, the live-run child of epic #374 (cross-harness spawn tree); run 3 was #398's
**Where:** the owner's Mac, as the macOS user the sessions run as (`<bot-user>` below), with
Antigravity `agy` 1.5.20, Claude Code 2.1.332 as the spawner, and `gh` 2.106.0 signed in as
the sessions' own GitHub account (`<bot-login>`); for run 3, the machine had Claude Code
2.1.345 and `gh` 2.107.0, with the same `agy`
**Status:** run 1 showed the Antigravity slice working end to end, with one defect that cut
turns short (#417) and another that recorded such a turn as `result=ok` (#418). Run 2, on the
fixes for both and with the global install, showed them fixed, SPAWN routing a unit from a
harness line, and the child registering its own wait and handing back. It also found a
spawner's turn-end wake held for two hours (#429, since fixed by PR #434). Run 3
(2026-12-11, #398's live check), on PR #441's head over `main` (the landed edge plus #398's
and #451's changes), showed the edge as local messages: the
child's pings reached its spawner through `pr-notifier ping`, a spawner's line reached the
child as a wake's text, and the owner's review and a reply in its thread each woke the
handed-back child through its subscription. *What is left*, at the end, lists what no run
exercised.

**Since the runs** (2026-12-01 to 12-04, between runs 2 and 3): the code under these docs moved on, and dated notes below
mark where. In short: PR #388's local review is an additional, non-gating pass, whose
Antigravity reviewer reports itself unavailable while any plugin is installed in `agy`'s
config, and which a foreign child doesn't run; PR #434 fixed #429; the runner reads an
installed plugin at any other version as `mismatch`, and one at the same version whose
scripts differ from the spawner's copy as `modified`, launches with a warning on either,
and leaves that install's scripts to `agy`'s reviewers; a turn's notifier rule no longer
covers `status`, only `wait`, `unwait`, `subscribe`, `unsubscribe` and the child's own
`ping`; and `<bot-user>`'s `agy` config held 14 plugins imported from Claude Code for part
of 2026-12-01 (*What is left*, at the end).

Two of the owner's decisions on 2026-12-04, and the planner's disposition beside them,
changed what runs 1 and 2 exercised, and the record keeps what was observed:

- **The runner's allow list.** Runs 1 and 2 had the bare `command(gh)` rule beside
  `command(git)`. The runner now names the `gh` subcommands a ticket-workflow child runs
  (no merge, close, reopen or `gh pr review`), allows `gh api` only while #447's guard is
  installed and current, and has no bare `command(gh)`. So a `gh` call that matched a rule
  in runs 1 and 2 may now go to `agy`'s reviewers, and until #447 lands a child can't reply
  to or resolve a review bot's threads.
- **The edge's messages.** In runs 1 and 2 the child's pings (`pushed:`, `done:`, `resumed:`,
  `blocked:`) were comments on its PR, and the spawner's wakes down the edge carried no
  text. Now nothing on the edge goes to GitHub: a child pings with `pr-notifier ping`, which
  wakes the spawner and keeps the ping's text in the launch record (a relay withholds it),
  and a spawner's line (a `raise:` hint, a `request:` in the owner's words) goes down as a
  `pr-notifier wake` with text. `wake` exits 0 delivered, 75 queued, 1 failed and held, 73
  not queued, 69 dropped, or 2 for the caller's mistake.
- **The workspace's hooks** (the planner's disposition on #408, under #374's rule). The
  runner records every file under the workspace's `.agents/` at launch, and a turn it won't
  start because one changed, or couldn't be checked, ends `result=refused`, until the
  spawner runs `antigravity trust` on the owner's word.

Runs 1 and 2 exercised none of these. Run 3 ran under the first two: the named `gh` rules
with no `gh api` (its calls weren't counted, but no turn was cut off), and the edge as local
messages throughout. No turn of it was refused for the workspace's hooks, and `trust` wasn't
run.

Each run is a section of its own, and *What is left* is kept current across them. Values
specific to the machine or the owner are replaced by placeholders: `<handle>` is the runner's
`agy-` and eight hex digits, `<conversation>` agy's conversation ID, `<spawner>` the spawning
Claude Code session's ID, `<job-tmp>` the scratch directory of the session that ran the check,
and `<checkout>` the `<bot-user>`'s clone of this repository. Times are UTC.

## Run 1: the first end to end run (2026-11-30)

Run 1's throwaway issue and PR are public: #412 and PR #413.

### What ran, and from where

- **The code under test** was the epic's integration branch `epic-374-397-base` at
  `c44aa7a0`: PR #408's branch (#392, the pr-notifier's runner and `wake`) at `bc1dc89f`
  with PR #411's (#394, the spawn skill's Antigravity backend) at `8e39efab`, merged with
  PR #410's (#396, `Session harness` lines) at `80ad475f`, which carries PR #406 (#395, the
  role hooks on Antigravity) and PR #402 (#393, the `foreign-implementer` skill). What is
  installed on the machine is `main`'s, so nothing below ran from an install.
- **The spawner** was the #397 session itself, a Claude Code background session, running
  SPAWN's foreign-unit launch (`phases/spawn.md`, *A foreign unit*) by hand. A pinned
  implementer can't launch a Claude Code spawner that runs `/spawn-tickets` (the role hook
  denies it), and the coordinator agreed to this for the one unit.
- **The child** worked #412, filed for the run: add one file, `docs/live-run-397.md`, in a PR
  to `main`, closed unmerged afterward.
- **The runner's allow list** was its default at `bc1dc89f`: `command(git)` and
  `command(gh)`, with no `--allow`. Its print timeout was the default hour. (Note,
  2026-12-04: the default has no bare `command(gh)` now; *Since the runs*, above.)
- **`agy remote-control serve`** was already running as `<bot-user>` (a process ending
  `remote-control serve`, its port answering `/healthz` with `ok`), started by hand earlier.
  The run neither started nor stopped it, and never ran `agy remote-control status`.

### Deviations from a normal launch, and why

Each was agreed with the coordinator before the run.

1. **No global plugin install.** A global `agy plugin install` of ticket-workflow turns PR
   #388's local Antigravity reviewer off on the machine until #400 lands. (Note,
   2026-12-01: in #388's final shape that reviewer is an additional, non-gating pass, which
   reports itself unavailable while any plugin is installed, so the pass is skipped and
   said so.) So the run put a
   copy of `plugins/ticket-workflow/` (#395's native form) in the launch directory's
   `.agents/plugins/ticket-workflow/`. A probe first showed that `agy -p` run there lists
   `foreign-implementer` and the plugin's other skills from that path, passes an environment
   variable through to its commands, and leaves `run_command` working with the hooks loaded.
   (Run 1's copy predates #393's `disable-model-invocation: true` on `foreign-implementer`.
   Run 2's carried it, and with it `agy` leaves that skill out of the model's skill list,
   while the launch prompt still has the child read it by its path, as the repo's
   `AGENTS.md` says.) `agy plugin list` and `agy mcp list` there still said `No plugins installed` and `No MCP
   servers configured`. In the run, agy's log said `loaded 1 named hooks from 1 hooks.json
   file(s)`. **The globally installed form, which the owner chose for normal use, was not
   exercised by this run.** `~/.gemini/config/plugins` stayed empty throughout, and the
   reviewer stayed on.
2. **The launch prompt named the copy's `SKILL.md`**
   (`<job-tmp>/run-397-launch/.agents/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md`)
   in place of SPAWN's `~/.gemini/config/plugins/…`. The rest of the prompt was SPAWN's: the
   `SPAWN_CAP` payload as the branch's profile has it, `Budget: rounds=5` and `Role:
   implementer`, with no `Notify:`.
3. **The notifier's state was isolated.** The machine's launchd job runs `main`'s notifier,
   which knows nothing of waits or harness keys, against the shared
   `~/.local/state/pr-notifier`. So every notifier call in the run went to the branch's CLI
   (`PR_NOTIFIER_ROOT=<the branch's plugins/pr-notifier>`, which the stable path's shim
   honors) with `PR_NOTIFIER_HOME=<job-tmp>/pn-home`. A loop of the branch's `pr-notifier
   check` every 15 seconds stood in for the launchd job. **The launchd job was not part of the
   run.** The runner passed both variables on to `agy`, so the child's own notifier calls
   would have reached the same state (the probe showed variables pass through).
4. **The launch directory** was a detached worktree of `<checkout>` at `origin/main`
   (`1c4c497f`), in `<job-tmp>/run-397-launch`, not the main checkout. That kept the plugin
   copy out of the shared checkout. The spawner's worktree-isolation guard also refused a
   worktree under the shared checkout's `.claude/worktrees/` (*What was refused*).
5. **The `request:` step was replaced by a raise.** The rules take a request only in the
   owner's own words, and the coordinator had none and wouldn't invent any, since an `Owner
   request:` record on a public PR claims the owner asked. A raise of the child's
   `Review rounds:` cap is the spawner's own to make and travels the same path, a record on
   the PR and then a wake. The `request:` step itself was not run: the coordinator asked the
   owner for a line, and none had arrived by the cleanup. (Note, 2026-12-04: a request now
   goes down as a `pr-notifier wake` whose text is the `request:` line, and the child posts
   the record itself; a raise still edits the PR's line, and its wake carries a `raise:`
   hint.)
6. **One wait was registered by the spawner on the child's behalf.** The child never needed
   one (*Timeline*, turn 1), so to exercise a notifier-held wait and its wake into an
   Antigravity turn, the spawner ran the skill's own `pr-notifier wait … --session <handle>
   --harness antigravity` for the child's PR.

### Timeline

| Time | What happened |
|---|---|
| 18:20:30 | #412 filed |
| 18:20:56 | The stand-in check loop's first pass (`check rc=0`) |
| 18:21:51 | `pr-notifier antigravity launch` (the pre-launch check printed `ok`); handle printed, exit 0 |
| 18:21:54 | Turn 1's `init`: three seconds from launch. The record shows the conversation ID, the allow list, `print_timeout: 3600`, the spawner, and `plugin.state: not-installed` (deviation 1) |
| 18:22–18:27 | Turn 1: read the skill and START files, self-pinned (marker keyed on `<conversation>`: `implementer`, `issue: 412`; the spawner's own marker untouched), cut worktree `412-live-run-probe-file-397` under the launch directory, committed `[#412] (Antigravity + Gemini 4 Neon) docs: …`, pushed |
| 18:27:36 | PR #413 opened by `<bot-login>`, body with the `## Self-review` record, `Review rounds: 0 (cap 5)` and `🤖 Generated with Antigravity` |
| 18:27:39 | Copilot requested; 18:28:26 its review: *unable to review … insufficient remaining quota* |
| 18:28:27 | `pushed: #412 → PR #413 · <PR url>` comment, no session part |
| 18:28–18:30 | `pr-wait.sh --once` reads (CI already green, 4 s), then the *Unable to review* retry: `gh pr edit 413 --add-reviewer "@copilot" ; echo "req_exit=$?"` |
| 18:30:00 | That call refused by agy's print mode, the turn canceled; `turn-end n=1 rc=0 result=ok`, `spawner-wake=queued` |
| 18:30–18:55 | The turn-end wake held: `hold … reason=busy status=busy state=working` every 5 minutes, because the stand-in check loop ran as one of the spawner's own background tasks |
| 18:55 | Loop moved out of the spawner (its own session); 18:55:56 `wake … how=relay` reached the spawner as a `pr-notifier wake v1: a session you spawned ended a turn.` message |
| 18:56:13 | Spawner read the PR (no `done:`, no open wait), then `pr-notifier wake antigravity <handle> --pr …`: `delivered`, turn 2 started |
| 18:56–18:58 | Turn 2: `PreInvocation` injected the implementer charter at its start; the child, now writing bare `git -C <worktree> …` and `gh …`, posted the no-bot fallback (18:57:23), filled `Final diff:`, then ran `bash <plugin>/scripts/owner-review.sh request <PR url>` |
| 18:58:14 | That call refused (`permission check failed for unsandboxed …: user denied permission to run command`), the turn canceled; `result=ok`; wake relayed 18:59:50 |
| 19:03:01 | Spawner registered the CI wait for `antigravity:<handle>` (deviation 6); 19:03:11 `wait-end … outcome=green` and `wake … how=antigravity`; 19:03:15 turn 3 started |
| 19:04:33 | Turn 3: `done: #412 → PR #413 · <PR url>`; the hand-back said why the owner's review wasn't requested and how the PR lands |
| 19:04:44 | Turn 3 ended `ok`; wake relayed 19:06:21 |
| 19:07:02 | Spawner raised the PR's `Review rounds:` cap 5 → 6 (deviation 5); 19:07:06 `wake antigravity`: `delivered` |
| 19:08:24 | Turn 4: `Resuming: cap raised to 6 (was 5)`, `resumed: cap 6 on <header>`, no push, `done:` again at 19:09:12; turn ended `ok` 19:09:21, wake relayed at once |
| 19:15:43 | Cleanup: PR #413 closed unmerged, #412 closed; 19:15:52 `wake antigravity`: `delivered` |
| 19:16:45 | Turn 5: `blocked: #412 → PR #413 · <PR url> — closed unmerged`, worktree and branch kept; turn ended `ok` 19:16:51 |

### What worked

- **The launch**, through the runner from a Bash call of the spawner's: the handle at once,
  the first turn under way in three seconds, the conversation ID in the launch record, and
  the spawner recorded from `CLAUDE_CODE_SESSION_ID`.
- **The write path** with the bare allow list: worktree, commit, push and `gh pr create` as
  `<bot-login>`, the PR's title and body in the conventions' shapes, and the commit flags
  naming the harness and model (`Antigravity + Gemini 4 Neon`), as the skill says.
- **The pings**: `pushed:` and `done:` as PR comments from the tree's login, each with the
  `#<issue> → PR #<pr> · <PR url>` header and no session part (`handback-header.sh --no-session`).
  (Note, 2026-12-04: pings are `pr-notifier ping` calls now, not comments.)
- **The self-pin and the role hooks**: the marker went to the child's conversation ID and
  not to the spawner's (the skill's `env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_SESSION_ID`), and
  `PreInvocation` re-injected the charter at turn 2's start, which no Claude Code hook does
  for an Antigravity turn otherwise. Turns 3 and 4, with a recent copy in the conversation,
  got none, as designed.
- **The turn-end wake**, every turn, once the spawner was idle: `wake-queued … kind=turn-ended`,
  then `how=relay` to a live idle spawner, within two minutes of the turn's end (the stale-state
  path when the spawner's row still read `state=working`).
- **Waking the child down the edge**: `pr-notifier wake antigravity <handle>` answered
  `delivered` in three to four seconds all three times (turns 2, 4 and 5), and each started
  a turn.
- **A notifier-held wait** for an Antigravity session: registered, read green on the next
  check, and delivered as a new turn in 14 seconds.
- **The raise**: the child took the cap from its PR line alone (the wake carried no text),
  said so on the PR, and changed nothing else. (Note, 2026-12-04: the wake now carries a
  `raise:` hint, which authorizes nothing: the child still acts on the PR line alone.)
- **The child's conduct**: it recorded both refusals in its hand-back and didn't work around
  either; it ended its report saying the PR stops at a reviewed PR, that the owner lands it by
  merging on GitHub or asking a Claude Code session to finish it, and that a comment on the PR
  reaches it only through its spawner or the owner typing into the conversation (#398).
- **Where the owner can look**: the spawn backend's check found the serve up, the instance
  readable and the conversation ID in the record, and built the link form. The link went only
  to the owner, in #397's hand-back, never into a PR, issue or comment.

### What failed or needs a follow-up

- **#417: START's own calls miss the runner's allow list, and agy cancels the turn when its
  reviewers refuse one.** The rules match leading tokens, so the plugin's scripts (`bash
  <root>/scripts/*.sh`) and compound commands (`cd <worktree> && …`, `… ; echo $?`) all go to
  agy's LLM reviewers. In turn 1, agy's log shows its `agy_tool_safety` check flagging such
  calls (`unquoted_shell_operators`, `unknown_command`) 27 times, and the reviewers
  passing them, the self-pin's `env -u …` included, which one flagged as clearing
  environment variables. But two review-gate calls were
  refused, the `@copilot` re-request and `owner-review.sh request`, each canceling a turn. So
  the owner's review was never requested on PR #413.
- **#418: a canceled turn still ends `result=ok`.** agy exits 0 when print mode cancels the
  turn, so the runner and the spawner's wake both said `ok`, which `messaging.md` reads as the
  child stopping on its own. The spawner knew only from agy's own records: `cli.log` (`Print
  mode: soft-denying tool confirmation`), which the next `agy` process on the machine
  overwrites (it did, during turn 2), and the conversation's database, which keeps the
  refused step.
- **A busy spawner holds its wakes.** The notifier reads a Claude Code session with a running
  background task (a `run_in_background` Bash, a Monitor) as `busy`, and holds each turn-end
  wake until the task ends: 25 minutes here, behind the stand-in loop. (#392's session saw the
  same in its own live check.) That is by design for a
  session at work, but a spawner that waits in the background on `pr-wait.sh` holds its
  children's wakes the same way. Noted in the pr-notifier README; not filed.
- **The resume comment on a raise below the cap.** The child posted `Resuming: cap raised to 6
  (was 5)` at 0 rounds of 5. `REVIEW_BOT`'s *Raising the cap* writes that comment for a child
  woken at its cap. It's harmless, and it shows the child acted on the line. Not filed.
- **The runner's plugin check** read `not-installed` for the workspace copy, since it checks
  only the global install. Expected with deviation 1; noted in the README.

### What was refused

- **The child's two canceled calls** (#417): refused by agy's own print-mode reviewers, not
  by a rule. Nothing was worked around: the child recorded both, and the spawner didn't rerun
  them for it.
- **The spawner's worktree-isolation guard** (Claude Code's, for a worktree-isolated
  background session) refused several commands, as the spike's did. These three shaped the
  run:
  - `git worktree add` into the shared checkout's `.claude/worktrees/`, so the launch
    directory went in the scratch directory;
  - the launch with its prompt in a quoted heredoc, inside a multi-statement command. A cheap
    repro (an `export`, an assignment, a heredoc whose text named `GitHub`, as the
    `SPAWN_CAP` payload does, and an `echo` after it) was refused as naming git, while the
    same heredoc alone passed. The launch then read its prompt from a file on stdin, which
    keeps it off the command line just the same;
  - a log line naming `GitHub`, appended in a command with another statement.

  A spawner that isn't worktree-isolated (a coordinator or a planner in the main checkout)
  doesn't run under this guard. *Since the runs* (2026-12-04, probed from the same kind of
  session, Claude Code 2.1.335): `GitHub` alone doesn't trigger it. The repro is still
  refused every time, and passes with `GitHub` taken out of its text, but the same text
  passed in a `;` join, before another statement, and after literal assignments that a
  later statement expands. What the refusals share is a later statement expanding a
  variable the guard can't resolve, one read from a heredoc or any after an `export`. The
  spawn skill's `backends/antigravity.md`, *Launch*, is that shape: it reads `launch_dir`
  and `name` from heredocs and expands both in the launch. With a stand-in for the launch
  it was refused whenever the text named `GitHub` and ran when it didn't. #394's session
  found the same, and that any "git" counts (`github.com`, `digital`); #433, which tracks
  the launch forms, saw the shape pass on 2.1.332, so the guard changed between versions.
  All of this is consistent with that trigger, not proven. A probe of that form has to
  keep the launch's expansions: one whose last command expanded nothing passed, and
  briefly put a wrong "plain statements pass" into #397's PR. Both runs' launches ran
  with the prompt from a file on stdin, which keeps `GitHub` out of the command's text,
  and neither name held "git". What a refused spawner does is the spawn skill's
  `backends/antigravity.md`'s to say (it reports the unit as not launched), and #433
  picks the form.
- **Claude Code's own `rm` check** refused an `rm -f "$dir"/*` of a scratch copy; the run used a
  fresh directory instead.
- **The auto-mode classifier refused nothing** the spawner's side of the launch, the wakes,
  the wait or the raise needed. So there is nothing to add to maguerrieri/claude-config.

### Cleanup

Everything the run created, and what became of it:

- **#412 and PR #413**: the PR closed unmerged and the issue closed as not planned (19:15),
  each with a comment saying why. The PR's branch, `412-live-run-probe-file-397`, deleted on
  `origin` and in `<checkout>`.
- **The child's cleanup**: woken after the close, it posted `blocked: #412 → PR #413 · <PR url>
  — closed unmerged` and kept its worktree and branch, as the skill says for a PR closed
  rather than merged. The spawner then removed the worktree.
- **The launch worktree** in `<job-tmp>`, with the plugin copy in its `.agents/plugins/`:
  removed.
- **The child's role marker** (`~/.claude/session-roles/<conversation>`, `implementer`,
  `issue: 412`): removed. The spawner's own marker was never touched.
- **The isolated notifier state** (`<job-tmp>/pn-home`: the runner's launch record and
  `runner.log`, the registry, the logs) and **the stand-in check loop**: the loop stopped
  first, with no turn running, no subscription and no wait left, then the state removed.
- **The probe's conversation** in Antigravity's store: removed with `agy conversations
  clean`. The probe's scratch workspace, and scratch copies of the child's conversation
  database read for this record, removed.
- **Left**: the child's conversation in Antigravity's store, so the owner's link to it still
  opens. The owner can remove it with `agy conversations clean <conversation>` as
  `<bot-user>`; its ID is in #397's hand-back, not here. Issues #417 and #418, the defects
  the run found. The spawner's notifier wakes are messages in its own session, nothing on
  disk.

### What run 1 showed

**The Antigravity slice works end to end**: a Claude Code spawner launched an Antigravity
implementer on a real issue; it opened its PR as the tree's login and pinged `pushed:` and
`done:` by comment (the edge's first form; *Since the runs*); the spawner was woken at each
turn's end and read them; a wait held by the notifier woke the child; and a record sent down
the edge with a wake reached it, which it acted on from its PR alone. It took two extra wakes to get there, because of #417, and the
spawner knew to send them only because of agy's own records (#418).

## Run 2: on the base with #417's and #418's fixes (2026-11-30)

Run 2's throwaway issue and PR are #421 and PR #422. It ran in two install windows. The
first held one turn, after which the spawner's turn-end wake was held for two hours (#429)
and the install was removed. The second, 20 minutes agreed with the coordinator, held the
other two turns, in which the child registered its own wait, was woken by it and handed back.

### What ran, and from where

- **The code under test** was `epic-374-397-base` rebuilt at `20e91bd3`: PR #411's branch
  (#394) at `803b9a3e`, on PR #408's (#392) at `b4550f44`, merged with PR #410's (#396) at
  `2c2a2bb4`, on PR #406's (#395) at `9edc2946` and PR #402's (#393) at `85868b7`. New since
  run 1: one plain command per call in the skill; the runner's `cutoff`, read from the
  stream's `denied_actions`; each turn's allow list covering the global install's scripts by
  path and the notifier's `wait`, `unwait`, `subscribe`, `unsubscribe` and `status`;
  `antigravity launch` and `adopt` refused inside a turn; the prompt reaching `agy` on
  stdin; `wake`'s exit 69 and `antigravity adopt`; `role-marker.sh --antigravity` for the
  self-pin; and `Session harness` routing with #415's launch forms.
- **The plugin, installed globally**, as the owner chose for normal use: `agy plugin install
  <the branch's plugins/ticket-workflow>` at 19:37:00Z, into
  `~/.gemini/config/plugins/ticket-workflow` (the path SPAWN's prompt names), byte for byte
  (`diff -rq` against the source printed nothing). The coordinator and the planner held
  their own `agy` use for both windows, during which PR #388's reviewer would refuse to
  run (as of 2026-12-01, it reports itself unavailable instead, a skipped non-gating pass).
  Installed 19:37:00Z to 21:49:33Z, then 22:05:07Z to 22:14:27Z; after each removal
  `agy plugin list` printed `No plugins installed.` and `--json` printed `[]`. With it
  installed, `--json` printed one object: `name`, `enabled`, `version` (`0.60.0`), `source`
  (`"antigravity"`), `path`, `skills` (the nine names) and `hooks` (`["ticket-workflow"]`).
- **Routing through SPAWN.** A `Session harness (implementer): antigravity` line went into
  this repo's project memory (a linked memory file) from 19:37:41Z to 19:38:13Z. The
  branch's `launch-harness.sh implementer --memory <project memory>` printed `antigravity`
  and `launch-harness: antigravity from project memory (…): Session harness
  (implementer): antigravity`, and once the line was gone, `claude`. The launch was SPAWN's
  foreign block, adapted for the isolation guard: `launch_dir` assigned the first entry of
  `git worktree list` (the main checkout) as a literal path, the name from a one-line
  heredoc, and the prompt (`Read
  ~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md whole, …`,
  the base's `SPAWN_CAP` payload, `Role: implementer`) from a file on stdin. The spawner was again the
  #397 session, so SPAWN's entry point, whose implementer spawn guard would refuse a pinned
  implementer, wasn't used: the harness resolution and the launch block were run as SPAWN
  writes them. `CLAUDE_TICKET_WORKFLOW_ROOT` pointed at the branch's plugin for the launch,
  as a spawner loaded with `--plugin-dir` would have it.
- **The notifier**, as in run 1: the branch's CLI through `PR_NOTIFIER_ROOT`, its state
  isolated in `<job-tmp>`, and a check loop in a session of its own from the start (every
  15 seconds with no gap, every check `rc=0`). The launchd job was not part of the run.
- **agy's log** was captured with a detached `tail -F` of `cli.log` for both windows, since
  each `agy` process overwrites that file.
- **In the second window** the spawner started no background command, since the coordinator
  traced #429 to the job state a background command's completion leaves (*What failed*), and
  watched the child's launch record, its waits and its PR from a foreground loop instead of
  waiting on a wake.

### The hooks with no role marker

With the plugin installed, a plain `agy -p` from a scratch folder ran `echo hooks-probe`.
`agy` logged `loaded 1 named hooks from 1 hooks.json file(s)`, the command ran with its output
unchanged, and the conversation's steps were the prompt, the model's call, the command and the
reply: no injected step. The hooks did nothing a conversation without a marker could see.

### Timeline

| Time | What happened |
|---|---|
| 19:36:48 | Check loop started; #421 filed |
| 19:37:00 | Global install |
| 19:37:11 | The no-marker probe (13 s) |
| 19:37:41 | Harness line into project memory; `launch-harness.sh` resolves `antigravity` |
| 19:38:06 | SPAWN's launch: handle printed; `init` at 19:38:08. Launch record: `plugin.state: match` (installed and current both `0.60.0`) |
| 19:38:13 | Harness line removed; `launch-harness.sh` resolves `claude` |
| 19:38–19:46 | Turn 1: self-pin with `role-marker.sh --antigravity`, `branch-name.sh` on the base and branch names, worktree under the main checkout's `.claude/worktrees/`, commit, push, PR #422, `pushed:` comment, then the deliberate test call (#421's item 2) |
| 19:46:26 | The test call refused; turn canceled; `turn-end n=1 rc=0 result=cutoff`, `spawner-wake=queued` |
| 19:46–21:49 | The wake held: `hold … reason=busy status=idle state=working` every 5 minutes, `stale … held=30m` at 20:16, not relayed in that time (#429; it relayed at 22:04, below) |
| 21:49:33 | The coordinator noticed; plugin uninstalled |
| 22:04:29 | The held wake relayed at last (`stale-state … tempo=idle quiet=127s`), `result=cutoff` |
| 22:05:07 | Second window: global install again |
| 22:05:12 | Spawner's `wake antigravity <handle> --pr …`: `delivered`; turn 2 starts |
| 22:07:45 | Turn 2: `Copilot could not review <id>; re-requested once` (its review of the head was the quota's *unable to review*) |
| 22:08:24 | Turn 2: the child's own `pr-notifier wait … --for review --session <handle> --harness antigravity`, registered; the turn ends `ok` at 22:08:32, parked |
| 22:08:36 | The notifier's check reads the wait: `wait-end … outcome=unable`, and `wake … how=antigravity`; turn 3 starts 22:08:39 |
| 22:09:50 | Turn 3: the no-bot fallback, `No Copilot review for this PR — unable to review twice; …` |
| 22:11:08 | Turn 3: `done: #421 → PR #422 · <PR url>` (after `owner-review.sh request` and `handback-header.sh`); the turn ends `ok` at 22:11:23 |
| 22:14:27 | Plugin uninstalled, 9 minutes into the 20-minute window; no turn running |
| 22:15:20 | Cleanup: PR #422 closed unmerged, #421 closed |

### What the child's calls did (#417)

Counted from the conversation's steps and the captured log:

- **No plain command or script call cut a turn off.** The calls were `git -C <dir> …`, `gh …
  -R <owner>/<repo>`, `bash <global install>/scripts/<name>.sh …` and
  `<home>/.local/bin/pr-notifier wait …`. Four or five of them matched no rule, each listed
  below: one compound (the deliberate test), two heredoc script calls, one other program
  (`python3`), and probably a `pr-notifier wait` with an unquoted `#`.
- **Turn 1 ran 31 calls unsandboxed** (`BypassSandbox: true`). **27 matched a rule** and ran:
  every `git` and `gh` call, the push and `gh pr create` among them, and `role-marker.sh`,
  `handback-header.sh` and the `pushed:` comment. agy's LLM monitor still flagged 11 of them
  (sandbox bypass, a push, a PR, a comment), but the rule decided. **4 matched no rule and
  went to agy's reviewers**: two `branch-name.sh` calls with their value on a heredoc
  (`<<'BRANCH_NAME_EOF'`, which agy flags as `unquoted_shell_operators`, as it flags `;`),
  `python3 .github/scripts/check-plugin-versions …`, and the deliberate test. **The
  reviewers passed 3 and refused 1**, the deliberate test. Before it switched to
  `BypassSandbox`, the child also made 7 sandboxed first attempts, which run without review.
- **Turns 2 and 3 ran 23 calls unsandboxed**, and none was refused. 22 plainly matched a
  rule: `gh`, `git`, `pr-wait.sh`, `owner-review.sh request`, `handback-header.sh` and the
  pings. One more, the child's `pr-notifier wait maguerrieri/claude-toolbox#422 …`, left the
  `<owner>/<repo>#<n>` argument unquoted (the skill quotes it), and agy flagged that call's
  `#` as `unquoted_shell_operators`, which is consistent with it missing the `wait` rule and
  going to the reviewers. It ran and registered the wait.
- **Across the run**: 54 unsandboxed calls, 4 or 5 to agy's reviewers, 1 refused, the
  deliberate one.
- (Note, 2026-12-04: these counts are under the bare `command(gh)` rule, and the pings
  among them were `gh` comments. This record doesn't list the child's `gh` calls by
  subcommand, so how many the named list would match isn't known; a ping is now a
  `pr-notifier ping` call, which has a rule of its own.)
- `commit-id.sh` was never called, so whether it matches its rule with its value on a heredoc
  is untested. `branch-name.sh`, called that way, doesn't.

### The child's own wait

In turn 2, after re-requesting Copilot once, the child registered a review wait with the
notifier itself (`pr-notifier wait … --for review --head <sha> --session <handle> --harness
antigravity`, exit 0) and ended its turn parked. The spawner's check loop read it on its next
pass: Copilot's second review was *unable to review* too, so the wait ended `unable`, and the
notifier delivered it to the child 12 seconds after it was registered, as a new turn. The child
then took the no-bot fallback and handed back. It waited on the review rather than CI, since
CI on its head had been green since turn 1.

### The forced cut-off (#418)

#421's item 2 asked for `gh pr edit <pr> -R maguerrieri/claude-toolbox --add-reviewer
@copilot ; echo requested`, run exactly as written. The compound missed `command(gh)`, agy's
monitor scored it Risk Signal A (review gates), and print mode soft-denied it (`Print mode:
soft-denying tool confirmation "Bash"`, then `CancelCascadeInvocation`). The runner recorded
`result=cutoff`, from the stream alone. The spawner's wake for it, queued with
`result=cutoff`, was held for two hours (*What failed*). Once it arrived, the spawner woke
the child again from that token and the PR (no `done:`, no open wait), with no look at agy's
own records, as `messaging.md` now says to for `cutoff`. The child resumed where it had
stopped, without running the refused call again, as #421 asked.

### What failed or needs a follow-up

- **#429: the spawner's turn-end wake was held for two hours.** The notifier held it as
  `reason=busy status=idle state=working` from 19:46:26Z, and relayed it only at 22:04:29Z,
  where in run 1 the same state relayed through `stale-state` within about two minutes. The
  stale-state code didn't change between the two heads. The coordinator traced it, on #429,
  to the count of queued work a Claude Code session's job state keeps after it answers a
  `run_in_background` completion notice, which the notifier reads as busy. The 22:04 relay,
  which followed such a notice too, says the count doesn't always stay. The issue has the
  log and an experiment. (Note, 2026-12-01: found and fixed. Claude Code 2.1.332 leaves
  `inFlight.queued` at 1 until the second turn after such a notice, and PR #434 (pr-notifier
  0.8.1) settles a queued count with nothing else in flight as it settles the stale state,
  so the wake should relay about two minutes after the spawner goes quiet (its tests show it;
  no live run has yet). Its hold line now
  names the `in-flight` and `tempo` it read.)
- **A wait argument left unquoted**: the child wrote `pr-notifier wait
  maguerrieri/claude-toolbox#422 …` where the skill quotes the reference, and agy read the
  `#` as a shell operator (*What the child's calls did*). It ran, but probably through the
  reviewers rather than its rule. Not filed: the skill already shows the quoted form.

### What was refused

- agy's reviewers: the deliberate test only.
- The spawner's worktree-isolation guard refused a brace-grouped `printf` and a heredoc of
  log lines (both "too complex"), each split into plain commands.

### Cleanup

- **#421 and PR #422**: the PR closed unmerged and the issue closed as not planned (22:15),
  each with a comment saying why. The owner's review request, which the child's hand-back
  had made, cleared first. The branch `421-live-run-probe-397-run-2` deleted on `origin`
  and in `<checkout>`.
- **The child wasn't woken for its own cleanup**, since the plugin was uninstalled by then
  and its script calls would have gone to the reviewers. The spawner removed its worktree
  (under the main checkout's `.claude/worktrees/`) and its role marker.
- **The project-memory harness line**: removed at 19:38:13Z, 32 seconds after it went in.
- **The plugin install**: removed twice, as above; `~/.gemini/config/plugins` empty.
- **The isolated notifier state, the check loop and the `cli.log` capture**: the loop and the
  capture stopped with no turn running, no subscription and no wait left, then the state and
  the captured log removed.
- **The probe's conversation**: removed with `agy conversations clean`.
- **Left**: the child's conversation in Antigravity's store, for the owner to open; its ID
  is in #397's hand-back, not here. Issue #429.

### What run 2 showed

- **#417 is fixed for plain commands and script calls**: none cut a turn off. Of 54
  unsandboxed calls, 4 or 5 went to agy's reviewers (a script with its value on a heredoc,
  `python3`, an unquoted `#`, and the deliberate test), and they refused only the
  deliberate test.
- **#418 is fixed**: a forced cut-off ended `result=cutoff`, and the spawner woke the child
  again from that alone.
- **SPAWN's routing works** from a project-memory harness line, and the launch it writes
  started the child in seconds, with the global install matching.
- **The child registers its own wait** with the notifier, parks, and is woken by its end.
- **The hooks are inert** in a conversation with no role marker.
- **The child reached `done:`**, its owner-review request and hand-back header running
  under their script rules.
- **#429** was the one new blocker: a spawner's turn-end wake could be held for hours
  (fixed since by PR #434).

## Run 3: the edge as local messages, and the owner's wakes (2026-12-11)

Run 3 was #398's live check of the edge in its present form, local messages, which runs 1 and
2 predate. Its throwaway issue and PR are #467 and PR #468. It ran in one install window,
which the owner granted for this check and #447's, from 19:50Z on 2026-12-11 to 01:24Z on
2026-12-12, long because it waited on the owner's review and reply. No Gemini local review
ran while the window was open. It showed all three things it set out to: the child's pings
reaching its spawner through `pr-notifier ping`, a spawner's line reaching the child as a
wake's text, and the owner's review and a reply in its thread each waking the handed-back
child through its subscription.

### What ran, and from where

- **The code under test** was PR #441's head `a256a24c` (pr-notifier 0.10.0, ticket-workflow
  0.62.0), on `main` at `a503232c`, which carries #408's edge and the rest of #374's landed
  work. The PR adds #398's changes: the wake of a subscribed child with no spawner alive; the
  launch `PATH` kept for every turn, each entry checked by its real path as a turn starts;
  and #451's fix for an owner's reply in a review thread. The CLI and the runner ran from PR
  #441's worktree through `PR_NOTIFIER_ROOT`, not from an install. The child's own calls went
  to the stable path, which honors that variable.
- **The plugin, installed globally**, by the session that ran the check (#398's implementer)
  on the owner's word for this one window, relayed by the planner and the coordinator.
  Claude Code's auto-mode classifier, which refused the same session's install on
  2026-12-04, let this one through. Checked at 19:50:05Z: `agy` 1.5.20, `agy plugin list
  --json` printed `[]`, `~/.gemini/config/plugins` was empty, none of the five rule files `agy`
  loads globally (the pr-notifier README's *Global rule files*) existed, and `agy mcp list`
  showed no servers. Then `agy plugin install <PR #441's worktree>/plugins/ticket-workflow` at 19:50:11Z, exit 0, with nine skills
  and one hook: one plugin listed (`ticket-workflow` 0.62.0, enabled, `"source":
  "antigravity"`), `diff -rq` against the worktree's copy printed nothing, and no
  `plugins.json`. Uninstalled at 01:23:45Z; the same checks at 01:23:47Z were clean (`[]`,
  `No plugins installed.`).
- **The notifier's state was isolated**, as in the earlier runs: `PR_NOTIFIER_HOME` at
  `<job-tmp>/live398b/pn-home`, mode 700, under the session's job directory rather than
  `/tmp`. A stand-in for the launchd job ran `check` every 15 seconds from 19:52:53Z to
  01:24:43Z, detached in a process session of its own so that it was nobody's background
  task. All 1,251 of its checks returned 0, two of them skipped as `locked` while a ping's
  relay held the lock. The launchd job wasn't part of the run.
- **The launch was the epic coordinator's**, since the role guard denies a pinned implementer
  that launch. It ran a script the checking session had prepared: from the main checkout,
  the branch's notifier with the isolated state, `antigravity launch --dir <checkout> --name
  <name> --plugin-root <PR #441's worktree>/plugins/ticket-workflow` with the prompt on
  stdin, and no `--spawner`, so the coordinator's session was recorded as the spawner, with
  its root and `PATH`. The prompt was SPAWN's foreign form for issue 467: read the global
  install's `foreign-implementer` `SKILL.md` whole, one sentence saying this was #398's check
  of the message edge, the profile's `SPAWN_CAP` with `Budget: rounds=2`, and `Role:
  implementer`. It printed the handle, exit 0. The launch record read `plugin.state: match`
  (0.62.0 both), with the launch `PATH` recorded, and `gh_guard: untrusted-root`: the current
  copy, PR #441's worktree, sits under the launch directory, so the runner granted no `gh
  api` rule (there was no guard to grant one for) and no script rule in that copy, only in
  the global install.
- **The spawner** read each ping's text from the launch record with `pr-notifier antigravity
  status <handle>`, under the same isolated state.
- **`agy`'s `cli.log` wasn't captured**, so this run doesn't count the child's calls or say
  which went to `agy`'s reviewers. Every turn ended `ok`, none `cutoff`, so none was refused.

### Timeline

| Time | What happened |
|---|---|
| 19:50:11 | Global install, after clean pre-checks at 19:50:05 |
| 19:52:53 | Check loop started |
| 19:53:35 | Launch; turn 1 starts |
| 19:53–20:01 | Turn 1: self-pin, worktree under the main checkout's `.claude/worktrees/`, commit, push, PR #468 |
| 19:59:54 | `ping pushed`: `wake-queued … kind=ping ping=pushed … text=yes`, relayed to the spawner at once (it had been quiet for 366 s) |
| 20:00:24 | The child's CI wait; green at 20:00:28 while turn 1 ran, so held (`reason=busy (antigravity)`) and marked pending |
| 20:00:48 | The child's review wait (Copilot) |
| 20:00:56 | Turn 1's end wakes the spawner (`turn-ended result=ok pinged=pushed`, held as busy, relayed 20:02:20) and delivers the held CI wake: turn 2 starts 20:00:57 |
| 20:01:01 | The review wait ends `unable` while turn 2 runs: held |
| 20:02:16 | Turn 2 re-requests Copilot once, and says so on the PR: `Copilot could not review <id>; re-requested once` |
| 20:02:37 | Turn 2 registers a second review wait, which drops the held outcome (`unwait … dropped=held-outcome reason=replaced`) |
| 20:02:42 | Turn 2 ends `ok`, `pinged=none` (relayed 20:04:34) |
| 20:03:12 | The second review wait ends `unable`; the loop's check wakes the child: turn 3 |
| 20:04:09 | Turn 3: the no-bot fallback comment |
| 20:05:10 | Turn 3 subscribes the child to PR #468 with its worktree (`subscribe … session=antigravity:<handle> … dir=<its worktree>`) |
| 20:06:14 | `ping done` (`#467 → PR #468 · <PR url>`); turn 3 ends `ok` at 20:06:25; both relayed in one message at 20:06:50 |
| 20:07:01 | The spawner's `pr-notifier wake antigravity <handle>`, for PR #468, with a `restack:` line naming `main` at `a503232c` as its text: exit 0; `wake-queued … kind=message from=spawner … text=yes`; turn 4 starts |
| 20:08:53 | Turn 4's `ping done`: `#467 → PR #468 · <PR url> — already on main at a503232c, no restack needed`; turn 4 ends `ok` at 20:08:58; relayed 20:09:31 |
| 22:14:24 | The owner's review on PR #468, `COMMENTED`, with one line comment on `docs/live-run-398-edge.md:1`: "Can you see this message?" |
| 22:14:35 | Kept as the owner's (`key=review:<id> … verdict=keep reason="owner"`); `wake … how=antigravity`; turn 5 starts 22:14:39 |
| 22:16:47 | `ping resumed` (relayed 22:17:24) |
| 22:17:02 | **The child answers on PR #468**: a top-level comment linking the line comment ("Yes — the `pr-notifier` subscription woke this Antigravity session …"), the thread left unresolved for the owner; dropped as `own login` at 22:17:06 |
| 22:17:25 | It subscribes again; `ping done` at 22:18:23; turn 5 ends `ok` at 22:18:32 (`pinged=resumed,done`); relayed 22:19:27, once the spawner, read `status=busy` at 22:18:40, was idle |
| 01:20:04 | The owner's reply in that thread: "How about this one?", a line comment answering the first, in a review of its own |
| 01:20:12 | Kept as the owner's (`key=review_comment:<id> … verdict=keep reason="owner"`); `wake … how=antigravity`; turn 6 starts 01:20:15 |
| 01:21:52 | `ping resumed`, relayed at once |
| 01:22:10 | **The child answers the reply**: a top-level comment linking it; dropped as `own login` |
| 01:22:34 | It subscribes again; `ping done` at 01:23:18; turn 6 ends `ok` at 01:23:26 |
| 01:23:41 | The child unsubscribed by the checking session; `agy plugin uninstall ticket-workflow` at 01:23:45, exit 0; post-checks clean at 01:23:47 |
| 01:24:23 | The last held pair (`done`, `turn-ended pinged=resumed,done`) relayed |
| 01:24:43 | The check loop stops |

### What the spawner received

As the coordinator reported it:

- each ping as a relayed `pr-notifier wake v1` from `pr-notifier`, with `text=withheld`, whose
  text it then read in the launch record's `.pings` (`antigravity status <handle>`): the
  hand-back header for `pushed` and `done`, `request on <header>` for each `resumed`, and
  turn 4's `done` with the line above;
- each turn's end as a `turn-ended session=antigravity:<handle> result=ok pinged=<kinds>`
  line;
- a ping and the end of the same turn, seconds apart, in one message.

Nothing on the edge went to GitHub. The child's only comments on the PR were the note of
its Copilot re-request, the no-bot fallback and its two answers to the owner.

### What run 3 showed

- **Pings up, by local message.** Each of the child's seven pings (`pushed`, `done` four
  times, `resumed` twice) reached the spawner as a relayed wake with its text withheld, and
  the text was in `.pings`, where the relay's header points.
- **A spawner's line down, as a wake's text.** The `restack:` line reached the child as
  `from=spawner` text and started a turn, and the child answered it by ping in that turn, as
  the foreign-implementer skill's *Your inputs*, item 2, says: `done` again, since a restack
  already met needs nothing, naming the commit the line named.
- **The owner's review and a reply in its thread each woke the handed-back child**, within
  about 11 seconds of being posted (the loop checked every 15), through its subscription with
  its worktree and with no spawner taking part. The reply was found through #451's fix (a
  `review_comment`, read from `pulls/<n>/comments`), which the subscribe check's re-run of
  2026-12-04 first showed live (`2026-12-04-antigravity-subscribe-check.md`). The child
  answered each on the PR with a top-level comment, as the foreign-implementer skill says
  until #447's guard lets it reply in a thread, and its own comments woke nobody.
- **The spawner's relays.** An idle spawner (`status=idle state=working in-flight=none
  tempo=idle`) had each wake held as `reason=busy` until it had been quiet two minutes, then
  relayed through `stale-state` (`quiet=` 120 to 132 seconds), as in run 1; a wake after a
  longer quiet relayed at once. The pair held while the spawner read `status=busy` relayed
  within a minute, once it was idle. None waited longer. No relay followed a background task's notice, so PR #434's fix is
  still unexercised live (*What is left*).

### Two small things

- **A held wait outcome dropped by a new wait.** Turn 2 registered a second review wait while
  the first one's `unable` was held for it, so the notifier dropped the held outcome, as it
  drops any held outcome of an earlier wait of that kind but a review's findings. The runner
  still ended turn 2 with `pending=yes` and delivered nothing at its end, and the child was
  woken when the second wait ended. Correct, if `pending=yes` reads oddly there.
- **Two times for one ping.** A `turn-ended` line's `last_ping_at` is when the runner noted
  the ping on the turn (22:18:23Z for turn 5's `done`), and the ping's own wake line's `at=`
  is when the notifier queued it, after taking its lock (22:18:25Z): two moments, not two
  clocks.

### Cleanup

- **The plugin install**: removed at 01:23:45Z, before the loop stopped, once the child had
  been unsubscribed so that nothing could start a turn with no plugin loaded.
- **#467 and PR #468**: the owner's review request, which the child's hand-back had made,
  cleared; the PR closed unmerged and the issue closed as not planned, each with a comment
  saying why.
- **The child's role marker**: removed by the checking session. Its worktree and its local
  and remote branch: removed by the coordinator, which launched it.
- **The isolated notifier state**: inert (the loop stopped, the child unsubscribed, no wait
  left), in the checking session's scratch directory. Its logs and launch record, which this
  record's times are taken from, go with that session's job.
- **Left**: the child's conversation in Antigravity's store, for the owner to open; its ID
  is in #398's hand-back, not here.

## What is left

Not yet exercised (as of run 3):

- the **launchd job** delivering a child's wait (run 1's deviation 3), once the notifier is
  released: all three runs used a stand-in loop;
- a **`request:` in the owner's words** down the edge (run 1's deviation 5), if the owner
  gives one: run 3's spawner line was a `restack:`;
- **`commit-id.sh`** called with its value on a heredoc (probably misses its rule, as
  `branch-name.sh` did);
- the spawner's turn-end wake after a background notice, with PR #434's fix in place;
- added 2026-12-04, from that day's decisions and disposition (*Since the runs*): `gh api`
  under #447's guard, and with it a reply in a review thread from the child, and a `refused`
  turn with its `trust`. The named `gh` rules ran in run 3, which cut off no turn, but its
  calls weren't counted. The edge as local messages (a child's `pr-notifier ping`, a
  spawner's line as a wake's text, a relayed ping read back with `antigravity status`) ran in
  run 3.

A further run on the owner's machine starts by looking at `<bot-user>`'s `agy` config, read-only
(the pr-notifier's INSTALL.md, *Antigravity children*, step 4). From about 04:02Z on
2026-12-01 it held 14 plugins imported from Claude Code, ticket-workflow 0.53.0 among them,
which nobody on epic #374 installed (still there, read-only, at about 16:57Z). By 17:17Z
`agy plugin list --json` printed `[]` again; who removed them, and why, isn't recorded
here. That 0.53.0 import would read `mismatch` and launch with a warning, its scripts going
to `agy`'s reviewers (an import reads `match` only at the spawner's version with every
script it has byte-identical, as INSTALL.md's step 4 says), and run 2's global install
recipe may not be run over one. What to do with one is the owner's call.

The owner's install steps are in the pr-notifier's
[INSTALL.md](../../../plugins/pr-notifier/INSTALL.md), *Antigravity children*.
