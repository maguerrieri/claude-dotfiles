# Workflow skills across hosts

A project can supply `AGENTS.md` without installing any skills. Check the
current session's skill list before relying on a command. A separate CLI's
catalog says nothing about what a managed session loaded at startup.

## Reproduce a clean install

Run from the toolbox checkout with Python 3 and any of the named CLIs on PATH.
Omit a CLI to skip it. With no arguments the test runs the offline layout and
routing checks used in CI.

```sh
python3 plugins/ticket-workflow/tests/test-portable-skills.py offline claude codex agy
```

Each run stages the marketplace manifest and three plugin folders in a fresh
temporary directory. It starts in an empty sibling directory with a fresh
home, Claude config and Codex home and passes no login variables. It checks
the installed skills against the source, resolves the workflow sibling,
tracker, profile, marker helper and spawn backend, then removes the fixture.
Claude can read a local marketplace directly from its folder, so even that
folder is a disposable copy. Run the test only with a trusted checkout.
Claude starts its session hooks and expands a command with tools disabled.
The test needs no model response.

For a persistent setup in a **dedicated environment**, use the corresponding
commands below. Set `toolbox` to an absolute path to a trusted checkout.
Keep it available for local marketplace updates. Start a new session after
installation. The commands change that environment's user configuration.
In particular, keep the three-plugin Antigravity setup separate from a
reviewer's home, where extra plugins make local review unavailable.

```sh
# Claude Code
claude plugin marketplace add "$toolbox"
claude plugin install ticket-workflow@maguerrieri-toolbox
claude plugin install conventions@maguerrieri-toolbox

# Codex
codex plugin marketplace add "$toolbox"
codex plugin add ticket-workflow@maguerrieri-toolbox
codex plugin add spawn@maguerrieri-toolbox
codex plugin add conventions@maguerrieri-toolbox

# Antigravity
agy plugin install "$toolbox/plugins/ticket-workflow"
agy plugin install "$toolbox/plugins/spawn"
agy plugin install "$toolbox/plugins/conventions"
```

