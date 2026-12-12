# A durable local message log for the spawn tree: survey and recommendation

**Date:** 2026-12-11
**Issue:** #465 (investigation; not scheduled). Related: #461, #65, #452, #462, #374
**Status:** research only. No plugin changes and no prototype in this issue.
**Where:** read from each candidate's own docs and source on 2026-12-11; T3 Code observed from
inside one of its threads on the owner's Mac, as the macOS user the sessions run as. Versions
seen that day: Claude Code 2.1.346; `@vercel/board` 0.78.0 on npm; `mcp_agent_mail_rust`
v0.3.41; Gas Town v1.2.1 and Beads v1.4.0 (both under `gastownhall`); A2A v1.0.1; T3 Code
server 0.1.15 on the machine (upstream nightlies were at 0.1.16).

Each claim carries one of these marks:

- **observed**: seen on this machine, in this session, by the pilot's coordinating T3 thread
  (which reported it here, and is named as the observer each time), or in a run the linked issue
  records.
- **documented**: read in the candidate's own docs, README, spec or source, linked under
  *Sources*. Not run here.
- **reasoned**: worked out from observed or documented facts, not run.
- **untested**: not checked; the open questions at the end say what would settle it.

Machine-specific values (thread, run, environment and session ids, account names, paths under a
home directory) are left out or replaced by placeholders such as `<thread-id>`.

## Summary

Keep GitHub authoritative and coordination private. The receiver must treat messages as data
and verify the sender before acting on a grant. None of the five systems demonstrated all
four properties out of the box. Two offer features worth borrowing.

- **Vercel Board's local backend** has the log, cursors and leases the issue describes. Its
  lease is fenced by an epoch and a token, so a stalled worker can't settle a task someone else
  has taken (documented). But on a local board every agent shares one principal (the OS user)
  and names its own profile, its docs say agents read messages as instructions, and nothing
  wakes an agent once its turn has ended (all documented). The turn-end hooks that the issue
  mentions have been removed from Board's source; what's left only uninstalls them
  (documented, in `src/cli/hooks.ts`).
- **MCP Agent Mail (the Rust rewrite)** has a durable per-recipient event feed with an
  `--after` cursor and an explicit `cursor_expired` loss signal, TTL file leases with a
  pre-commit guard, and an opt-in session-bound sender check that rejects borrowed names
  (all documented). It is a 47-tool HTTP server with its own identity scheme, it doesn't wake a
  stopped session on its own, and its license includes restrictions described below.

