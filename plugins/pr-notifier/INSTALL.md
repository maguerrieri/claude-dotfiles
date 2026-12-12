# Installing pr-notifier for the `bot` user

The notifier (#293, [README](README.md)) is a plain program that has to keep running,
across reboots, as the macOS user that owns the sessions it wakes: `bot`, on Mari's Macs.
A plugin can't keep a daemon alive, and its cache directory moves with every release, so
this install puts it under launchd, behind paths that don't move (#295). Mari runs the
checklist below once per Mac.

## What gets installed

| What | Where | Written by |
|---|---|---|
| The stable CLI path | `~/.local/bin/pr-notifier` | `scripts/install.sh`, from `scripts/pr-notifier-shim.sh` |
| The job script | `~/.local/libexec/pr-notifier-job` | `install.sh`, from `scripts/pr-notifier-job.sh` |
| `wake_path` | `~/.local/state/pr-notifier/config.json` | `install.sh`, captured from bot's login shell |
| The `jq` the job reads `config.json` with | `~/.local/state/pr-notifier/jq-path` | `install.sh`: the one `wake_path` finds |
| The launchd job | `/Library/LaunchDaemons/works.sprue.bot.pr-notifier.plist` | Mari, as root, with `scripts/install-daemon.sh` (step 2) |
| Logs | `~/.local/state/pr-notifier/`: `notifier.log` (the CLI), `job.log` and `job.last` (the job) | the notifier, as bot |

`install.sh` runs as bot and changes only what differs, so running it again changes
nothing. It never runs as root: the one root step is its own small script,
`install-daemon.sh`, which Mari runs from their own checkout (step 2).

**Every 15 seconds, the job** (every 60 before #349; the [README](README.md)'s *Why
every 15 seconds, from launchd* says why the interval moved rather than a loop):

1. rotates `job.log` and `notifier.log` once either passes 1 MiB, keeping one old copy
   as `<log>.1`, so each takes at most about 2 MiB;
2. unlocks bot's **default keychain** with its empty password, and skips the run if that
   fails, since `claude` finds no login in a locked keychain. It asks `security
   default-keychain` which one that is rather than naming a file: a keychain named
   `login.keychain-db` can't be unlocked by password once it's locked
   (maguerrieri/claude-config#144), and on the Mac Studio bot's is `bot.keychain-db`;
3. sets `PATH` to `wake_path`, the `PATH` a fresh bot login shell has, captured by the
   install. Every `claude` the notifier runs gets it. A session it resumes keeps its
   waker's `PATH` as its tool `PATH` for the rest of its process (the #292 spike's Trap 2),
   so a resume passes the session's own `PATH`, recorded when it subscribed, with
   `wake_path`'s other entries behind it: a session never loses a tool it had, and never
   lacks one the install found. A relay restarts nothing, so the session keeps its own
   environment (the [README](README.md)'s *The session's PATH*);
4. runs `~/.local/bin/pr-notifier check` from `/`, with no `CLAUDE_CONFIG_DIR`: each
   subscription records its own, and setting `~/.claude` explicitly breaks the default
   root (Trap 3). On start after downtime, `check` catches up from its cursor.

**Keep `/` untrusted.** Never accept Claude Code's trust prompt in `/` as bot, even if
`notifier.log` shows `wake-failed … Workspace not trusted. Run claude in / once and accept
the trust prompt`. That refusal is a resume that would have started a copy of the session,
and `/` being untrusted is what stops the copy. Trusting `/` makes it run beside the
session instead (the [README](README.md#resumes-and-copies)'s *Resumes and copies*, #338).
`pni status` warns (`warn: / is trusted in …`) when any of bot's config roots trusts `/`.
The job's `WorkingDirectory` stays `/`, and the CLI runs every `claude` call from `/`
whatever the job's cwd, so the fix needed no change to the plist.

`job.last` holds the last run's outcome (`ran check`, `check failed: exit <n>`, or
`skipped: <why>`), which `install.sh status` reads.

## Why a LaunchDaemon

From the #292 spike ([findings](../../docs/superpowers/specs/2026-10-31-pr-notifier-spike.md),
§2 and *Packaging and launchd*):

- bot never logs in to the desktop, so it has no `gui/502` domain, and a LaunchAgent
  there never loads.
- The user domain, `user/502`, works without root: the spike resumed a session from a job
  bootstrapped there, once its plist set `LimitLoadToSessionType` to `Background`. But
  that domain exists while bot has processes, and isn't known to come back after a reboot
  with nobody running as bot.
- A **LaunchDaemon** with `UserName` bot runs in the system domain at boot, with nobody
  logged in, which is maguerrieri/config#47's route for bot's jobs. Installing one needs
  root, so the spike couldn't test a resume from it. Step 4 is that test.

So the default is the LaunchDaemon, with the user-domain agent as the fallback if step 4
fails (*Fallback*, below).

**The plist comes from `scripts/install-daemon.sh`, run from Mari's own checkout of merged
`main`.** It's root's file, and its content decides which user the job runs as, so neither
it nor the script that writes it ever comes from a file bot can edit (a checkout of bot's,
or the plugin cache): the script refuses to run when it belongs to bot or sits under bot's
home. The plist is fixed text in that script. Nothing in it varies by install, and launchd opens
no file for it: it has no `StandardOutPath` or `StandardErrorPath`, and the job script
redirects its own output as bot. So root never writes into a directory bot controls
(config#47's reason for keeping its logs out of bot's home). `AbandonProcessGroup` keeps a
`claude` daemon that the job's `claude` call starts (the first one after a reboot) alive
when the job exits. `SessionCreate` gives the job a security session of its own, which a
LaunchDaemon usually needs to unlock and read a user's keychain. Whether this job needs it
is untested, and steps 4 and 5 are where that shows.

## Checklist

Run every step from a `sudo -iu bot` shell, except step 2 (root, in your own shell) and
step 5's reboot.

**In each new bot shell**, first define `pni`, which runs `install.sh` from bot's
default config root, where step 1 installs the plugin. That copy hands over to the newest
copy in any of bot's config roots (`~/.claude`, `~/.claude-*`), the one the shim runs the
CLI from:

```zsh
pni() {
  local v
  v=$(ls ~/.claude/plugins/cache/maguerrieri-toolbox/pr-notifier 2>/dev/null | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
  [ -n "$v" ] || { echo "pr-notifier isn't installed in ~/.claude; see step 1" >&2; return 1; }
  bash ~/.claude/plugins/cache/maguerrieri-toolbox/pr-notifier/$v/scripts/install.sh "$@"
}
```

### 1. bot's side

```zsh
claude plugin marketplace update maguerrieri-toolbox
claude plugin install pr-notifier@maguerrieri-toolbox
pni
```

It prints a line per piece (`wrote …`, `set wake_path …`), then `next: the LaunchDaemon
isn't installed`. Check the `wake_path` it printed: every `claude` the notifier runs gets
it, and a woken session's tools see it behind the session's own `PATH`. If it's wrong, run `pni --path '<the PATH>'`. It stops without writing anything
if that `PATH` doesn't find `claude`, `gh`, `jq` and `bash`, or leaves out `/usr/bin` or
`/bin`, where the base system's tools live: the shim, the CLI, the job and every woken
session use many of them.

The usage-limit reset wake (#367) needs nothing more from the job, but its sign-up is the
plugin's own `StopFailure` hook, which runs only in sessions whose config root has the
plugin enabled. So enable it in each of bot's roots whose sessions should be woken after a
usage limit resets (`enabledPlugins` in each root's `settings.json`, or `claude plugin
install` run under that root's `CLAUDE_CONFIG_DIR`).

### 2. The LaunchDaemon (your own shell, as root)

Run the root script from **your own checkout** of this repo, never from bot's checkout or
the plugin cache. With your checkout in `~/Developer/claude-toolbox` (change `repo` if
it's elsewhere), paste all four lines:

```zsh
repo=~/Developer/claude-toolbox
git -C $repo fetch origin main &&
  git -C $repo diff --quiet origin/main -- plugins/pr-notifier/scripts/install-daemon.sh &&
  sudo $repo/plugins/pr-notifier/scripts/install-daemon.sh
```

The `git diff --quiet` line is the check that matters: `sudo` runs only when your copy of
the script is exactly the one on `origin/main`, whatever branch your checkout is on. If
nothing happens after the fetch, your copy differs: `git -C $repo switch main && git -C
$repo pull --ff-only`, then paste again.

The script writes `/Library/LaunchDaemons/works.sprue.bot.pr-notifier.plist`
(`root:wheel`, mode 644) and loads it into the system domain; the job runs at once, then
every 15 seconds. A second run changes nothing, and it reloads the job when the plist has
changed. It refuses to run when it belongs to bot, sits under `/Users/bot`, is a symbolic
link, or is writable by anyone but its owner. To see the plist first, with no root:
`$repo/plugins/pr-notifier/scripts/install-daemon.sh plist`.

### 3. Check that it runs

```zsh
pni status
```

Expect `status: ok`, with `system/works.sprue.bot.pr-notifier is loaded: state=…
runs=… last-exit=0` and `the job's last run: … ran check`. Any `FAIL` line says what to
fix; `job.last` also records a `check` that failed (`check failed: exit …`). With nothing subscribed yet, `notifier.log` gains a `check skipped=no-subscriptions`
line an hour, and `job.last` is rewritten every 15 seconds.

### 4. Test a wake from the LaunchDaemon

This is what the spike couldn't test: a relay and a resume, each run by the LaunchDaemon.
The relay matters more. It's a `claude` client of its own, so it needs bot's Claude login
from the job's context, while a resume hands off to the running daemon. A cheap test
session subscribes to a bot PR, and you comment on the PR twice: once while the session is
live, and once after it has stopped. Pick any open PR that `sprue-works-bot` opened, and set
`pr` to it:

```zsh
pr='maguerrieri/claude-toolbox#296'
cd ~/Developer/claude-toolbox
claude --bg -n 'pr-notifier install test' --model haiku 'Reply with one word: ready.'
sid=
for i in {1..30}; do
  sid=$(claude agents --json --all | jq -r '[.[] | select(.name == "pr-notifier install test")] | last | .sessionId // empty')
  [ -n "$sid" ] && break
  sleep 2
done
if [ -n "$sid" ]; then
  ~/.local/bin/pr-notifier subscribe "$pr" --session "$sid" --name 'pr-notifier install test'
  claude agents --json --all | jq --arg s "$sid" '.[] | select(.sessionId == $s) | {state, status, pid}'
else
  echo "no session named 'pr-notifier install test' after a minute; find it with claude agents before going on"
fi
```

**The relay.** The session is live and idle: `"status": "idle"`, with a `pid`. Comment on
the PR from your own GitHub account (anything, such as "notifier test 1"). Within about 15
seconds, or about two minutes on a plist from before #349 (the notifier reads every
subscribed PR's summary each run):

```zsh
grep "session=${sid:0:8}" ~/.local/state/pr-notifier/notifier.log | tail -n 3
claude agents --json --all | jq --arg s "$sid" '.[] | select(.sessionId == $s) | {state, status, pid}'
```

Expect a `wake session=… how=relay … msg=…` line, and the same `pid` as before: the session
took the wake in place. `claude attach ${sid:0:8}` shows it as a message from `pr-notifier`
with the wake prompt (`pr-notifier wake v1: …`) inside, and the session's answer. A
`relay-failed … reason=…` line means the relay didn't land. Record its reason in step 6.
The notifier then falls back to stopping and resuming the session, once it has been quiet
for ten minutes.

**The resume.** Stop the session, then comment on the PR again ("notifier test 2"):

```zsh
claude stop ${sid:0:8}
```

Expect a `wake session=… how=stopped` line within the same few minutes, and a `pid` on the
session's row again. Then clean up:

```zsh
~/.local/bin/pr-notifier unsubscribe "$pr" --session "$sid"
claude stop ${sid:0:8}
```

If no wake comes, `notifier.log` says why (`hold`, `relay-failed … reason=…`, or
`wake-failed … detail=…`), and `~/.local/state/pr-notifier/job.log` has the job's own
errors. If the resume fails from the LaunchDaemon, use the fallback below and note it in
step 6. If only the relay fails, wakes still arrive by stop-then-resume. Note its reason in
step 6, and if it keeps failing, turn it off by adding `"relay": false` to
`~/.local/state/pr-notifier/config.json` (the install keeps keys it doesn't set).

### 5. Reboot

Reboot the Mac and log in as usual, but **don't open a bot shell** first: bot's login
shell unlocks its keychain too, and would hide whether the job's own unlock works. From
your own shell:

```zsh
sudo launchctl print system/works.sprue.bot.pr-notifier | grep -E 'state =|runs =|last exit code ='
sudo cat /Users/bot/.local/state/pr-notifier/job.last
```

Expect `runs` above 0 and a `job.last` written after the reboot that reads `ran check`.
`skipped: couldn't unlock …` means a daemon can't unlock bot's keychain with nobody
logged in as bot (config#47's open question). Record it in step 6.

### 6. Record the results

Comment on the maguerrieri/claude-config issue linked from #295 with what steps 3 to 5
printed: the `status` summary, the relay's and the resume's `wake` lines and how long
each took, the reboot lines,
which route you ended up on, and anything that didn't work. That issue records them in
claude-config's `AGENTS.md`, *The `bot` macOS user*.

## After a plugin update

The CLI needs nothing: the shim runs the newest installed copy. `pni status` (step 3)
says when the job script or the shim differs from the newest version's; run `pni` again.
With no `--domain`, `pni` keeps whichever job is installed, so this is the same on the
fallback. If `status` says the LaunchDaemon's plist differs, run step 2 again: it
checks your copy against `origin/main`, then reloads the job with the new plist.

**From before 0.5.0** (#349), all three apply: the plist's `StartInterval` went from 60 to
15, and the job script's comments changed with it. So, once the update is on `main`:

1. `pni` from a bot shell, for the job script (on the fallback, it also rewrites the
   user-domain agent's plist and reloads it);
2. step 2 from your own shell, for the LaunchDaemon's plist;
3. `pni status`, expecting `status: ok`. In `~/.local/state/pr-notifier/notifier.log`, a
   PR that moves now shows a `poll-prs prs=… moved=…` line, and `pr-notifier status`
   has a `pr-poll last=… status=ok` line.

Until step 2 runs, the new CLI runs every 60 seconds under the old plist, direct poll
included, so nothing breaks in between; it just isn't faster yet.

## After changing bot's shell `PATH`

`wake_path` is captured once, when `pni` runs. Every `claude` the notifier runs gets it,
and a session it resumes gets it behind the session's own recorded `PATH`. So after adding
a directory to bot's shell `PATH` (`~/.cargo/bin`, say), run `pni` again from a fresh bot
shell: it captures the new `PATH` and prints `set wake_path …`. Until then, a resumed
session sees the new directory only if its own recorded `PATH` has it (one subscribed from
a session started after the change does), and `pni status` doesn't flag the difference. A
session woken earlier keeps the `PATH` it was resumed with until its process restarts.

## Antigravity children (epic #374)

A Claude Code spawner can launch a ticket-workflow implementer on Antigravity (`agy`)
through this notifier's runner (the [README](README.md)'s *Antigravity*). None of this is
needed until a repo sets `Session harness (implementer): antigravity` (ticket-workflow's
`launch-model.md`), and no repo should set it until #455 (a pinned implementer denied the
notifier's `adopt` and `trust`) and #459 (failing closed when the Antigravity role hooks
don't run) have landed, as well as #447 (the `gh api` guard). The steps are grouped by
where each one belongs, and ordered within each group. They rest on three live runs,
#397's two and #398's, the first to exercise the edge as local messages: their record,
[`2026-11-30-antigravity-live-run.md`](../../docs/superpowers/specs/2026-11-30-antigravity-live-run.md),
says what was tested and what wasn't.

**This plugin, in bot's Claude config roots:**

1. Update the plugin to a version with the runner, `wake`, `ping` and the waits (#392, #358), as
   *After a plugin update* says, then check from a bot shell:
   `~/.local/bin/pr-notifier antigravity status` prints a JSON array (`[]` before any
   launch). A notifier from before #392 prints its usage and exits 2, and the spawner's
   launch check then refuses to launch.
2. Keep the launchd job running. A foreign child's waits are delivered only by `check`, so a
   child that parks on a wait while the job is down is never woken. `pr-notifier wait`
   refuses to register when no check has run for five minutes, and the child then waits in
   its own turn. (A wake that arrives while the child's turn runs is held, and the runner
   delivers it as the next turn when this one ends, through its turn-end wake of the
   spawner. It goes to `check` only when the launch recorded no spawner, or when that
   delivery fails and is retried.)
3. **Put `agy` on the job's `PATH`.** A turn that `check` starts (a wait's outcome, its
   PR's activity once it has subscribed, a held wake it retries or that has no spawner to
   carry it) runs `agy` by name under the `PATH` the child was launched with, then the
   job's, which is `wake_path` (the *Checklist*'s step 1 sets it). A launch record made
   before #398 keeps no `PATH`, so its turns get the job's alone. Install `agy` and sign it in as bot first, then
   check that `jq -r .wake_path ~/.local/state/pr-notifier/config.json` lists `agy`'s
   directory (`/opt/homebrew/bin` for Homebrew's cask), and if it doesn't, run `pni` again
   as *After changing bot's shell `PATH`* says. Otherwise such a turn can depend on a
   spawner's `PATH` that you can't see from here, or not start at all, and the child is
   never woken. #397's run didn't test this path: its stand-in for the job ran from a
   shell.

**bot's Antigravity config** (`~/.gemini/config`, as bot):

4. **Look at what's there first**, read-only: `agy plugin list --json`, and `ls
   ~/.gemini/config/plugins/`, since the listing leaves out a copy registered through a
   `plugins.json` there, which `agy` still loads (the README's *The installed plugin*).
   When either shows a `ticket-workflow` that step 6 didn't put there, such as one `agy`
   imported from Claude Code's own plugins (`"source": "claude-code"`), **don't run steps 6
   or 7 over it**: an
   install or uninstall over an import replaces what the import put there, and what to do
   with that config instead is the owner's call. (Bot's config on the owner's machine held
   14 such imports, ticket-workflow 0.53.0 among them, for part of 2026-12-01, which nobody
   on epic #374 installed; #397's record has the dates.) An imported ticket-workflow reads
   `mismatch` once its version differs from the spawner's copy (step 7), and `modified` at
   the same version when one of its scripts differs from that copy's, so a launch goes ahead
   with a warning and its script calls go to `agy`'s reviewers. At the same version with
   every script it has byte-identical to that copy's it reads `match`, with no warning and
   with its scripts allowed. An import of 0.53.0 had Claude Code's own hooks wired in
   unconverted, which did nothing even for a pinned conversation. What an import of a
   version with the native form does wasn't checked (the repo's `AGENTS.md`, on the
   plugin's native form).
5. **Install after #400 lands, where you can.** PR #388's local review is an additional
   pass, not a gate. While `agy plugin list` shows any plugin installed in bot's `agy`
   config, its Antigravity reviewer doesn't run: `local-review.sh` reports itself
   unavailable (exit 6), so that pass is skipped and the PR's self-review record and
   hand-back say so (Codex's reviewer still runs). A copy that listing leaves out, such as
   one registered through a `plugins.json` (step 4), doesn't stop it: #443 tracks that. #400 lets it run with exactly the form this repo ships installed. Any other
   plugin installed there, imports included, has the same effect. A foreign child runs no
   local reviewer itself, and its hand-back says so.
6. Install it from a checkout of `main` that has #395, which made the plugin folder a native
   Antigravity plugin, only when step 4 found no `ticket-workflow`:

   ```zsh
   agy plugin install ~/Developer/claude-toolbox/plugins/ticket-workflow
   ```

   The install counts only when it matches the copy the spawner runs (step 7, its
   `CLAUDE_TICKET_WORKFLOW_ROOT`), usually Claude Code's installed ticket-workflow, not this
   checkout. So update that plugin first (`/plugin marketplace update`), and check that the
   checkout is on `main` at the same version: one ahead or behind reads `mismatch`, and one
   on another branch can read `modified`.

   SPAWN's foreign launch prompt names the installed copy's
   `~/.gemini/config/plugins/ticket-workflow/skills/foreign-implementer/SKILL.md`, so a
   launch without the install points the child at a file that isn't there. In a
   conversation with no role marker the hooks inject nothing, and the one command they
   still deny is a `role-marker.sh` write without `--antigravity`, and only where `agy`
   inherited a Claude Code session id, as one started from a Claude Code session does (the
   repo's `AGENTS.md`). So other `agy` runs as bot mostly can't tell they are installed.
   The local review's `agy` reviewer can (step 5).

   `agy plugin list --json` (agy 1.5.20) then prints an array with one object per plugin:
   `name`, `enabled`, `version` (from its `.claude-plugin/plugin.json`), `source`
   (`"antigravity"` for this install, `"claude-code"` for an import), `path` (the install
   directory above), `skills` (the nine skill names) and `hooks` (`["ticket-workflow"]`).
   With nothing installed it prints `[]`, and `agy plugin list` prints `No plugins
   installed.` (#397's run 2).
7. **Again after every ticket-workflow update on `main`**, for an install step 6 made: the
   install is a copy, not a link. Run `agy plugin uninstall ticket-workflow`, then step 6.
   **Only an install of the current copy counts.** At launch and each turn the runner
   compares the installed copy with the spawning session's own copy, its version and each
   of its `scripts/*.sh` byte for byte, and `pr-notifier antigravity status <handle>` shows
   the result as `plugin.state`: `match`, `modified` (the same version with a script that
   differs or that the spawner's copy lacks, which the record's `differs` lists),
   `mismatch` (any other version, older or newer, or an import once either side has moved
   on), `not-installed` or `unknown`. Only `match` gets the install's scripts allow rules.
   On anything else the launch goes ahead and says so on stderr: `agy` still loads that
   install's skills and hooks into every turn, so the child follows its skill text, while
   the calls that text makes to its scripts go to `agy`'s reviewers (the spawner's own
   copy keeps its rules). So an install from a branch whose scripts changed without a
   version bump reads `modified`, while one whose skill text alone changed still reads
   `match`: only the scripts are compared. The same check decides `gh api`: a turn gets
   `command(gh api)` only while the install reads `match` and carries #447's guard,
   byte-identical to the spawner's copy's (`.plugin.gh_guard` in `antigravity status`
   reads `current`, else the first condition that failed). No install carries one before
   #447 lands, so until then a foreign child can't reply to or resolve a review bot's
   threads. After it, an install not redone after an update, which carries an older
   version, reads `mismatch` and so `not-match`, as does one at the current version with a
   script that differs (`modified`). One that still reads `match` but whose root
   `hooks.json`, `hooks/` or `scripts/` differ from the spawner's copy's in another way
   (a file it lacks, say) reads `stale`. Each loses the grant.
8. **The alternative, for a test only:** a copy of `plugins/ticket-workflow/` in the launch
   directory's `.agents/plugins/ticket-workflow/`, which #397's run 1 used. `agy` loads a
   workspace's plugins (skills and hooks) with no install, and `agy plugin list` there still
   says `No plugins installed`, so #388's check sees nothing installed. But SPAWN and EPIC
   write a prompt that names the global install's `SKILL.md`, so this works only for a
   launch written by hand whose prompt names the copy's. And the runner gives no script
   rule to a copy under the launch directory, which the agent could edit without review, so
   every one of the child's script calls goes to `agy`'s reviewers. The copy sits under
   `.agents/`, every file of which the runner records at launch, so changing any of it
   mid-run refuses the next turn (`result=refused`; the README's *The workspace's hooks*).
   Put the copy in a throwaway launch directory (#397 used a detached worktree in the
   spawner's scratch directory), not the shared checkout, where it would sit as untracked
   files every session sees. The runner's
   plugin check reads `not-installed` for it, since it checks only the global install. The
   owner chose the global install for normal use; this is noted, not reopened.

**maguerrieri/config:**

9. A system job that runs `agy remote-control serve` as bot, modeled on this plugin's
   LaunchDaemon. It is needed only for the owner to look in on a child: without it the
   children still run and wake their spawner, and each hand-back names the machine, the
   conversation ID and `agy --conversation <id>` in place of a link. `agy remote-control
   start` can't stand in, since it writes a LaunchAgent and bot has no GUI login session
   to load it into. Check it as the spawn skill's Antigravity backend does: a process of
   bot's whose command line ends `remote-control serve`, with a local port answering
   `/healthz` with `"status": "ok"`. `agy remote-control status` is no check: it looks only
   for a serve it launched itself.

**maguerrieri/claude-config:**

10. Nothing. The auto-mode classifier refused nothing a spawner needed in #397's runs (the
   launch, the wakes, a wait, a raise on the child's PR), nor in #383's spike. (Since
   2026-12-04 a spawner's line to the child, such as a raise's `raise:` hint, goes down the
   edge as a `pr-notifier wake` with text, and a child's pings come back by `pr-notifier
   ping`, both local. #397's runs predate those; in #398's run 3, on 2026-12-11, the
   spawner's launch, its `wake` with text and its `antigravity status` reads all ran.) One
   refusal
   comes from Claude Code itself, not from the config: a spawner in a worktree-isolated
   background session runs under its isolation guard. On Claude Code 2.1.335 that guard
   refused a launch whose name or prompt held "git" anywhere (`GitHub` and `digital`
   count, and every foreign launch prompt's spawn cap names GitHub) in the shape the launch
   forms in SPAWN and the spawn skill's `backends/antigravity.md` use, heredoc reads that a
   later statement expands. It changed between versions, and #433 picks the form (its
   comments and #397's record have the probes). In #397's runs the prompt came from a file
   on stdin, and those launches ran. What a refused spawner does is
   `backends/antigravity.md`'s to say: report the unit as not launched, with the guard's
   message.

## Uninstall

The LaunchDaemon first, in your own shell, so launchd isn't left running a job that's
gone:

```zsh
repo=~/Developer/claude-toolbox
git -C $repo fetch origin main &&
  git -C $repo diff --quiet origin/main -- plugins/pr-notifier/scripts/install-daemon.sh &&
  sudo $repo/plugins/pr-notifier/scripts/install-daemon.sh uninstall
```

Then from a bot shell:

```zsh
pni uninstall
```

It refuses while the LaunchDaemon's plist is still there. It removes the job script and
the shim (sessions then skip subscribing, as the skill says), and keeps
`~/.local/state/pr-notifier` (subscriptions, logs, `config.json`); delete that by hand to
start over.

## Fallback: the user-domain agent

If step 4 shows a LaunchDaemon can't resume sessions, uninstall the LaunchDaemon (its root
command above), then from a bot shell:

```zsh
pni --domain user
```

It needs no root: it writes `~/Library/LaunchAgents/works.sprue.bot.pr-notifier.plist`
(the same job, with `LimitLoadToSessionType` `Background` in place of `UserName`) and
bootstraps it into `user/<uid>`, the route the spike tested. It isn't known to come back
after a reboot, so check with `pni status` after one, and run `pni` again from a bot
shell if it didn't. From then on a plain `pni` keeps the agent. To go back, install the
LaunchDaemon (step 2), then run `pni`: once the LaunchDaemon is loaded, it removes the
agent, and until then it keeps the agent running.
