# claude-toolbox

Portable coding-agent conventions and Claude Code workflows, packaged as a
[Claude-compatible plugin marketplace](https://code.claude.com/docs/en/plugin-marketplaces).
One repo, declared per-project: interactive local sessions install it on the
trust prompt, and a committed SessionStart hook installs it in cloud sessions
(see [Usage](#usage)).

For Claude Code, Codex and Antigravity, see [workflow skill setup and isolated
checks](docs/portable-skills.md). The available operations depend on the host.

## Plugins

- **defaults** — meta-plugin with no content of its own; its `dependencies`
  list pulls in every plugin below except `gm`, `provenance` and
  `pr-notifier`. Install this one to get the default set. New default plugins
  added to this repo should also be added to its dependencies.
- **conventions** — cross-repo development conventions: commit-message and
  PR-title formats, and a portable repository-instruction policy built around a canonical root
  `AGENTS.md`, with a pure `CLAUDE.md` import shim as an optional fallback.
- **spawn** — generic background-session fan-out: the `spawn` skill, typed as
  `/spawn <task>`, for firing off one or more independent `claude --bg`
  sessions and handing back without blocking. A unit can run on Antigravity
  instead, launched through the `pr-notifier`'s runner.
- **generate** — diverse bulk ideation: the `generate` skill, typed as
  `/generate <type>`. Runs a judgment-OFF morphological-analysis loop (frame →
  diversity-prompted parallel passes → axis-tag → cluster) that fights LLM
  mode-collapse, with the decision handoff behind a pluggable **Promotion
  adapter** (`inline` / `github-issue` / `adr`, or point it at your own).
- **ticket-workflow** — end-to-end issue workflow: the `ticket-workflow` skill
  plus `/make-ticket`, `/start-ticket`, `/finish-ticket`, `/spawn-tickets`,
  `/start-epic`, and `/spawn-epic`. Files an issue from conversation context and
  takes it from open to a reviewed PR and on to merged, with a pluggable
  **tracker** (GitHub Issues or Jira) and **profile**. Builds on `spawn` for its
  parallel fan-out. In a repo that sets a tracker, a plain "fix this bug" or "add
  this feature" with no issue named also triggers it: it files the issue, then
  starts it (a pinned planner spawns it instead). New work that overlaps an
  open PR, by building on it or touching its files or plugin version, is
  stacked on it rather than held back, so each area's open PRs form one line
  of stacked PRs, registered as a GitHub stack where `gh stack` is installed.
  The sessions it launches run
  on Claude Code's default model unless a `Session model: <model>` line sets one
  for every launch, or `Session model (implementer): <model>` /
  `Session model (epic-coordinator): <model>` for one role, which always wins
  over a plain line. A line goes in your project memory, the repo's `AGENTS.md`,
  or your global `CLAUDE.md` (`~/.claude/CLAUDE.md` by default) for a default across every repo; between
  two lines of the same kind, the first of those places wins. A resumed session keeps the model
  it was launched with. A `Session harness (implementer): antigravity` line, in the same
  places, launches implementers on Antigravity instead, through the `pr-notifier`'s runner;
  with no such line every session runs on Claude Code. Where `pr-notifier` is
  installed, a local background session subscribes its PR when it hands back,
  so the owner's and review bots' activity on it, and its merge, wake that
  session again (the owner's only from an account other than the sessions'
  own); FINISH unsubscribes it. Where the sessions post as an account other
  than the owner's, the owner's approving review of such a PR's head is an
  instruction to merge it: its session lands it through FINISH's gate, unless
  the review or the owner says to hold, and a PR stacked on another waits for
  its parent (not in cloud sessions). After each push such a session (a
  terminal one too) also hands its CI and review waits to the notifier and ends
  its turn, woken with the outcome, and waits in-turn only where the notifier
  can't hold the wait. An implementer launched on another harness (Antigravity,
  Codex) follows the plugin's `foreign-implementer` skill instead: the same
  START, with its pings sent to its spawner through the pr-notifier and no
  merge. The plugin's folder is also a native Antigravity plugin
  (`agy plugin install plugins/ticket-workflow`), whose hooks re-inject an
  Antigravity implementer's charter and run the same spawn guard as for a
  Claude Code one; on Codex the hooks stay untrusted, so its guards stay
  prose.
  Inside a Claude Project it switches to a Projects mode that leaves branch creation,
  PR watching and fan-out to the Projects harness: the spawning commands start
  project threads instead of background sessions, each thread keeps to one issue
  and one PR (follow-ups and new asks outside the issue become new issues with
  their own threads; only an ask plainly part of the same change rescopes the
  issue instead; a thread started on an untracked ask files its issue and takes it
  on), an issue's thread starts on a branch named after the issue
  (`claude/<n>-<slug>`, plus the harness's suffix), and `/role` does nothing.
- **pr-notifier** — a local program that wakes the background session
  that owns a PR when the repo's owner or a configured review bot (Copilot, Codex)
  acts on it, or when it merges or closes, even after that session handed back
  and was stopped. Sessions subscribe through its stable path,
  `~/.local/bin/pr-notifier`; it reads every subscribed PR's summary in one GraphQL
  query, polls the account's GitHub notifications and
  sweeps each subscribed PR, filters on the PR's timeline (a stranger's comment
  wakes nothing), and delivers a fixed wake prompt of URLs and checked details (quoting
  the owner's own text is an experimental setting, off by default: #444): in place to a live session, by a one-shot Haiku relay's message, or by resuming a stopped one. A background session that a usage limit cuts off is also woken once that limit resets, a few per account at a time: the plugin's `StopFailure` hook signs it up. A session can also hand it a wait on its PR's CI, review or mergeability and end its turn: the notifier reads the wait with the same script an in-turn wait uses, and wakes the session with the outcome, a timeout, or a GitHub outage its retries couldn't outlast. For a Claude Code spawner it also runs an Antigravity implementer's turns, detached, wakes the spawner as each one ends, and carries the child's pings up and the spawner's lines down as local messages. A launchd job runs it every 15 seconds; installing that job is a checklist,
  [its INSTALL.md](plugins/pr-notifier/INSTALL.md), around `scripts/install.sh`, and
  its *Antigravity children* section lists what Antigravity implementers need on top. See
  [its README](plugins/pr-notifier/README.md).
- **ledger** — a per-session record of the decisions the owner made and what
  the session needs from them (a review, a merge, a permission prompt, a
  credential), each with a one-line why (the history and goal of the work)
  and the exact step that unblocks it: the `ledger:record` skill (the rules for
  recording) plus `/ledger` (show the ledger, or resolve a need).
  While the session has an open need, a band above the prompt shows how many
  and the newest; Show (or `/ledger-band`) expands it in place into each one,
  with its why and a Resolve button (which also tells the session, in a turn
  of its own, so one waiting on that need carries on), Less (or `/ledger-band` again) folds it,
  and Hide quiets it until a need it didn't show opens. A plugin can't bind a key,
  so for one add a chord for the command to `~/.claude/keybindings.json`
  (`ctrl+x l` is free by default):
  `{ "bindings": [{ "context": "Chat", "bindings": { "ctrl+x l": "command:ledger-band" } }] }`.
  `ticket-workflow`'s sessions record into it and start their "status?"
  answers from it. Local sessions only: the ledgers are files under
  `~/.claude/session-ledger/`. The band shows this session's ledger alone; a
  glanceable view across every session's ledger is #316.
- **yaml** — YAML editing guardrails: the `yaml` skill. Fires on the *surfaces*
  (frontmatter in SKILL.md / command / agent .md files, GitHub Actions workflows,
  docker-compose, k8s manifests, CI configs) — even for prose-feeling edits —
  and carries one quoting decision rule, a mandatory parse/round-trip verify
  step, and a compact symptom→cause→fix gotcha table.
- **gm** — system-agnostic, persona-driven solo-RPG game master: the `gm` skill
  plus 8 `/gm:*` commands (`/gm:new-campaign`, `/gm:play`, `/gm:wrap`,
  `/gm:oracle`, `/gm:forge`, `/gm:checkpoint`, `/gm:rewind`, `/gm:backup`).
  Pluggable system adapters (generic / Ironsworn / Starforged), true dice,
  git-versioned saves that autosave every turn's dialogue, and a GM screen (a
  `gm:screen` subagent plus state sealed on disk) that keeps secrets out of the
  player's transcript.
- **provenance** — researcher and verifier agents plus the orchestration skill
  for [provenance](https://github.com/maguerrieri/provenance), a cited-research
  pipeline whose citations a machine checks and a person reviews. It lives in
  its own repo, and this marketplace pins it to a release. The skill
  drives the `provenance` CLI, which installs separately (see that repo's
  README).

## Usage

Per repo, in `.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "maguerrieri-toolbox": {
      "source": { "source": "github", "repo": "maguerrieri/claude-toolbox" }
    }
  },
  "enabledPlugins": {
    "defaults@maguerrieri-toolbox": true,
    "conventions@maguerrieri-toolbox": true,
    "generate@maguerrieri-toolbox": true,
    "ledger@maguerrieri-toolbox": true,
    "spawn@maguerrieri-toolbox": true,
    "ticket-workflow@maguerrieri-toolbox": true,
    "yaml@maguerrieri-toolbox": true
  }
}
```

List the dependencies out, not just `defaults`: the install that project
settings trigger on trust caches `defaults` but does not resolve its
`dependencies`, so on its own it ends up disabled (`dependency-unsatisfied`)
and nothing loads (verified on Claude Code 2.1.268). For an à la carte pick,
remove `defaults` and enable only the plugins you want, together with their
dependencies (`ticket-workflow` needs `spawn`, and records into `ledger`
where it's installed). Two surfaces get nothing from these settings on their own:
headless sessions (`claude -p`, the SDK) register the marketplace but install
nothing from `enabledPlugins`, and cloud sessions (Claude Code on the web) skip
repo-authored plugin settings entirely. Cloud sessions do run repo-declared
hooks, so add this `SessionStart` hook to the same `settings.json`; in cloud
sessions it reads the settings above and runs `claude plugin marketplace add`
/ `claude plugin install` for every enabled plugin from this marketplace or
the official one (an allowlist inside the script, so a settings-only change
can't point it at a new marketplace; it still installs anything those
marketplaces list, `provenance` from its own repo included), and locally it's
a no-op:

```json
"hooks": {
  "SessionStart": [
    { "matcher": "startup|resume", "hooks": [ { "type": "command", "command": "curl -fsSL https://raw.githubusercontent.com/maguerrieri/claude-toolbox/main/.claude/hooks/session-start.sh | bash" } ] }
  ]
}
```

Or copy `.claude/hooks/session-start.sh` from this repo and point the hook at
the copy, as this repo does for itself. Details in the repo's `AGENTS.md`.

Or user-wide: `claude plugin marketplace add maguerrieri/claude-toolbox && claude plugin install defaults@maguerrieri-toolbox`
— that path does resolve `defaults`' dependencies, so one install pulls in the
six default plugins (`gm`, `provenance` and `pr-notifier` aren't `defaults`
dependencies; install them separately).

### Independent reviews in ticket-workflow

For substantive changes the default profile asks the two other model
families to review the same pinned diff. A GPT implementer gets Claude
and Gemini where the project permits those providers and the host can
run them independently. Missing coverage appears in the review record.
Each model provider may receive source code, including deleted lines.
Authorize specific accounts and models in trusted project memory or the
landing branch's instructions, for example
`Review routes: [{"reviewer":"t3","provider":"work-seat","model":"claude-sonnet-5","allowed":true}]`.
Use the actual provider account ID. The owner can also authorize a route
directly for the task. Without authorization no code is sent. Local
Antigravity CLI reviews are advisory because its text output cannot
confirm the executed model. T3 can report which Gemini model ran.

Use `Local review: off` for no extra calls, `Local review: always` to
include trivial changes, or a fixed local list such as `Local review: codex,
agy`. Put the line in trusted project memory or the landing branch's
instructions. See [Local reviewer](plugins/ticket-workflow/skills/ticket-workflow/profiles/default.md#review_bot)
for permissions, model evidence, costs and re-review. These reviews
leave Copilot policy and merge requirements unchanged.

### Copilot review in ticket-workflow

The default profile answers unsolicited feedback and resolves threads. To also
request Copilot reviews and wait for a verdict on each head, put
`Copilot review: on` on its own line in the landing branch's root `AGENTS.md`.
Project memory takes precedence. Omit the line or use `Copilot review: off`
to skip requests, retries and waits. An inherited `REVIEW_BOT` uses this
setting. A profile that replaces that op controls its own review loop.

GitHub can still request reviews independently. For this repository, an admin
must separately remove only automatic Copilot review from
[ruleset 18090989](https://github.com/maguerrieri/claude-toolbox/settings/rules/18090989),
keeping deletion and force-push protections in place.

Org-specific playbooks (deploy processes, review-bot cycles, ticket rules)
deliberately do **not** live here — they stay in org work config; these
conventions are the portable layer underneath.
