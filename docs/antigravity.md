# Antigravity implementers and the native plugin

An implementer spawned by Claude Code on another harness (Antigravity first, epic #374) follows the
ticket-workflow plugin's own `foreign-implementer` skill, not `SKILL.md`: START for one issue
without Claude Code's tools, its pings sent to its spawner as local messages
through `pr-notifier ping` (the header with no session part), its waits held
by `pr-notifier wait --harness`, and no merge, since no merge authority
crosses to a foreign harness. Nothing on that edge is posted to GitHub: the
owner chose local messages over PR comments on #374, since the comments were
noise on the PR and exposed the tree's traffic on a public repo. It is a skill
rather than a phase file because both harnesses load a plugin's skills
natively: `agy plugin install` installs this plugin's folder (below), and
`codex plugin marketplace add` reads this marketplace (#383's spike). The
spawner's side, taking those pings as wakes and sending its own lines to the
child as a `pr-notifier wake`'s text, is `messaging.md`'s *A child on another
harness*. The skill's frontmatter sets `disable-model-invocation: true`, so a
Claude Code session's model never sees or loads it. Antigravity honors the
flag too: it leaves the skill out of the model's skill list, and the model
can't load it through its skill mechanism, while a copy without that line is
listed (tested live on agy 1.5.20, #395). Reading the file by its path still
works, and that is the design, not a workaround: a foreign launch's prompt
tells the child to read the skill's `SKILL.md` whole by its path
(`messaging.md`, *A child on another harness*), and the role hooks' injected
charter and deny note name it by its absolute path (`role-marker.md`, *On
Antigravity*). Every other skill is listed under its own name. Since #326
made the entry points skills, an Antigravity session lists `start-ticket`,
`role` and the rest with their Claude Code triggers, where agy's converter
(which turns each command into a `<plugin>-cmd-<name>` skill, as an install
of 0.53.0 shows) used to give it `ticket-workflow-cmd-start-ticket` and so
on. Each still hands off to the `ticket-workflow` skill. See
[Portable skills](portable-skills.md) for direct invocation outside Claude Code.
For a spawned child, the harness lines in [Ticket workflow](../AGENTS.md#ticket-workflow)
select the runner. SPAWN Step 3 and EPIC Step 5 launch a foreign child through the pr-notifier's
Antigravity runner (`pr-notifier antigravity launch`), find a stopped one in
its launch records rather than `claude agents`, and resume it with
`pr-notifier antigravity adopt` (so its pings and turns' ends reach the new
spawner, and its lines reach the child as the spawner's) and then a
`pr-notifier wake` that carries what changed as its text. The resolver's tests, which also run the docs' lookup over
the runner's records: `bash plugins/ticket-workflow/tests/test-launch-harness.sh`.

The plugin's folder is itself a native Antigravity plugin (#395).
`.antigravity-plugin/plugin.json` marks it, and a root `hooks.json` runs the
role hooks there through `hooks/antigravity-hook.sh` (`role-marker.md`, *On
Antigravity*; its tests: `bash plugins/ticket-workflow/tests/test-antigravity-hooks.sh`,
which also fail when that side falls out of step with Claude Code's hooks).
Only Antigravity reads those two files, and Claude Code reads only
`hooks/hooks.json`. So `agy plugin install plugins/ticket-workflow`, from a
checkout of `main`, installs the folder as it is, byte for byte, with no
conversion, and that is what lets the local review's `agy` reviewer run
beside it (#400; below). The install is a snapshot, not a link, so a change here
reaches Antigravity only once the plugin is installed again (`agy plugin
uninstall ticket-workflow`, then `agy plugin install
<checkout>/plugins/ticket-workflow`). Run that only while `agy plugin list`
shows no `ticket-workflow` you didn't install that way, such as one imported
from Claude Code (`Source: claude-code`): the uninstall would remove that
import. Such an import guards nothing: agy's converter wires Claude Code's
`hooks/hooks.json` in as it is, so its scripts get agy's payload, which has no
`session_id`, and they print nothing and leave the marker alone even for a
pinned conversation (checked against an import of 0.53.0, with a scratch
roles directory). What an import of a version carrying this folder's form
does wasn't checked, since that meant replacing the import. The version lives only in
`.claude-plugin/plugin.json`, which the install copies too, so a bump still
touches one file. The hooks do
nothing in a conversation with no role marker, with one exception: where `agy`
inherited a Claude Code session id, as an `agy` started from a Claude Code
session does, they deny a `role-marker.sh` write without `--antigravity`,
since it would write the spawner's marker (a hook sees the same variables the
shell does, tested on agy 1.5.20). A pinned conversation is denied that write
too. The plugin goes into the
Antigravity config of the user the sessions run as, since `agy` has no per-run
config switch. The local review's `agy` reviewer (see [Local reviews](local-review.md))
runs beside it there, and beside nothing else (#400): before the review,
`local-review.sh` reads `agy plugin list --json` and reports itself
unavailable (exit 6), naming what it found, unless the list is empty or holds
this plugin alone, installed at `~/.gemini/config/plugins/ticket-workflow`
and byte for byte the folder as a commit on `main` holds it. It reads that
history through git, from the repository under review's `origin/HEAD` (else
`origin/main`, and only when its origin is this repository) or
Claude Code's marketplace clone (shallow, so it holds `main`'s tip only), and
takes any version there, the one the install came from, so a release doesn't
stale the install while this repository is the one under review. Reviewing
another repository, the install has to match the tip Claude Code last
fetched. An import from Claude Code is never a match, since agy converts it.
Hooks, rules or skills of agy's own in `~/.gemini/config`, or a `GEMINI.md`
or `AGENTS.md` in `~/.gemini` (each loads into every run, tested on 1.5.20),
make the reviewer unavailable too; other places agy may read are #443, and
revoking a shipped version is #442. A test needs no install: copy
`plugins/ticket-workflow/` into a scratch folder's
`.agents/plugins/ticket-workflow/` and run `agy -p` from that folder. Antigravity
loads a workspace plugin's skills and runs its hooks there with no trust step,
and `agy plugin list` run there reports no plugins. The same blind spot holds
globally for a plugin that `~/.gemini/config/plugins.json` registers from
another folder: agy loads it, and `agy plugin list --json` doesn't show it
(tested on 1.5.20, #400), while a folder placed in the plugins directory by
hand is both loaded and listed. An uninstall leaves
`~/.gemini/config/import_manifest.json` behind, and that manifest is shared
with every other import, so leave it in place (all tested on agy 1.5.20, #393
and #395).

#397 ran issues end to end on Antigravity under a Claude Code spawner; its
record, one section per run, is
`docs/superpowers/specs/2026-11-30-antigravity-live-run.md`. A foreign launch
needs the pr-notifier with its runner, `wake`, `ping` and waits, and its launchd job
running; `agy` on `PATH`, signed in as the sessions' user; and the plugin
installed in `agy`'s global config, where SPAWN's prompt points and one of the
places the runner's script rules cover. The pr-notifier README's *What an Antigravity
launch needs, and how to tell it works* lists what shows it working, and its
INSTALL.md's *Antigravity children* is the owner's install list. The runs used the
edge's first form, in which the child posted each ping on its PR; since the owner's
decision on #408 (2026-12-04) it is local messages, `pr-notifier ping` up and a
`pr-notifier wake` with text down, which no live run has exercised yet. Three
lessons from the runs bear on every foreign child:

- **A call no rule matches goes to `agy`'s reviewers, and a refusal ends the
  turn.** The rules are `command(git)`; the named `gh` subcommands a
  ticket-workflow child runs, with no bare `command(gh)` (the owner's decision
  on #408: no merge, close, reopen or `gh pr review`; both runs still had the
  bare rule); `command(gh api)` only while #447's guard is installed and
  current (`.plugin.gh_guard`), so until #447 lands a foreign child can't
  reply to or resolve a review bot's threads; each script by path in
  the global install (only while the runner's plugin check reads `match`) and
  in the spawner's own copy (unless that copy sits under the launch
  directory); and the notifier's `wait`, `unwait`, `subscribe`,
  `unsubscribe` and `ping` (not `status`, which run 2 still had), matched by
  leading tokens. The pr-notifier README's *Antigravity* has the list. A compound command
  (`cd <worktree> && …`, `… ; echo $?`), a script called with its value on a
  heredoc (shown for `branch-name.sh <<'EOF'`, which `agy` flags as a shell
  operator too; `commit-id.sh` was never called), and any other program
  (`python3 …`) match none, and an unquoted `#` (`<owner>/<repo>#<n>`), which
  `agy` also flags, probably doesn't either. In run 2, 4 or 5 of the child's 54 unsandboxed
  calls matched none, and the reviewers refused only one, a deliberate test. In print
  mode a refusal cancels the turn, which
  the runner records as `cutoff` (#417, #418; in run 1, before those fixes,
  two such refusals read `ok`).
- **A busy spawner holds its wakes.** A Claude Code session with a background
  task running (a `run_in_background` Bash, a Monitor) reads `busy` to the
  notifier, which holds each wake from its child, a turn's end or a ping, until
  the task ends.
- **An idle spawner could be held too** (#429): in run 2 a turn-end wake to a
  spawner reading `status=idle state=working` was held for over two hours,
  because a background task's completion notification had left a queued
  count in the spawner's job state. PR #434 (pr-notifier 0.8.1) settles such
  a count, so the wake should relay about two minutes after the spawner goes
  quiet (shown by #434's tests, not yet in a live run). A spawner watching a
  run still reads the child's launch record itself rather than relying on the
  wake alone.
