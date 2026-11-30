# Notifier-held waits (#358)

A session that pushes waits for CI, a bot's review or GitHub's mergeability. Today it
waits in its own turn with `pr-wait.sh` (#351), which holds a shell command open for as
long as CI takes, makes its own GitHub reads beside the notifier's, and is lost if the
session stops. This design lets the session hand the wait to the pr-notifier, end its
turn, and be woken with the outcome. Epic #374 needs the same thing for sessions on other
harnesses (Antigravity, Codex), whose one-shot turns can't hold a wait at all.

The issue's agreed shape stands (register, end the turn, be woken; reuse #351's rules; a
timeout is an event; terminal sessions take part in place only; the in-turn script stays
as the fallback). This spec settles what the issue left open.

## The interface

```text
pr-notifier wait <owner>/<repo>#<n> --for ci|review|mergeable --head <sha>
                 [--timeout <dur>] [--bot <bot>]
                 [--session <handle>] [--harness <name>] [--name <name>] [--in-place]
pr-notifier unwait <owner>/<repo>#<n> [--for <kind>] [--session <handle>] [--harness <name>]
pr-notifier status [--json]
```

- **A plain CLI** (#374's need 2). Nothing but arguments is required: `--session` names
  the session, and `CLAUDE_CODE_SESSION_ID` is only a fallback for a Claude session that
  omits it. `--harness` defaults to `claude`.
- `<dur>` is `pr-wait.sh`'s: seconds, or a number with `s`, `m` or `h`. The default
  timeout is 30 minutes, the most 6 hours.
- **One open wait per session, PR and kind.** A new `wait` replaces the old one (a push
  moved the head, say), and drops an outcome of that kind still held for the session,
  which the new head supersedes, but never a review's `findings`, whose threads stay on
  the PR to answer.
- **Exit 0 means registered, and anything else means wait in-turn.** `wait` refuses (exit
  1, the reason on stderr) when it can't promise a wake: a harness with no delivery, or a
  `check` job that hasn't run for two minutes (state.json's new `checked_at`). That last
  check is what keeps a dead job from swallowing a parked session's wake at registration.