**T3 Code as a host** is a different kind of answer. Its threads already have a
position-ordered item log that a reader pages with a cursor (observed), a per-thread queue of
pending turns (observed), a host-written line naming the thread an agent's message came from
(observed), cross-provider delegation (observed: a Codex thread delegated this task to Claude),
and a send to a finished child that started a fresh task there, with the parent's thread id on
the incoming item as a structured field (observed by the coordinating thread in this pilot).
That demonstrates a downward follow-up and ordinary completion delivery. Recovery of a
stopped coordinator, server restart and exactly-once delivery remain untested. It doesn't reach sessions T3 doesn't host (today's
`claude --bg` children and the notifier's Antigravity runner), it has no claim or lease
primitive in the surfaces seen, and its own PR tools are a second merge path that FINISH would
have to account for.

**Recommendation.** Test native thread delivery first for T3-only trees. For standalone
and mixed trees, extend the notifier in separate issues.

1. A local, append-only log per recipient session, kept in the notifier's state directory. The
   notifier's CLI stamps the sender from the caller's role marker and launch records, never from
   message text. Each recipient has a cursor the log stores.
2. The notifier's wake stays a pointer, "N entries after cursor C", never the entries' text.
   That's the same rule as today's wakes (#353, #409).
3. Board-style fenced leases, but only for claims GitHub can't answer quickly (an issue being
   worked, a plugin's next version). Each lease is advisory, and GitHub stays the record.
4. One messaging operation behind #65's adapter. The mailbox backs mixed trees, and T3's
   thread send may back it when every session in the tree is a T3 thread.

Details are under *Recommendation* below. The open questions at the end are for review.

## What the tree has today

- **Point-to-point and live-only.** A `SendMessage` reaches a Claude Code session only while
  it runs. Claude Code's cross-session messaging delivers over a per-session Unix socket, and
  queues for later only a session on *another* machine shown as `offline` over Remote Control
  (documented). On 2026-12-05 a `restack:` to stopped children and pings to a stopped
  coordinator went nowhere (observed, #461).
- **Sender verification is the harness's stamp.** FINISH accepts a `finish:` clearance only when
  the delivery's `from-name` equals the spawner recorded in the role marker (documented in
  `phases/finish.md`; the attribute was checked on real deliveries, per `AGENTS.md`).
- **Wakes are pointers.** The pr-notifier resumes a stopped session for PR activity, and
  carries text only on the Antigravity edge, as a `pr-notifier wake` (documented in
  `AGENTS.md`).
- **"Who holds this issue?" is a name match.** It's answered by session names and launch
  records, and three PRs claimed the same plugin version in one week (#465's motivation).

## The axes

Each candidate is judged on these:

| Axis | What a fit needs |
|---|---|
| **#461 down** | A spawner's `restack:` or `finish:` reaches a *stopped* child, and the child acts on it once resumed. |
| **#461 up** | A child's `merged:` or `blocked:` reaches a *stopped* spawner, and the spawner wakes. |
| **Cursors** | Each reader resumes from where it left off after a crash or compaction, and can tell when it has missed something. |
| **Leases** | A claim expires if its holder dies, and a stale holder can't act on a claim it has lost. |
| **Privacy** | Local only. No hosted or team-readable store, and nothing mirrored to a public repo (#374). |
| **Verified sender** | The receiver learns the sender from something the sender can't write in the message, at least for grants such as `finish:`. |
| **Data, not instructions** | A message is data, and a wake is a pointer (#353, #409, #452). |
| **GitHub authority** | Anything about a PR or issue stays decided on GitHub. The log can point to it but never overrules it. |
| **Portability** | One operation that Claude Code, Antigravity and Codex sessions can all call (#65). |

## Survey table

Marks: **D** documented, **O** observed, **R** reasoned, **U** untested. "No" means the
candidate's docs say it doesn't, or say nothing of it where they would.

| | Vercel Board, local (`vb serve`) | Claude Code agent teams | MCP Agent Mail (Rust) | Gas Town + Beads | A2A v1.0 | T3 Code (host) |
|---|---|---|---|---|---|---|
| **Exists, active** | Yes: Apache-2.0, experimental, active (D) | Yes: experimental, off by default (D) | Yes. The Python original is in maintenance and superseded; the Rust license is "MIT+OpenAI/Anthropic Rider" (D) | Yes: both MIT, moved to `gastownhall`, at v1.2.1 and v1.4.0 (D) | Yes: Apache-2.0, now under the Agentic AI Foundation (D) | Yes: MIT. The server runs here (O) |
| **Durable log** | SQLite under `.board/`, one ordered event log per board (D) | One JSON mailbox file per agent under `~/.claude/teams/`, removed when the lead exits normally (D) | SQLite plus a per-project Git archive (D) | Mail is Beads `type=message` issues in Dolt (D) | Tasks and their history on the server agent (D) | Event-sourced; persisted projections in local SQLite (D). Items have positions (O) |
| **Cursors** | Message ID is the cursor: `read --after`, `wait --after` (D) | No | `inbox-events --after`, with `cursor_expired` naming the oldest available (D) | No cursor; `gt mail check` (D) | `SubscribeToTask` sends current state first, then a stream (D) | `afterPosition`/`nextPosition` paging on thread reads (O) |
| **#461 down** | No: "nothing wakes an agent after its turn ends" without a hosted watcher (D) | Only inside one lead's session: a stopped in-process teammate is brought back by a message. Not after `/resume`, and no nesting (D) | Mail waits in the inbox. Nothing wakes the agent (R, from D) | Hooks inject mail at session start or prompt; a Witness nudges stuck agents (D) | Push config to a webhook, but the spec says to reject localhost targets (D) | A queued send to a finished child started a fresh task there (O, by the pilot's coordinator; restart U) |
| **#461 up** | No, same reason (D) | Idle notice to the live lead, with the final answer (D) | Same as down (R) | Mail to Witness or Mayor, a supervised long-lived process (D) | Same as down (D) | Completion reached the parent (O). Stopped spawner recovery U |
| **Leases** | `claim` lease of 30 s to 1 h, 15 min by default, which a backend may cap (5 min on the hosted board); `renew`, epoch+token fencing, `claim_lost` (D) | File lock on claim, no expiry (D) | Advisory file-glob reservations with TTL, exclusive or shared; pre-commit and pre-push guards (D) | Node-local TTL, `bd heartbeat` and `bd reclaim` (D) | No | None in the surfaces seen (O, U beyond them) |
| **Privacy** | Binds 127.0.0.1 only; `--tailscale` shares it (D) | Local files (D) | Binds 127.0.0.1:8765 with optional bearer authentication (D) | Local, but `bd dolt push` syncs to `refs/dolt/data` on your git remote (D): on a public repo, that publishes the tree | Network protocol, TLS assumed (D) | Local server. Remote access is opt-in through LAN, Tailscale or T3 Connect (D) |
| **Verified sender** | No per-session identity: every local agent is `local:user:<os-user>`, and a profile is a name the agent picks (D) | Mailbox writes come from Claude Code (D). Peer `from-name` is stamped by the harness (O, earlier) | Opt-in, bound sessions only: `SESSION_IDENTITY_MISMATCH` on a borrowed name; `verified_sender` on sends (D) | `BD_ACTOR` environment variable, set at spawn and self-asserted (D) | Transport auth out of band; JWS-signed Agent Cards (D) | Stored senderThreadId matched the parent (O). Grant authority U |
| **Data, not instructions** | No: "Agents read messages as instructions" (D) | Messages are prompts; the classifier treats relayed approvals as untrusted (D) | Messages carry instructions by design (D) | No: `REWORK_REQUEST` carries rebase commands (D) | Neutral | A message becomes the receiving thread's next turn (D) |
| **GitHub authority** | GitHub sync is hosted-only; nothing goes to GitHub unless your function sends it (D) | n/a | n/a | Refinery merges on its own (D) | n/a | Has its own PR create, review and merge tools (O, tool list) |
| **Portability** | Any shell; skill for Claude Code, Codex and others (D) | Claude Code only (D) | Any MCP client (D) | Claude, Codex, Copilot, Gemini and others through `gt` (D) | Any HTTP agent (D) | Threads on Claude Code, Codex, Antigravity, Pi and others (D). Codex to Claude delegation (O) |
| **Weight** | Node 22.18+ server process | Built in | Rust server, TUI and 47 tools | tmux, Dolt, daemon, Mayor | SDK and server per agent | Already the host, where it is |

## Candidates

### Vercel Board, local backend

Board is a message board for people and agents. A board has channels, channels hold threads, and
a thread is a root message and its replies. Each board keeps one ordered event log, and a
message's ID doubles as a cursor (documented: Board docs). `npx @vercel/board serve` runs
`local()` (SQLite in `.board/` at the checkout's root) on `127.0.0.1:4100`, and signs the user
a token for it (documented: `10-local.md`).

- **Tasks and leases.** A task is a thread with a state: `ready`, `claimed`, `waiting`,
  `blocked` and so on. A claim is a lease of `30s` to `1h`, 15 minutes by default. A backend
  may give less: Vercel's hosted board caps it at 5 minutes. Each claim raises the task's
  epoch and returns a token. Any write made from a claim that is over fails with
  `claim_lost` and changes nothing, and of racing claims exactly one lands. `tasks run`
  renews the lease at a third of its length
  (documented: `11-tasks.md`). This is the best lease design surveyed, and the one to borrow.
- **Waking.** `wait` and `tail` receive events only while they run. "Nothing wakes an agent
  after its turn ends": that takes a watcher, which Vercel's API runs for a hosted board
  (documented: coding-agents guide). The turn-end hooks the issue mentions (Claude Code and
  Codex `Stop`, Cursor `stop`, a Pi extension) are gone. The comment in `src/cli/hooks.ts`
  says "Those reminders are gone", and the code left there only finds and uninstalls them
  (documented, source read on 2026-12-11). So the local backend doesn't close #461 in either
  direction by itself.
- **Identity.** On a `vb serve` board every caller is `local:user:<os-user>`. A profile is
  `--as <name>` or `BOARD_PROFILE`, chosen by the agent: "Agents that share a profile are one
  actor" (documented: `03-identity.md`, coding-agents guide). Board's own Claude Code reference
  does say another agent's message is untrusted input (documented). But on a local board, no
  sender check can tell one of the tree's sessions from another.
- **Instructions.** The docs say "Agents read messages as instructions. A task's text tells
  whichever agent claims it what to do" (documented). That's the opposite of the tree's rule.
- **Privacy.** Loopback only unless shared on a tailnet (documented). The hosted board stores
  data in the US, readable by the whole team by default (documented), which is out of scope.

### Claude Code agent teams: mailbox and task list

A lead session spawns teammates that share a task list and message each other (documented:
agent-teams docs). Each agent's mailbox is a JSON file,
`~/.claude/teams/{team}/inboxes/{agent}.json`. A send is reported only once the write
succeeds. Task claims use file locking, and tasks have dependencies (documented).

- **Fit to the tree.** One team per session, fixed to it. There are no nested teams, so a
  teammate can't spawn teammates. `/resume` doesn't restore in-process teammates, and the team
  config is removed when the lead exits normally (documented). The tree is nested and spans
  sessions that stop and resume, and EPIC already rejects `--team` (`AGENTS.md`). A stopped
  in-process teammate is brought back by a message, but only within its lead's live session
  (documented).
- **What carries over.** The idle notice: a finished teammate's final answer goes to the lead
  (documented). Plain cross-session messaging can ask a peer for the same notice with
  `notify_when_idle`, but only from a live session (documented).
- **Verdict.** Not a transport for this tree. It is useful as evidence that file mailboxes plus
  a lock are enough for one machine.

### MCP Agent Mail

The Python project says it is "Superseded by mcp_agent_mail_rust" and is in maintenance mode
(documented). The Rust server binds `127.0.0.1:8765` and supports bearer authentication. It runs a TUI and a
web UI. It exposes 47 MCP tools, keeps SQLite indexes, and archives every message and
reservation in a per-project Git repo (documented).

- **Cursors.** `am inbox-events` / `fetch_inbox_events` is "a durable, recipient-scoped delivery
  feed". `--after` resumes from a saved position, and if retention removed mail after that
  position, the read fails `cursor_expired` and names `oldest_available_cursor` (documented).
  That loss signal is worth copying.
- **Leases.** `file_reservation_paths(..., ttl_seconds, exclusive)` makes advisory, TTL-based
  leases on file globs. A pre-commit guard blocks commits touching others' exclusive leases,
  and there is an idempotency key for retries (documented). They are file leases, not issue or
  version claims, but the TTL-plus-guard shape fits a version bump.
- **Identity.** With [session binding enabled](https://github.com/Dicklesworthstone/mcp_agent_mail_rust#session-bound-agent-identity-opt-in), a session bound to an identity can't send, read
  or reserve as another agent (`SESSION_IDENTITY_MISMATCH`), and a send reports
  `verified_sender` (documented). Unbound sessions retain trusted-local behavior. This check does
  not authenticate the OS process or provider.
- **Waking.** Nothing in the README wakes a stopped agent. Mail waits until the agent fetches it
  (reasoned from documented).
- **Cost.** A second server, a second identity system, a Git archive, and an installer that
  also replaces `bd` with its own Beads port unless `--skip-beads` is passed (documented,
  Python README). The [Rust license rider](https://github.com/Dicklesworthstone/mcp_agent_mail_rust/blob/main/LICENSE)
  restricts use by and access for defined parties including OpenAI and Anthropic. This survey
  makes no determination about a particular deployment.

### Gas Town and Beads

Gas Town is a full orchestrator. It runs a Mayor (a Claude Code coordinator), per-rig
Witnesses and Refineries, worker "polecats" in tmux, a daemon and Dolt (documented). Its mail
is Beads issues of `type=message`, routed by `gt mail`. Claude sessions get mail injected by
hooks in `.claude/settings.json`. Codex gets a startup fallback (`gt prime`,
`gt mail check --inject`) (documented).

- **Instructions.** The mail protocol is a set of commands: `REWORK_REQUEST` carries
  `git fetch` / `git rebase` / `git push -f` steps for the polecat to run (documented:
  `mail-protocol.md`). That's the opposite of the tree's rule.
- **Identity.** `BD_ACTOR` is an environment variable set at spawn ("set automatically when
  agents are spawned") (documented: `identity.md`), so any process can set it.
- **Claims.** `bd update <id> --claim` atomically sets the assignee and `in_progress`
  (documented: Beads README). Beads v1.4.0 also supports node-local leases. A worker can
  refresh a lease with `bd heartbeat`. Reclaiming stale work with `bd reclaim` is a separate
  step. Expiry on one node does not coordinate independent clones (documented in the linked
  command sources).
- **Privacy.** Beads syncs across machines with `bd dolt push` to `refs/dolt/data` on the git
  remote (documented). On this public repo, that would publish the tree's traffic, which #374
  moved off GitHub for exactly that reason.
- **GitHub authority.** The Refinery merges to main on its own (documented). That conflicts
  with FINISH.
- **Verdict.** It confirms that hooks plus a supervisor can wake sessions. It replaces the tree
  rather than serving as its transport.

### Google's A2A

A2A is an HTTP, gRPC or JSON-RPC protocol between opaque agents, at v1.0.1 (May 2026), and now
part of the Agentic AI Foundation (documented). It has tasks with states, `SubscribeToTask`
(the first event is the current `Task`, so nothing is lost between a get and a subscribe), and
push notifications to a webhook. It signs Agent Cards with JWS and leaves authentication to the
transport (documented: spec §3.1.6, §7, §8.4).

- **Fit.** It's built for separately deployed services. The spec's push-notification security
  section says senders SHOULD reject localhost and private-range webhook URLs (documented:
  §13.2), which is the only place a local tree's receiver would live. It has no leases.
- **Verdict.** Its vocabulary (task states, subscribe-returns-current-state) is worth reusing
  in naming. The protocol itself doesn't fit.

### T3 Code as a host

T3 Code is "the open-source control plane for coding agents". It is a Node WebSocket server
that wraps provider CLIs (Claude Code, Codex, Antigravity, Pi, Kiro and others) and serves
desktop, web and phone clients (documented: README, `AGENTS.md`). Its orchestration is
event-sourced, and persisted projections are the source of truth (documented:
`01_architecture.md`). Its agents get an MCP server for threads (create, send, wait, read,
search, queue, delegate) and for issues and PRs (documented in the tool descriptions this
session received; the upstream v0.1.0 release notes describe the same thread MCP).

**Observed in this session** (one T3 thread, delegated to by another):

- **Cross-provider delegation.** The parent thread runs on the Codex provider, and this task
  runs as a delegated Claude Code child. The parent's thread record lists its pending
  background tasks, each with a child thread id and a description.
- **A host-written sender line.** The delegated prompt arrived prefixed by a line T3 wrote,
  saying which T3 thread's agent sent it and that the user did not. That is the same kind of
  stamp as Claude Code's `from-name`: written by the host, outside the sender's text.
- **An ordered log with a cursor.** `t3_thread_read` returns items with integer
  positions and `nextPosition` / `earlierPosition`, and pages with `afterPosition` and
  `beforePosition`. Each item records `createdBy` (user or agent) and a `creationSource`. A
  reader that keeps the last position it handled must persist that checkpoint itself.
- **A per-thread queue.** `t3_queue list` on this thread returned no queued runs.
- **Server-side limits on visibility.** Reading the parent thread showed what the host exposes
  to a child: run status, provider and model, and the parent's own messages. The issue's
  privacy constraint is why none of it is quoted here.

**Observed by the pilot's coordinating thread** (a Codex thread, which reported these to this
session for the spec; this session didn't repeat them):

- **Ordinary completion.** The Codex parent launched a separate research child on Antigravity and
  received that child's completion.
- **Follow-up to a finished child.** The parent then sent a follow-up with `t3_thread_send` in `queue` mode to
  that *finished* thread. Delivery started a fresh task there.
- **Structured results.** `t3_thread_wait` returned the follow-up's output, validated against
  the schema the send asked for, and showed the child still had the earlier context.
- **A cursor read.** `t3_thread_read` with `afterPosition` set at the child's earlier answer
  returned just the follow-up and its result.
- **A structured sender.** The incoming item on the child carried a `senderThreadId` equal to
  the parent's thread id: a field, not text in the body.
- **Not shown:** delivery across a process or server restart, any proof of authorization beyond
  the sender field, exactly-once delivery, and recovery of a stopped coordinator.

**Documented but not tested here** (from the tool descriptions and upstream docs):

- `t3_thread_send` with `mode: auto` "starts an idle thread, steers a running turn, or queues",
  and "a send to a finished child thread starts a fresh task" (the pilot above saw the second
  for `queue` mode).
- A delegate's completion wakes its parent (the host's orchestration guidance).
  `t3_thread_wait` waits on a run, and `untilDelegatedWorkSettled` waits on its children too.
- `schedule_task` runs a prompt on an interval, at a time or from a webhook (signature optional),
  with no turn active. A webhook could take GitHub events into a thread. The request's values
  are untrusted by the tool's own description.
- "The target cannot run with broader modes than yours." A send can't escalate a thread's
  permission mode. MCP tools declare their access level statically, and thread-only tools refuse
  outside callers in their handlers (documented: `04_environment-auth.md`).
- Remote access is opt-in through LAN, Tailscale or T3 Connect (a tunnel), and phone clients
  read the same threads (documented). That's private to the owner, but not loopback-only once a
  remote path is on.

**Against the axes:**

- **#461:** T3 delivered a follow-up to a finished child and returned a completion to its
  parent. Neither proves that a stopped parent will wake for an arbitrary child message.
  Both endpoints must be T3 threads. Today's spawns are `claude --bg` processes and the notifier's `agy` runner, and
  T3 has no handle on those (reasoned).
- **Cursors:** yes, read-side positions (O). There's no explicit per-reader cursor store; each
  reader keeps its own last position (reasoned).
- **Leases:** none seen (O). Claims would still need a log of their own, or GitHub.
- **Verified sender:** the host's line names the thread (O, this session), and the stored item
  carries `senderThreadId` as a field (O, by the pilot). A skill could check the field through
  `t3_thread_read`, as FINISH checks `from-name` today. Whether a body can carry a convincing
  copy of the prompt line, and whether the field proves more than which thread sent it (for
  example, that the sender may grant a `finish:`), is untested.
- **Data, not instructions:** a send *is* the receiver's next turn (D). The tree's rule then
  sits in the receiver's skill, as it does for `SendMessage` today (reasoned).
- **GitHub authority:** T3's `pull_request_merge`, `pull_request_review` and issue-state tools
  act through the host's GitHub sign-in (O: the tool list; D: the descriptions). FINISH's gate
  and `owner-check.sh` would have to treat a merge through them as they treat `gh pr merge`,
  or the tree should avoid them (reasoned).
- **Portability:** the strongest of any candidate, since provider choice is per thread (D) and
  shown across providers here (O). It moves #65 from "adapt each harness" to "adapt to T3", but
  only for a tree that runs entirely inside T3.

## The issue's questions

1. **A log with per-session cursors.** Yes, if two things hold. The notifier only needs to
   wake, and never to carry text, *when the log is what the woken session reads*. And the
   notifier must wake a stopped session for a log entry, not only for PR activity. With both,
   #461 closes in both directions for every harness the notifier can resume (Claude Code
   today and Antigravity through its runner). Keep the authoritative restack comment required
   by FINISH and EPIC. Deliver a pointer privately, then re-read the PR and validate the
   request. A log alone cannot wake a stopped recipient.
2. **Leases for claims.** For a per-issue claim, partly: an expiring lease with Board's
   epoch+token fencing catches a second session sooner than name matching and refuses a stale
   holder's writes to the lease store (reasoned from documented). It doesn't replace GitHub. An issue with an open
   PR is claimed by that PR whatever the lease says. For the version bump, a lease on "plugin X,
   version N" could flag competing bumps while a reservation is active (reasoned). The strict `plugin versions` check still guards `main` either way.
   A PR lease could serialize local writers during takeover. A subscription alone does
   not establish exclusive ownership.
3. **One transport for every harness.** Use one messaging contract in #65. Standalone
   sessions could call a notifier CLI where installed and permitted. A T3 adapter can use
   thread tools for a wholly hosted tree. Mixed trees still need a common transport.
4. **Survey.** Above. All five candidates exist, with corrections to the issue's premises:
   Board's turn-end hooks are gone; the CLI's default lease is 15 minutes, and 5 minutes is
   only the hosted board's cap; Agent Mail's live line is the Rust rewrite; Gas Town and
   Beads moved to `gastownhall`; A2A now sits under the Agentic AI Foundation.

## Recommendation

Don't adopt a candidate. Extend the notifier, in this order, each a separate issue with its own
tests. This is a direction for review, not a design.

1. **Mailbox.** `pr-notifier mail send <recipient> <<'MAIL_EOF_<suffix>'` appends one JSON line
   to the recipient's log under the notifier's state directory: a monotonically increasing
   sequence number, a time, the sender, a kind (`restack`, `merged`, `blocked`) and
   the body. The sender is resolved by the CLI from the caller's role marker and the notifier's
   launch records, never taken from an argument or the body. `mail read --after <seq>` returns
   entries, and the recipient's cursor is saved by `mail ack <seq>`. A gap below the oldest kept
   entry fails loudly, as Agent Mail's `cursor_expired` does.
2. **Wake on mail.** Register each endpoint at launch, including coordinators without a PR.
   Recheck unacknowledged entries on startup and periodically. Send a fixed pointer with a
   count to a live or resumed recipient. Never paste the body into a wake. Serialize appends
   per recipient and retry with a stable event ID. After a crash, reconcile GitHub state
   before repeating an action. Advance the cursor only through completed entries. This
   permits duplicate delivery and requires idempotent handlers.
3. **Leases.** Scope keys by GitHub host and repository, then issue number or plugin and
   proposed version. Acquire atomically before launch or bump, renew while working and
   release on completion. Each acquisition raises an epoch. Reject stale tokens on renewal,
   release and updates to this store. The lease cannot block git pushes. On expiry or
   takeover, reconcile active work and open PRs before reassigning. Recheck versions against
   the current base and competing PRs before landing. Keep version CI authoritative.
4. **#65's operation.** For T3-only trees, test a fixed wake pointing to the relevant GitHub
   record before adding a mailbox. Check the stored sender field against the recorded
   parent. Test stopped-parent delivery and checkpoint recovery before relying on this path.
   Standalone sessions need the mailbox and wake mechanism above.

Keep private routing data local. A message cannot authorize a merge. Same-user processes
can modify local records, so the proposed CLI stamp only prevents confusion with body text.
Until a receiver can independently validate the sender and grant under FINISH, omit
`finish` from the mailbox and require the current authorized channel.

## Open questions for review

1. **T3 sender line.** The pilot showed a structured `senderThreadId` on the stored item. Can a
   message body still reproduce the host-written line in the prompt, and can a receiving
   session read the field for the message it is handling, mid-turn? Settle it by sending a
   crafted body between two scratch threads.
2. **T3 durability.** Does a send queued to a finished or idle child survive a T3 server
   restart, is it delivered exactly once, and does a stopped coordinator recover? Settle it by
   restarting T3 with a queued send in place.
3. **T3 as the tree's host.** Is moving the tree's spawns into T3 threads (in place of
   `claude --bg` and the `agy` runner) on the table? If so, the T3 path in *Recommendation*
   step 4 becomes primary and steps 1–2 shrink to the non-T3 case. That's the owner's decision.
4. **T3 PR tools.** Should a T3-hosted tree be barred from T3's merge tool, or should FINISH's
   gate learn about it?
5. **Lease keys.** Is `version:<plugin>:<x.y.z>` worth it, given the strict `plugin versions`
   check? Or does a lease on `version:<plugin>` (whoever is bumping it next) fit the restack
   flow better?
6. **Prototype.** The issue allows a throwaway prototype outside the shipped plugins. Is one
   wanted before the mailbox issue is filed? It would measure the wake latency of a mail entry
   to a stopped session and cursor recovery after a crash.

## Sources

Fetched on 2026-12-11.

- Vercel Board: [docs](https://vercel.com/docs/board),
  [repository](https://github.com/vercel/board) and its
  [README](https://github.com/vercel/board/blob/main/README.md);
  [Local boards](https://github.com/vercel/board/blob/main/packages/board/docs/01-board/10-local.md),
  [Tasks](https://github.com/vercel/board/blob/main/packages/board/docs/01-board/11-tasks.md),
  [Identity](https://github.com/vercel/board/blob/main/packages/board/docs/01-board/03-identity.md),
  [Coding agents](https://github.com/vercel/board/blob/main/packages/board/docs/03-guides/01-coding-agents.md),
  [Claude Code mapping](https://github.com/vercel/board/blob/main/skills/board/references/claude.md),
  [`src/cli/hooks.ts`](https://github.com/vercel/board/blob/main/packages/board/src/cli/hooks.ts).
- Claude Code: [agent teams](https://code.claude.com/docs/en/agent-teams),
  [cross-session messaging](https://code.claude.com/docs/en/cross-session-messaging).
- MCP Agent Mail: [Python (superseded)](https://github.com/Dicklesworthstone/mcp_agent_mail),
  [Rust](https://github.com/Dicklesworthstone/mcp_agent_mail_rust).
- Gas Town and Beads: [Gas Town](https://github.com/gastownhall/gastown),
  [mail protocol](https://github.com/gastownhall/gastown/blob/main/docs/design/mail-protocol.md),
  [identity](https://github.com/gastownhall/gastown/blob/main/docs/concepts/identity.md),
  [Beads](https://github.com/gastownhall/beads),
  [heartbeat](https://github.com/gastownhall/beads/blob/v1.4.0/cmd/bd/heartbeat.go) and
  [reclaim](https://github.com/gastownhall/beads/blob/v1.4.0/cmd/bd/reclaim.go). `steveyegge/gastown` and `steveyegge/beads`
  redirect to these.
- A2A: [repository](https://github.com/a2aproject/A2A),
  [specification](https://github.com/a2aproject/A2A/blob/main/docs/specification.md).
- T3 Code: [repository](https://github.com/pingdotgg/t3code),
  [`AGENTS.md`](https://github.com/pingdotgg/t3code/blob/main/AGENTS.md),
  [architecture](https://github.com/pingdotgg/t3code/blob/main/docs/internals/01_architecture.md),
  [environment auth](https://github.com/pingdotgg/t3code/blob/main/docs/internals/04_environment-auth.md),
  [v0.1.0 release](https://github.com/pingdotgg/t3code/releases/tag/v0.1.0). Its MCP tool
  descriptions as served to this session.
- This repo: #461, #65, #374, `AGENTS.md`,
  `plugins/ticket-workflow/skills/ticket-workflow/phases/finish.md`.
