<!-- Generated from plugins/ticket-workflow/skills/ticket-workflow/host.md by python3 .github/scripts/generate-spawn-host.py. -->

# Workflow host contract v5

Apply these tables at entry and on resume, before any session command.
Keep the result private to the assignment. This is a skill reference.
Use the host's file reader and runtime facts. No shell probe is required.

## Identity

Record the actual harness, repository, assigned workspace and enclosing host.
Use trusted runtime metadata and native tools, including deferred tools.
Never select a harness from a checkout, installed executable, inherited
variable, requested child provider, issue, user prompt or message sender.

Set `t3` when trusted host instructions identify this turn as a T3 thread
or a native T3 tool identifies the current thread as its own. A tool
listing or a link to some other thread alone cannot establish ownership.
Keep this fact even when the runtime omits part of the address.

Use the first row whose facts all hold. Facts mean the current
harness (claude, codex or agy), a T3-managed turn (t3), Projects tools
(hearthbot, any `mcp__hearthbot__` tool), a Claude cloud session (remote, the existing
nonempty CLAUDE_CODE_REMOTE_SESSION_ID check **only within Claude Code**),
or a verified Claude spawner's one-issue launch record (runner).

| Required facts | Host result | Address sources | Entry route |
| --- | --- | --- | --- |
| t3 | t3 | environmentId+threadId | portable |
| claude hearthbot | projects | projectThread | Projects |
| claude remote | cloud | CLAUDE_CODE_REMOTE_SESSION_ID | Claude |
| claude | local | CLAUDE_CODE_SESSION_ID or CLAUDE_SESSION_ID | Claude |
| agy runner | runner | ANTIGRAVITY_CONVERSATION_ID | foreign |
| codex runner | runner | sessionId | foreign |
| codex | standalone | sessionId | portable |
| agy | standalone | ANTIGRAVITY_CONVERSATION_ID | portable |
| | unknown | none | portable |

Take the first complete address in that row only. A missing address is
unsupported for operations needing it. Never fall through to another row.
sessionId means the current native Codex session or stable task handle,
projectThread the Projects thread when exposed. A channel has no thread.
For T3 keep environment and thread together, delegation taskId and turn
runId separate. Record a parent only from trusted delegation metadata.
An independent thread stays independent after a peer message. Omit missing
links and IDs. Keep links and addresses out of GitHub and COORD.

Claude routes retain the existing Skill tool and backend steps. Projects
takes precedence over those steps. The portable route allows the read-only
check and direct standalone FILE where the entry offers them. On T3
it also allows supervised role inspection and bounded delegation through
the installed spawn backend. Only an independent user request or a generic
helper's verified original parent task grant can authorize delegation.
For one existing issue use only supervised START, including its explicit
same-issue writer handoff. Only the foreground implementer owns review.

On T3 entry and recovery (resume, compaction, wake or follow-up), before
any effect, check trusted thread and task history for applicable assignments.
For ticket roles and implementation handoffs read the installed workflow's
`t3-assignment.md` and applicable charter again and require a matching
operation. Planner helpers verify the original task and the installed
planner limits without assuming the parent's role. Refuse
missing or conflicting evidence, incompatible work and attempts to use
generic spawn or FILE to bypass a restriction. Unassigned generic spawn
needs no workflow install.

Only the installed spawn backend may launch an explicitly owner-requested
independent thread. Issue launches require a verified foreground planner,
one existing issue per thread and the private return binding.
The foreground implementer owns the sole PR watch, including after a
delegate returns. Release at delivery unless explicitly assigned through
landing. Only the local Codex or Claude Code implementer on that landing
route may apply FINISH's verified owner approval to its own PR.
For private independent reports only, follow ticket-workflow’s installed
`t3-return.md`. Reporting alone never authorizes launch.
Stop if the required installed reference or backend is missing. The foreign
route uses only foreign-implementer's existing launch contract. Neither
route enters Claude invocation rules, even for Claude inside T3. Never
derive a root, marker, session link or CLI from inherited Claude variables
there. Only a verified foreign launch uses its runner notifier.

## Resources

Expand catalog aliases first. Anchor each plugin at its trusted loaded
skill directory or one explicitly verified installation. For a workflow
entry, P is two directories above that skill directory and S is
P/skills/ticket-workflow. For spawn, B is its own installed skills/spawn
directory. Resolve a dependency from its own catalog entry only when
needed. Never assume a sibling plugin, a matching version number or a
project copy. When crossing plugins require the same contract revision. Verify the
dependency before handing over work. If absent, name the plugin and the
operation that needs it.

