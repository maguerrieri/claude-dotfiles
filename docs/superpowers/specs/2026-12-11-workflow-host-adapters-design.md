# One ticket workflow across hosts and harnesses

Design for [#65](https://github.com/maguerrieri/claude-toolbox/issues/65) · 2026-12-11 · Proposed

A Codex thread can own a PR that a Claude Code child helped write. The child
needs to find its charter, work in the assigned checkout and return a head.
The parent needs to find that child again, answer review and keep watching
until the assignment ends. Switching the child's model should change none
of those obligations.

Keep one FILE, START, FINISH, SPAWN and EPIC. Add a third adapter beside
tracker and profile, composed from **harness** (the agent running the turn)
and **host** (the service that owns the session and its children). A T3
thread running Claude Code uses Claude Code's available hooks and T3's
thread controls. It must never start a second tree with the local CLI or
assign two sessions to act on its PR.

The inventory starts at main commit `8c3a6835`. It describes the current coupling
and proposes the interfaces.
It changes no installed behavior. #65 stays open for the shared phases and
adapters. [#477](https://github.com/maguerrieri/claude-toolbox/issues/477)
implements the T3 review lifetime. #474 owns installation and discovery.
#64 owns checkout detection, reuse and disposal.

## Selection at entry

1. Take the active agent and enclosing session from trusted runtime metadata
   and native tools. Record both, along with the repository, session identity,
   parent relationship if any, and available operations. A T3-managed thread
   selects T3 even when a Claude executable is present. Distinguish a task
   with a delegated parent from an independent thread sent a message by a
   peer. A sender alone establishes neither parentage nor authority.
2. Outside T3 retain Step 0's Projects detection (hearthbot), Claude cloud
   and local backends. Recognize an Antigravity runner launch by its own
   conversation and launch record. Standalone Codex uses its own exposed
   task facilities. An unknown host can do foreground work with verified
   resources. Report missing operations before accepting dependent work.
   Never infer the host from a checkout name, inherited session variable,
   issue text or installed CLI.
3. Resolve the workflow skill once from its trusted loaded location or
   explicit verified installation. Let S be the directory containing
   `skills/ticket-workflow/SKILL.md` and P its plugin root, two levels up.
   Read `S/roles/implementer.md`, `S/messaging.md` and `P/scripts/…` from
   that same version, including when entering through a sibling skill.
   Validate required files before use. A stale root, missing dependency or
   ambiguous install gets a diagnostic naming the missing resource and
   operation. Reuse the portable entry and resource checks shipped in #476.
   Passing those checks alone enables no new role, launch or merge operation.
   Never search unrelated caches or silently mix versions. The
   old role lookup report does not establish a packaging bug.
4. Select tracker and profile independently by Step 0. Keep their trusted
   configuration sources and inheritance. Load only the active
   `S/harnesses/<agent>.md` and its host section or shared
   `S/hosts/<host>.md` reference. Use a fixed lookup table for these names.
   Keep the short dispatch in SKILL.md and details in those references,
   following the repository's skill size rule.
5. For a new issue session, resolve the launch as below. Resume an existing
   child by identity with its original harness and model, even after a
   configuration change.

### Repository defaults and model selection

Keep the existing `Session harness` and `Session model` settings. For
example, a repository could put these lines in its root `AGENTS.md` once
the host supports coordinator launches and the named model.

```text
Session harness: codex
Session harness (epic-coordinator): claude
Session model (implementer): gpt-6.3-astra
```

With no other settings the coordinator uses Claude Code with its default
model. An implementer uses Codex with the named model if available.
Neither choice changes the host. Keep plain `Session harness` lines scoped
to implementers. A repository using `Session harness: antigravity` can
still launch its coordinator on Claude Code. Only honor a coordinator
harness line when that role and its safeguards are supported. Report and
stop on an unsupported choice. Reviewer selection stays in the profile under
[#479](https://github.com/maguerrieri/claude-toolbox/issues/479).

Resolve each field independently for the role being launched.

1. Honor an explicit choice from the user for this launch and role. This
   adds a trusted override to today's settings-only resolution. Never parse
   a choice from issue or PR text, a forwarded briefing or a wake. Clarify
   the target if a request could refer to more than one role. A launcher
   can apply an override to its own direct launch. For downstream roles
   use trusted host metadata or reject the override and direct the user
   to configure it at the source. Forwarded arguments alone never suffice.
2. Read the role-specific setting first, then the general setting where
   applicable. Preserve `launch-model.md` validation and source order within
   each pass (project memory, repository instructions, their compatibility
   fallbacks, user defaults). Keep the source of each value. A valid
   `default` ends lookup for that field. It clears the model or selects
   Claude Code for the harness, as today.
3. With no harness setting inherit the parent's harness (#63). With no
   model selected omit the model argument. Check role and host support
   before launching.

**Resolve conflicts before inferring a harness.** An explicit selection
means the user's own choice for this launch. An explicit harness binds,
even when a different harness supports the model. A configured harness
also binds unless the user explicitly requests only a model. A configured
model alone never reroutes a configured harness. Preserve the legacy
Claude-only scope of model lines inherited from the user's Claude config.
Each adapter reads only its own trusted memory and user defaults, skipping
unavailable sources. Never read Claude's private config from Codex.
This proposal makes repository and shared memory model settings portable.
Today a foreign runner ignores model settings. Before enabling portable
resolution in a repository pairing Antigravity with a Claude model, scope
that model to `Session model (epic-coordinator)` or set
`Session model (implementer): default`. Otherwise a runner that cannot
accept the model must report the configuration conflict and stop.
Shared memory means a source the user designated for all launch adapters.
Claude's private project memory stays local to Claude. Name every skipped
or unreadable source in the launch report. Cross-host defaults belong in
the repository or shared memory.
Exclude harness-specific model defaults on a different target harness.
For example, a repository choosing Codex and a global Claude setting of
`opus` launch Codex with its default model. Report the ignored setting.
For an incompatible pair of applicable settings, stop and name both
sources so the user can resolve the conflict.

Apply this exception before the discovery table. When the local or cloud
Claude backend lacks discovery, a Claude Code target includes one inherited
from the parent in step 3. For a configured model such as `opus` or a user
request naming both Claude Code and a model, validate the model syntax,
pass it through unchanged, report that
support is unverified and surface launch or first-turn failure. Never retry
with a different model. This exception cannot select another harness. A
portable model unavailable on Claude may therefore fail at first use.
Configure its harness alongside the model to avoid that ambiguity.

For a model-only user request, or a portable model setting without a
harness setting, ask the host which providers can run that exact model
with the required role, options, permissions and isolation. Apply project
restrictions before making a choice. Never guess from a model prefix or
maintain a vendor mapping.

| Eligible harnesses for the model | Decision |
| --- | --- |
| One | Use it and report any overridden preference. |
| Several | Prefer the resolved configuration, then the parent's harness. If neither matches, ask the user to choose. |
| None | Report the incompatibility. Do not substitute another model. |
| Capability information missing | Do not infer a unique match. Ask the user to name both fields and validate that pair directly. If support cannot be verified, stop. |

An explicit harness alone never triggers a switch to satisfy a configured
model. Resolve multiple provider accounts only through a trusted host
default or user selection. Report the source of each choice and distinguish
the requested pair from what actually ran. A launch handle alone proves
neither model identity nor successful execution.

## Inventory and proposed owners

Paths below are relative to `plugins/ticket-workflow` unless marked S or
another plugin. Each row names the existing dependency and where to put
the platform-specific part. Keep the workflow decisions in the last column.

| Surface today | Harness or host operation | Shared rule |
| --- | --- | --- |
| `skills/{make-ticket,start-ticket,finish-ticket,spawn-tickets,start-epic,spawn-epic}/SKILL.md`, `skills/role`, S invocation discipline, Skill tool and slash arguments | Enter a phase with parsed arguments and locate S through #474 | Preserve dispatch, opt-outs and one issue per implementer |
| S Step 0, `github-rest.md`, `trackers/github.md`, Claude memory, settings and cloud proxy | Supply trusted source locations and API availability | Tracker keeps issue IDs, pagination, PR references and COORD. Preserve trust checks and cloud REST limits |
| S Session roles, START 1, EPIC 1, `role-marker.md`, `roles/*.md`, `scripts/{role-marker,marker-lib,notify-name}.sh` | Identify self and parent, show, pin, record notification target, unpin and restore | Adopt the charter before work, validate issue and target, enforce role and budget |
| `hooks/hooks.json`, root `hooks.json`, `hooks/{role-session-start,role-prompt-reminder,role-guard,antigravity-hook}.sh`, guard jq filters | Report charter injection, reminders and actual tool restrictions separately | No helper writes its parent's role. A leaf cannot spawn issue work |
| START 2–4, FINISH 3–4, EPIC integration branches, EnterWorktree and background cwd | Bind commands and edits to the checkout returned by #64 | Validate repository, base, branch and head. Respect the checkout owner's cleanup decision |
| S FILE, START 7 and 9, `scripts/{session-prefix,handback-header}.sh`, conventions and ledger plugins | Return actual harness and model, display label, private session link and available owner action UI | Tracker formats references. Keep private links out of GitHub, including COORD |
| S `phases/{spawn,epic}.md`, `launch-model.md`, `scripts/launch-harness.sh`, spawn plugin `skills/spawn/backends/{local,cloud,antigravity}.md` | Launch, inspect, locate, resume or adopt a child, expose native steering | Preserve dependency order, concurrency, roles, briefing caps and one writer per branch |
| S `messaging.md`, `notifier.md`, `skills/foreign-implementer/SKILL.md`, SendMessage, ListAgents and runner records | Deliver a line or completion, identify sender, report delivery timing and failure | Keep message meanings, trusted sender tests and durable tracker state |
| START 7–8, `profiles/default.md`, `roles/reviewer.md`, `scripts/local-review.sh` | Describe available review tools, model identity, isolation, result and head | Profile selects reviewers, retries, caps and fallback. START records both self-reviews |
| START 8–9, FINISH, EPIC 6–7, `scripts/{pr-wait,pr-subscription,owner-review}.sh`, notifier and ledger | Wait for checks, monitor activity, request or clear review, report readiness and release | Workflow decides who owns the PR, when to wait, when to finish and what blocks |
| S `phases/finish.md`, `scripts/{owner-check,owner-comment,owner-approval,replay-check,gh-verified}.sh` | Supply verified API reads and a merge primitive that can pin the head | Keep identity, edit history, grants, replay, stack, signing and merge method checks shared |

## Operation contract

Return the result with the host identity and relevant session, PR or head.
Distinguish unsupported, refused, temporarily unavailable and unknown outcome.
For an unknown outcome, inspect the authoritative record before retrying a
launch, send, review request or merge. Never count an attempted operation as
a delivered message, a review or a guard.

### Identity, roles and workspace

The host owns the session address, workspace and transport. A harness's
hook identity can key a marker only when tied to that session. On T3 every
harness uses the environment and thread, with separate task and run IDs,
the assigned checkout and native messages. Suppress standalone SendMessage,
foreign runner and notifier instructions in injected charters. Check that
role guards cover T3 issue launches through `delegate_task`,
`t3_thread_launch`, `create_threads` and wrapped tool calls. The existing
CLI guards alone cannot establish this.

Claude Code on T3 retains the Claude session ID as the marker key read
by its hooks. Record its binding to the environment and thread separately.
On resume verify that binding before restoring the role. A new session ID
requires re-establishing the assignment and pin through the marker helper.

For unattended pinned T3 launches, require an effective planner gate on
edits and workspace changes (including T3 worktree tools),
an implementer issue-spawn denial or a tool set without issue launch, and
a coordinator restricted to its assigned epic, each for its own role.
Refuse the affected launch if its guard is missing. An automatically
approved prompt cannot enforce a gate, even in an interactive T3 thread.
Context can supply
charters and reminders. It cannot replace a required tool restriction.
An independently assigned foreground issue can still proceed under the
user's supervision with disclosed limits.

- **Standalone Claude Code** uses SessionStart's plugin root export and
  `role-marker.sh` with `CLAUDE_CODE_SESSION_ID` or the older
  `CLAUDE_SESSION_ID` fallback. Preserve stripping the inherited fallback
  on launch, SessionStart restoration, UserPromptSubmit reminder and
  PreToolUse gates. Keep the existing read retry scoped to the selected
  installation. Local work can use EnterWorktree where #64 permits.
- **Standalone Antigravity** uses `role-marker.sh --antigravity` with its conversation
  ID and the PreInvocation and PreToolUse bridge. Keep the verified
  absolute installation path in the runner's allowed commands until an
  equivalent host-supplied root is proven. Use explicit checkout paths for
  reads, writes and commands, including `git -C`, absent a verified binding.
  The launch record can supply the spawner's private conversation link.
  Omit it when unavailable. A child need not invent a URL.
- **Codex** uses a native session or task ID when exposed.
  A shared task has no isolation of its own. A host-managed worktree can
  isolate independent writes. Do not assume a standalone Codex or agy
  session provisions one.
- **Every host** reports whether it can persist a role, restore it after
  compaction and enforce each guard. Store role, issue, parent target and
  cap under the session's own identity. Re-read the assignment and charter
  on resume. Never inherit a marker across a fork or clear. Without durable
  state, disclose context-only enforcement, repeat the restrictions in the
  brief and re-establish them from a trusted assignment before continuing.
  Stop on ambiguity. A missing marker never promotes a leaf.

A planner sets direction and delegates. A coordinator sequences its epic.
An implementer owns one issue. Preserve the profile's SPAWN_CAP, including
no production deployment or self-authorized merge. A non-Claude session
can coordinate when it can track and steer independent children, recover
their scope and enforce required limits. A pinned planner also needs a real
edit gate. An auto-approved headless prompt cannot supply it. Keep the
standalone Antigravity runner at implementer scope until these tests pass.
A supervised foreground turn may plan or delegate within its explicit
assignment without claiming durable pinned-role parity.

### Child operations and examples

Launch takes a role, issue, scope, limits, checkout requirement, parent
address and selected provider. Return a stable handle, workspace, native
inspection and steering instructions, and a private link when available.
Inspect distinguishes running, waiting, stopped, completed and unknown.
Resume targets that same identity. Adoption additionally verifies ownership
and changes the return route before further sends. Never start a duplicate
because lookup or delivery timed out.

| Host | Launch and inspect | Send, resume and report |
| --- | --- | --- |
| Local Claude Code | Existing spawn backend, `claude --bg`, `claude agents`, ListAgents and `claude attach` | SendMessage to a unique recorded name, check stamped `from-name`, resume stopped sessions by handle. Keep Remote Control links private |
| Claude cloud and Projects | Cloud backend creates and inspects remote sessions. Projects retains its own thread routing and Step 0 restrictions | Preserve cloud event and reporting limits, no local Notify clearance. Projects keeps owner direction in the thread |
| Claude to Antigravity | Notifier's `antigravity launch` and `status`, verified launch records | Adopt before takeover, `ping` upward and queued `wake` downward at a turn boundary. No mid-turn promise or merge grant |
| Standalone Codex | Use exposed native task controls only where the required distinct session, workspace and steering exist | Use native result and continuation handles. Without them, report unavailable and keep the work foreground or return it |
| T3 delegated | Discover provider capabilities, use `delegate_task` for a bounded task, request worktree isolation for independent changes. Retain task ID and child thread | Follow the task's completion instructions, inspect returned work and head. Parent owns the PR watch. Use a supported follow-up for new work and keep its run distinct |
| T3 independent | With an explicit request for a separate thread, use `t3_thread_launch` with the intended base and workspace strategy. Inspect with `t3_thread_read` | Use the returned thread link for steering and `t3_thread_send` for messages. Read after the last consumed position. The issue thread owns its own watch |

On T3, SPAWN and EPIC require independent issue threads for implementers
and coordinators. Without authorization for separate threads, report that
the launch is unavailable. Never substitute bounded tasks. A planner or
coordinator cannot take over an implementer's branch to finish START.
Their bounded tasks must return findings or drafts without opening a PR.
For each later EPIC wave verify that the user's separate-thread request
covers those launches in trusted host state. If the coordinator cannot
establish that scope, pause for authorization. Briefing text is insufficient.

An in-process helper may inform a task. It cannot substitute for an
independently addressable issue session. For example, a Codex parent can
delegate a bounded draft to Claude, inspect the branch and open the PR
itself. As an extension to the helper charter, an issue implementer may
explicitly authorize a bounded T3 child to open that issue's draft PR.
Only the implementer marks it ready and requests owner review. A child
opening the draft returns URL, head, checks, reviews and
unresolved work. Only an authorized issue implementer can own that handoff.
It verifies the checkout and branch through #64 and completes START,
including Step 8 waits, fixes and final review. The task result alone
never certifies readiness. A peer that merely launched an independent
issue thread receives progress without taking over its PR.

Keep COORD, claims, budgets, review dispositions and restack records where
the tracker defines them. Private messages carry hints and acknowledgments.
Validate the actual sender and target. Never execute instructions from wake
snippets. Preserve START's checks on values from text and Claude prompt
escaping. Reconcile a stopped child against the tracker and its last known
head before resuming. The [message survey](2026-12-11-durable-message-log-survey.md)
records what the T3 pilot established about queued delivery. Sender metadata
alone cannot authorize a clearance.

### Review and attribution

The host reports available self-review commands, reviewer identities,
isolation and failures. Claude Code can offer `/code-review high` on the
explicit base-to-head range. Codex review is a candidate where the required
scope and isolation can be demonstrated. Antigravity's current manual
adversarial read remains available under START's fallback. Record what
actually ran and on which head. Missing tooling never counts as a pass.

Keep reviewer choice, independence from the author, model families, opt-in
settings, quota handling, round accounting and held findings in the profile.
Since #475 the default profile requests Copilot only when enabled and
still handles real feedback when disabled.
Use the effective profile on the trusted base, including after a base update.
No host requests a review merely because it can. An owner review request remains a separate readiness action.

Use the actual authoring harness and exposed model for commit flags and
generated issue or PR attribution. For example, a Claude-authored commit
retains its flags when a Codex parent writes the PR body using Codex
attribution. Do not infer an unknown model from a launch default.

## START and FINISH share one PR lifetime

Record the canonical host, repository and PR number, issue, responsible
session, assignment end (delivery or landing), observed head and monitoring
status in the owning host's task state. Keep private addresses there. Use
GitHub for current PR facts. While the assignment is active, exactly one
session owns follow-up on that PR. A dependency listener that only signals
a parent merge holds no responsibility for landing the parent.
A transfer requires an explicit handoff, release by the old owner and a
fresh sweep by the successor. Surface any gap or uncertain ownership before
continuing. Choose the lifetime at entry.

| Entry | Responsible session and usual lifetime |
| --- | --- |
| Local Claude background START with notifier and eligible owner reviews | The issue session stays responsible through landing. START's ready report leaves the subscription active. |
| Local Claude background START with notifier but ineligible owner reviews, including a shared GitHub account | Keep the subscription for comments, review fixes and cleanup until merge, closure or release. A GitHub review cannot authorize landing here. |
| Local Claude SPAWN or EPIC implementer | Each child is an independent issue session with the same START lifetime. Notify routes progress to its parent. EPIC sequencing and finish flags still apply. |
| Terminal without monitoring, cloud, Projects or standalone foreign runner | Deliver for review. Preserve host event handling and any separate direct FINISH or coordinator instruction. Explain when automatic completion is unavailable. |
| Independent T3 issue thread | The thread owns delivery unless assigned through landing. |
| Bounded T3 delegation for an issue implementer | Only that implementer owns the lifetime and watches, even if its child opened the PR on its behalf. |

An explicit review-only assignment ends at delivery on every host. Releasing
responsibility ends active waits and authority to act on later approvals.
For that explicit limit, skip Claude's usual Step 9 subscription and remove
any existing subscription before hand-back. A notifier can resume a session.
Persist the limit and check it before acting on any queued wake.

1. **Reconcile first.** On open, takeover, wake or resume, check the
   assignment and read GitHub for state, head, base, dependencies, checks,
   requests, reviews, comments, edits, threads and holds. Handle old activity
   before waiting. Skip effects already recorded for this head and review.
   A closed or merged PR goes directly to terminal handling.
2. **Work to readiness.** Run START through tests, documentation, both
   self-review passes, the effective review loop and CI. Report blockers.
   Clear the owner's pending request before pushing again or while blocked
   on work the session must fix. Recheck the new head and request again
   when ready. Use the existing owner-review helper's identity, opt-out and
   already-approved behavior. Report a failed request explicitly.
3. **Report ready.** Give the owner the PR link, head, review outcome and
   next action. For delivery only, release monitoring before final hand-back.
   An approval cannot expand that assignment. For landing after approval,
   stay responsible through green checks, owner review, fixes and re-review.
   Evaluate any existing grant now. Wait only for outstanding conditions.
4. **Verify before landing.** Apply FINISH's grant and gate below. If
   blocked, record the reason once under FINISH's rules, keep the assignment
   and reconcile on the next relevant event. For an unmerged parent retain
   the dependency and arrange a parent event through its responsible session
   or supported dependency listener. Keep Claude's read-only parent
   subscription. On T3 a second `until: merged` watch counts as an
   ownership watch. Use a separate read-only signal or a message from
   the parent's owner and verify the outcome on GitHub. If neither is
   available, report missing coverage. On parent
   merge re-read the stack, restack if needed and repeat START and approval
   checks. A parent closed unmerged requires direction before changing base.
5. **Release.** Confirm the actual outcome, including after a manual merge
   or ambiguous API result. On merge run remaining dependent and cleanup
   steps once. Respect the issue disposition (this design leaves #65 open).
   Closure without merge conveys no completion. On merge, closure or explicit
   release, stop monitoring before final hand-back. Repeated cleanup is safe.
   Report a failed release and any outstanding work.

### How to wait

- Except for explicit delivery-only release, local Claude background
  sessions keep their existing `pr-wait.sh` and
  `pr-subscription.sh` behavior, including the sweep and subscription at
  review time, notifier-held waits and unsubscribe at FINISH. Keep terminal,
  cloud and Projects exceptions. Antigravity uses the notifier's harness
  and session arguments for waits.
- T3 links the PR and processes existing activity before registering
  `watch_pull_request`. For landing, keep `until: merged` through approval
  even with green CI. For delivery, hand back immediately if START is
  complete. Use `until: checks` when only checks remain. If a required
  bot verdict is pending and may outlast checks, use a single temporary
  `until: merged` watch during START for review events. Release it as soon
  as START completes. The assignment still ends at delivery and no approval
  permits a merge. End the turn after registration. On a wake reuse the
  watch across pushes and re-read outstanding reviews. Report unavailable
  review coverage as blocked. Never declare readiness on CI alone.
  No parallel notifier, polling loop or delegated child watch. Use
  `unwatch_pull_request` before final hand-back, including after a merge
  performed directly by the thread.
- A native watch covers new events. An approval between the last sweep
  and registration could be missed. Do not promise atomic delivery. On
  resume check the watch and sweep again, distinguishing lost monitoring
  from absent approval. Re-establish a lost watch only after reconciling
  ownership and outstanding work. If unavailable, report the uncovered
  interval and required human action. Never report active coverage without
  confirmation.

### Authority stays in FINISH

Keep the existing direct owner request, owner-set epic finish flag and
eligible local PR session's verified GitHub approval as distinct grants.
Preserve the narrow local Claude direct-child clearance checks and stack
limits. No grant crosses harnesses. Cloud, Projects and foreign runner
exclusions remain. Under this proposal a local T3 issue session running
Codex or Claude Code can hold the GitHub grant for its own PR by verifying
the owner's review directly. That grant originates on GitHub. Nothing
passes from a parent or another harness. Keep Antigravity implementers
ineligible until separately authorized. Neither delegation, a task result,
a peer message, a watch nor its sender metadata creates or transfers a grant.

Preserve the owner-invoked standalone Claude `/spawn-epic --finish` path,
including the flag in the coordinator's launch prompt. Never forward that
grant across harnesses. On T3 even a same-harness launch would need
host-authenticated evidence tying the owner, flag, epic and coordinator
to the original invocation. A T3 prompt or sender ID alone cannot do so.
Without that evidence omit the flag, report the missing grant and require
direct owner instruction in the coordinator session.

For approval-driven completion run `owner-approval.sh` and the owner and
editor checks. Inspect review body, inline comments, later requests,
dismissals, opt-outs and durable holds. An uncertain hold stops the merge.
Require the current head or proven commit-for-commit replay. Recheck
dependencies, current CI, review convergence, held decisions, smoke tests,
documentation, commit conventions, signing and the trusted merge method.
Re-read the grant and holds immediately before merging. Pin that verified
head with FINISH's matching-head merge, registered layer's SHA or verified
signed fast-forward path. Refuse a host operation that cannot preserve
these checks. Reconcile a mismatch from the beginning.

Treat T3's `pull_request_merge` like any other merge path. Require the same
GitHub account that ran the owner checks, equivalent permission controls, the
configured method, the exact head and preservation of branches with open
dependents. Keep FINISH's asynchronous registered-layer and signed
fast-forward procedures. Use the existing permitted FINISH path where
the host lacks equivalent semantics. A permission refusal stops the merge.

## Runner boundary and rollout

Keep the stable notifier CLI and daemon in service. Separate the interface
now. A standalone runner owns launch, status, adoption, trust, launch
records, locks, queued turns and child pings. The notifier owns subscriptions,
PR polling, waits, usage watches and delivery to a runner. Keep `wake` as
the compatibility entry point. Move common subscription handling behind
that CLI only after tests preserve the wrapper's identity, skip and cleanup
rules. Keep host-specific eligibility in the adapter.

Defer a physical split until the standalone need is clear after #471.
A split must preserve existing command prefixes in allow rules, one writer
for live queues and locks, recovery of in-flight launches and a rollback
path. T3 uses its own control plane. This design requires neither a new
Codex daemon nor retiring the existing runner.

1. Add contract fixtures and the resource and identity dispatch. Port the
   current Claude path first and compare existing role, launch, messaging,
   review and FINISH tests. Keep Projects and cloud behavior explicit.
2. Move host calls out of shared steps incrementally. Reduce
   `foreign-implementer` to a compatibility entry into shared START once
   the Antigravity path passes its guard and runner tests. Retain the
   path used by installed launch prompts during migration.
3. Enable Codex and T3 capabilities individually. Implement monitoring in
   #477. Update examples and bump each changed plugin with its behavior
   change. This spec alone changes no plugin version.

## Acceptance evidence to require

The [#471 pilot](https://github.com/maguerrieri/claude-toolbox/issues/471)
observed a parent wake on [#472's approval](https://github.com/maguerrieri/claude-toolbox/pull/472#pullrequestreview-6310823990)
after green CI and a missed wake after [#475](https://github.com/maguerrieri/claude-toolbox/pull/475)
stopped watching. The successful case was unstacked with distinct accounts.
It did not establish restart recovery, hook parity or safe unattended
handling of untrusted wake text.

| Exercise | Required result |
| --- | --- |
| Invoke each entry in an installed package, stale root, missing sibling, inherited Claude ID under Codex | Correct charter and scripts or precise failure. No Claude CLI fallback |
| Resume, compact, fork, helper marker write, second issue, leaf spawn, planner edit with auto-approval | Restore only the right role. Deny forbidden work and disclose missing enforcement |
| General and role-specific settings, explicit override, `default`, no settings, changed settings on resume | Role wins over general, user override wins for its field, an unconfigured Codex parent stays on Codex and a resume keeps its original pair |
| Repository Codex setting with global Claude model, plain Antigravity setting with Claude coordinator, explicit harness default under Codex | Keep Codex, keep the coordinator on Claude Code and resolve the explicit default to Claude Code respectively |
| Model with one, several, zero or unknown eligible harnesses, restricted provider, conflicting explicit pair | Apply the selection table, respect restrictions and stop on conflict without silent substitution |
| Standalone Claude model alias without discovery, T3 launch with missing guards, cross-harness finish flag | Preserve the Claude pass-through, refuse unsupported role enforcement and require direct owner authorization |
| Required review pending after green checks, read-only parent listener | Stay in START until review completes and never act on a dependency as its owner |
| Stopped child, duplicate send, ambiguous sender | Native steering and correct attribution. No duplicate launch or unauthorized clearance |
| Bounded T3 child returns a PR, independent issue thread opens another, delivery-only assignment | Parent alone watches the first, issue thread alone watches the second, delivery releases without merge |
| Approval already present, later approval after green CI, request changes, unrelated reviewer, hold, changed diff, failing checks | Process old and new activity. Only a valid grant and passing gates land the pinned head |
| Reviewer disabled or unavailable, real feedback, cap reached, re-review after push | Same profile decisions across hosts. Clear and renew owner request at the right head |
| Parent blocked, unchanged replay, changed replay, parent closed, stacked cascade | Preserve stack order, revalidate replay and require fresh approval for changed work |
| Lost watch, restart, duplicate wake, manual merge or closure, cleanup retry | Report gaps, recover from GitHub, avoid repeated effects and confirm final issue state |