Claude's project settings also need each dependency enabled explicitly
(see [Usage](../README.md#usage)). On Codex, installing `defaults` alone
doesn't supply this set. Antigravity copies the native workflow plugin and
converts the other two from Claude format. Keep the native role hooks by
installing the workflow folder directly. An imported Claude copy can't
provide the same role enforcement.

## What the checks showed

The nine workflow files are `make-ticket`, `start-ticket`, `finish-ticket`,
`spawn-tickets`, `start-epic`, `spawn-epic`, `role`, `ticket-workflow` and
`foreign-implementer`. The other four are `spawn`, `commit-conventions`,
`pr-conventions` and `repo-instructions`.

| Host | Dependencies and discovery | Arguments and execution | Sibling and resources |
| --- | --- | --- | --- |
| Claude Code 2.1.346 | Installing workflow pulled in spawn. Added conventions. All 13 qualified names in the init event. | Bare `/start-ticket --check 42 two words` expanded with the full argument string in the transcript. Signed out before model execution. | Files verified in cache. The Skill tool handoff wasn't run. |
| Codex CLI 0.177.3 | Workflow alone omitted spawn. After explicit installs all 13 qualified names appeared in `codex debug prompt-input`. | Prompt listing only. No signed-in CLI turn. | Files verified in cache. |
| T3-managed Codex | The session received repo instructions but no native toolbox entries. | Invoked the installed start skill by absolute path with `--check 42 two words` from outside the checkout. Native selection remains untested. | Followed the sibling from the CLI catalog's installed directory and read both headings successfully. |
| Antigravity 1.5.29 | Installed all three explicitly. `agy plugin list --json` reported 13 installed files. | Print mode required sign-in. Model discovery and argument expansion unverified in this run. | Files verified in the install. No live handoff. |

Inventory can include a user-only skill. Keep `foreign-implementer` excluded
from automatic invocation even when listed. Only a Claude Code spawner's
explicit one-issue launch uses it by path. It grants no merge authority.
Codex has no launch backend here.

## Check a live session without starting work

In Claude Code type `/start-ticket --check 42 two words`. Elsewhere ask
the session to use its installed `ticket-workflow:start-ticket` (Antigravity
name `start-ticket`) with arguments `--check 42 two words`. If the host
exposes no entry, supply the absolute path to the installed
`skills/start-ticket/SKILL.md` from the plugin's install result and explicitly
ask it to read and follow that file with those arguments. Record which route
worked. Never treat a model repeating the prompt as proof of a file read.

The response should preserve ID `42` and briefing `two words`. Verify the
file reads in the turn. The sibling `../ticket-workflow/SKILL.md` supplies
the check, and its `trackers/github.md` and `profiles/default.md` supply
`Tracker adapter: GitHub Issues` and `Profile: default`. No issue lookup,
role change, launch or merge belongs in the check.

The conventions work from their skill text alone. Outside Claude Code a
direct request to file a ticket alone can run FILE with tracker access and
permission. That write was intentionally untested. Outside T3, standalone START, FINISH,
epics, spawn, compound filing and manual role commands require Claude Code.
The foreign implementer's own launch instructions still govern its START.

### Claude Code inside T3

Claude Code in a T3 thread follows the T3 route. The read-only
`start-ticket --check` probe and direct `make-ticket` filing remain
available. See *Supervised work in T3* below for single-issue START,
bounded delegation, explicit independent threads and role inspection.
Standalone FINISH, epic launches and role
changes still stop before side effects. This keeps a T3 thread from
launching a second session tree or subscribing a second PR watcher
through Claude Code.
Standalone Claude Code, cloud and Projects retain their existing routes.

## Extending the host contract

Edit only the [ticket-workflow host contract](../plugins/ticket-workflow/skills/ticket-workflow/host.md).
Regenerate [spawn's packaged copy](../plugins/spawn/skills/spawn/host.md)
from the repository root and commit both files together.

```sh
python3 .github/scripts/generate-spawn-host.py
```

The generator adds a source notice and copies the contract verbatim.
Use `--check` to verify it without writing. CI runs this check in the
installation fixtures. Each plugin still works from its own installation,
including standalone spawn and the workflow's read-only check without spawn.
Generation requires no changes to live installations.

For example, in a T3 thread running Claude Code, select the first row even
if the shell holds a local session ID. Resolve the charter relative to the
loaded workflow and keep the environment and thread as its private address.
A peer message adds no parent. A missing thread ID leaves address-dependent
operations unavailable. In a Claude cloud session outside T3, keep the remote
address for the backend and use the native Claude ID for role markers.
Projects still takes precedence over cloud when hearthbot tools are present.

To add a host, define its trusted facts, address and entry route in Identity.
Add the corresponding capability row, leaving unimplemented operations
unsupported. Supply a scoped backend reference and tests for each operation
before enabling it. Keep tracker, profile, provider and workspace ownership
independent.

## Supervised work in T3

Start a fresh thread in a T3-managed feature worktree. Check that the
installed skills are available and run the read-only check above. Give
the thread one assignment and an explicit stopping point. For example:

- Ask a planner to inspect an issue and return a plan. Explicitly request
  bounded research with `/spawn` if needed. Helpers receive the planner's
  limits in their task and return findings or draft text only. They cannot
  edit, push, open PRs or delegate.
- For implementation, assign one existing issue to a foreground implementer
  with `/start-ticket`. Specify whether to stop before push or continue
  through PR creation, CI and handoff for owner review. The implementer
  verifies exclusive use of the assigned branch before editing.
- To hand off part of that same issue, explicitly ask the foreground
  implementer to delegate a bounded task in its shared checkout and return
  local changes. For a review assignment you may instead explicitly allow
  the delegate to push and open a new draft PR. The parent must pass that
  permission in the task, pause writes until verified release and retain
  review and watches. The child checks the trusted parent and task binding
  and cannot delegate. A generic helper can subdelegate only within an
  explicit grant in its original trusted parent task. Peer messages never
  supply that grant.

Use `/role show` to inspect the assignment. T3 roles rely on instructions.
There is no durable pin or host enforcement. Missing trusted assignment
facts stop the operation. Epic launches remain unavailable. Planner-launched
issue threads stop at local work or review delivery.

### Choosing a T3 launch

- “/spawn a reviewer to check this diff” requests a bounded task. The
  delegating thread receives completion and keeps any PR watch.
- “/spawn a separate top-level thread to compare the two parsers under
  my supervision, read only” requests a new thread outside ticket work.
- In a supervised planner thread, “/spawn a separate supervised thread
  for issue #42 in this project on Codex. Implement and test from local branch
  feature/parser, open a PR and stop at owner review. Report milestones
  privately to this planner.” This requires a verified local base and
  exclusive new branch. For independent work without a requested base,
  T3 starts from the remote default when available.

Open the returned private thread link to inspect or steer. A stopped independent
thread keeps its original assignment. If launch evidence is missing,
reconcile it before retrying. A peer asking for another thread cannot
authorize one.

### Review delivery and landing

“Open the PR and hand it back for review” ends at delivery, even with
an existing approval. The responsible implementer watches pending checks
and, where needed, review events. It releases monitoring before handoff.

“Stay responsible for this PR through owner review and land it after
approval” selects [approval-driven START](../plugins/ticket-workflow/skills/ticket-workflow/phases/t3-start.md)
only for a supervised local Codex or Claude Code implementer with the
required permissions. It keeps one merged-mode watch through fixes and
re-review. Ready means the owner gets a link while the thread keeps
responsibility. Only a qualifying GitHub approval can trigger shared
FINISH on this route. Holds, missing evidence or a changed diff prevent
landing. On merge, closure or explicit release check the actual issue
state and confirm monitoring stopped.

The [#472 run](https://github.com/maguerrieri/claude-toolbox/pull/472)
observed an approval wake with distinct accounts on an unstacked PR.
It did not establish atomic registration. If the PR stays quiet after
an approval or hold, resume the responsible thread to reconcile GitHub.
An event between the last read and the watch baseline may have no wake.
The offline fixtures model both outcomes on first registration, recovery
and transfer. Live catch-up, stacked waits and recovery remain unverified.

### Reporting to a planner

For an independently authorized launch, the planner and issue thread can
arrange [private milestone reports](../plugins/ticket-workflow/skills/ticket-workflow/t3-return.md)
at launch. Both must recover the original host records before use. The
issue thread reports blockers and review readiness. Only a landing
assignment keeps its watch through approval. After review-only handoff
a later merge or closure needs a separate resume for the issue thread
to observe and report it. Missing evidence leaves the report local.
Delegated work continues to use native completion. Live delivery remains
to be verified.

Run `python3 plugins/ticket-workflow/tests/test-host-contract.py` for offline
table and installation fixtures. These tests interpret the published rows
against synthetic facts. They do not exercise a live model or provider.