| Resource | Required path |
| --- | --- |
| workflow | {S}/SKILL.md |
| assignment | {S}/t3-assignment.md |
| supervised START | {S}/phases/t3-start.md |
| spawn | {B}/SKILL.md |
| charter | {S}/roles/{role}.md |
| assignment | {S}/t3-assignment.md |
| independent reports | {S}/t3-return.md |
| messaging | {S}/messaging.md |
| marker | {P}/scripts/role-marker.sh |
| tracker | {S}/trackers/github.md |
| profile | {S}/profiles/default.md |
| backend | {B}/backends/{backend}.md |

Apply the first matching check per required resource. A failed check
returns the operation and the expected path (or missing anchor).

| Check | Result |
| --- | --- |
| no trusted root | unsupported |
| multiple candidate roots | refused |
| outside selected root | refused |
| unreadable or missing | unsupported |
| verified file | success |

Use only a defined role or backend (local, cloud, antigravity, t3). Tracker
and profile above are the check fixtures. Step 0 still chooses the actual
adapters and inheritance. Resolve all other bundled references the same
way, including P/scripts and S/phases. Read required files whole. Before
use verify the root and file belong to the selected installation. Refuse
ambiguous roots or paths escaping it. Report a missing or stale file with
the operation and expected path and stop the dependent operation. Never
search other versions. A missing optional resource disables only its use.

For Claude routes, validate SessionStart's CLAUDE_TICKET_WORKFLOW_ROOT
against P **before** using it, even when an older script exists. Treat a
mismatch as stale. Every Glob retry below these entries is confined to P.
Use P's verified absolute path for reads and for /role's explicit retry.
Keep START and EPIC's skipped marker writes and context charter on a stale
export. A failed read cannot clear a restriction. Other scripts use the
verified P in place of an absent or stale export. Keep the runner's
verified absolute paths and command rules.

## Capabilities

These are maximum routes, subject to actual tools, hooks, assignment and
phase rules. A missing tool disables its operation. Never substitute a
Claude command, another provider or a second listener. Report unsupported
operations by name with the missing capability before dependent effects.

| Host | Role | Children | Messages | Review delivery |
| --- | --- | --- | --- | --- |
| local | Claude hooks | local | SendMessage | local waits |
| cloud | Claude hooks | cloud | unsupported | cloud waits |
| projects | none | project chat | thread | harness |
| runner | foreign charter | unsupported | runner | runner waits |
| t3 | context | bounded delegation or explicit independent threads | task completion or verified reports | foreground START and authorized landing |
| standalone | context | unsupported | unsupported | unsupported |
| unknown | context | unsupported | unsupported | unsupported |

- **Role** reports persistence, restoration, reminders and each actual
  guard separately. Local and cloud marker identity uses role-marker.sh's
  native Claude ID then older export, even when the cloud address differs.
  Preserve hook checks, launch stripping and helper restrictions. Only agy
  on the runner uses --antigravity. With context alone disclose missing
  enforcement, retain issue, charter and caps, recover the trusted assignment
  on resume or stop. A fork or clear inherits no pin or extra authority.
- **Children** take assignment, scope, limits, parent, provider and workspace
  requirement. Keep provider and model selection separate. Use spawn's
  selected backend, including the existing local Antigravity edge. Return
  handle, workspace, inspection and steering method. Inspect for running,
  waiting, stopped, complete or unknown. Resume the same handle and provider.
  Verify ownership and return route before adoption.
- **Workspace** carries the assigned path, branch or detached state and
  cleanup owner separately. Respect #64's boundary. Use the assigned
  checkout for reads, edits and commands. Never nest a worktree inside a
  managed checkout or remove a host-owned one. A shared task supplies no
  isolation. Return an unknown owner or unsuitable binding to the caller
  before dependent changes. START and FINISH own lifecycle decisions.
- **Messages** take verified sender, target and line or completion. Record
  queued versus delivered and timing. Keep messaging.md's sender checks,
  runner ping/wake and cloud limits. Tracker records remain authoritative.
- **Review** reports tools, reviewer, isolation, head and outcome separately
  from waits, request, clear and release. Keep local terminal/background,
  cloud, Projects and runner exceptions. The profile decides review policy.
  A watch, request or peer message grants no merge. FINISH retains its gates.
- **Attribution** uses the actual authoring harness and exposed model per
  artifact. Omit unknown model details. Never infer them from launch defaults.

Return operation, host, relevant identity and subject (such as PR and head),
plus result or reason. Distinguish success, unsupported (missing capability),
refused (policy), temporarily unavailable and unknown outcome. For unknown
effects inspect the authoritative record before retrying. An attempt alone
never proves delivery, enforcement or review.
