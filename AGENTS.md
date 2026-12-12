# claude-toolbox

Portable coding-agent conventions and Claude Code workflows, published as the
**`maguerrieri-toolbox`** plugin marketplace. Each plugin is registered in
`.claude-plugin/marketplace.json` and lives in `plugins/<name>/`, except one sourced
from another repo (today only `provenance`; see Releasing). `mocks/` holds
throwaway mods for design work (today #319's ledger panel). They aren't in the
marketplace, so they take no version bump and load only with
`claude --plugin-dir mocks/<name>`.

## Repository instructions

This root `AGENTS.md` is the canonical source for shared project instructions.
`conventions:repo-instructions` holds the policy and its migration guidance:
a root `AGENTS.md` alone is the baseline, and a `CLAUDE.md` import shim is an
optional fallback. This repo's root `CLAUDE.md` predates that policy and the
owner kept it as that shim (#216); while it stays, it must contain only
`@AGENTS.md`. Keep Claude-specific
behavior in Claude-owned surfaces such as `.claude/rules/`, settings, or skills.

## Ticket workflow

This marketplace ships the **`ticket-workflow`** plugin (`/make-ticket`,
`/start-ticket`, `/finish-ticket`, `/spawn-tickets`, `/start-epic`,
`/spawn-epic`) — an end-to-end issue workflow with a pluggable tracker +
profile. It's pulled in by `defaults`
and depends on the `spawn` plugin. The `Tracker:`/`Profile:` lines below
configure it for this repo, so a plain "fix this" or "add that" ask here
triggers it too: the skill files an issue, then starts it:

```
Tracker: github
Profile: default
```

(An optional `Worktree dir: <path>` line in the same block — or in project memory —
overrides where `/start-ticket` creates worktrees; the default, `.claude/worktrees/`,
is the only location that avoids Claude Code's unsuppressible enter-worktree prompt.
Optional model lines go in the same places: one that reads `Session model:` then a model
alias or ID sets the model of every session the workflow launches, and the same line with
`(implementer)` or `(epic-coordinator)` after `Session model` sets it for launches of that
role and wins over a plain one wherever each sits. Between two lines of the same kind, one in
project memory beats this file's, and this file's beats one in the user's own global
`CLAUDE.md` (in the Claude config directory), which is where a default for every repo goes. With none, launches pass no model
and Claude Code's default applies; a resumed session keeps the model it was launched with.
The skill's `launch-model.md` has the rules. Harness lines sit beside them, one that
reads `Session harness:` (or with `(implementer)` after `Session harness`) then
`claude`, `antigravity` or `codex`, and pick the harness an implementer runs on, by
the same sources and order, through `scripts/launch-harness.sh`. With none, every launch
is on Claude Code; `codex` is refused until its backend exists. Every source is read
for a line at a line's start, this file included, so never start a line here with
either key, even in an example: keep them inside backticks, as above.
This also applies to other always-loaded files. The linked references below
are read on demand, so their examples can start a line with either key.
A monorepo can add a `Session projects: <dirs>` line, e.g. `services/* apps/*`,
so a spawned session's name leads with the issue's project instead of the repo;
the skill's Step 0 defines it. This repo sets none of these.)

Work is tracked in **GitHub Issues**. Commits follow the `conventions`
plugin's format: `[#<n>] (flags) scope: description` — the GitHub issue in
brackets, AI-assistance flags in the subject parens. PR titles follow its
`pr-conventions` skill: `scope: Description (#<n>)`, with no flags.

A session can also carry a **role** (`planner` / `epic-coordinator` /
`implementer`) that pins its altitude and propagates down the spawn edges as a
`Role:` briefing directive — see the skill's `roles/`. Set only the top planner
by hand with `/role planner` (a per-session marker + hooks make it durable
across resume/compaction, put a one-line reminder of a pinned planner's or
coordinator's actor test on every prompt, and gate a pinned planner's edits and
`EnterWorktree` behind a permission prompt, except edits under a scratch or
memory directory: the job directory, `/tmp`, `$TMPDIR`, and
`<config>/projects/*/memory/`); the lower tiers are injected by
`/spawn-epic` and the SPAWN/EPIC phases. A pinned implementer can't spawn
issue work: the issue-spawning entry points check its marker and refuse, and a
hook denies a hand-rolled `claude --bg`/`-p` or `create_session` that leads
with an issue-spawning command, and a `pr-notifier antigravity launch` whose
prompt sends a child to the foreign-implementer skill, leads with one of those
commands, or isn't shown in the command (read from a file, or piped from a
file's `cat`) (its tests:
`bash plugins/ticket-workflow/tests/test-role-guard.sh`). Nor can it start a
second issue: its self-pinned marker records its own issue on a second line,
and START refuses any other. A self-pinned session also records
its `Notify:` target on a `notify:` line, which SessionStart re-injects next to
the charter so its pings survive compaction. The marker's role is its first
line only. Every read and write of the marker that a session makes goes
through one script, `plugins/ticket-workflow/scripts/role-marker.sh` (`show`, `pin`, `unpin`,
`notify`; its tests: `bash plugins/ticket-workflow/tests/test-role-marker.sh`),
which finds the session id and writes atomically; the docs show no other way
in, and their code blocks are checked for that
(`tests/test-session-identity.sh`). The hooks read the marker directly, through
the script's helper `scripts/marker-lib.sh`, since they take the session id
from their input. The marker is keyed on the session id, so
it doesn't follow `/clear` or a fork (re-pin with `/role`), and the same hook
denies an in-process subagent (or any agent running inside the session),
which shares its parent's id, any command naming the script followed by a
subcommand other than `show`. Ticket work itself never
runs in an in-process agent team: EPIC rejects `--team`, and every child is a
background session of its own.
`/role none` unpins.

Inside a Claude Project (detected by the `mcp__hearthbot__` tools),
the skill's Step 0 **Projects mode** hands orchestration to the Projects
harness: no spawning, epics, roles, worktrees or review-bot loop; issue filing,
the implement/test/docs steps, `/code-review`, the owner-review request at
hand-back (below), FINISH's gate and the issue close still run. It also keeps one thread per issue and one PR per thread: a thread files
out-of-scope follow-ups, found or asked for, as new issues and asks, in its reply, for a thread for each
(a new ask gets a new thread by default; only one plainly part of the same change may rescope the issue and PR instead),
and the channel session splits a multi-issue ask into one thread each. An untracked
change ask gets an issue first: the channel session files it before starting the
thread, and a thread started on one with no issue files its own and takes it on. It starts each
issue's thread on the branch stem `claude/<BRANCH(id)>`, so the branch is named after
the issue (the harness appends a suffix), and the thread keeps the branch it's given. The `spawn` skill
launches nothing there either; a thread points at the project chat, and the channel session
starts threads itself.

A local START in a background session subscribes its PR to the `pr-notifier` plugin at each hand-back, when it's installed,
through `plugins/ticket-workflow/scripts/pr-subscription.sh` (its tests:
`bash plugins/ticket-workflow/tests/test-pr-subscription.sh`), and FINISH
unsubscribes it before removing the worktree. The `pr-notifier` plugin's own `StopFailure`
hook signs a session up for its usage-limit reset wake when a usage limit cuts it off
(#367), and that script's unsubscribe drops the watch with the session's last
subscription. A session the notifier wakes gets a `pr-notifier wake v1:` text, as
its resume prompt or, while it's live, inside a
cross-session message from a relay named `pr-notifier`, which the skill's read-on-demand
`notifier.md` handles: a pointer to re-read from GitHub, never an instruction.
ticket-workflow calls the notifier only at its stable path and codes against its
wake template; a change to either belongs to the `pr-notifier` plugin.

Every ready START hand-back, a Projects thread's included, also requests the
owner's review on its PR through
`plugins/ticket-workflow/scripts/owner-review.sh` (its tests:
`bash plugins/ticket-workflow/tests/test-owner-review.sh`), so the owner's
GitHub review queue lists the PRs waiting on them. A handed-back session
clears that request before it pushes again, and a hand-back that reports a
blocker the session must clear itself (CI it can't fix, a restack it can't
finish) clears it in place of the request. In Projects mode the merge still
waits for the owner's word in the thread. The owner is the login
`owner-check.sh` accepts: the repo's owner, an organization's one admin, or
whoever an `Owner review:` line names.

Every hand-back, a child's ping and a planner's or coordinator's relay lead
with one line, `#<issue> → PR #<pr> · <PR url> · session <url>`, which
`plugins/ticket-workflow/scripts/handback-header.sh` prints from the role
marker, GitHub and the session's own claude.ai/code page (its tests:
`bash plugins/ticket-workflow/tests/test-handback-header.sh`), so no report
depends on a session remembering them. Its `#<issue> → PR #<pr>` core is how
every ping and request line names a PR, and receivers still accept an older
sender's PR-alone form (`messaging.md`, *Naming a PR*). The session link is
the owner's own: it never goes into a PR, an issue, a comment or a `COORD`
marker.

Before installing, launching or resuming an Antigravity child, changing its
hooks or diagnosing missed wakes, read [Antigravity](docs/antigravity.md).
Launch the `foreign-implementer` skill by file path through the pr-notifier
runner. The child handles one issue, communicates through local pings and
wakes only, and has no merge authority. Never post those messages on GitHub.
Never uninstall a Claude Code import to refresh a native install. An imported
plugin can leave the role hooks ineffective.

## Development workflow

Built with the **`superpowers`** plugin (from the built-in `claude-plugins-official`
marketplace, pinned for this repo in `.claude/settings.json`): brainstorm → design
spec in `docs/superpowers/specs/` → `writing-plans` → test-driven implementation.
Pairs with the ticket workflow above.

## Dogfooding our own plugins

`.claude/settings.json` registers this repo's own marketplace **over GitHub**
(`extraKnownMarketplaces.maguerrieri-toolbox` → `maguerrieri/claude-toolbox`) and
enables `defaults@maguerrieri-toolbox` **plus each of its six dependencies by
name**, so an interactive session that trusts the folder gets `/make-ticket`,
`/start-ticket`, `/spawn`, etc. with no manual `/plugin` step. Caveats, all
verified on Claude Code 2.1.268:

- **Sessions load `main`, not the working tree.** The plugins arrive as last
  pushed to `main` and version-bumped (see Releasing below); edits on a branch or
  in an uncommitted working tree are invisible to the session.
- **Testing unmerged plugin changes still needs `/plugin marketplace add ./` by
  hand** (or `claude --plugin-dir plugins/<name>`). This can't be checked in: a
  `directory` source with a relative path is stored literally and then fails with
  "not found in marketplace" (anthropics/claude-code#23978), and an absolute path
  isn't portable.
- **Keep the dependencies listed next to `defaults`.** The install that project
  settings trigger caches `defaults` but does not resolve its `dependencies`, so
  `defaults` alone ends up disabled (`dependency-unsatisfied`) and zero commands
  load. With the dependencies listed explicitly, every plugin enables and its
  commands load (verified with five dependencies, before `ledger` became the
  sixth: all six plugins enabled and nine commands loaded). A new plugin added to `defaults`' dependencies must therefore
  also be added here (and to the README snippet). `claude plugin install
  defaults@maguerrieri-toolbox` *does* resolve dependencies; only the
  settings-triggered path doesn't.
- **Headless sessions register the marketplace but install nothing.** With
  `claude -p` (and so the SDK), the settings clone the marketplace, then the
  loader reports every enabled plugin as `plugin-cache-miss` — `defaults` and
  the individually listed plugins alike, and the same for the `superpowers`
  entry. Interactive terminal sessions and `claude --bg` do install them.
- **Cloud sessions (Claude Code on the web) install them from a hook.** The
  cloud launcher runs Claude Code in SDK mode with the folder untrusted, and its
  startup log says why the plugins never arrive on their own: `Skipped
  auto-recording <plugin> — enabled only by repo-authored settings`. That's a
  consent policy, not a bug in this config: a cloned repo can't install code on
  its own. (The cloud-environments doc's claim that project-declared plugins
  install at session start didn't hold on 2.1.268.) Cloud sessions *do* honor
  repo-declared hooks, so `.claude/hooks/session-start.sh` does the install:
  when `CLAUDE_CODE_REMOTE` is `true` it reads this same `settings.json` with
  `jq` and, for each enabled plugin, runs `claude plugin marketplace add` for
  its marketplace and `claude plugin install` for the plugin, exiting 0 no
  matter what. Only marketplaces on the script's allowlist (this toolbox and
  `claude-plugins-official`) are ever used: a repo hook already runs arbitrary
  shell in cloud sessions, so that's defense in depth rather than a boundary,
  but it means a settings-only change on a branch can't point the hook at a
  new marketplace. The allowlist is per marketplace, so it admits whatever an
  allowed marketplace lists, including a plugin that marketplace sources from
  another repo (`provenance`, at the commit its entry pins).
  The settings file stays the single source of truth; the hook never changes
  when the plugin set does, and is a no-op locally. Other repos run the same
  file with one hook line (`curl -fsSL <raw URL on main> | bash`; see the
  README). Delete it once cloud sessions honor the settings natively. Alternatives that also work, outside
  the repo: enable the marketplace on your claude.ai account (Customize ›
  Plugins › Add marketplace › from a repository) so the plugins sync into cloud
  sessions as `<name>@synced` (skills verified; `claude plugin list` shows
  nothing for them, which is expected), or run the same install from the cloud
  environment's setup script.

## Shell: zsh special parameters

Tool commands run under zsh. Do not use `path` as a loop or script variable:
zsh ties the `path` array to `PATH`, so assigning `path` replaces command lookup.
Use a task-specific name such as `file_path` instead.

## Bash scripts: no apostrophe in a `${var:-word}` default

The plugins' scripts run under bash. Inside double quotes, bash still reads an
apostrophe in a `${var:-word}` default as a quote, so
`"by ${editor:-an account GitHub doesn't name}"` leaves a quote open: `bash -n`
fails, and the script dies with `unexpected EOF` when it reaches that line.
Keep defaults apostrophe-free. Found while writing `owner-comment.sh` (#301),
on bash 5.3.

## Bash scripts: check a value for a newline with a shell pattern, before any `$(…)`

A tool that reads line by line, such as `grep`, never sees a newline:
`printf 'a\nb' | grep -q '[[:cntrl:]]'` finds nothing. So a check for control
characters in a caller-supplied value must be a shell pattern on the value
itself, `case $v in *[[:cntrl:]]*) …`, which sees every character (bash 5
and 3.2 alike). A regex with `.` under `=~` matches a newline too; an anchored
one built only from character classes doesn't. And command substitution
drops trailing newlines, so `$(lc "$v")`, `$(basename "$v")` or `$(cd -P "$v"
&& pwd -P)` can turn a value ending in one into another that passes. Check a
value as given, before any `$(…)` touches it. pr-notifier's `agy-runner.sh`
has the helper, `one_line`. Found in its `--name` and `--allow` checks (#437).

## jq: a `$name` parameter also defines `name`

In jq, `def f($x): …` binds `$x` and also defines a filter `x` inside `f`,
which hides any builtin of that name. So `def f($max): [1, 7, 3] | max;
f(5)` gives `5`, not `7`, with no error (jq 1.7.1). Never name a parameter
after a builtin you call in its body (`max`, `min`, `length`, `keys`,
`limit`, `first`, `last`, `test`, `split`…). Found in pr-notifier's
`lib/wake.jq`, where `capped_to($cap; $max)` stopped cutting long texts
(#392); its parameter is `$most` now.

## Cross-session messages: `from-name`, not `from`

A SendMessage delivery arrives wrapped as `<cross-session-message
from="uds:/tmp/cc-socks/<pid>.sock" from-name="<session name>" …>`. `from` is
the transport (reply) address. The sender's session name is `from-name`. The
SendMessage tool's own description shows only `from`, so a doc that matches a
sender by name (the FINISH intro's `finish:` clearance) must name `from-name`.
Checked against real transcripts on 2026-10-05, after #157's rework briefly
switched to `from` on the tool description's word.

## Bash scripts: macOS `/bin/bash` 3.2

The plugins' scripts run as `bash <script>`, so they get whichever `bash` the
caller's `PATH` finds first, and a minimal one (a launchd job's, say) finds
macOS's `/bin/bash` 3.2. Write them for 3.2: no associative arrays
(`declare -A`), and no `"${arr[@]}"` on an array that can be empty under
`set -u`, which 3.2 calls unbound. Group with `sort` and `awk`, and
accumulate in newline-separated strings, as `owner-approval.sh` does. Run a
script's tests under it before pushing, with a `PATH` of `/bin:/usr/bin`
plus a directory holding only the tools the test needs (jq, say). Found
while writing `owner-approval.sh` (#341).

The scripts' jq filters default missing fields with `// ""`, but `//` treats
`false` as missing too, so `.draft // ""` prints an empty string for a PR
that isn't a draft. Print a boolean field bare (`\(.draft)`, which prints
`false`, `true` or `null`) and compare against the string. Found in the same
place, by the tests.

3.2 also brace-expands a double-quoted `{a, b}` inside a `$(…)` that is
itself in double quotes, across the whole word: `arr+=("$(f "{\"a\": 1,
\"b\": 2}")")` runs `f` once per comma-separated part, so `arr` gains two
entries, `"a": 1` and ` "b": 2`, where bash 5 runs it once on the whole
object. Build JSON for such a call with `jq -n --arg`, or write it in single
quotes, which 3.2 leaves alone. Found while writing #353's tests, which
passed under bash 5 and failed under 3.2.

3.2 also ends a `$(…)` at the closing paren of a `case` pattern inside it:
`y=$(case $x in *b*) echo yes ;; esac)` is a syntax error, and the same
inside double quotes yields the rest of the text as a string. Write the
pattern with its optional opening paren, `(*b*)`, which 3.2 parses, or match
outside the substitution and keep only the result in it, or move the `case`
into a function and call that (`test-local-review.sh`, #379). Found while
writing #358's tests; `test-gh-verified.sh` still fails under 3.2 for this
reason.

The other way round, Linux's `ps` cuts a piped `ps -o command=` at 80
columns, and macOS's doesn't: a match on the end of a command line (a
handle after a long checkout path) passes every macOS run and fails in
CI's ubuntu job. Ask for the whole line with `ps -ww -o command=`, which
both accept. Found by #392's CI on `agy-runner.sh`'s `holder_live`.

## Prompts built from outside text: an at sign attaches a file

Claude Code attaches the file that an at sign followed by a path names to the
prompt that mentions it, with no tool call and no permission prompt. It does so
for the prompt of a `claude --bg --resume`, whether the path is absolute or
relative to the session's directory, and for a headless `claude -p` prompt read
from stdin, even from `/` under `--safe-mode` with no tools. Only an at sign at
the start of a line or after whitespace does it, before a plain path, one that
starts `./` or `~/`, or a double-quoted one. One that follows `(`, `>`, `*`,
`:`, `=`, a letter or a quotation mark attaches nothing, and neither does the
fullwidth form (U+FF20). So a prompt that carries text from GitHub, or from
anyone but the user, never carries its at signs as written, or a comment that
names a secret's file puts the secret in a session's transcript. pr-notifier's
`lib/wake.jq` makes every at sign of a quote fullwidth. This file shows no
example on purpose: it is imported into every session's instructions, and an
import is written the same way. Tested on Claude Code 2.1.332 with harmless
files (#353).

## Names from text in commands: `scripts/branch-name.sh` and `commit-id.sh`

Before putting fetched text into a command or editing the validators, read
[Command inputs](docs/command-inputs.md). Prefer API fields, verify the
record's author and use START Step 2's `branch-name.sh`, `commit-id.sh` or
`text-value.sh` as applicable. Pass values on quoted heredocs. For multiline
outside text use stdin with a fresh delimiter suffix. Never interpolate it
into a command or capture that heredoc with command substitution.

## Whose text picks a base: `scripts/trusted-author.sh`

Before choosing a base from issue or dependency text, read
[Command inputs](docs/command-inputs.md). Require a trusted issue author,
every editor and the dependency PR opener. Use the body returned by
`trusted-author.sh` and fail closed if the edit history is unavailable.

## Waits on a PR: `scripts/pr-wait.sh`, parked or in-turn

Before adding or changing a PR wait, read [PR waits](docs/pr-waits.md).
Park through `pr-subscription.sh wait` where available, falling back to
`pr-wait.sh`. Never write a polling loop. Mirror changes to `pr-wait.sh`,
`gh-rest-list.sh` or `owner-check.sh` in pr-notifier and bump it in the same PR.

## Local reviews: `scripts/local-review.sh`

Before editing `local-review.sh` or its sandbox, read [Local reviews](docs/local-review.md)
and the [Antigravity install checks](docs/antigravity.md). Sandbox flags alone
leave other tools available. Never pass Codex `--trust`. Local findings follow
self-review rules and the profile's completion gate still applies.

## Plugin commands and skills: one name each

A plugin's `commands/<name>.md` and `skills/<name>/SKILL.md` both register as
`<plugin>:<name>`, so a command and a skill with the same name collide. The
session's skill list then shows one entry with the command's description, and
invoking it, typed or through the Skill tool, loads the skill's body. The
skill's trigger description is hidden and the command's body never loads.
So give every command and skill in a plugin its own name. And make whatever
users type bare a skill: a bare `/<name>` resolves only to a skill, while a
plugin command answers only to `/<plugin>:<name>` (an interactive session
says `Unknown command: /<name>`). A mod's registered command is bare too
and needs its own name. Before adding, renaming or verifying a registration,
read [Plugin registrations](docs/plugin-commands.md). Test the bare name
itself in isolation. The skill list shows only qualified plugin skill names.

## SKILL.md size — when to split phases into their own files

Before growing or splitting a ticket-workflow phase or editing a trigger, read
[the size and split criteria](plugins/ticket-workflow/skills/ticket-workflow/skill-size.md).
Keep phases together until a split criterion fires, then leave an explicit
read-now instruction in the index. Check the parsed frontmatter description
after every edit and keep it within 1024 characters.

## Releasing (version bumps)

Installs are **version-gated**: `/plugin marketplace update` only pulls a plugin's new
files when its `version` in `plugins/<name>/.claude-plugin/plugin.json` has increased.
So **any PR that changes a plugin's behavior must bump that plugin's `version` in the
same PR** (semver: patch for fixes, minor for features) — otherwise the change lands on
`main` but never reaches installs, and `/plugin` reports the plugin is "already at the
latest version." `marketplace.json` carries no version; each plugin's own `plugin.json`
is the source of truth. CI enforces this: the `plugin versions` check
(`.github/workflows/plugin-versions.yml`) fails any PR whose touched plugin isn't at a
strictly greater version than the PR's base branch (normally `main`; for a stacked PR,
its parent's branch). It judges a PR by its own change against its base as the base is
now. In CI it reads GitHub's merge ref against that merge's first parent, the base tip
the merge was built on, never the event payload's base sha, which on a stacked PR can be
an older merge base, so a parent's newer commits in another plugin read as the PR's
(#436). A plugin only the base moved on isn't the PR's to bump, while a stacked PR still
has to go above its parent's current version. A file moved from one plugin into another
counts against both. Before pushing, run it as `python3 .github/scripts/check-plugin-versions
origin/<base branch> HEAD`, which merges the branch into its base in memory and judges the
result as CI judges GitHub's merge, so the two agree wherever CI can run. Its tests:
`bash .github/scripts/test-check-plugin-versions.sh`. The check runs only when a PR's head
moves (opened, pushed, reopened), so a green result can go stale when the base moves under
it. That can't reach `main` only because `main`'s ruleset requires the check with the strict
up-to-date policy, and bringing a branch up to date is a push that re-runs it. Turn that
policy off and a stale green could land a plugin change with no bump.

**External plugins.** A marketplace entry can source its plugin from another repo instead
of `./plugins/`. Today that's `provenance`: a `github` source for `maguerrieri/provenance`
pinned to a release, with `ref` naming its tag and `sha` its full commit. Installs use the
`sha` whenever it's set, even if `ref` disagrees (verified on Claude Code 2.1.282). Tags are
mutable, so the `sha` keeps a force-moved tag from changing what installs without a
reviewed PR here, and `ref` is the readable label. The plugin's version lives only in that
repo's `plugin.json`. The entry deliberately carries no `version`, since `claude plugin
validate` warns when an entry's version differs from its `plugin.json`.

Installs are version-gated the same way, so the release step is: the other repo's release
bumps its version and tags `v<version>`, then a PR here moves the entry's `ref` and `sha`
together to the new tag and its commit. A pin moved to a commit whose version didn't rise
never reaches installs: `claude plugin update` reports the plugin already at the latest
version and keeps the old commit (verified on Claude Code 2.1.282). The `plugin versions`
check gates this too. For each entry whose source the PR changes (added, re-pinned, repointed to
another directory, or moved between `./plugins/` and another repo), it reads the version
the entry installs on each side, fetching a `github` pin's `plugin.json` (the `sha`, else
the `ref`), and applies the same rule. A head pin whose tag `ref` doesn't point at its
`sha` fails, so the two can't drift apart; a re-pin that still installs the same commit passes
without a bump; a base pin it can't fetch is noted and head is checked alone; other source
types get a `skip` line. A head `marketplace.json` the check can't read, or an entry
without a name and source, fails too, since CI doesn't run `claude plugin validate`.
The head is the merge, which carries the base's file when the PR leaves it alone, so a
base with such a problem (a stacked parent mid-work, say) fails every PR on it until it's
fixed.
`provenance` isn't a `defaults` dependency (neither are `gm` and `pr-notifier`).
