# pr-notifier

Wakes the local Claude Code session that owns a PR when the owner or a configured
review bot acts on it, or when it merges or closes. Epic #290 says why: harness PR
events reach only cloud sessions, and a local background session is stopped after it
idles, so a comment on a PR a session opened otherwise reaches nobody. This plugin is
the program that does it (#293). The design follows the #292 spike's findings
(`docs/superpowers/specs/2026-10-31-pr-notifier-spike.md`, *Design corrections for
#290*), which this README cites as "the spike".

It also wakes a session that signed up for it once the usage limit that cut it off
resets (#367, *The usage-limit reset wake*, below), since nothing else brings such a
session back, and a session that handed it a wait on its PR's CI, review or
mergeability once that wait ends (#358, *Waits*, below), so the session needn't hold a
turn open for it. And it delivers the wakes of a spawn tree that crosses harnesses (epic
#374): a direct local message to one session, a child's ping to its spawner included,
in place of a PR or issue comment (#392, *Wake and ping*), and Antigravity sessions'
turns, which its runner starts detached (*Antigravity*).

It is a plain local process, with no model of its own: only a relay wake (below) runs
a short Haiku session. It runs as the macOS user whose
sessions it serves, polls that user's GitHub account through `gh`, and wakes
sessions through `claude`: a live one by a relay's message, a stopped one by a resume.

**Installing it** (#295): a launchd job runs it every 15 seconds, as the `bot` user, from a
LaunchDaemon. [INSTALL.md](INSTALL.md) has the checklist Mari runs, what
`scripts/install.sh` writes, and why the job is a LaunchDaemon.

## Files

| Path | What |
|---|---|
| `bin/pr-notifier` | The CLI: `subscribe`, `unsubscribe`, `wait`, `unwait`, `usage-watch`, `usage-unwatch`, `wake`, `ping`, `antigravity`, `status`, `check` |
| `hooks/hooks.json`, `hooks/usage-signup.sh` | The `StopFailure` hook that signs a session up for the usage-limit reset wake when a rate limit ends its turn |
| `lib/examine.jq` | The filter: one PR's issue timeline and state, turned into wake events and their details |
| `lib/wake.jq` | The wake prompt: renders a session's held events, checking every value as it enters |
| `lib/text.jq` | Free text made safe to quote (`clean`), for `lib/wake.jq` and for `ping`, which keeps a ping's text cleaned |
| `scripts/owner-check.sh` | Vendored from ticket-workflow (#291), below |
| `scripts/pr-wait.sh`, `scripts/gh-rest-list.sh` | Vendored from ticket-workflow (#351, #358): what a wait reads, below |
| `lib/harness-<name>.sh` | A harness other than Claude Code (#374), *Harnesses* below: `lib/harness-antigravity.sh` (#392) so far |
| `scripts/agy-runner.sh` | Antigravity's runner (#392): launches a conversation and runs each turn detached, *Antigravity* below. Reached as `pr-notifier antigravity` |
| `scripts/pr-notifier-shim.sh` | What the install copies to the stable path |
| `scripts/install.sh` | The install: the shim, the job script, `wake_path`, and the launchd job |
| `scripts/install-daemon.sh` | The one root step: writes and loads the LaunchDaemon's plist. Mari runs it from their own checkout |
| `scripts/pr-notifier-job.sh` | What launchd runs: keychain, `PATH`, log rotation, then `check` |
| `INSTALL.md` | Mari's install checklist, and why the job is a LaunchDaemon |
| `skills/pr-notifier/SKILL.md` | When sessions call it, and the wake prompt's exact shape |
| `tests/test-pr-notifier.sh` | Tests against stubbed `gh` and `claude` |
| `tests/test-agy-runner.sh` | Tests of the runner, its harness, and `wake` and `ping` end to end, against stubbed `agy` and `claude`; also run under macOS's `/bin/bash` 3.2 |
| `tests/test-install.sh` | Tests of the install and the job against stubbed `launchctl` and `security` |

## The stable path

Sessions and the launchd job call **`$HOME/.local/bin/pr-notifier`**, never the plugin
cache's own directory, whose name carries the version and changes on every update.
The install (#295) copies `scripts/pr-notifier-shim.sh` there. The shim runs the newest
`pr-notifier/<version>/bin/pr-notifier` it finds under any of the user's config roots
(`~/.claude/plugins/cache/maguerrieri-toolbox/…` and `~/.claude-*/plugins/cache/…`),
so an update needs no reinstall. `PR_NOTIFIER_ROOT` pins a plugin directory instead (a
checkout, or a test). The launchd job runs `"$HOME/.local/bin/pr-notifier" check`, through
the job script the install writes to `~/.local/libexec/pr-notifier-job` ([INSTALL.md](INSTALL.md)).

## State

Everything lives in `$PR_NOTIFIER_HOME`, default `~/.local/state/pr-notifier`, one per
macOS user and shared by all of that user's config roots:

- `registry.json`: the subscriptions. Each records the PR (`owner/repo#n`, lowercased),
  the full session id, the session's name, `CLAUDE_CONFIG_DIR` only if it was set (set
  to `~/.claude` counts as unset: the spike's Trap 3), and `subscribed_at`, two minutes
  before the subscribe so clock skew can't hide a reply that came right after it, and
  the caller's `PATH`, which a resume passes back (*The session's PATH*). No launch dir
  (the spike's *Subscribe: what to record*). It also holds the usage watches
  (`usage_watches`): each the session id, its name, its `CLAUDE_CONFIG_DIR` under the same
  rule, its `PATH` under subscribe's, and `since`. And it holds the waits (`waits`,
  #358): each its id, the session, the PR, what it waits for (`for`), the head, the bot
  for a review, its timeout, `registered_at` and `deadline`, and, for a Claude session,
  whether it is `in_place`, with the root, name and `PATH` under subscribe's rules. Every
  record carries its `harness` (none means `claude`), and a session of another harness
  is keyed `<harness>:<handle>` wherever a Claude session's id would go; its subscription
  can carry the directory it works in (`dir`, #398) in place of a root and `PATH`.
- `state.json`: the feed's cursor (`Last-Modified`, `since`, the next poll time), the
  direct poll's pace (`pr_poll`: its next time, mode, failures, and the GraphQL budget it
  last read), each PR's cursor (timeline items seen, owner checks being retried, tracked
  comments, last sweep, its notification thread's last `updated_at`, the summary the
  direct poll last read, and how long its reads have failed), cached owner checks, the
  events held per session (with any resume or relay backoff), and, per watched session,
  what its transcript last showed (`usage`: the cut-off, its limit and reset, the reset
  wake sent for it, and the rehits), with each root's recent reset wakes and any hold on
  them (`usage_roots`), each open wait's reads (`waits`: when next, the state last read,
  failed reads in a row, and any outage), and when a check last ran (`checked_at`).
- `config.json`: optional settings (below).
- `notifier.log`: append-only. One line per feed poll (once a minute), and only when
  something happens otherwise: the direct poll marking a PR, failing or changing pace, a
  filtered event (kept or dropped, and why), a hold (once when its reason changes, then
  every five minutes it doesn't), a wake, an unsubscribe and a stale hold, and for usage
  watches a watch or unwatch, a new cut-off (`usage-cut`), a reset wake queued
  (`usage-wake`), a session going again (`usage-recovered`), a skip and a give-up. A check
  with nothing subscribed or watched logs its skip once an hour. The launchd job rotates it past 1 MiB,
  keeping one old copy as `notifier.log.1`.
- `job.log`, `job.last` and `jq-path`: the launchd job's own output (including
  `check`'s stderr, rotated the same way), its last run's outcome, and the `jq` the
  install found on `wake_path`, which the job reads `config.json` with
  ([INSTALL.md](INSTALL.md)).
- `waits/`: one file per open wait, the clocks `pr-wait.sh --once` keeps between reads
  (when the wait began, when the PR first showed its head, when the bot went quiet).
- `signups/`: one file per session the `StopFailure` hook signed up, written without the
  lock and taken in by the next `check`, which moves it to `signups/taken/` and removes it
  once it has saved the registry (*The usage-limit reset wake*).
- `antigravity/`: the Antigravity runner's own state (#392), mode 700: a launch record,
  a conversation lock and a pending flag per handle (*Antigravity*, below).
- `lock/`: held by any command that writes, so a `subscribe` never races a `check`.
  `subscribe` and `unsubscribe` wait up to five minutes for it; `check` skips its turn
  if it's held. A lock whose holder died, or that has been held over 30 minutes (a dead
  holder whose pid another process now has), is taken over, one contender at a time
  (`lock.takeover/`), so two can't both take it.

Files are replaced atomically (written beside, then moved).

## One check

The launchd job runs `check` every 15 seconds. `check` takes the lock (or logs `check
skipped=locked` and exits 0), then:

1. **Poll the feed**, unless `X-Poll-Interval` (60 seconds) hasn't passed since the
   last poll: `GET /notifications?all=true&since=…` with `If-Modified-Since`, so a quiet
   minute is a 304, which the spike found doesn't count against the rate limit. `since`
   moves only on a 200, and at most hourly (to five minutes before that poll, since a
   thread's `updated_at` can trail its event), so the URL usually repeats and a 304
   stays possible, and a restart catches up from the last 200. A thread on a subscribed
   PR marks that PR to be read when its `updated_at` has moved past the one last seen,
   since the same thread comes back on every 200 while `since` holds, unless the PR was
   read ten seconds or more after that `updated_at` (`read-already=` in the log): that
   read saw what moved the thread. The feed noticed an event 50 to 100 seconds after
   GitHub recorded it (#349's measurements), so it is now the catch-up path behind the
   next step.
2. **Poll the subscribed PRs directly** (#349, below), unless `pr_poll_interval` (15
   seconds), less three seconds of slack, hasn't passed since the last time: one GraphQL
   query reads a summary of every subscribed PR, and a PR whose summary moved since the
   last one is marked to be read, as the feed marks it.
3. **Read every PR that is marked, or due a sweep** (`sweep_interval`, five minutes):
   the PR itself, its issue timeline, and its review comments (*The filter*, below, says
   why both). The sweep is what makes a missed notification
   harmless. The spike couldn't yet say whether the owner's reviews and line comments
   move the notification thread (its Q4 owner rows wait on Mari's actions on #296), so
   the feed is only the fast path, and every subscribed PR is read on the sweep whether
   or not a notification came. A failed read leaves the PR marked, retried by the first
   check about a minute later (not every check, which would hammer GitHub through an
   outage), until it has failed for `hold_bound`: then it's reported once (log and stderr) and
   read only on the sweep, so a PR that's gone, or a ref that was never a PR, costs one
   read per sweep. A good read clears it.
4. **Filter** each new timeline item (below), and queue each kept event for every
   subscription that existed when it happened. An event both polls lead to is queued
   once: the PR's cursor records each timeline item it has seen, and a session's held
   events are keyed by PR and item.
5. **Read each watched session's last turn**, once a `usage_interval` (a minute), and
   queue a reset wake for each one whose usage limit has reset (*The usage-limit reset
   wake*). With watches and no subscription, steps 1 to 4 read nothing from GitHub.
   Then **read each open wait** that is due, and queue an event for each one that ended
   (*Waits*).
6. **Deliver** what each session has queued (below), one wake per session however many
   events and PRs it covers. Every check retries what is held, so a session that goes
   idle gets its events within about 15 seconds.
7. **Report** holds older than `hold_bound`.

### The direct poll

The notifications feed can't be polled more often than once a minute, but a PR can be
read at any time. So every check also reads each subscribed PR's summary, all in one
GraphQL query (one per hundred PRs, batched further only past that), and compares it with
the one it read last:

- the PR's `state`, `updatedAt`, `mergedAt` and `closedAt`;
- its comments' count, and the newest `updatedAt` among them (`comments(first: 1, orderBy:
  {field: UPDATED_AT, direction: DESC})`), which a new comment and an edit of an old one
  both move;
- its reviews' count, and the newest review's id and `updatedAt`. A line comment, and a
  reply in a review thread, is a review of its own (checked on #343: three thread replies
  were three one-comment reviews), so the count moves for those too.

Any change, or a PR with no summary recorded yet, marks the PR, and step 3 reads it. A PR
marked so is marked once more on the next poll, about 15 seconds on: the summary can show
an item a moment before the REST timeline that step 3 reads does, and once its summary is
recorded, an unchanged summary would mark it no more. The second read is long past that
lag, and since it usually comes ten seconds or more after the notification thread moved,
the feed then skips the PR (step 1). The
summary only says which PRs to read now: reading the PR still decides what woke whom,
with the same filter, keys and coalescing as before, so whatever the feed would have
caught is caught the same way, only sooner. What else moves a summary (a push, the
sessions' own comments) costs a read and wakes no one. A PR that doesn't resolve (deleted,
or out of the token's reach) reads null: the query still answers for the others, and
reading the PR is where its failure is reported. The feed and the sweep stay as they
were: they cover a direct poll that failed or was skipped, and anything a summary can't
show.

**Its budget.** Every request on the token counts against one hourly budget, which the
user's sessions share (`gh pr` commands are GraphQL too), so the poll reads `rateLimit`
in the same query and leaves `graphql_reserve` points (1,000) to them. Below about
`graphql_reserve` plus what the rest of the hour would take at full pace, it stretches its
interval to spread what's left above the reserve over the time to the reset; with nothing
left above the reserve, it waits for the reset. A reset it can't read counts as an hour
away. Each PR it marks costs a REST read, a budget of its own, so when it has marked
something it also reads `GET /rate_limit`, which costs nothing: with `rest_reserve`
requests (1,000) or fewer left, it marks nothing and records none of the summaries that
moved, so the next poll marks them once the budget is back (`poll-prs rest-low`, then
`rest-ok`); a budget it can't read keeps the state it had. A failed poll backs off (30 seconds, then a minute, two and four, then every
five minutes, or every `pr_poll_interval` past that) and, when GitHub's hourly limit failed
it, waits past the reset it last read. A secondary limit, which clears in about a minute,
takes the ordinary backoff. Past a hundred PRs, a query that fails leaves the others' at
pace, and is logged at most every five minutes. A subscription whose PR number is past
GraphQL's 32-bit `Int` (a typo `subscribe` accepted) would fail the whole query, so it is
left out, and reading the PR reports it. Each change of pace is one `poll-prs mode=…` line in
the log, and `status` shows the last one.

**Why every 15 seconds, from launchd.** The job's `StartInterval` went from 60 to 15
rather than one run looping inside itself. launchd already keeps what a loop would have
to rebuild: it runs one copy at a time, skips a firing that comes while a run is still
going (so a slow pass delays the next by under 15 seconds and never overlaps it), and
stops the job between runs on a `bootout`, with every state write atomic. A loop would
need its own signal handling, and would have to line its exits up with launchd's firings
or lose one after a slow pass. The cost is the plist change, which Mari installs once with
`install-daemon.sh` ([INSTALL.md](INSTALL.md), *After a plugin update*). Until then the
new code runs every minute, as before, with the direct poll in each run.

**Rate cost.** REST and GraphQL are counted separately, at 5,000 an hour each for a user
token:

| | GraphQL points an hour | REST requests an hour |
|---|---|---|
| The direct poll, 20 PRs | 240 (1 a query, 240 queries) | `GET /rate_limit` when it marks a PR, which costs none |
| The direct poll, 100 PRs | 480 (2 a query) | the same |
| The feed | none | up to 60 (a 304 doesn't count, the spike found) |
| The sweep, 20 PRs | none | about 720 (the PR, its timeline and its review comments, every five minutes) |
| The sweep, 100 PRs | none | about 3,600 |
| A marked PR | none | 3 or 4 a read (the PR, its timeline pages, its review comments' pages, owner checks for new logins) |
| An edited comment | 1 a PR read | none |

The query's cost was measured with `rateLimit(dryRun: true)`: 1 point for 20 PRs and 2 for
100. A marked PR costs the same as before; the direct poll marks a PR for any change, the
sessions' own comments and pushes included, and reads it on the check it moves in and on
the next: twice for each move, where the feed read it once for each moved thread. A PR in
a review loop moves perhaps 20 to 60 times an hour (pushes, reviews, one review per thread
reply, comments), about 80 to 360 REST requests; `rest_reserve` bounds the worst case. The
sweep isn't held by `rest_reserve`, and since #451 it reads three things a PR (the PR, its
review comments and its timeline, more with more pages), so past about 130 subscribed PRs the
sweep alone uses the hourly REST budget at the default `sweep_interval`: raise it for more. A relay wake is a short Haiku session on the user's
Claude login, $0.0003 to $0.0009 each.

## The filter

It reads the PR's issue timeline, never the notification, which carries no author and
no event type (the spike's *Filter: read the PR, not the notification*), and the PR's
review comments (`pulls/<n>/comments`), since the timeline leaves out a review that is
only a reply in an existing thread, and the line comments under it (#451: an owner's reply
on PR #448, in #398's live check, was in neither its `reviewed` nor any `line-commented`
item, and woke nobody). The review comments are read first, then the timeline, and each
reply the timeline lacks, and each other review comment whose review it does show, is added
as a `line-commented` item of its own. A plain line comment whose review isn't on the timeline
yet (submitted between the two reads, or shown late) waits for a read that shows the review,
so one review never wakes twice. For each new `commented`, `reviewed` or
`line-commented` item at or after the earliest subscription:

| Actor | Verdict |
|---|---|
| The sessions' own login (`gh api user`, read once per check, as owner-check reads it) | dropped |
| A configured review bot, which GitHub also types `Bot` | kept |
| Any other `Bot`, or a login that isn't a user login's shape | dropped at once |
| `owner-check.sh -R <owner>/<repo> <login>` exits 0 | kept (the owner) |
| It exits 3 (the sessions post as the owner's account) | dropped |
| Anything else | dropped |

- The bot list (`review_bots`) defaults to `copilot-pull-request-reviewer[bot]`,
  `Copilot` (how the timeline names Copilot's reviews) and
  `chatgpt-codex-connector[bot]`. Requiring GitHub's `Bot` type means a user account
  called `Copilot` is checked like anyone else.
- **owner-check's exit 1 can't tell a stranger from a failed read**, so a dropped item
  is checked again on each read of its PR for `retry_window` (30 minutes) before it
  settles. Only a yes is cached (for `owner_ttl`, an hour). So a GitHub hiccup during an
  owner check delays the owner's event instead of losing it.
- A review's own line comments can also appear as `line-commented` items; those whose
  review is on the timeline are left to that review, so one review is one event. A reply
  whose review isn't there (the usual case for a reply in a thread) is an event of its own,
  a `review` on its `#discussion_r<id>` anchor, under the same author rules as any item, so
  the sessions' own replies wake nobody and a configured bot's do. A reply read together
  with its parent review is two events in one wake.
- The PR's own state: a merge or a close is kept whoever did it, as `merged` or
  `closed`.
- Codex's clean result edits its old summary comment and adds a 👍, and neither is a
  new timeline item. The filter tracks that comment's `codex-review-state` line and
  keeps the edit as a `review` when it reaches a new completed state. Only a configured
  bot's comment is read this way: the same text in anyone else's comment is an ordinary
  comment, so it can't be forged into a wake.
- **A comment edited by the owner** after the earliest subscription is kept as
  `edited`, whoever wrote it, even if it was posted before, and even while the comment
  itself is still being rechecked (a stranger's, say). The REST timeline names
  only a comment's author, so the notifier asks GraphQL for each edited comment's
  `editor` (one query per PR with edits) and decides the edit by the editor: a write
  collaborator editing the owner's comment wakes nothing. A comment with no record of an
  earlier edit counts as last edited when it was created. **Each edit is decided like a
  new item**: its own owner check (the same cached one) and its own recheck window,
  which an unread editor also gets. No comment pins anyone's ownership, so an admin
  whose access is revoked stops waking sessions once the cache expires, and a failed
  read can't silence a comment's later edits.

## Delivery

Each session is looked up in its own root: `claude agents --json --all` run with the
recorded `CLAUDE_CONFIG_DIR` (unset when it was unset), and its job state at
`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs/<short id>/state.json`. A listing is reused
for at most 15 seconds within a check, since a relay can take a minute and a session that
has started since must not be resumed (that forks it). Every `claude` call runs from `/`, without the variables a session sets for what it starts
(`CLAUDE_CODE_SESSION_ID`, its messaging socket and token, and the like), and is killed
after two minutes. It runs under `wake_path`, except a resume, which passes the session's
own `PATH` (below). **`/` must stay untrusted** ([*Resumes and copies*](#resumes-and-copies), below). First match wins:

| State | Action |
|---|---|
| The listing fails | hold |
| No row for the session | hold, since a row can come back. Once it has had none for `hold_bound` (30 minutes), unsubscribe it, drop its events, and comment on each of its PRs that it's no longer listening, naming it only by its short id (the PR may be public; the log has its full id and the command that resubscribes it): a session deleted from agent view (Ctrl-X) or by `claude rm` leaves no row, and can't be woken. A row seen in between starts the bound over. Unless the listing looks broken: when it shows no session at all, or every other session subscribed in the same root has gone missing too, a changed or broken listing (a Claude Code update, say) is likelier than deletions, so they stay held |
| Stopped (no `pid`), and its `cwd` is gone (FINISH removed the worktree) | unsubscribe it, drop its events: its resume would be refused |
| Stopped | read its row afresh, since the listing can be seconds old: still stopped, `claude --bg --resume <session id> "<wake prompt>"`, with no flag but `--bg` (any other flag starts a copy); started since, hold for the next check, since resuming a live session forks it |
| `status` `idle` and `state` `working`, nothing in `inFlight` but at most a queued count, the job's `tempo` `idle`, and no job state written for `working_grace` (two minutes) | treat it as idle (the last row), and log `stale-state` once a hold, naming `in-flight=none` or `in-flight=queued`: no turn is running |
| `status` `busy` or `waiting`, or `state` `working` | hold; for an idle row reading `working`, the hold line names the `in-flight` and `tempo` it read |
| Any other live state but idle with `state` `done` or `blocked` | hold |
| Idle with `state` `done` or `blocked` | relay the wake in place (below); if it doesn't land, the fallback |

The fallback, for a live session the relay didn't reach: the relay wasn't sent, or one
sent a check ago never became a turn, or relays are off, backing off, or have given up.
First match wins:

| State | Action |
|---|---|
| Not a `background` session (a terminal someone is at) | hold: a stop would end it under them |
| Its `cwd` is gone | hold: once stopped, it couldn't be resumed |
| `inFlight` has tasks, a queued count (even one the delivery table settled) or any kind (monitors included), or can't be read | hold |
| Active within `idle_grace` (ten minutes) | hold |
| Otherwise | re-read the row and job state (still idle, as above), `claude stop <short id>`, wait until the worker process the row named has exited (up to five seconds), then until a fresh row shows no `pid`, then resume as above. A worker still running after five seconds is recorded, and the stopped path holds the session while that pid exists (for up to ten minutes, so a pid another process takes later can't hold it for good) |

- `state` `blocked` with `status` `idle` is a session that handed back waiting on the
  user: the main thing to wake, never a reason to hold.
- `state` `working` with `status` `idle` can be left over. A session stopped while
  `blocked` and then woken with no prompt (attached to from agent view, say) comes back
  reading `working`, idle, with nothing in flight and its job's `tempo` `idle`, and stays
  so (reproduced on 2.1.325, #338). It is at its prompt and takes a relay as an idle one
  does, so once its job state has been quiet for `working_grace` it isn't held. Before
  #338 it was held as busy until the hold bound. A running turn read `status` `busy` and
  `tempo` `active`, and writes its job state as it goes. Anything else (a `tempo` other
  than `idle`, or a job state that can't be read) still holds, since a turn can't be
  ruled out. The relay and the fallback's re-read decide this the same way.
- A queued count can be left over too. Claude Code 2.1.332 leaves `inFlight.queued` at 1
  once a session has taken a background task's completion notification while idle: its
  transcript shows the notification enqueued and dequeued, and the turn ran, but the
  count stays: in #429's repro on a throwaway session, through its next turn too, and it
  cleared only after the one after that. Until #429 any queued count held the session as busy, with no bound but the
  hold bound's report, so every wake to it waited (two hours in #397's second live run).
  A real queued input starts a turn at once (the dequeue came 10 ms after the enqueue),
  which sets the `tempo` `active` and writes the job state. So a queued count with
  nothing else in flight, on an idle row reading `working` whose `tempo` is `idle` and
  whose job state has been quiet for `working_grace`, has nothing waiting behind it, and
  it is settled as the stale state above is. A relay is all that acts on that, and it
  stops nothing. The fallback still never stops a session with a queued count, so an
  input really waiting in a queue is never lost to a stop. The cost: with relays off,
  or once they have given up, such a session's wakes wait until its count clears (in
  #429's repro it cleared on the second turn after the notification) or it stops. That
  wait has no end of its own, so the hold bound's one report is where it shows: after 30
  minutes a `stale session=<short id> held=30m` log line whose reason ends
  `in-flight=queued`, and in `status` a
  `held session=<short id> … last=<why no relay>; in-flight=queued STALE` line. Seeing
  that line, a human resumes the session by hand: attach to it (`claude attach <short
  id>`) to check that it sits at its prompt with nothing running, detach, and run
  `claude stop <short id>`. The next check finds it stopped and resumes it with the held
  wake.
- **Attached viewers.** The fallback's stop disconnects anyone attached, and attachment
  isn't visible outside Claude Code's daemon. The policy is the idle grace: a live
  session is stopped only after ten minutes without activity, betting that someone
  attached and active keeps it busier than that. The cost when the bet loses is a
  disconnect (and any unsent typing); the conversation itself is kept, and `claude
  attach` reconnects.
- Checking and stopping aren't atomic: a turn can start between the re-read and the
  stop. The re-read narrows that window; it can't close it.
- A refused resume keeps the events, and retries back off: 5, 10, 20 and 40 minutes,
  then hourly, until one is accepted. One refused for the session's own cwd (untrusted,
  or gone) says its message is saved for the session's next start (the #292 spike), so
  a retry can deliver the prompt twice: the wake prompt is written so that's harmless,
  and the backoff keeps copies from piling up. One refused because it would have started
  a copy (next) keeps nothing.
- <a id="resumes-and-copies"></a>**Resumes and copies.** `claude --bg --resume <id>` wakes a
  session only once Claude Code's daemon counts it as stopped: the daemon then runs it in
  its own recorded cwd and says `woke session <id> with its saved options`. To a session
  the daemon still counts as running, the same command starts a copy (`session <id> is
  already running in the background, so this started a copy as <new id>`), a fork of the
  conversation, in the caller's cwd. The daemon counts a stopped session as running until
  its worker process exits: `claude stop` returned in about 0.4 seconds with the worker
  still running, and the row lost its `pid` at once, but the worker exited 0.4 to 0.7
  seconds later, and the daemon settled the session as it did (2.1.325, #338). Before
  #338 the fallback resumed as soon as the row lost its `pid`. So every first wake
  started a copy, the trust check refused it from `/` (`Workspace not trusted. Run
  claude in / once and accept the trust prompt`), and the retry five minutes later, by
  then a wake, landed. The fallback now waits for the worker itself. **Don't accept that
  trust prompt in `/`, whatever the log says**: from a trusted cwd (`/`, or the
  session's own) the copy runs, with the wake prompt, beside the session it copied. A
  resume whose output carries that note anyway is no wake: the copy is stopped at once,
  with one retry a second on (its conversation is kept), the events stay held, and
  `check` logs `wake-forked` and says so on stderr. Only the note counts, since a real
  wake never prints it; guessing from less (a `backgrounded ·` line's id, say) could stop
  the session a real wake had just started. The note is 2.1.325's wording, so this is a
  backstop: `/` staying untrusted is the guard, and `install.sh status` warns when any
  config root trusts it.
- **Bounded holds.** Holds rest on Claude Code's internal job state, which can change
  between versions. A session held past `hold_bound` (30 minutes) gets one `stale` log
  line and one stderr line from `check`, and stays held; `status` marks it `STALE`.
  The bound reports a hold; it doesn't end one. #429's two-hour hold logged its `stale`
  line at 30 minutes and then only its `hold` line every five minutes, and nothing
  else read the log or `status` in the meantime. The `hold` line of an idle row reading
  `working` now names the `in-flight` and `tempo` its job state read, so a hold like it
  shows its cause in the log. A row that reads `busy` or `waiting` isn't read further,
  and its line still names only its status and state.
- Held events wait in `state.json` until a wake lands, apart from the timeline cursor,
  so a held event never depends on the feed showing its PR again.
- After a wake that carried a `merged` or `closed` event, that PR's subscription for
  the session ends, unless the PR has reopened since (as last read), and the wake's
  `PR` line shows that state.

### The relay

A one-shot headless session sends the wake prompt to the live session, which takes it
as a new turn in the same process: no stop and no fork. Tested on the Mac Studio (#305),
it cost $0.0003 to $0.0009 and about three seconds a wake.

- **How it runs.** `claude -p --safe-mode --name pr-notifier --no-session-persistence
  --model haiku --max-turns 3 --output-format stream-json --verbose --tools
  SendMessage`, in the session's root, with its prompt on stdin: `--tools` takes every
  argument after it, so a prompt there would be read as a tool name. Safe mode loads no
  plugins, hooks or `CLAUDE.md`, and `--no-session-persistence` leaves no transcript. A
  relay is killed after a minute. Every relay, stop and resume holds the lock that
  `subscribe` waits only five minutes for, so no delivery starts once a check's deliveries
  have run 150 seconds (the poll and the PR reads before them don't count): the rest are
  held for the next check. Sessions take turns going first, one place a check, so a few
  slow ones can't use up the budget every time and leave the rest unreached.
- **Where it sends.** To the session's own messaging socket, `<pid>.sock` for the `pid`
  its row shows, in `/tmp/cc-socks` when that directory is this user's or root's and
  private, else in `/tmp/cc-socks-<uid>`, as Claude Code places them. A directory or socket
  someone else could have placed (another owner, writable by others, a symlink) is
  skipped, and the socket must be this user's. Every live row's `pid` had a socket of that
  name, and a send to one reached that session. A name can be renamed,
  or shared by a forked copy, but a socket can't, so the relay resolves no name and
  needs no `ListAgents` match (the spike's suggestion).
- **Did it send?** The exit code says nothing: `claude -p` exits 0 when the model never
  sends, or rewords the text. So the stream must show a `SendMessage` call to that address
  whose tool result says `success: true` with a `msg_id`, the wake prompt unchanged. When
  the relay retries after a send that failed, the last one that succeeded decides.
- **Did it land?** A successful send means only that the message reached the session's
  inbox. One held for approval, refused, or sent to a session that has just stopped
  reports the same. So the notifier waits up to `relay_wait` (30 seconds) for the
  session's transcript (`projects/*/<session id>.jsonl` in its root) to show the message
  as a turn: a `user` line whose `origin.msg_id` is the relay's. Only that counts. With no
  transcript to read (should Claude Code move it), the row stands in, read every two
  seconds: the same `pid`, turned `busy`. A moved `updatedAt` never counts, since a retire right after the send
  moves it too.
- **When it doesn't land.** `relay-failed` in the log says why, with the session's
  permission mode, read from its transcript's last `permission-mode` line, so a hold by
  a mode mismatch shows there. A relay that sent nothing to the session (no tool call,
  another tool or address, a send that failed) falls back at once. One whose message may
  have reached it (sent but not yet a turn, sent with the text changed, or killed before
  its result) may still be taken, so the session is held, and the fallback waits a
  minute, what was one check before checks ran every 15 seconds. Each message sent but not yet taken is remembered with the events
  it carried, since a retry doesn't stop the session taking an earlier one, and every
  later check looks for each in the transcript first: once the session has taken one,
  those of its events still held count as delivered (`wake … how=relay-late`), and the
  events left start a hold of their own. Either way, relays to that session then back off
  (5, 10, 20, 40, then 60 minutes). After three relays that may have reached it without
  landing, the notifier stops relaying to it until a wake lands or a new event arrives,
  since a terminal session, whose fallback only holds, would otherwise get one an hour.
  And with five still unconfirmed, it stops until one lands, however many new events
  arrive, so a session holding peer messages for approval never gets more than five.
  Relays that sent nothing (a crash, a missing socket) only back off, so they never stop
  relays for good.
- **What the session sees.** `Another Claude session sent a message:`, then
  `<cross-session-message from="uds:…" from-name="pr-notifier" from-mode="prompting">`,
  with the wake prompt inside. `from-mode` stayed `prompting` with or without
  `--permission-mode` on the relay, so a relay can't match a receiver's mode. The one
  pair tested, a `prompting` sender and an `auto` receiver (bot's default), delivered.
- **What it doesn't need.** The relay restarts nothing, so neither the session's cwd nor
  its work in flight matters, and an attached viewer should stay connected (not tested
  with someone watching). A terminal session gets the relay too: the message starts a turn
  of its own, as any peer's message does, and nothing is typed into its input.

### The session's PATH

A resumed session's tool `PATH` is whatever `PATH` its waker passes, for the rest of its
process (the spike's Trap 2), and no other variable crosses a resume. So when a session
runs `subscribe` itself, it records the caller's `PATH`, the session's own, on every
subscription of that session. A subscribe for another session (`--session` from a shell)
records none and keeps what's there. A resume passes it back merged with `wake_path`: the recorded entries first, then any
of `wake_path`'s it lacks, absolute entries only, each once. That way a `PATH` recorded
while degraded (by a session once woken under a bare one) can't persist. A subscription
made before #305 has none and resumes under `wake_path` alone. A relay keeps the session's
whole environment, since it restarts nothing.

### Which events wake whom

- **Merges and closes wake every subscribed session, whoever merged.** Every merge seen
  so far was by the sessions' own login (a session's own FINISH, or an EPIC
  coordinator's Step 7), so the actor can't say which session merged. A session that
  merges its own PR isn't woken in practice: it's busy through FINISH, which
  unsubscribes it (Step 3) before its turn ends, and that drops the held merge event.
  An EPIC coordinator that lands a local child's PR and removes its worktree unsubscribes
  the child first (FINISH Step 2), so the child isn't woken either. A merge that leaves
  the cleanup to the child (a stacked PR landed from the owner's session) does wake it,
  and it runs that cleanup (ticket-workflow's `notifier.md`).
- **The sessions' own comments and reviews wake no one.** The filter drops the
  sessions' login, and those posts never reach a conditional poll anyway (the spike's
  §4). That includes another session's posts, such as a coordinator's `restack:`
  comment or a `/code-review --comment` finding: every session posts as the one login,
  so the notifier can't tell which one did. Those reach a session by SendMessage, as
  ticket-workflow's messaging does, or when it next reads the PR.
- **A close by the sessions' own login** never reaches the feed either. The direct poll
  sees the PR's state change on the next check, and the sweep finds it within
  `sweep_interval` should that poll fail.

## Waits (#358)

A session that pushed waits for its CI, a bot's review or GitHub's mergeability. It can
hold that wait in its own turn (ticket-workflow's `pr-wait.sh`), or hand it here and end
the turn:

```bash
"$HOME/.local/bin/pr-notifier" wait <owner>/<repo>#<n> --for ci|review|mergeable --head <sha> [--timeout <dur>]
```

- **Registering.** `--timeout` takes `pr-wait.sh`'s durations (seconds, or a number with
  `s`, `m` or `h`), from a minute to six hours, 30 minutes by default; `--bot` names a
  review wait's bot (`copilot` by default, as `pr-wait.sh`'s), and one `pr-wait.sh` has no
  `bot_<name>` for (Codex's is #260) is refused. A review wait never requests the bot:
  the session does that first, and a bot neither requested nor running for `--idle` ends
  the wait as `idle`. One wait per session, PR
  and kind is open at once: a new one replaces the last. It exits 0 only when it
  registered, and **refuses (exit 1) when no check has run for `wait_liveness`** (five
  minutes), since a session that parks on a dead job would never be woken, and an
  `--in-place` wait while `relay` is off, which nothing could deliver; the caller then
  waits in-turn. (A terminal session's wait that wasn't marked in place, held with relays
  off, is reported stale.) `unwait <ref> [--for <kind>]` drops a session's waits, and so do
  `unsubscribe` for that PR and dropping the session.
- **Reading.** Each check runs the vendored `pr-wait.sh --once --state waits/<id>.json`
  on each wait once a `wait_interval` (30 seconds), within `wait_budget`: one read, with
  the clocks `--settle` and `--idle` need kept in that file, so "CI is done on this head"
  has one definition and one test suite, the in-turn wait's. A read is several REST
  calls, as many as an in-turn wait's, so with `rest_reserve` requests or fewer left in
  the hour none starts, and a wait past its deadline then ends unread, as `timeout` with
  `cause=budget`. The read's exit code decides: a settled state (0, 1, 3, 5, 6) ends the
  wait, with the outcome taken from the code and the wait's kind (0 is `green`, `clean`
  or `mergeable`, 1 `failed`, `findings` or `conflicting`, 3 `moved`), and the state
  word read from the first line only where one code covers two outcomes (5: `none`, or
  `unable` or `idle`; 6: `merged` or `closed`), never from the rest of its text, which
  carries check names and status contexts a PR's own workflow writes, a newline
  included. 8, not settled, does nothing until the deadline, which ends it as `timeout`,
  with the state last read; 2, a read that failed outright, ends it as `error` after
  three in a row.
- **Outages.** Exit 7, a read that looks like GitHub being unavailable, judges no
  deadline: the wait just reads again. A short run of them (under `outage_window`)
  doesn't move the deadline, as the in-turn script's own retries count against its
  timeout. Once reads have looked so for `outage_window` (four minutes, the in-turn
  script's own retry window), the wait follows `pr-wait.sh outage-ladder` (a try 15
  minutes on, then an hour after that, then four hours), each try reading as usual for
  up to `outage_window`: a settled read ends the wait, a pending or failed one ends the
  outage, and a failed last try ends it as `unavailable`.
- **One rule: a wait the notifier holds ends as the same wait run in-turn would.** A
  short run of outage-like reads (under `outage_window`) counts toward the wait's
  `--settle` and `--idle` clocks and its deadline, as the in-turn script's own retries
  inside a run do. An outage of `outage_window` or more is the in-turn exit 7, and each
  ladder try is the in-turn re-run after it: the try starts the clocks afresh, reads
  with `--no-age` from then on (so the PR's age can't stand in for `--settle`), and
  renews the deadline to the try's start plus the timeout, as the re-run gets a fresh
  timeout, but never past the wait's **hard end**, its timeout plus six hours from
  registration; a timeout there says `cause=outages` (an ordinary one says
  `cause=deadline`). The hard end only caps renewals: a wait past it is still read, so
  one whose host slept through it ends on what GitHub shows. Restarting only ever makes
  a wait wait longer, never end early, and done twice (a check killed before it saved)
  comes out the same. It was chosen over moving the clocks by the outage's length,
  which kept a wait's progress but took more state and broke three ways in #358's
  review.
- **What that leaves, as in-turn.** After an outage, a wait may end as `timeout` where
  an undisturbed one would have ended otherwise (green, `idle`, `moved`, `none`): treat
  `timeout` as "go and read the PR". And an outage shorter than `outage_window` restarts
  nothing, so a wait whose `--settle` or `--idle` window ran out during it can end
  `none`, `idle` or `moved` on the first good read, exactly as the in-turn wait can.
  That is parity with the in-turn path, and #377's required-checks hold still keeps a
  required check from reading `none`. The owner
  decided this on #358: one schedule, held here for the waits it holds, and by the
  session's own one-shot wakes only on the in-turn path.
- **What is durable before what.** A wait's end is queued as its session's event in
  `state.json` before `registry.json` forgets the wait, `save_files` saves the state
  first, and the wait's clock file goes only once both are saved. The state also keeps
  an ended marker for the wait until a check finds the saved registry no longer holds
  it, and a still-registered wait marked ended is dropped unread. So a check killed
  midway never leaves a wait gone with no event, and never reads an ended one again (its
  event still held, or already delivered). A check killed after delivering a wake but before
  saving can deliver it again on the next check, as for a PR event: harmless, since a
  wake is a pointer the session re-checks. A new wait for the same session, PR and kind
  replaces the old one and drops any outcome of that kind still held, which the new
  head supersedes, except a review's `findings`, whose threads are still there to
  answer. A PR's final `merged` or `closed` wake, a wait's own included, drops the
  session's open waits on it.
- **Delivery.** The ended wait is one event in the session's held events, delivered as
  any other: held while it's busy, relayed while it's idle, its stopped session
  resumed. It renders as a `- wait` line in its PR's block, under a header of its own
  when the wake carries nothing else (*The wake prompt*). A wait isn't a subscription:
  it reads the PR through `pr-wait.sh`, never its timeline, and its wake carries no other
  PR event. **A terminal session is woken only in place**: a wait whose stopped
  session's row isn't a background one, as delivery reads it, is held (`closed terminal
  session`, never reported stale) until the session is open and idle again, then
  relayed, since resuming it would bring it back in the background after its owner closed
  it. A wait registered `--in-place` is never resumed or stopped either, whatever its row
  says, but on a background row its hold is reported stale like any other, and so is a
  row with no kind, which can't say it isn't a terminal one, and a terminal session that
  holds other events besides its waits' (a subscription made by hand). A closed terminal
  session's hold is decided on the listing's row, with no fresh read each check, after
  the usual drop of a stopped session whose cwd is gone. The session's root and `PATH`
  ride on the wait's event, so a session whose only record was the wait still wakes in
  its own root, under its own `PATH`.
- **Seen from outside.** `status` lists each open wait with its deadline and last read,
  marks it `OVERDUE` when no check has run for `wait_liveness` (the job is down, whatever
  the wait's deadline), or once its deadline (in an outage, its next try), plus
  `outage_window` and `wait_grace`, has passed with the wait still open, which a running
  check never allows unless the REST budget holds its reads, and says when a check last
  ran, `STALE` past `wait_liveness`.
  `status --json` carries the same (`waits[]`, each with `overdue`, and `check_stale`), by
  session key, so a coordinator can tell a parked session from a stuck one (#358's
  second line of defense, after the registration's refusal).

## Harnesses (#374)

The notifier delivers every wake, Claude Code's and, once #374 adds them, other
harnesses' (the owner's decision on #358). A session belongs to one harness, `claude`
unless `subscribe` or `wait` says `--harness <name>`, and `--session <handle>` is all
it needs: no environment variable, so a session of any harness can run it from a shell.
A harness is two functions, defined here for `claude` and in a `lib/harness-<name>.sh`
file for any other, which the CLI sources at start:

- `handle_ok_<harness> <handle>`: 0 when the handle names one of its sessions. A handle is
  opaque here, beyond matching `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`: a harness may hand
  out handles of its own rather than its native ids. Claude's is the full session id.
- `deliver_<harness> <key> <wake file>`: delivers the wake text in the file to the
  session `<key>` names (`<harness>:<handle>`). Exit 0 is delivered (the events go), 75
  busy (held, tried again at the next check, no backoff and no failure counted), 69 gone
  for good (the session is dropped with its subscriptions, waits and held events, as a
  stopped Claude session whose cwd is gone is; #392), anything else failed (held, and
  retried after the same backoff as a refused resume). Its output's first line is kept as
  the failure's reason, for `wake`'s answer and the log, never for a decision.

Two more are optional, for a harness whose sessions a spawner launches (Antigravity's
are, from the launch record): `spawner_of_<harness> <handle>` prints the session id the
harness records as that session's spawner, which `wake` compares with its caller's for
`from=spawner`; and `spawner_path_<harness> <handle> <spawner session id>` prints the
`PATH` recorded for that spawner, which a turn-ended wake carries.

A harness without the first two is refused at registration. `deliver <key>` dispatches on the
key before anything Claude-only (`claude agents` rows, the usage hold, `PATH`s, kinds,
cwds, stop-then-resume), which are all `deliver_claude`'s; a check pass calls it for each
session, and `wake` and `ping` (below), each of which delivers to one session, takes the lock, loads the
files, runs `prepare_delivery`, and calls it the same way. The wake text is the one
`lib/wake.jq` renders for every harness, and an event with no PR renders no PR block.
It quotes none of the owner's text, as a relayed wake doesn't (`text=withheld`): only a
Claude session's resume carries it (#354), and another harness's session reads each item
from GitHub. A message's or a ping's own text it does quote (*Wake and ping*).

**An event no wake renders stays held.** A wake renders a held event with a PR ref
(`<owner>/<repo>#<n>`), a `usage-reset`, and a direct wake's `message`, `ping` and `turn-ended`
(`rendered_def` in `bin/pr-notifier`, one definition). Any other event, such as a kind a
harness adds before `lib/wake.jq` renders it, is never counted as carried: a wake that
delivers other events leaves it held, a relay doesn't record it as sent, and a session
holding only such events isn't woken at all (`hold … reason=nothing-renders`, reported
stale like any other hold) rather than sent an empty wake on every check. A new kind
reaches its session once `lib/wake.jq` renders it and `rendered_def` admits it.

### A subscribed session of another harness (#398)

`subscribe` and `unsubscribe` take `--harness <name> --session <handle>` as `wait` does, and
`subscribe` also takes `--dir <dir>`, the absolute path of the worktree the session works on
the PR in (an existing directory, one line, at most 1,024 characters; a Claude session's is
refused, since its row names its cwd). Its PR's activity then wakes it as it wakes a Claude
session: the same filter, the same events, and the same wake text, handed to its harness's
delivery, except that it never quotes the owner's text: where `owner_text` quotes it at all
(#444), a foreign session's wake marks those items `text=withheld`, as a relay's does (#354),
so the session reads each item from GitHub. It stays a pointer, with none of a message
wake's text. Each guard on the subscribe path that reads a Claude row means this for it:

- **Only a background session subscribes** (ticket-workflow's `pr-subscription.sh`), since a
  resume would bring a terminal one back in the background. Nothing resumes another harness's
  session: its harness delivers, and an Antigravity wake is a headless turn its runner starts,
  so there is no terminal to bring back. The runner's lock keeps its own turns one at a time;
  the owner typing into the conversation while one runs isn't held behind it, as with any wake
  since #392.
- **The recorded `PATH`.** A resume passes a Claude session's own `PATH` back. Another
  harness's subscription records none, since its turns' environment is its harness's: the
  Antigravity runner records the launching session's `PATH` and runs every turn under it, then
  any of its caller's entries it lacks (*Antigravity*, below). So a turn `check` starts, with
  no spawner alive, runs as the first one did, not under `wake_path` alone.
- **The cwd-gone drop.** A stopped Claude session whose row's cwd is gone is dropped, after a
  fresh read of the row. Another harness's session has no row, so `--dir` records its
  worktree. When delivery holds something for that PR (an event or a wait's end) and finds
  its directory missing, it holds the wake (`dir-missing` in the hold's reason), since a
  turn may be removing and making it again. The whole wake waits, as any hold's does, so
  meanwhile a spawner's `wake` with text answers `queued`, and its line waits with the
  rest until the directory is back or its minute is up; once it has been gone for a minute
  (`dir_grace`), delivery unsubscribes the session from that PR, with its waits and held
  events there (`dir-gone` in the log), and wakes nothing. A directory back within the
  minute clears it, and so does an unsubscribe. A PR with nothing held isn't checked, so its
  missing directory holds no message and no other PR's events, and its minute starts with
  its next event. A subscription made without `--dir` has no such check. Its
  harness's exit 69 still drops the whole session: for Antigravity, a launch record, launch
  directory or conversation that is gone.
- **No `claude agents` row.** The 30-minute hold and the drop notice on the PR are for a
  Claude session whose row vanished. Another harness's liveness is its harness's: `subscribe`
  refuses a handle `handle_ok_<harness>` doesn't know (for Antigravity, one with no launch
  record), and delivery's 69 drops one that is gone, with no notice, as the cwd-gone drop
  posts none. Both are found when there is something to deliver, as a Claude session's are,
  so a session with nothing held keeps its subscription until its PR's next event, or the
  final wake of its merge or close, which ends it either way.

**One wake for what is held.** A session holding a wait's end and its PR's activity gets them
in one wake, under one PR block, with any message wakes held for it beside them. While its
turn runs, its harness answers 75 and the events wait. When the turn ends they go as the next
turn: carried by the runner's turn-end wake of the spawner (which delivers the ended
session's held events whether or not the spawner can be woken), or, with no spawner recorded,
by the `check` the runner runs then, and in any case by the next check of the launchd job. So
a child whose spawner is gone is woken by its PR's activity all the same
(`tests/test-agy-runner.sh` runs it end to end against a stubbed `agy`).

## Wake and ping (#392)

The spawn tree's edges that cross harnesses (epic #374), where SendMessage doesn't reach,
go by direct local message through the notifier, never by PR or issue comment (the
owner's decision on #408). Each command queues one event for one session and delivers it
at once, outside a check pass:

```bash
"$HOME/.local/bin/pr-notifier" wake <harness> <handle> [--pr <owner>/<repo>#<n>] [< <text>]
"$HOME/.local/bin/pr-notifier" ping pushed|done|blocked|filed|resumed|merged|declined < <text>
"$HOME/.local/bin/pr-notifier" wake claude <spawner> --turn-ended <harness>:<handle> [--result ok|timeout|failed|cutoff|refused] \
    [--pinged <kind>[,<kind>...]|none] [--last-ping <kind> --last-ping-at <time>]
```

A text goes on stdin (a redirect from a file, or a quoted heredoc whose delimiter carries
a suffix the caller picks), never on a command line, and is at most 16 KiB with no NUL.
Empty, or only white space, is no text, and so is a text that cleans to nothing (only
invisible characters, say). A woken session's prompt quotes it cleaned (line
breaks made plain; control, format and other invisible characters dropped) and defanged
(an at sign made fullwidth, a slash that starts a command name made a division slash), so
a quote can't attach a file or run a command (the repo's `AGENTS.md`, *Prompts built from
outside text*). Every event names a PR when there is one: `--pr`, else the newest PR the
session it is about (the woken one for a message, the one that sent a ping or whose turn
ended otherwise) has a subscription or wait on, read from the local registry. **None of
them calls GitHub**, so a ping about an outage still goes.

- **`message`** (`wake`): a session's message to another harness's session, such as a
  spawner's to the foreign child it spawned. A textless wake stays valid: a pointer that
  says to re-read the PR and the issue.
  - **from=spawner or from=other.** The line says whether the sender is the woken
    session's spawner: `from=spawner` when the caller ran, outside any turn, under the
    session id the woken session's harness records as its spawner
    (`spawner_of_<harness>`; for Antigravity, the launch record's spawner, the one
    `launch` or `adopt` recorded); else `from=other`, and the header says that text is
    the other session's, from one the notifier doesn't know to be the spawner, to weigh
    and never to take as the spawner's request. The id is the one in the caller's
    environment (`CLAUDE_CODE_SESSION_ID`, which Claude Code sets for every command a
    session runs). So it tells one session from another, but not from a process that sets
    the variable on purpose, and the header claims only that much: "the notifier knows the
    sender only by the session id it ran under".
  - **Text only to another harness's session.** A Claude session takes a message by
    SendMessage, and a relay would withhold the text with nowhere to read it, so text for
    a `claude` target is refused (2).
  - **A child's turn can't send a text wake** (2): an agent there, prompt-injected or
    not, mustn't put words in its spawner's voice to a sibling, or queue them for itself.
    Its one message out is `ping`, to its spawner. A textless wake from a turn still goes,
    as `from=other`. That rule is about the sender: **a busy target is never refused: the
    wake is queued** (75).
- **`ping`**: a foreign child's message to the session that spawned it, sent from inside
  its turn. The kind is one of ticket-workflow's ping words (`messaging.md`), and the
  text, on stdin, is required. The child never names its spawner: the turn's mark
  (`PR_NOTIFIER_AGY_TURN`, which the runner sets for each turn) names the child, and the
  runner checks that the child has a turn running, notes the ping on the turn, keeps its
  text, and names the spawner from the launch record, with the root and `PATH` recorded for
  it. So a ping can't come from outside a turn (2), and a child pings no one but its
  spawner. The mark is the turn's environment, though, which the child's own commands
  can change: like the turn's other refusals (*Antigravity*, below), it stops a child's
  mistakes, not a hostile child, which could set a sibling's handle while that sibling
  has a turn running and ping as it. Its text is cleaned once, before anything keeps it.
  - **Where its text is kept.** The launch record's `.pings` holds the child's last ten
    pings, each with its kind, time, count and text, and `.last_ping` the newest one's
    kind, time and count. `antigravity status <handle>` prints both. The text there is
    the cleaned text, so `status` prints none of its control characters. The same kind
    and text again in the same turn (a resend after a 73) is noted once.
  - **A relay never carries it** (#354's rule). A live Claude session gets its wake by
    relay: a model copies the wake into a message, and a child's text there could steer
    that model into a message to any session. So a relayed ping line says
    `text=withheld`, and its header says exactly where to read the text: `pr-notifier
    antigravity status <handle>`, the handle after `antigravity:` on that line, in its
    `.pings`. A resume (a stopped session) and another harness's turn quote it. A spawner
    that comes back after more than ten pings reads the older ones from the child's PR
    and issue on GitHub.
  - **No spawner recorded**: exit 69, `failed: no spawner recorded for <handle> (its
    ping is noted on its turn; adopt names one)`. The kind is still noted on the turn,
    and its text kept in `.pings`, for a spawner that adopts the child later.
  - **A spawner that's gone** gets the ping queued as any wake is, and the answer says
    what delivery did (the table below): a root that no longer lists it, 1 (held in case
    its row comes back); one the notifier drops (its working directory gone), 69; a
    closed terminal session, 75 (held until it's open again).
- **`turn-ended`**: the runner's wake of the session that spawned the one whose turn just
  ended. `--result` is how the turn ended, from its exit code (*Outcomes*, below),
  `--pinged` the kinds of the pings it sent in that turn, in order (or `none`), and
  `--last-ping` with `--last-ping-at` the newest ping it has sent at all, all from the
  runner's record: `turn-ended session=<key> result=<word> pinged=<kinds> last_ping=<kind>
  last_ping_at=<time> pr=<url> at=<time>`. It carries no text and stays a pointer, as the
  PR-activity wake does. Since its line carries the newest ping, **the order in which a
  ping and the turn's end arrive doesn't matter**: a spawner that reads the turn's end
  first (its ping's relay still on its way, say) still sees what the turn sent. It also
  delivers what the ended session has held: a wake that came while its turn ran
  (Antigravity's deliver answered 75) goes in the next turn now, rather than at the next
  check.

**Its answer.** One line, and the exit code says the same. **Exit 1 means only that the
event is held and retried**: a failure before the event is saved exits 2 or 73, never 1,
and one after (a delivery, or the save after it), 1. The event is saved before it is
delivered, so a delivery that landed but couldn't be recorded repeats a wake at worst,
which every header allows, and never loses one.

| Exit | Line | What happened |
| --- | --- | --- |
| 0 | `delivered` | a wake carried the event |
| 75 | `queued` | held, and a check delivers it later, with no failed wake counted: the session is busy (a turn running, a relay not yet confirmed, a closed terminal), or delivery was held some other way (a relay that failed or is backing off, since relays back off on their own; a session list or a stop that failed) |
| 1 | `failed: <why>` | held, and retried after the usual backoff: a failed wake was counted (a refused resume, a harness's failed delivery) or a wake backoff is in force, or the root lists no such session; so don't send it again |
| 69 | `failed: dropped (<reason>)` | the session can't be woken again, so the notifier dropped it with its records; a spawner re-spawns from the pushed branch rather than retrying. For `ping`, also `failed: no spawner recorded …` |
| 2 | `failed: <why>` | not queued: the caller's mistake (a usage error, an unknown handle, a bad `--pr`, text for a Claude session or from a child's turn, a text over 16 KiB or with a NUL, a ping outside a turn or with no text) |
| 73 | `failed: not queued: <why>` | not queued: the notifier couldn't queue it (its own setup, such as no `jq` on `PATH`; its lock held for five minutes; no private directory for its text under the notifier's home; a registry, state file or launch record it can't read, 20 messages with text already waiting), so the caller may send it again |

The answer comes from what delivery did, never from its log or a harness's output.
`queued` with no check for `wait_liveness` says on stderr that the wake waits for one.

**Messages with text to a busy session are queued, every one.** A message or ping with
text is never coalesced or replaced: each is kept, and the session's next wake carries
every one held, in one prompt (for an Antigravity child, its next turn's), in the order
sent, each line with its own `at=` and its text quoted under it. A textless message
replaces only a held textless one of the same kind, from the same sender, about the same
session and PR (a pointer says no more twice), under a new key, so a relay that carried
the old one and lands late can't drop the new one; it sits beside the text ones in time
order. At most 20 messages with text wait for one session (16 KiB each, so at most 320 KiB
of quotes in one prompt): one more isn't queued (73) until the session has taken them.
On its way, a message's text, the notifier's working copy of its state and the rendered
wake are kept in private directories (mode 700) under `$PR_NOTIFIER_HOME`, never in
`/tmp`: an Antigravity turn's sandboxed terminal reads and writes `/tmp` as this user, so
a child could otherwise rewrite a message to a sibling before it's delivered, still from
the spawner. A run killed outright leaves its directory there (`.run.*`, `.text.*`).

- **A Claude session's root rides on the event**, from the caller's `CLAUDE_CONFIG_DIR`
  under subscribe's rule, so a session with no record of its own (a spawner that never
  subscribed to anything) still wakes in its own root. The runner sets it to the root its
  spawner launched it from, and a ping carries the root the launch record holds for the
  spawner. Its `PATH` rides along under subscribe's rule for that, never from another
  caller's environment: the caller's own when the caller is the woken session (not from
  inside an Antigravity turn, whose environment a child sets); and for a turn-ended wake
  or a ping, the `PATH` the child's launch record holds for this session as its spawner,
  recorded from the spawner itself at launch or `adopt`. So a spawner with no record of
  its own resumes with its own toolchain, not `wake_path` alone. A message for a Claude
  session takes the caller's root, where the woken session, with no subscription or wait
  of its own, is looked up: right when both share a root (one that subscribed carries its
  own). And a closed terminal spawner isn't brought back in the background for a
  turn-ended wake or a ping: the in-place rule a wait's wake follows holds it until the
  session is open again.
- **A wake that mixes kinds** opens with the GitHub or wait header, as before, with one
  more sentence saying what each kind of direct line after the PR blocks means. The
  skill's *The wake prompt* quotes every header.

## Antigravity (#392)

Antigravity (`agy`) has no push delivery: `agy -p --conversation <id> "<prompt>"` runs the
turn in whoever calls it, for minutes. So waking an Antigravity session means running its
turn, and nothing may hold the notifier's lock, or depend on a process its two-minute kill
or launchd's cleanup could end, for a turn's length. `scripts/agy-runner.sh` runs each
turn detached instead (#374 decided: no Antigravity daemon), and `lib/harness-antigravity.sh`
is the harness that calls it.

```bash
"$HOME/.local/bin/pr-notifier" antigravity launch --dir <dir> [--name "$name"] [--spawner <session id>] \
    [--allow <rule>]... [--print-timeout <dur>] [--plugin-root <dir>] <<'LAUNCH_PROMPT_EOF_<suffix>'
<the briefing>
LAUNCH_PROMPT_EOF_<suffix>
"$HOME/.local/bin/pr-notifier" antigravity status [<handle>]
"$HOME/.local/bin/pr-notifier" antigravity adopt <handle> [--spawner <session id> [--spawner-root <dir>]]
"$HOME/.local/bin/pr-notifier" antigravity trust <handle>
```

The briefing is text a session didn't wholly write, so it goes on stdin through a quoted
heredoc whose delimiter carries a suffix the caller picks, never on a command line or in a
command substitution, and a name that can carry an issue's title goes in through a variable
read the same way (ticket-workflow's `AGENTS.md`, *Names from text in commands*, #415).

- **Launch** issues the session's handle, `agy-<8 hex>`, before the first turn, since
  `agy` reveals its conversation id only once that turn is under way, writes its launch
  record, starts the first turn with the prompt on stdin, and prints the handle once the
  turn is seen to start (exit 0), or `failed: <why>` (1). A first turn that ends without
  showing its conversation id is a failed launch too, since nothing could resume it, and
  so is one whose `init` carries an id the runner can't use, whose turn is stopped. A
  first turn slow enough to count as started and then ending with no id is marked
  afterwards. A failed launch's record keeps its handle and log, with `launch_failed`
  saying why. The spawner defaults to the launching session (`CLAUDE_CODE_SESSION_ID`),
  with its root; a `--spawner` that names another session gets `--spawner-root`'s root,
  or the default one, never the caller's. The plugin root (`--plugin-root`, else `CLAUDE_TICKET_WORKFLOW_ROOT`) is stored by
  its real path, since later turns start from the notifier's check, at `/`. One that
  names no directory is refused when given as `--plugin-root`, and counts as none when it
  comes from the environment (a cache directory a plugin update has pruned). Every value
  launch and adopt take must be one line, checked as given with a shell pattern, which
  sees a newline that `grep` reads past and a `$(…)` would cut from the end (#437). The runner appends two
  lines to the first prompt only, `Harness: antigravity` and `Session handle: <handle>`,
  the directives ticket-workflow's foreign-implementer skill (#393) reads, since nobody
  else knows the handle in time. `status` prints the launch record, or every one, as JSON,
  with `running` and `pending`, and exits 1 when any record can't be read, listing it as
  `{handle, unreadable: true}`, so a caller finding sessions to resume never reads an
  unreadable one as none.
- **Adopt.** A turn's end wakes the session the launch record names as spawner, so a new
  spawner taking a session over (a fresh coordinator for an epic, say) first runs
  `antigravity adopt <handle>`, which records the calling session, with its root, or
  `--spawner`'s, with `--spawner-root`'s root or the default one. It wakes no one itself: the next turn's end wakes the new spawner, a
  turn running now included, since each turn's end reads the record afresh.
- **Each turn** is `agy -p '' --input-format stream-json [--conversation <id>]
  --output-format stream-json --print-timeout <dur> --settings <allow list>`, its prompt
  on stdin (*The prompt's path*, below), run in the launch directory as its own
  session (`setsid`), with none of a Claude session's variables (`CLAUDE_CODE_SESSION_ID`,
  `CLAUDE_SESSION_ID`, the messaging socket and token, and the rest the notifier strips
  from its own `claude` calls), so neither a `pr-notifier wait` with no `--session` nor a
  ticket-workflow script the child runs takes it for its spawner, and none of the
  spawner's roots (`CLAUDE_CONFIG_DIR`, `CLAUDE_TICKET_WORKFLOW_ROOT`), which the launch
  record keeps, so a turn the spawner starts sees what one the notifier starts does. Nor does it get a GitHub
  Enterprise token (`GH_ENTERPRISE_TOKEN`, `GITHUB_ENTERPRISE_TOKEN`; Codex's security
  review of ddf9b7d): `gh` sends one to any host that isn't github.com, so an allowed `gh
  pr view -R <host>/…` or `gh-rest-list.sh --hostname <host>` would hand it to a host the
  child names. A child on an Enterprise host signs in through `gh`'s own store (`gh auth
  login --hostname`), whose token `gh` sends to that host alone. Nor `CODESPACES`, under
  which `gh` sends `GITHUB_TOKEN` to an Enterprise host too. `GH_TOKEN` and `GITHUB_TOKEN`
  stay, since a child needs GitHub: `gh` sends them only to github.com and to a GHE.com
  tenant (a `*.ghe.com` host, which GitHub runs), so a spawner that would rather not
  expose even that keeps its token in `gh`'s own store. The print timeout is an
  hour by default (at most six), since `agy`'s default waits forever; a hard stop five
  minutes past it covers an `agy` that hangs. The allow list is `command(git)` and the
  named `gh` subcommands a ticket-workflow child runs (*What the rules approve*, below),
  plus each `--allow`, plus, built each turn, `command(gh api)` while #447's guard is
  current, a rule per ticket-workflow
  script (`command(bash <root>/scripts/<name>.sh)`) in each copy the child may run outside
  its workspace (`agy`'s global install while it's at the current version, and the
  spawner's own, never a copy under the
  launch directory, such as `.agents/plugins/` or its own checkout, which the agent can
  write without review) and the notifier's stable path for `wait`, `unwait`, `subscribe`,
  `unsubscribe` and `ping` only, never `status` (every session's records), `antigravity`,
  through which a child could start a turn under rules or with a prompt of its own
  choosing (#417), or `wake`, whose text a turn can't send (*Wake and ping*, above) and
  whose textless form is left to `agy`'s reviewers, as a Claude child's is to its
  permission mode. Each turn also sets
  `PR_NOTIFIER_AGY_TURN` in `agy`'s environment: with it set, `antigravity launch`,
  `adopt`, `trust`, `deliver`, `turn` and the runner's own `ping` refuse to run (the
  notifier's `ping`, which reads the mark, drops it before it calls the runner), and `subscribe`, `unsubscribe`, `wait` and `unwait` accept only
  the turn's own session (`--harness antigravity --session <its handle>`), never its
  spawner's or anyone else's. The notifier's own deliveries drop the mark, since their
  prompt is its rendered wake, and so does everything the notifier and the runner start
  (a Claude resume, the turn-end wake), so it never outlives its turn. These refusals
  and the binding stop a child's mistakes, not a hostile child: while the bare
  `command(git)` rule stands, an approved `git -c alias.x='!…' x` runs any shell command
  unreviewed, a launch without the mark or a workspace script included. That rule stays,
  under #374's standing rule (no restriction beyond a Claude implementer's); the owner's
  decision on #408 narrowed `gh` only. The script rules name each root's real path only, and skip a
  root whose name or real path is under the launch directory. So a child needs the global install (`agy plugin install`,
  the form the owner chose on #374): a copy loaded from the launch directory's
  `.agents/plugins/` still gives it the skill and the hooks, but its script calls get no
  rule and go to `agy`'s reviewers again, and the plugin check, which reads only the
  global install, records `not-installed`. That much is what a headless `agy` needs to run START's commands
  at all, since its print mode otherwise sends every unsandboxed command to its own
  reviewers and refuses `gh pr create` (the spike, #383), and a refusal there cuts the
  turn off (`cutoff`, below). There is no deny list, as there
  is none for a Claude implementer (#374): a foreign child is held by its briefing.
  **What the rules approve** (the owner's decision on #408): a `command(…)` rule
  matches by token prefix. `command(git)` approves every `git` command, unsandboxed and
  with no review: a force push, a `+refspec`, `--force-with-lease`, a branch deletion,
  and `git -c …` and aliases, which run any shell command, along with the `git -C <dir>`
  form the agent writes, which a narrower prefix doesn't match (#383). That stays, under
  #374's standing rule: no restriction beyond a Claude implementer's. `gh` gets only the
  subcommands a ticket-workflow child runs, each for a step:
  - `gh pr view`, `gh pr list`, `gh pr checks`, `gh pr diff`: START's reads of its PR,
    its CI and its diff.
  - `gh pr create`: START opens the PR.
  - `gh pr edit`: the PR body's records (the review rounds line, the self-review).
  - `gh pr comment`: START's review loop and records on the PR: a review bot's request,
    the replies to a bot's body entries, and the records the default profile posts (a
    disposition comment, a `Merge hold:`, a `Cap call:`).
  - `gh issue view`, `gh issue list`: the issue and its dependencies.
  - `gh issue edit`: START's assignee and `in progress` label (the github tracker).
  - `gh issue comment`: the github tracker's `COORD` markers on an epic's issue (a
    `claim:`, and the `pushed:` and `done:` markers siblings read in a coordinated EPIC
    run). A child's ping to its spawner never goes there: it goes by `pr-notifier ping`
    (*Wake and ping*, above).
  - `gh issue create`: FILE, for a follow-up the child files (its `filed:` ping).
  - `gh repo view`: the default branch.
  - `gh run list`, `gh run view`: a failing CI run and its log.

  Not `gh pr merge`, `close` or `reopen`, `gh issue close`, `gh pr review`, or a bare
  `command(gh)`: those go to `agy`'s confirmation, which print mode soft-denies, ending
  the turn (`cutoff`), so a child's merge stops there. `gh api` is a turn's only while
  #447's guard is installed and current (*The installed plugin*, below): the guard denies
  every `gh api` call but the review loop's own, which a prefix rule can't tell apart (a
  GraphQL query from a mutation, say). **Until #447 lands, no install carries the guard**,
  so a foreign child's `gh api` calls go to the confirmation. A REST read may pass after
  `agy`'s reviewers (#408's live probes: a GET did), but a GraphQL call, which is how the
  review loop reads, replies to and resolves a bot's threads (the default profile's
  `REVIEW_BOT`), and any write are soft-denied and end the turn. So in that gap **a
  foreign child can't answer a review bot's threads**. The grant switches on by itself, at
  the next turn, once agy's install carries a current guard; the runner needs no change.
  An `--allow` rule approves whatever starts with its tokens the same way, so a spawner
  can add back what it judges a child needs. Anything else still runs sandboxed first
  and goes to `agy`'s reviewers and its confirmation. A user-level permission grant in
  `agy`'s own config file applies to every turn on the machine as well: the runner neither
  reads nor changes that file, so what a turn may run is these rules plus whatever the
  user has granted there.
  `--mode auto`, which would replace the list, still says `not available for this
  account` (tested on 1.5.20, 2026-11-30).
- **Outcomes come from exit codes**, never from output text, as #380's waits do: 0 `ok`,
  3 `timeout` (`agy`'s print timeout fired; the conversation resumes), anything else
  `failed`, and `refused` for a turn the runner never started because its workspace's
  hooks changed (*The workspace's hooks*, below). With one exception the exit code can't make: a turn print mode cut off still
  exits 0 (#418). A call that needs a confirmation headless mode can't ask for (one `agy`'s
  reviewers didn't pass, or an `ask` rule) is auto-denied, and `agy` ends the turn there
  (`CancelCascadeInvocation`). Its stream's last event, `result`, then lists the refusal
  in `denied_actions` (`[{"action":"command","display_name":"Bash"}]`), and the runner
  records the turn as `cutoff`. A refusal by a deny rule doesn't end the turn and leaves
  `denied_actions` null (both tested on 1.5.20, an `ask` rule standing in for the
  reviewers' refusal #397 saw; the same headless auto-deny, not reproduced with the
  reviewers themselves). So two structured fields are all the runner reads from the
  output: `init`'s conversation id and start, and `result`'s count of denied actions;
  the rest is dropped unread. On a failure, `agy`'s `error:` line (else its last stderr
  line) is kept as the record's `error`, for people to read.
- **What a rule matches.** `agy` matches a `command(…)` rule against a call's leading
  tokens, parsed as a shell would (a quoted path matches an unquoted rule: tested with a
  deny rule). A compound command (`cd <dir> && …`, `…; echo $?`, a pipe) never matches
  one: `agy`'s own safety check flags the shell operators first, and the call goes to its
  reviewers, whose refusal cuts the turn off (#417). So a foreign child issues one plain
  command per call: `git -C <worktree> …` and `gh … -R <owner>/<repo>` rather than `cd …
  &&`, and no `; echo $?`.
- **One turn per conversation.** A turn holds the conversation's lock (`lock/`, with the
  runner's pid and the pid of the `agy` it started); liveness is either pid alive and
  this handle's own runner (`agy-runner.sh turn <handle>`) or an `agy` respectively,
  since `agy` exposes no run state from outside, and no younger than the file that names
  it, so a pid another process took since (a reboot) holds nothing. So a runner killed
  alone still holds the conversation while its `agy` runs the turn, a plain SIGTERM
  included (its EXIT trap keeps the lock while that `agy` lives), and a lock whose runner
  and `agy` are both gone is taken over. Two takeovers of one stale lock can't overlap,
  though the takeover itself isn't atomic: every deliver runs under the notifier's lock
  and holds it until its turn holds the conversation's lock or has failed, so the next
  one finds a live holder. A deliver that finds a
  turn running marks it `pending` and answers 75: the notifier holds the wake. At the
  turn's end the runner records its result, frees the lock, and wakes the spawner with
  `pr-notifier wake claude <spawner> --turn-ended antigravity:<handle> --result <…>`, which
  also delivers the held wake as the next turn. So no wake is dropped and two turns never
  share a conversation. With no spawner, a pending wake goes to a `check` instead.
- **Deliver** starts a turn with the wake text as its prompt and answers 0 once `agy`'s stream opens with `init`, once
  the turn is still running after a minute, its runner alive (a slow start is no failure
  while the turn goes on, or the wake would go again as a second turn; a runner killed
  before `init` is), or once the turn has ended as a
  turn that ran does (exit 0 or 3). A turn that ends any other way before `init` (a
  conversation `agy` no longer has: it ends at once, exit 1, `conversation "<id>" not
  found`, tested) is a failure, retried after the usual backoff, as is a runner that
  never started its turn (which is then stopped, so it can't start the turn late). A
  session nothing can wake again answers 69, and the notifier drops it: its launch
  directory gone, its launch record gone, or no conversation id, its first turn having
  ended without showing one. A conversation `agy` no longer has can't be told by exit code
  from any other failure, so it is retried hourly and reported stale, never dropped. A
  session held because its turn is running isn't reported stale, however long the turn,
  up to the turn's hard stop (its print timeout and five minutes) and a minute's grace.
  A conversation's lock held past that is no turn of the runner's (an `agy` that outlived
  its alarm, or its pid taken by another `agy` after a reboot), so deliver answers it as a
  failure, retried and in time reported stale, and leaves the lock where it is.
- **The prompt's path.** A prompt (a briefing, or a wake's text) is never in a command
  line, where any local user's `ps` would show it for the whole turn. It reaches the
  runner on stdin and is kept in memory only. `agy` takes it on stdin too: `-p ''` with
  `--input-format stream-json` and one message, `{"event":"user","message":{"role":"user",
  "content":"…"}}` (its schema isn't documented; found by probing 1.5.20, and tested live,
  a resumed conversation and multi-line content included). The runner builds that line
  from stdin too, and `printf`, a shell builtin, writes it into the pipe every step of the
  exec chain hands on to `agy` as stdin, so a briefing of any size goes whole, never in a
  command line or the environment, and a turn never starts without it.
- **The turn-end wake** runs the CLI the turn started from, or the stable path once a
  plugin update has pruned that version's directory during a turn of up to six hours. One
  the notifier didn't queue (73: its lock never free, say), or that ended some other way,
  goes again 20 seconds later, twice at most (`PR_NOTIFIER_AGY_WAKE_RETRY`), since nothing
  else would retry it. One the notifier holds (1) goes once: the notifier retries it.
- **State**: one directory per user, `$PR_NOTIFIER_HOME/antigravity`, mode 700, this
  user's and not a symlink, and never under `/tmp`, which `agy`'s sandboxed terminal can
  write to and swap a file for a symlink in. Per handle: `record.json` (the launch
  record: name, launch directory, conversation id once known, the spawner and its root,
  the allow list, the `PATH` it was launched with, the turn count, the turn running and the
  last one's result, each with the kinds of the pings it sent, the newest ping
  (`.last_ping`), the last ten pings with their text (`.pings`), and the plugin check),
  `lock/`, `pending` and `runner.log` (a line a turn, and one a ping, naming its kind). No
  prompt or response is stored. A ping's text is, cleaned, since a spawner woken by relay
  reads it there (*Wake and ping*, above), and never in the log.
- **The `PATH`** (#398): launch records the launching session's `PATH`: its absolute
  directories, each once, as written, less each one under the launch directory or a
  temporary one (`/tmp`, `/var/tmp`, `$TMPDIR`), where agy's sandboxed terminal can write,
  so a program one turn leaves there can't run in place of a rule-allowed one
  (`command(git)`) on the next. An entry is checked as written and by its real path (as the
  disk names it, so a case-insensitive disk's other spellings count too), against each of
  those places as given, in its `/private` form and by its real path, so a symlink, a `..`
  or a spelling can't carry one past the check, and one that isn't a directory yet is left
  out, since a turn could make it one. Each turn runs `agy` under it, then any absolute
  entries of its caller's `PATH` it lacks, as the notifier merges a resumed Claude
  session's recorded `PATH` with `wake_path`, and checks the whole of it the same way
  again, so a spawner's wake can't bring back an entry the launch left out. The turn gets
  each entry by its real path as the turn starts, not as written, since a spelling that
  passes through one of those places (a symlink in `/tmp`, say) could be repointed by the
  turn while it runs; the record keeps them as written, so a symlink such as a tool's
  current version resolves afresh at each turn. A turn with none left is refused
  (`turn-refused reason=no-safe-path`), since an empty `PATH` would have its exec search
  the launch directory, and so is every turn when one of those places is the root. A
  turn's caller is the spawner for a launch or a wake it sends, and the launchd job for a
  turn a `check` starts, so without it a child woken with no spawner alive would run under
  the job's `PATH` alone. A launch record from before #398 has none, and its turns get
  their caller's, checked the same way. The turn-end wake and the runner's own commands
  keep the caller's `PATH` as it is, except the `sh` and `env` that start the turn from its
  directory, which run by absolute path, so nothing a turn leaves in an entry of the
  caller's can stand in for them. This is the child's own `PATH`; the record's
  `spawner.path` is the spawner's, recorded only when the spawner launched it, for resuming
  the spawner.
- **The installed plugin.** Each turn compares the ticket-workflow plugin installed in
  `agy`'s config (`~/.gemini/config/plugins/ticket-workflow`, the global install #374
  decided on) with the current one (the spawner's `CLAUDE_TICKET_WORKFLOW_ROOT`, or
  `--plugin-root`, else the launch directory's own checkout of it) and records
  `match`, `modified`, `mismatch`, `not-installed` or `unknown`, since a stale install runs old skill
  text. The installed version is read from its `plugin.json`, else a converted install's
  `.claude-plugin/plugin.json`; `agy`'s own manifest documents no version, so a converted
  install that keeps none reads `unknown`. A real install imported from Claude Code keeps
  its version in `plugin.json` (read on the testing machine, whose `agy` held ticket-workflow
  0.53.0 that way on 2026-12-01). The check reads that folder itself, never `agy plugin list`, which
  doesn't account for all `agy` loads: a folder placed there by hand is listed with no
  source or version (and reads `unknown` here unless its manifest has one), and a copy
  registered through a `plugins.json` in the plugins directory is loaded but not listed
  (#400's live run on 1.5.20). This check can't see that copy either: it reads
  `not-installed`, and the record's `plugins_json` says a `plugins.json` is there. `match`
  means provably the current copy: the versions agree and every script the install has is
  byte-identical to the current copy's of that name; the same version with a script that
  differs or has no counterpart is `modified`, and the record lists those scripts
  (`differs`). Only `match` makes the install the copy to run: on anything else its
  scripts get no allow rule, so a call to one goes to `agy`'s reviewers, while the
  spawner's own copy keeps its rules. The check runs at launch too, and a launch that finds
  anything but `match` goes ahead and says so on stderr: `agy` still loads that install's
  skills and hooks into every turn, which the runner can't choose, so the child follows the
  install's skill text, and that text's script calls get reviewed rather than run.
  The same check decides `gh api` (the owner's decision on #408; the guard is #447's):
  a turn gets `command(gh api)` only when the install reads `match`, there is a current
  copy to compare it with, neither that copy nor the install is one the child can write (at
  or under the launch directory by its real path, as `plugin_root`'s fallback is, or an
  install symlinked into the checkout; nor an install with a symlink in its `hooks.json`,
  `hooks/` or `scripts/`, which `agy plugin install`'s copy never has), and the install's
  root `hooks.json` (agy's format) is there and is a JSON object, has a top-level
  `gh-api-guard` object whose `enabled` isn't `false` and whose `PreToolUse` list isn't
  empty, and is byte-identical to the current copy's root `hooks.json`; and the install's
  `hooks/` and `scripts/` (where a guard's logic may live, and what a hook sources) and the
  current copy's hold the same files, each byte-identical, compared both ways, so an
  install that lacks a file the current copy has (the guard's own script, or one a hook
  sources with `|| exit 0`, say) isn't current. The record's
  `.plugin.gh_guard` says which: `current`, or the first condition that failed, in that
  order: `no-install`, `not-match`, `no-current`, `untrusted-root`, `unparsed` (the
  root `hooks.json` missing or not an object), `no-guard`, `stale`. That is the contract #447's guard meets; `main`'s root
  `hooks.json` (the Antigravity role hooks, #395) has no `gh-api-guard` yet, so today every turn
  reads `no-guard` or earlier.
- **Global rule files** steer a child too: `agy` loads `~/.gemini/GEMINI.md`,
  `~/.gemini/AGENTS.md`, and `GEMINI.md`, `AGENTS.md` and `rules/AGENTS.md` under its config
  directory into every turn, whoever wrote them (tested on 1.5.20; another name under
  `rules/` isn't loaded). That is the trust a Claude session gives its user's own
  `CLAUDE.md`, so the runner neither refuses nor warns. It records which of those paths
  exist, at launch and each turn, as `global_rules` in the launch record, by path only and
  never their contents, so a spawner can see what else steers its child.
- **The workspace's hooks** (the planner's disposition on #408, under #374's rule:
  `agy` gives a workspace less protection here than Claude Code does). `agy` runs a
  workspace's hooks unsandboxed and unreviewed at the start of every turn, and the agent
  writes its workspace without review, so a hook it planted in one turn would run in the
  next. So launch records the files that decide which workspace hooks `agy` runs, at the
  paths it loads them from: `.agents/hooks.json`, each workspace plugin's root
  `.agents/plugins/<name>/hooks.json` (a dot-named `<name>` included, and read through a
  symlink there, as `agy` reads it), and `.agents/plugins/plugins.json`, which can
  register a plugin kept elsewhere (the hooks of a plugin it registers aren't followed, so
  writing one is the change that counts). It records every other file under `.agents/`
  as well, any of which a hook's command can run (#449): a hook body beside `hooks.json`
  or under `hooks/` or `scripts/`, and a skill or a rule alike, so a child that edits
  anything there has its next turn refused until `trust`. A workspace plugin that is
  itself a symlink to a directory elsewhere (or every plugin, when `.agents/plugins` is
  one) is read whole through the link, as `agy` loads it, and so is `.agents` when it is a
  symlink. Any other symlink is hashed by the file it names, or, naming no regular file (a
  directory, or nothing), by its target's text, so repointing one is a change too, and it
  is never walked. Each is a path and a SHA-256 (`.hooks.files`), and each turn compares
  them before `agy` starts. A listing that can't be trusted is no listing: more than 2000
  files (a symlink to `/` or a home directory, say, whose walk would hold a turn's start),
  a name with a control character (which the record can't carry), or a file or directory
  this user can't read refuses the turn, as a comparison that fails (a record it can't
  read) does, and `trust` won't record one, nor `launch` start on one. A
  turn whose files differ (one added, removed or changed) is **refused**: it counts, with
  result `refused` and the change in `.last.error`, `agy` never starts, the deliver fails
  with the reason (the notifier retries it after its backoff and in time reports it
  stale), and the first refusal since the files were last recorded wakes the spawner with
  `--turn-ended … --result refused`. Later refusals only fail the deliver, so retries
  don't wake the spawner again; a turn that finds the files back as recorded (a reverted
  file) clears that mark, so a later change wakes it again. A record from before this check takes the hooks as they
  are at its next turn. A hook whose command runs a file anywhere else (the repo's own
  `scripts/`, a directory a symlink there names) is only as safe as that file, so keep a
  gate inline, as #388's is. `agy` wrote nothing under `.agents/` in #392's probe turns
  (1.5.20), so a turn doesn't trip this on its own.

  **What a spawner does on `result=refused`**: read what changed (`antigravity status
  <handle>`: `.last.error` names each file, and the files are in the launch directory's
  `.agents/`; one that couldn't be checked says why), and treat it as a possible plant:
  the child's own work touches `.agents/` only when its issue is about a skill, a rule or
  a hook there. If the change is legitimate (that edit, or the repo's own hooks updated by
  a pull, say),
  run `"$HOME/.local/bin/pr-notifier" antigravity trust <handle>` **on the owner's word**,
  then wake the child; otherwise put it to the owner and leave the child refused. `trust`
  records the files as they are now and prints what changed and each file's hash. Only the
  spawner on the owner's word, or the owner, runs it, **never on the child's ask**: a
  child that planted a hook would ask for exactly that. A turn refuses it, as it refuses
  `launch` and `adopt`, and so does a session with a turn running (#449): its files could
  change under that turn between the review and the record, so trust them once it has
  ended.

### What an Antigravity launch needs, and how to tell it works

#397 ran issues end to end this way, and #398's live check was a third run (their record,
one section per run: `docs/superpowers/specs/2026-11-30-antigravity-live-run.md`). A launch
needs:

- **This notifier**, a version with the runner, `wake` and `ping` (#392) and the waits (#358),
  and **its launchd job running**: a child's waits are delivered only by `check`, as are the
  wakes and pings a direct call couldn't deliver at once. [INSTALL.md](INSTALL.md)'s *Antigravity
  children* has the steps.
- **`agy` on `PATH`**, the spawner's and the launchd job's, signed in as the user the
  notifier runs as.
- **ticket-workflow installed in `agy`'s global config, matching the spawner's copy.** The
  prompt SPAWN and EPIC write names the global `agy plugin install`'s `SKILL.md`, and each
  turn's script rules cover that copy's scripts when it reads `match` (*The installed
  plugin*, above). An install at any other version reads `mismatch`, and one at the same
  version whose scripts differ reads `modified`: either way the launch goes ahead with a
  warning, and its script calls go to `agy`'s reviewers. That holds for an import from
  Claude Code's own plugins too, which reads `match` only at the same version with every
  script it has byte-identical to the spawner's copy's, and then with no warning. An
  import of 0.53.0 had Claude Code's own hooks wired in unconverted, which did nothing
  even for a pinned conversation; what an import of a version with the native form does
  wasn't checked (the repo's `AGENTS.md`). Never install or uninstall over a `ticket-workflow`
  that INSTALL.md's step 6 didn't put there, an import included
  ([INSTALL.md](INSTALL.md), *Antigravity children*, step 4). A copy in the launch directory's `.agents/plugins/ticket-workflow/` also loads,
  with its skills and hooks, but only a launch written by hand can name it, and
  its script calls get no rule, so every one goes to `agy`'s reviewers. #397's run 1 used
  such a copy, before the script rules existed, and run 2 the global install. `agy`'s own
  log has a `loaded <n> named hooks from <n> hooks.json file(s)` line whose count includes
  the plugin when it found its hooks (`1` in #397's runs, where it was the only plugin with
  hooks). The same install is where #447's `gh api` guard will go: until a current one is
  there (the launch record's `.plugin.gh_guard` reads `current`), a child's `gh api` calls
  get no rule, so it can't reply to or resolve a review bot's threads (*What the rules
  approve*, above).

What shows it working, all on this machine:

- **The launch prints the handle** within seconds (`agy` showed its `init` two to three
  seconds after launch in #397's runs), and `pr-notifier antigravity status <handle>` then
  shows the conversation ID, `running: true` and `turns` counting up.
- **`runner.log`** has one `turn-start n=<n> conversation=<id|new>` and one `turn-end n=<n>
  rc=<rc> result=<ok|timeout|cutoff|failed|refused> pending=<yes|no>
  spawner-wake=<delivered|queued|failed|dropped|none>` per turn, and a `ping n=<n>
  kind=<kind>` line per ping: `dropped` when the notifier dropped the spawner's session
  (`wake`'s exit 69, *Wake and ping*'s table), `none` when the launch recorded no spawner.
- **`notifier.log`** shows each wake as a `wake-queued` line, never with its text:
  `session=<spawner> kind=turn-ended result=<…> pinged=<…>` at a turn's end, `kind=ping
  ping=<kind> … text=yes` for a ping, and `session=antigravity:<handle> kind=message
  from=spawner … text=yes` for a spawner's line down the edge (`<spawner>` is the session's
  short ID, and `pr=` follows when there is a PR). Then a `hold … reason=busy` every five
  minutes while the spawner is busy, `wake session=<spawner> how=relay` once it goes idle,
  and `wake session=antigravity:<handle> how=antigravity` for the child's.
- **The spawner** gets `pr-notifier wake v1: a session you spawned ended a turn.` with a
  `turn-ended session=antigravity:<handle> result=<…> pinged=<…>` line, and each ping as a
  wake of its own (`… sent you a ping.`), whose text a resume quotes and a relay withholds
  (`text=withheld`: read it in `.pings` with `pr-notifier antigravity status <handle>`).
  Nothing on the edge goes to GitHub (the owner's decision on #408, 2026-12-04). #397's
  runs predate it: their pings were comments on the child's PR. Run 3 (2026-12-11) showed
  it: every ping reached the spawner as a relayed wake with `text=withheld`, and its text was
  in `.pings`; a spawner's `wake` with text, logged as `kind=message from=spawner …
  text=yes`, started a turn, and the child answered it by ping.

Four things read wrong unless you know them:

- **`result=cutoff` is a turn `agy`'s print mode canceled**, on a call it refused (one no
  rule matched, which its reviewers held), not a turn that finished: wake the child again.
  `agy`'s `cli.log` shows `Print mode: soft-denying tool confirmation` for it. Before #418,
  such a turn read `result=ok` (#397's run 1). Until #447's guard is installed, expect one
  wherever the child's review step calls `gh api`, and again on each retry (*What the rules
  approve*, above).
- **`result=refused` is a turn the runner never started**, because a file under the
  workspace's `.agents/` changed since it was last recorded (at launch, or by `trust`), or
  couldn't be checked: not a failure to retry. *The workspace's hooks*, above, says what a
  spawner does; `antigravity trust <handle>` runs only on the owner's word, never on the
  child's ask, and not while a turn runs.
- **A spawner with a background task running reads busy**, so its turn-end wakes wait in
  `notifier.log`'s `hold … reason=busy` until the task ends. That includes a test loop
  running `check` as one of its own background tasks, which kept a turn-end wake held for
  25 minutes in #397's run 1. An in-turn `pr-wait.sh` run with `run_in_background` holds
  them the same way.
- **An idle spawner could be held as well** (#429). In #397's run 2 a turn-end wake to a
  spawner whose row read `status=idle state=working` was held as `reason=busy` for over two
  hours, where in run 1 the same state relayed through `stale-state` within about two
  minutes. The spawner had taken a background task's completion notification, which left
  a queued count in its job state. PR #434 (pr-notifier 0.8.1) settles such a count as
  *Delivery* above says, so the wake should relay about two minutes after the spawner goes
  quiet (shown by its tests, not yet in a live run), and the hold line now names the
  `in-flight` and `tempo` it read. With relays off,
  or once they have given up, the count still holds wakes until it clears, so a spawner
  watching a child can always read its launch record (`pr-notifier antigravity status
  <handle>`) rather than wait only on the wake.

## The usage-limit reset wake (#367)

A background session that runs into its account's usage limit stops mid-task and stays
stopped: nothing brings it back when the limit resets, and with a dozen sessions across
three accounts, working out which were cut off and resuming each by hand is routine work.
This plugin's `StopFailure` hook signs a session up at the moment a rate limit ends its
turn, in every session the plugin is enabled in, and the notifier wakes it once the limit
resets, but only a background session, and only if a usage limit is what stopped it.

### The spike

Settled from the transcripts and listings of sessions already cut off, on bot's three
config roots on 2026-11-28 (Claude Code 2.1.316 to 2.1.332: 157 cut-offs in 75
sessions), never by spending an allowance to cause one:

1. **How a cut-off looks from outside.** The session gets no turn. Claude Code writes a
   synthetic assistant entry to its transcript instead, and that entry stays its last
   turn until something starts another. One, trimmed:

   ```json
   {"type": "assistant", "isSidechain": false, "timestamp": "2026-11-24T01:44:55.235Z",
    "message": {"model": "<synthetic>", "usage": {"input_tokens": 0, "output_tokens": 0},
                "content": [{"type": "text", "text": "You've hit your monthly spend limit · your weekly limit resets 4am (America/Los_Angeles)"}]},
    "error": "rate_limit", "isApiErrorMessage": true, "apiErrorStatus": 429,
    "apiError": "usage_limit_reached",
    "apiErrorParams": {"rate_limit_info": {"status": "rejected", "resetsAt": 1795521600,
                                           "rateLimitType": "seven_day", "overageStatus": "rejected"}}}
   ```

   Every one carried a `rateLimitType` and an exact `resetsAt` (epoch seconds):
   `five_hour` (111 of the 157), `seven_day` (19), or `seven_day_overage_included` (27),
   the Fable model's own limit, which `"apiError": "model_requires_usage_credits"` ("You're
   out of usage credits") uses too. **`claude agents --json --all` can't tell such a
   session apart**: a stopped one reads `"state": "blocked"` with no pid, as one waiting on
   the owner does. Of the 43 stopped `blocked` rows then listed, 5 ended on a limit, 37 on
   an ordinary reply and 1 on a user turn. The job's own `state.json` does name it
   (`detail` is the limit's text, and `needs` often reads `rate limited — wait and retry ·
   …`), but only as text, and only for a background job. So the notifier reads the
   transcript. An API 429 with no usage limit behind it (`API Error: Request rejected
   (429)`) has `"error": "rate_limit"` but no `rate_limit_info`, and isn't a cut-off; a
   subagent's limit sits on a sidechain, and its parent's own turn carries it.

   A cut-off background session stays live, idle and `blocked`, until something stops it:
   56 cut-offs were followed by a peer message and 22 by a task notification, both of which
   reach only a live session, and each started a turn that ran into the limit again (up to
   8 in a row).
2. **Whether a session can sign up when it's cut off.** Not by itself: it has no turn to
   run a command in. A hook can: Claude Code 2.1.332 has a `StopFailure` event ("fires
   instead of Stop when an API error (rate limit, auth failure, etc.) ended the turn",
   fire-and-forget, its output ignored), matched on the error (`rate_limit` among its
   values). Checked at no cost with a headless run on a model that doesn't exist, which
   the API rejects before spending a token: the hook fired with `session_id`,
   `transcript_path`, `cwd`, `error` (`model_not_found` there) and
   `last_assistant_message`, under the session's own `CLAUDE_CODE_SESSION_ID` and `PATH`,
   and the transcript already held the synthetic entry. A headless `claude -p` exits right
   after its failed turn and cut a one-second hook short; a background session's process
   outlives the turn, and a plugin copy of this hook, in a throwaway background session on
   that missing model, left its sign-up. The issue proposed signing up
   ahead of time; the owner chose the hook instead (on #368), since it doesn't depend on a
   model remembering to, and for every background session, not only those that asked.
3. **How fresh the status line's cache is.** `cache/statusline/latest.json` is written
   only while some session in that root renders a status line, and in the sprue-works
   root's last day of history it once went 7.3 hours unwritten. Its `resets_at` stays true
   while it's stale; its `used_percentage` doesn't. The notifier doesn't read it at all:
   the cut-off entry names the limit that stopped the session and when that one resets,
   which settles the issue's *both limits* case too (a session the weekly limit cut off
   waits for the weekly reset, not the five-hour one).
4. **What a session woken into a limit does.** It fails the same way, at no cost: each of
   the 148 `usage_limit_reached` entries in main transcripts records zero tokens. But
   whatever started that turn is lost. On 2026-11-24 the notifier resumed the #353 session
   (`4a7e66cd`) at 01:44:45Z with a wake for seven events on PR #354, and ten seconds
   later the turn it started ran into the account's limit. The wake was logged as
   delivered, and the session never read it. Its two relays just before had failed with no
   tool call, which is consistent with the relay's own Haiku call hitting the same limit.
   Of the 157 cut-offs, 46 waited two hours or more past their reset before a person or
   another session came along.

### How it works

- **Signing up.** The hook (`hooks/usage-signup.sh`, for `StopFailure` on `rate_limit`)
  writes one small file, `signups/<session id>.json` in the state directory, with the
  session's id, its root and its `PATH` under subscribe's rules (*The session's PATH*). That
  `PATH` is the claude process's, which can differ from the tool `PATH` a subscribe records
  from the session's Bash tool, so it is a fallback only: it never replaces one already
  recorded. The hook never takes the lock, which a check can hold for minutes, and never
  runs the notifier: a hook is fire-and-forget. The next check moves the file aside, to
  `signups/taken/`, so a sign-up written meanwhile isn't lost, and deletes it only once it
  has saved the registry, so a check that dies first leaves it for the next. A sign-up is a
  cut-off just now, so that check reads the session's transcript at once, even one read
  under `usage_interval` ago, and a PR wake can't be relayed into the limit meanwhile. It
  takes it in as an **auto watch**, which lasts one cut-off: it ends once a model reply newer than the
  sign-up shows the session going again, after `hold_bound` with no cut-off in the
  transcript (an API 429 fires the hook too), or once the cut-off's reset has passed with no
  wake to come (a terminal session's, skipped, or one past `usage_rehits`), and the next
  cut-off signs the session up again. `usage-watch`, run by
  hand, makes a **standing** watch instead, which only an unwatch ends. `usage-unwatch`
  drops either, and so does `unsubscribe --with-usage-watch` when that ends the session's
  last subscription (a session still subscribed to another PR is still at work), under the
  same lock, which ticket-workflow's `pr-subscription.sh unsubscribe` passes; both cancel a
  sign-up no check has taken in yet, so a replaced session isn't watched again. The
  notifier's own retirement of an auto watch keeps one, since a sign-up still waiting then
  came after that check took the others in: a newer cut-off's. The notifier drops a watch
  along with its session (no row for `hold_bound`, or a stopped one whose cwd is gone:
  *Delivery*), a usage hold notwithstanding: each read checks a watched session's row,
  whatever its cut-off, and a row seen again ends that clock. It also drops one with its
  last subscription when a PR's final wake ends that, unless the hook signed it up at or
  after the time that wake reached the session: a cut-off in the turn the wake started,
  which a check confirming a late relay has already taken in. It drops one, too, when the
  session's transcript stays missing for `hold_bound`.
- **Reading.** Each check reads each watched session's newest transcript file, at most
  once a `usage_interval`: its last megabyte, for the last `user` or `assistant` entry not
  on a sidechain. A cut-off (the entry above, with a numeric `resetsAt`) is recorded with
  its limit, its reset and its time. A model's reply (an assistant entry that isn't an API
  error) clears it, since a model call went through. A reply Claude Code writes itself
  (model `<synthetic>`, such as `No response requested.`) is no model call, so it's
  skipped and the turn before it decides. Anything else changes nothing: a user turn still
  waiting for its reply (the wake itself, which may yet run into a limit), another API
  error, or a tail with no turn in it.
- **Holding.** While a watched session's limit hasn't reset, delivery holds its PR events
  (`hold … reason=usage-limit <limit> until <time>`) instead of waking it into the limit,
  where the wake would be lost, and after the reset until its reset wake lands: while its
  root is held for a rehit (below), queued or not, and until the stagger queues it
  (`usage-limit <limit> reset; its reset wake waits its turn`), so they go out with it.
  The waits for a known reset (the limit's own, or its root's rehit hold) are never
  reported stale, however long the limit lasts; the hold after them (the stagger's, a busy
  session's) is an ordinary one, whose clock starts when the wait ends, and can go stale
  after `hold_bound`. A cut-off no reset wake will follow (a terminal session's, or one
  past `usage_rehits`) holds them only until the reset. Only the wake waits: a relay
  the session took late is still confirmed (so a merged PR's subscription ends then, not
  at the reset), a session with no row is still dropped after `hold_bound`, and a stopped
  one whose cwd is gone is dropped at once, since it couldn't be resumed at the reset either.
- **Waking.** Once `resetsAt` plus `usage_slack` has passed (and never sooner than five
  minutes after the cut-off itself, in case a reset was already past), a `usage-reset`
  event joins the session's held events and goes through the usual delivery: a relay to a
  live, idle session, or a resume of a stopped one, with every hold and fallback below.
  Each cut-off gets one wake. Only a session whose `claude agents` row shows it a
  background one is queued (a row missing for a moment waits for the next check, since it
  can hide a terminal session), and delivery reads the kind again before the wake goes
  out. A terminal session is skipped and logged (`usage-skip`), as it is never subscribed
  (#312).
- **The stagger.** Sessions on one account reach their reset together, and waking them
  all at once can spend the fresh allowance at once and trip the limit again. So at most
  `usage_batch` (2) reset wakes go out per root per `usage_spacing` (five minutes), oldest
  cut-off first. The batch counts the wakes that landed in the window and those queued but
  still waiting to be delivered (a busy session's, a refused resume's), so wakes that
  waited can't all go out together. A queued one counts for `hold_bound` at most, so one
  that never lands can't starve the root's other sessions.
- **Rehits.** A session whose next turn after a reset wake landed is another cut-off ran
  into a limit again (another limit still applied, or a spend cap). It waits for that
  limit's reset, and after `usage_rehits` (3) such wakes in a row it gets none until a turn
  of its own goes through. Only a wake that reached the session counts, and only a cut-off
  no older than the moment it did: a resume's dispatch, or the turn in which the session
  took a relay, which the transcript dates (a relay taken after its check is confirmed
  before the cut-off is judged). A cut-off from before then (the session's own turn
  running into the limit while its wake waited, read before or after the wake went out) is
  no rehit: the session waits for that cut-off's own reset instead, and a wake still
  queued for the old one is dropped. When the limit it ran
  into is account-wide (`five_hour`, `seven_day`), the root's other reset wakes wait for
  that reset too, since they would only run into it as well, unless a watched session's
  reply newer than every such rehit's cut-off shows the limit is gone sooner (an older one,
  read in the same pass, doesn't). A rehit no newer than the root's last such reply holds
  no one, whichever session was read first. A model's own limit
  (`seven_day_overage_included`) holds no one else back.
- **What it shows.** `status` lists each watch with its cut-off, reset and wake time, the
  reset wake sent for it and any rehits, and each root held for a rehit; `status --json`
  adds `usage_watches`, `usage` and `usage_roots`.

Not here: predicting or pacing usage, choosing which sessions deserve the allowance beyond
the stated order, cloud sessions, and telling a
terminal session about a reset (#312).

## The wake prompt

A fixed template, specified in `skills/pr-notifier/SKILL.md`, which is the contract
ticket-workflow (#294) codes against. It opens with `pr-notifier wake v1:`, whether a
resume delivers it as the prompt or a relay delivers it inside a cross-session message.
`lib/wake.jq` renders it. A reset wake (#367) opens the same way, with a first line of its
own when it carries nothing else, and ends with one `usage-reset limit=<…> reset=<…>
cut=<…>` line; PR events held for the session go in the same wake, under the usual first
line. A wait's end (#358) is one `- wait for=<…> outcome=<…> … head=<…> registered=<…>
deadline=<…>` line in its PR's block, every token checked, and a wake that carries only
wait lines opens with the wait header.

Each event carries details (#353) taken from the reads the filter already makes, so a
woken session can go straight to what it must answer: who acted and when, a review's
state, commit and line-comment count, each line comment's file and line (a review's
listed under it), and the PR's head and base. Each is a closed-set word, a number, a
sha, a timestamp, or a login, path or branch checked against a strict pattern, and one
that fails renders as `?`.

**Quoting the owner's own text is off by default, and experimental.** With `owner_text`
off, an event line carries its details and no text, and the notifier reads no body for
a quote at all. Don't turn it on where anyone but the owner can comment on or edit the
repo's PRs until #444 lands: text that isn't the owner's can still reach the quote there
(a quote nested in a list item or written in HTML, text an app or agent posts with the
owner's own token, any admin's text, a partial GraphQL reply), and #444 lists how. When it
is on, the owner's own text is quoted: an item's whose author
`owner-check.sh` accepted with exit 0 in a check made on that read, and that GraphQL
shows was never edited. An item edited by anyone, the owner included, is never quoted
(`text=unverified`), since the read names only its last editor and an earlier editor's
words could ride as the owner's; the woken session reads it from GitHub, where
`owner-comment.sh` applies the last-editor rule. The yes cached for `owner_ttl`
decides a wake, never a quote, so once the text is read those logins are checked
again, one call each to GitHub, reusing no earlier answer (neither the cache nor a check
from earlier in the run), and one that is no longer an admin is marked `text=unverified`. Each item's text is capped (`owner_text_cap`),
the wake's in all (`owner_text_budget`), and it is cleaned of control and invisible
characters, with every line prefixed `> `, so no line of it can pass for a line of the
template. Two more things keep a quote to the owner's own words and nothing else. The
lines the owner quoted from someone else (markdown blockquote lines, as GitHub's quote
reply writes them, and the lines that continue them) are left out, and the quote is
marked `text=truncated`. And every at sign is made fullwidth (U+FF20), because Claude
Code attaches the file that an at sign followed by a path names to a prompt that
mentions it, and a wake is a prompt.

The quoted text is GraphQL's, never REST's: the body returned in the same read as the
item's `lastEditedAt` and `editor`, which must show no edit at all, so the text and the
check that it was never edited come from one moment. An owner's item GraphQL doesn't
return, or that anyone edited, is marked `text=unverified` with no quote.

What that costs: the details come from the PR and timeline reads examine already makes.
The text takes one more GraphQL query per examined PR on which the owner posted
something new (only the owner's items are read, so a stranger's comments cost none), in
batches of 100 ids, GitHub's limit per query, as the edited-comment query now goes
too. And an edited comment's author gets an owner check of its own. The trust model is unchanged: the wake is a pointer, its
details a hint, and a session still reads an item and checks its author on GitHub
before acting on it. Only a resume's wake quotes the owner's text, and it goes to
`claude --bg --resume` on stdin, never as an argument, where any local account could
read it with `ps`. A relayed wake carries no quote (`text=withheld` marks the owner's
items there): the relay's model must copy the wake verbatim (*The relay*), and free text
is what it would alter, while the session reads each item from GitHub anyway. So the
relay copies only checked tokens, and its size stays the template's, with no text
budget of its own.

## Settings

`config.json` in the state directory, every key optional:

| Key | Default | What |
|---|---|---|
| `review_bots` | Copilot (both logins), Codex | Logins that wake when GitHub types them `Bot` |
| `pr_poll` | `true` | `false` turns the direct poll off, leaving the feed and the sweep |
| `pr_poll_interval` | `15` | Seconds between direct polls (at least 5), less three seconds of slack for launchd's firings. The job fires every 15 seconds, so the pace rounds to its firings: up to 18 polls every 15 seconds, 19 to 33 every 30, and so on. Above 18 it slows the poll without a new plist |
| `graphql_reserve` | `1000` | GraphQL points of the hourly budget the direct poll leaves to the sessions: it slows down to stay above them, and waits for the reset at them |
| `rest_reserve` | `1000` | REST requests of the hourly budget the direct poll and the wait reads leave: at or below it, the poll marks no PR to be read and no wait is read (a deadline passes only on a read), and the feed and the sweep carry on |
| `sweep_interval` | `300` | Seconds between reads of each subscribed PR when no notification marks it |
| `retry_window` | `1800` | Seconds an item a failed owner check dropped is checked again |
| `owner_ttl` | `3600` | Seconds an owner check's yes is cached |
| `idle_grace` | `600` | Seconds a live session must be quiet before the fallback stops it |
| `working_grace` | `120` | Seconds an idle session still reading `state` `working`, with nothing in flight but at most a queued count, must go without a job state write before it's treated as idle |
| `relay` | `true` | `false` sends every live, idle session straight to the fallback |
| `relay_model` | `haiku` | The model the relay runs |
| `relay_wait` | `30` | Seconds a relay waits for its message to show as a turn |
| `hold_bound` | `1800` | Seconds before a held session is reported stale, and before one with no row is unsubscribed |
| `drop_comment` | `true` | `false` unsubscribes a session with no row without commenting on its PRs |
| `owner_text` | `false` | `true` quotes the owner's own text in a resume's wake. Experimental: don't turn it on where anyone but the owner can comment or edit until #444 lands |
| `owner_text_cap` | `500` | Characters of one item's quoted text (at least 20, at most 100000); a longer one is cut and marked `text=truncated` |
| `owner_text_budget` | `4000` | Characters of quoted text in one wake (at most 100000); an item that doesn't fit in what is left of it is marked `text=omitted` |
| `wake_path` | the notifier's own `PATH` | The `PATH` every `claude` call gets, and the one a resume merges behind the session's own |
| `usage_watch` | `true` | `false` turns the usage-limit reset wake off: no transcript is read, no PR event held for it, a reset wake already queued is dropped (the PR events with it stay), and no session woken for a reset |
| `usage_interval` | `60` | Seconds between reads of a watched session's transcript, less five of slack |
| `usage_slack` | `60` | Seconds after a limit's reset before its session is woken |
| `usage_batch` | `2` | Reset wakes per root per `usage_spacing` (at least 1) |
| `usage_spacing` | `300` | Seconds over which `usage_batch` counts |
| `usage_rehits` | `3` | Reset wakes in a row that may run into a limit again before the session gets none until a turn of its own goes through (at least 1) |
| `wait_interval` | `30` | Seconds between reads of each open wait (at least 15), less three of slack |
| `outage_window` | `240` | Seconds a wait's reads may look like an outage before the outage ladder takes over, and how long each of its tries reads |
| `wait_grace` | `300` | Seconds, past a wait's deadline and the outage window, before `status` calls it `OVERDUE` |
| `wait_liveness` | `300` | Seconds since the last check within which `wait` still registers a wait |
| `wait_budget` | `60` | Seconds of wait reads in one check (each read's own budget is 45), past which no read starts and the rest wait for the next check; the waits take turns going first |

The install sets `wake_path` to the user's full login-shell `PATH`, captured once, and
the launchd job runs `check` with it as its own `PATH` too.

## owner-check.sh, pr-wait.sh and gh-rest-list.sh are vendored

`scripts/pr-wait.sh` and the `scripts/gh-rest-list.sh` it calls are copies of
ticket-workflow's, for the same reason as `owner-check.sh` below: a wait must read "done"
exactly as the in-turn wait does (#358). The test suite compares each pair the same way,
so a change to one fails CI until the other matches. `PR_NOTIFIER_PR_WAIT` points the
notifier at another `pr-wait.sh`.

`scripts/owner-check.sh` is a byte-for-byte copy of
`plugins/ticket-workflow/scripts/owner-check.sh` from #291 (PR #297, at its head
`4c8c766` when this was written; not merged yet). The notifier runs under launchd with
no session around it, so neither `CLAUDE_PLUGIN_ROOT` nor `CLAUDE_TICKET_WORKFLOW_ROOT`
is set, and reaching ticket-workflow's copy would mean globbing another plugin's
versioned cache directory, which may not even be installed. #291 kept the script
standalone (`gh` and `git` only) so it could be vendored. The test suite compares the
two copies whenever ticket-workflow's exists, so a change to one fails CI until the
other matches. `PR_NOTIFIER_OWNER_CHECK` points the notifier at another copy.

## Tests

```bash
bash plugins/pr-notifier/tests/test-pr-notifier.sh
bash plugins/pr-notifier/tests/test-agy-runner.sh
bash plugins/pr-notifier/tests/test-install.sh
```

They run the CLI against stubbed `gh` and `claude` (and the real vendored
`owner-check.sh` on the `gh` stub), the Antigravity runner against a stubbed `agy` whose
turns the test holds open and releases, and the install and the job script against
stubbed `launchctl` and `security`, in CI through `.github/workflows/pr-notifier-ci.yml`.
The runner and install tests also run there on macOS, under its own `/bin/bash` 3.2.

## Not here

- ticket-workflow subscribing at START, handling the wake prompt, and unsubscribing at
  FINISH: #294.
- Typing into a pty-held `claude attach`, the spike's other way to deliver in place. The
  relay does the same without driving the interactive UI, where typed text can land in a
  dialog or mix with what someone is typing: a relayed message starts its own turn.
- Batching relays (one relay given every live session a check wakes). A relay costs
  $0.0003 to $0.0009 and about three seconds, so it would save little, and it would make
  each session's landed check harder to read.