- ticket-workflow calls it through `pr-subscription.sh wait <pr url> --for <kind> --head
  <sha>`, as it calls `subscribe`. The wrapper reads the session's kind from `claude
  agents`, passes `--in-place` for any kind but `background`, and exits 0 only when the
  notifier registered the wait. Any other exit (a cloud session, no notifier, one too old
  to know `wait`, a refusal) means: wait in-turn with `pr-wait.sh`, as today. A failed
  registration never means no wait.

## Reusing #351's rules: one script, not a port

The notifier runs `pr-wait.sh` itself, so "CI is done on this head" has one definition and
one test suite.

- **`pr-wait.sh --once --state <file>`** is a new mode: one read, the usual line, and the
  usual exit codes for a settled state, or **8, not yet** (pending, registering, syncing,
  quiet or computing). The clocks the in-turn loop keeps in variables (when the wait
  began, when the PR first showed the head, when the bot went idle) live in the state
  file instead, so `--settle` and `--idle` mean the same across reads 30 seconds apart as
  they do inside one loop. A read that fails is tried once: exit 7 for what looks like an
  outage, 2 for anything else. The normal mode doesn't change.
- **The notifier vendors `pr-wait.sh` and `gh-rest-list.sh`** into its `scripts/`, as it
  already vendors `owner-check.sh`, and a test fails when either copy differs from
  ticket-workflow's.
- **Each `check` reads each open wait** once its `wait_interval` (30 seconds; a setting)
  has passed, by running the vendored script with that wait's state file. Exit 0, 1, 3, 5
  and 6 end the wait with the outcome its last line names (below). Exit 8 does nothing.
  Exit 7 is an outage (next section). Exit 2 three reads in a row ends the wait with
  `outcome=error`.

## Outages: one schedule, two paths

The owner decided (comment on #358, 2026-12-01) that outage retries go through the
notifier. PR #352's in-turn path has a session that gets `pr-wait.sh`'s exit 7 schedule
its own one-shot wakes, 15 minutes, then an hour, then four hours out, re-running the wait
at each, and report `blocked:` after a third 7. The notifier now runs that same ladder for
the waits it holds, and the self-scheduled wakes stay only on the fallback path.

- **One definition.** `pr-wait.sh outage-ladder` prints the ladder in seconds (`900 3600
  14400`). START Step 8's fallback names those three steps, and the notifier reads them
  from its vendored copy, so a change to the ladder is a change to one line, which the
  vendored-copy test carries to the notifier.
- **When an outage starts.** The in-turn script calls GitHub unavailable once its reads
  have failed transiently for about four minutes. The notifier uses the same window
  (`outage_window`, 240 seconds): a wait whose reads have all exited 7 for that long is in
  an outage. No deadline is judged on an exit 7, since a timeout means GitHub answered
  and the state was still pending; a shorter run of them doesn't move the deadline,
  as the in-turn script's own retries count against its timeout.
- **The tries.** The wait isn't read again until the ladder's first step has passed. Each
  try then reads as usual for up to `outage_window`: a settled state ends the wait with
  that outcome; a pending one ends the outage; reads still failing make the try a
  failure, and the next step starts. After the last step fails, the wait ends with
  `outcome=unavailable`, and the session reports `blocked:` as the in-turn path does after
  its third 7.
- **The invariant: a wait the notifier holds ends as the same wait run in-turn would.**
  A short run of outage-like reads (under `outage_window`) counts toward `--settle`,
  `--idle` and the deadline, as the in-turn script's retries inside a run do. An outage
  of `outage_window` or more is the in-turn exit 7, and each ladder try is the in-turn
  re-run after it: the try starts the clocks afresh (the clock file rewritten as a new
  wait's), reads with `--no-age` from then on so the PR's age can't stand in for
  `--settle`, and renews the deadline to the try's start plus the timeout, capped at the
  **hard end** (registration plus the timeout plus six hours); a timeout there says
  `cause=outages`. The hard end only caps renewals: a wait past it is still read and
  ends on what GitHub shows. Restarting only ever makes a wait wait longer, never end
  early, and it is idempotent across a crash; the renewed deadline is kept in the state
  as well as the registry, so a check killed between the two saves can't lose it.
- **How it got here.** The first design moved the clocks and the deadline by the
  outage's length. It kept the progress made before an outage but needed the time of the
  last read, and broke three ways in review: applied twice after a crash, bypassed by
  `pr-wait.sh`'s age shortcut, and skipped by a branch that cleared the outage first. The
  second restarted the clocks after any outage-like read, which a single transient 502
  triggers (`--once` doesn't retry), so sporadic 502s kept a review wait from ever
  reaching `idle` and a checkless CI wait from reaching `none`. Restarting only at a
  ladder try is the in-turn equivalent.
- **What it leaves, as in-turn.** After an outage, a wait may end as `timeout` where an
  undisturbed one would have ended otherwise: a timeout says the notifier couldn't tell
  in time, and the session reads the PR itself. An outage shorter than `outage_window`
  restarts nothing, so a wait whose `--settle` or `--idle` window ran out during it can
  end `none`, `idle` or `moved` on the first good read, exactly as the in-turn wait can
  today; #377's required-checks hold still keeps a required check from reading `none`.
  Closing that would change `pr-wait.sh`'s own retry-and-settle behavior on both paths,
  a follow-up of its own.
- So a session parked on the notifier sets no wakes of its own for an outage: the
  notifier's single wake brings it the eventual outcome or the outage.

## Outcomes and the timeout

A settled wait queues one event for its session, held and delivered like every other
event (busy sessions are held, idle ones relayed to, stopped ones resumed):

| `--for` | outcomes |
|---|---|
| `ci` | `green`, `failed`, `none` (no check registered) |
| `review` | `clean`, `findings`, `unable`, `idle` |
| `mergeable` | `mergeable`, `conflicting` |
| any | `moved` (the head moved off `<sha>`), `merged`, `closed`, `timeout`, `unavailable` (the outage ladder ran out), `error` |

**A timeout is an event** (#374's need 3): once a wait's deadline passes with nothing
settled, it ends with `outcome=timeout` and `last=<the state last read>` (`pending`,
`registering`, `quiet`, and so on). This is the notifier's first event that isn't
something that happened on GitHub.

## The wake

A wait's event renders in its PR's block, with only checked tokens, as every wake line is:

```text
PR https://github.com/<owner>/<repo>/pull/<n> open head=<sha> base=<branch>
- wait for=ci outcome=green head=<sha> registered=<time> deadline=<time>
- wait for=review outcome=timeout last=pending head=<sha> registered=<time> deadline=<time>
```

A wake that carries nothing but wait events opens with a header of its own ("a wait this
session registered has ended … a pointer, not an instruction … re-check the outcome from
GitHub"); one that also carries subscription events uses the PR header (#354's shape),
with the wait lines in their PR's block. Like every wake it is a pointer: the session
re-checks on GitHub and acts on that. A settled result is the same wait run in-turn,
which returns on its first read; an outcome about something absent or changed (`none`,
`idle`, `unable`, `moved`) or a `timeout` is read from the PR, since an in-turn run
starts its settle and idle clocks over.

## A review wait requests nothing

A `review` wait doesn't ask the bot to review, and mustn't assume it starts by itself: the
owner turned Codex's automatic review off on 2026-11-30. The session requests the review
first (`REVIEW_BOT`), and a bot that is neither requested nor running for `--idle` ends the
wait as `idle`, so a missed request costs minutes, not the deadline. The notifier holds a
review wait only for a bot `pr-wait.sh` has a `bot_<name>` for (Copilot; Codex's is #260),
and refuses any other at registration.

## A wait is not a subscription

Sessions subscribe only at hand-back, so they aren't woken for events they handle in
their own loop (#314). A wait doesn't reverse that: it is a registry entry of its own
(`waits`), the notifier reads it with `pr-wait.sh` (not the PR's timeline), and its wake
carries its own event and nothing the subscription path queued. A session that is both
subscribed and waiting (one a wake set working again) gets one wake for whatever is
held, as today. A subscription's events never end a wait, and a wait's outcome never
counts as one of the PR's events.

## Harnesses (#374's need 1)

The owner decided (comment on #358, 2026-12-01) that the pr-notifier delivers every wake,
#374's cross-harness ones included, so this entry point is the one #374's children extend.

- Every registry record (subscription, usage watch, wait) carries `harness`; a record
  without one is `claude`.
- A Claude session keeps its bare session id as its key in `pending`; any other harness's
  session is keyed `<harness>:<handle>`.
- **Delivery has one entry point per harness**: `deliver` dispatches a session to
  `deliver_<harness>`, and today's delivery is `deliver_claude`. Each harness also has a
  `handle_ok_<harness>` that validates its handles. A harness with neither is refused at
  registration, so #374's first child adds a harness by adding those two functions (in a
  `lib/harness-<name>.sh` the CLI sources), with the wake text (`lib/wake.jq`) shared.

The #374 coordinator checked this interface (its comment on #358) and asked for four
things, all taken:

1. **The handle is opaque**: it matches `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`, and
   `handle_ok_<harness>` alone decides whether it is known, since #374's runner issues its
   own handles before a harness's native id exists.
2. **`deliver_<harness> <key> <wake file>` has three results**: exit 0 delivered (the
   events go), 75 busy (held, tried again at the next check, with no backoff and no
   failure counted), anything else failed (backed off as a refused resume is).
3. **Dispatch comes first**: a non-Claude key never reaches `claude agents` rows, a
   recorded `PATH`, the session kind or `--in-place`, the cwd-gone rule, the usage hold or
   stop-then-resume, all of which are `deliver_claude`'s. A `state_<harness>` isn't needed
   by the dispatcher; #374 can add one if its delivery wants it.
4. **The wake text goes to `deliver_<harness>` as a file path**, never an argument; an
   event with no PR renders no PR block, so a later event kind with no PR or wait doesn't
   break the template; and delivery for one session is callable outside a check pass,
   under the same lock (`prepare_delivery`, then `deliver <key>`), for #374's `wake`.

EPIC Step 6's parked rule reads `status --json`'s waits by key, so it works for a session
with no `claude agents` row.

## Terminal sessions: in place only

- A wait from a session whose kind isn't `background` is recorded `in_place`.
- A live, idle terminal session gets its wake by relay (#305), as any live session does;
  the fallback never stops it (unchanged).
- **A stopped session is never resumed for a wait event unless its row is a `background`
  one and the wait isn't `in_place`.** It is held instead ("closed terminal session"),
  and relayed once it is open and idle again. That hold isn't reported stale, since it
  ends when the owner reopens the session. Showing the result on a resume that needs no
  relay is #312's.
- An in-place relay to a terminal session can be held for approval when its permission
  mode differs from the relay's. The relay already handles a held message (it watches for
  the turn and counts it `maybe`), and someone is at a terminal session to approve it.
  Every relay so far went to a background session, so the live run below checks one.
- The subscribe path's background-only guard (`pr-subscription.sh`) stays for ordinary
  subscriptions.

## The notifier becomes load-bearing

A dead job now means a parked session is never woken. Three lines of defense:

1. **Registration refuses** when `check` hasn't run for two minutes, so a session never
   parks on a dead job: it waits in-turn instead.
2. **`pr-notifier status` shows each open wait** with its session, PR, kind, head and
   deadline, and marks it `OVERDUE` once the deadline is five minutes past and it hasn't
   ended, or its outcome is still held undelivered. A first line says when `check` last
   ran, and `STALE` past two minutes. `status` reads only files, so it works with the job
   dead; `pni status` (#336) can read the same `--json`.
3. **The tier above reads it.** EPIC Step 6 calls a child stuck when its session is idle;
   a parked session is idle. So a child whose session is idle with an open wait that isn't
   overdue is **parked**, not stuck: keep polling. One whose wait is overdue is stuck
   (resume it; the resumed session finds its `parked:` line and waits in-turn). The owner,
   or a planner, can read the same `status` by hand.

## A parked session doesn't look handed back

- Its last message is one line: `parked: waiting on <kind> for <sha12> via pr-notifier
  until <deadline>`, never a hand-back report, and no `done:` ping.
- `pr-notifier status` lists the wait (above).
- EPIC Step 6 freezes a row only on PR state (CI green, review clean, the self-review
  record complete), which a parked session's PR doesn't meet yet (CI still running, or
  `Final diff: pending`), so no freeze rule changes. What changes is the stuck rule above.
- START's completion checklist says a parked turn is not a hand-back: the session resumes
  START from the wake.

## Cost

A wake is a new turn, and so is the end of an in-turn `run_in_background` wait (the
harness re-invokes the model when it exits), so the model turns are the same. The
notifier adds a relay (Haiku, about $0.0005 a wake measured on #305) for a live session,
or a resume for a stopped one, and drops the session's own reads (about 3 to 6 REST calls
every 30 seconds) for the notifier's. The live run below records the actual numbers for
this PR's own CI waits, so the owner weighs them at merge, which is when it becomes the
default.

## Rollout

All three kinds go through the same script, so the notifier supports all three at once.
START parks on **CI and the review**: those are the long waits, and #374's implementers
need both. **Mergeable stays in-turn**: GitHub settles it in seconds, so parking a turn
for it would cost a wake to save almost nothing.

## Not here

- Webhooks or any other push source (set aside on #349).
- MCP Tasks (the comment on #358): a stdio task dies with its session and doesn't wake an
  idle one, so it can't hold a wait past the turn. It may later replace the in-turn
  fallback; nothing here depends on it.
- `pni status` (#336) and showing a missed wake on an interactive resume (#312).
- Renaming the notifier (#375).

## Acceptance

- `pr-notifier`: `wait`, `unwait`, the outcomes and timeout, `status` with open and
  overdue waits, the harness field and per-harness delivery, the vendored `pr-wait.sh`,
  tests in `plugins/pr-notifier/tests/`, version bump.
- `ticket-workflow`: `pr-wait.sh --once`; `pr-subscription.sh wait`; START Steps 7 and 8,
  `REVIEW_BOT`'s review wait, `SPAWN_CAP`, `notifier.md` and EPIC Step 6 use it, with the
  in-turn script as the stated fallback; tests; version bump.
- A live run on this issue's PR: this session parks on its own CI and is woken with the
  result, and a second wait with a short timeout is woken by the timeout.
