# Cloud sessions and an item's last editor: findings

**Date:** 2026-11-30
**Issue:** #419, investigation slice only (the owner, 2026-11-30: "Let's try the MCP tools; for now
the cloud issue is fine"). #416 needs the same answer for an issue body, so it's covered too.
**Where:** a local Claude Code session on the owner's machine, with `gh` signed in as the sessions'
own bot login, and Docker
**Status:** findings and a recommendation. No plugin file changes. Cloud sessions keep failing
closed as #332 shipped it.

Each claim below is marked with how it was established:

- **tested**: run during this investigation;
- **read**: read from a document, from source code, or from this repo's own record;
- **reasoned**: inferred from tested or read facts, not checked directly.

Throwaway items for the tests were made on a private scratch repo that the sessions' account owns,
and were deleted afterwards. Item ids, logins, the repo's name and session links are left out on
purpose (#403).

## The question

`scripts/owner-comment.sh` (#301, PR #332) takes a comment as the owner's words only when its
author passes `owner-check.sh`. If another login last edited it, that editor must pass too.
`owner-approval.sh` reads an approval body's editor the same way. Both read the editor from
GraphQL (`editor`, `lastEditedAt`, and the newest entry of `userContentEdits`), since REST names no
editor. A cloud session's GitHub proxy refuses all GraphQL, so in cloud both scripts fail closed.

Can a cloud session learn an item's last editor through the GitHub MCP tools it has, well enough
for that rule? The rule needs two things: the last editor's login, and no edit missed. The items
are an issue comment, a review body, a review (line) comment, and, for #416, an issue body.

## Summary

| # | Question | Answer |
|---|---|---|
| 1 | Which GitHub MCP server a cloud session gets | Claude Code's docs say only "built-in GitHub tools", with no implementation, version, tool list or location (read). The tool names and output fields this repo recorded from cloud sessions match GitHub's open-source `github/github-mcp-server`, v0.33.0 or later, with its `pull_requests_granular` feature on (read, and tested against v2.3.0). |
| 2 | Last editor and edit time per item | **No tool returns an editor's login or any edit history, for any of the four items, in any version of the server.** The only time fields are `created_at`/`updated_at` on comments and line comments (one-second resolution), `submitted_at` alone on reviews, and an issue's `created_at`, `updated_at` and `closed_at` (read and tested). |
| 3 | Detecting an edit at all | Comments: `updated_at` later than `created_at` shows an edit, by the author or another login, except one that lands in the same wall-clock second as the comment's creation (tested). Line comments: the same gap, and their `updated_at` also moves with no edit, so most read as edited (tested). Review bodies: no edit is visible at all (tested). Issue bodies: `updated_at` moves on any activity, so a body edit can't be told apart from anything else (tested). |
| 4 | Live check | Ran the server's release image (v2.3.0) locally over stdio against throwaway edited items (tested). No cloud session was started (below). |
| 5 | Recommendation | Nothing can be wired in from the MCP tools. Ask Anthropic for a read of the last editor (the ask is below). Until then, keep review bodies, line comments and issue bodies failing closed in cloud. Whether to take never-edited issue and PR comments is the owner's call, with the weakness stated in section 5. |

## 1. Which server a cloud session gets

**What the docs say (read, 2026-11-30).** The cloud-environments page
(`code.claude.com/docs/en/cloud-environments`) says "requests from the built-in GitHub tools, and
from `gh` under the `proxy-injected` placeholder, go out with your real credentials substituted",
and "the proxy rejects requests to GitHub's GraphQL endpoint with a 403". It also says "the
restriction applies to every request through the proxy regardless of the credentials you supply".
Neither that page nor `claude-code-on-the-web` names the built-in tools' implementation, version,
toolsets or tool names. Neither says whether they run in the VM. Part of the cloud-environments
page was read through a summary rather than verbatim. The verbatim part held the proxy section
quoted here.

**This repo's record of cloud sessions (read).**

- #134 (filed 2026-09-17, about 18:30Z): a cloud coordinator session's proxy refused every GraphQL
  request with a 403.
- #134's comment of the same day (18:35Z): a different cloud session, the #131 implementer, whose
  container had no `gh`, read review threads with `pull_request_read` (`get_review_comments`,
  which returned `PRRT_…` thread node ids). It replied with `add_reply_to_pull_request_comment`
  and resolved with `resolve_review_thread`.
- PR #222 (merged 2026-10-10, commit `d811dd86`) closed #134. It added `github-rest.md`'s *Review
  threads* section, which uses those MCP tools first because "they return real thread node ids".
  That section names the output fields: `review_threads`, `id`, `is_resolved`, `is_outdated`, and
  comments with `body`, `path`, `author` and `html_url`, paged by `pageInfo.endCursor` and
  `hasNextPage`.

**The match (read and tested).** These names and fields match `github/github-mcp-server`:

- The source at commit `1a3b6a7` (2026-11-27) defines `pull_request_read` in `pullrequests.go`.
  `get_review_comments` is a GraphQL `reviewThreads` query, converted to exactly those field
  names (`MinimalReviewThreadsResponse` in `minimal_types.go`). (read)
- `resolve_review_thread` has been in the server since v0.33.0 (commit `62266f8`, 2026-04-14). It
  is a "granular" tool behind the `pull_requests_granular` feature flag, off by default. (read)
- Run locally, v2.3.0 with default settings lists 46 tools: `pull_request_read`, but no
  `resolve_review_thread`. With `--features pull_requests_granular` it lists both. (tested)

So the cloud tools are consistent with `github-mcp-server` v0.33.0 or later, with that flag on or a
hosted equivalent. The exact version and configuration aren't knowable from here (reasoned).

The finding in section 2 doesn't depend on the version. One side observation, not checked: with
that flag on, `update_pull_request` is replaced by `update_pull_request_body`, `_title`, `_state`
and `_draft_state` (tested on v2.3.0). Three places in ticket-workflow still name
`update_pull_request`: `SKILL.md`'s Projects-mode list of MCP tools, `github-rest.md`'s *No `gh` at
all* list, and the profile's *Raising the cap*. A cloud session or Projects thread that has only
the MCP tools should check which name it has. #426 tracks that check.

**Its GraphQL isn't refused (read, with a caveat).** `get_review_comments` is GraphQL-backed
(thread node ids exist only in GraphQL), and it worked in a cloud session on the day another cloud
session's proxy refused all GraphQL. Those were two sessions, so this wasn't checked within one.
If it holds, the built-in tools' GraphQL doesn't meet the proxy's refusal. That doesn't fit the
docs' "every request through the proxy", and why isn't knowable from here: the tools may run
outside the VM, or the proxy may exempt them (reasoned). It matters for the ask in section 5. An editor field added to the tools'
output would reach cloud sessions with no change to the proxy, as long as that holds.

### Tool schemas that matter here (read at `1a3b6a7`; tested on v2.3.0)

- `issue_read`, `method` one of: `get`, `get_comments`, `get_sub_issues`, `get_parent`,
  `get_labels`.
- `pull_request_read`, `method` one of: `get`, `get_diff`, `get_status`, `get_files`,
  `get_commits`, `get_review_comments`, `get_reviews`, `get_comments`, `get_check_runs`.

(`__toolsnaps__/issue_read.snap` and `pull_request_read.snap` in the server's source.)

## 2. Last editor and edit time, per item

| Item | Tool, method | Backed by | Who it names | Times it returns | Editor or edit history |
|---|---|---|---|---|---|
| Issue comment, or a PR's top-level comment | `issue_read` `get_comments`; `pull_request_read` `get_comments` | REST | `user.login`, `user.id`, `author_association` | `created_at`, `updated_at` | none |
| Review body (an approval's included) | `pull_request_read` `get_reviews` | REST | `user.login`, `user.id`, `author_association` | `submitted_at` only | none |
| Review (line) comment | `pull_request_read` `get_review_comments` | GraphQL (`reviewThreads`) | `author` (a login, with no account type; the comment's id is only in `html_url`'s `#discussion_r<id>` anchor) | `created_at`, `updated_at` | none |
| Issue body (#416) | `issue_read` `get` | REST, plus a GraphQL read for parent, sub-issues, closing PRs and field values | `user.login`, `author_association` | `created_at`, `updated_at`, `closed_at` | none |

(read: `MinimalIssueComment`, `MinimalPullRequestReview`, `MinimalReviewComment` and
`MinimalIssue` in `minimal_types.go`, and the `reviewCommentNode` query struct in
`pullrequests.go`. tested: the v2.3.0 outputs in section 4 carry exactly these identity and time
fields, and no others.) Every time field is formatted as RFC 3339 with whole seconds (read:
`time.RFC3339` in the converters).

**No version of the server has ever exposed an editor (read).** Its full history is 1,236 commits,
2025-03-10 to 2026-11-27. In it, no Go change ever adds or removes `lastEditedAt`,
`userContentEdits`, `includesCreatedEdit`, or a struct field or GraphQL tag named `editor`
(`git log -S` and `-G` over `*.go`). Until February 2026 (commits `543a1fa` and `c0ba3ed`, "use
minimal types"), the comment and review tools returned go-github's REST objects whole, and REST
has no editor either. So whatever version or flags a cloud
session runs, no tool returns an editor.

Nothing can be bolted on from the caller's side either (read):

- No tool takes an arbitrary GraphQL query.
- The optional `fields` response filter only removes fields (`fields_telemetry.go` describes it
  as filtering).
- The server's own lockdown mode, which hides content from authors without push access, checks
  the author's login (`authorLockdownResult`), never an editor.

**The proxy's own `ccr/` routes don't carry it either (read).** They are the only REST surface
unique to cloud sessions. The proxy's 403 message (quoted in #134) and `github-rest.md` list them:
`GET …/pulls/<pr>/ccr/review_threads`, which returns `{resolved, outdated, path, line,
comment_ids}` per thread, and the writes `ccr/comments/<id>/resolve` and `/unresolve`,
`ccr/auto_merge`, `ccr/ready_for_review` and `ccr/convert_to_draft`. None returns an editor or an
edit time.

**The same items over GraphQL, for contrast (tested).** On the throwaway items, GraphQL returned
`lastEditedAt` and `editor.login` for the edited comment, review body and line comment, and
`lastEditedAt: null` for the unedited ones.

## 3. Detecting an edit without the editor

All tested on the scratch repo, read back both by REST (`gh api`) and through the MCP server
v2.3.0, which returned the same timestamps:

- **Nine tries at an edit landing in the same wall-clock second as the comment's creation,** each
  posting a new comment and editing it at once. Timestamps are whole seconds, so the window is
  what's left of the creation second, half a second on average:
  - six through `gh`, about 0.7 seconds of startup per call: none landed in the creation second,
    and each showed `updated_at` one second after `created_at`;
  - three from one client over one keep-alive connection, each edit request taking 0.6 to 1.1
    seconds: the third landed in the second its comment was posted in (`created_at` and
    `updated_at` both `…:38:33Z`).

  REST and the MCP tool show that comment as never edited. GraphQL shows `lastEditedAt` in that
  same second, the editor's login, and two entries in `userContentEdits`.
- **A comment edited four seconds after posting** showed the later `updated_at`, as expected.
- **A reaction** added four seconds after posting left `updated_at` equal to `created_at`, and
  GraphQL's `lastEditedAt` null. A reaction doesn't make a comment look edited.
- **A line comment** edited six seconds after posting showed the later `updated_at` through
  `get_review_comments`. It has the same one-second fields, so the same-second gap applies to it
  too (reasoned; not forced separately).
- **A review body** edited five seconds after submitting: the REST review object has no
  `updated_at` (its keys: `_links`, `author_association`, `body`, `commit_id`,
  `copilot_code_review_effort`, `html_url`, `id`, `is_copilot_code_review`, `node_id`,
  `pull_request_url`, `state`, `submitted_at`, `user`). `get_reviews` returned the new body and the
  original `submitted_at`, with no sign of the edit.
- **An issue body that was never edited:** the issue's `updated_at` moved with each new comment,
  and again when the session assigned itself, which is START's own step. GraphQL's `lastEditedAt`
  stayed null. REST can't tell a body edit from any other activity.

On this repo, read-only (tested):

- Of 55 recent issue comments, the 54 that GraphQL shows unedited all have REST
  `updated_at == created_at`.
- The edited one has an `updated_at` one second after its `lastEditedAt`. So REST and GraphQL
  edit times can't be matched exactly.
- Over the repo's whole history, 68 issue comments have REST `updated_at` later than
  `created_at`, and GraphQL shows every one edited by its author.
- **Line comments are different.** 875 line comments have `updated_at` later than `created_at`,
  and GraphQL shows 874 of them never edited. Their `updated_at` moves for something other than
  an edit (what, wasn't checked), so a never-edited test would read nearly every line comment as
  edited.
- No comment in the repo was edited by a login other than its author, so that case was checked
  elsewhere: the newest 100 issues of seven busy public repos (golang/go, llvm/llvm-project,
  python/cpython, rust-lang/rust, kubernetes/kubernetes, home-assistant/core, rust-lang/rfcs),
  over GraphQL. (GraphQL's `updatedAt` matched REST's `updated_at` on all 55 of this repo's
  comments compared above.) They held 16 comments last edited by another login. All 16 have `updatedAt` later than
  `createdAt`, 14 of them in the edit's own second. So another login's edit moves `updated_at`
  as the author's does (observed, not forced).
- The REST timeline and events of an issue with an edited comment and of one with an edited body
  list no edit event at all (only `commented`, `labeled`, `referenced`, `cross-referenced` and
  `sub_issue_added`).

**A body hash across reads (reasoned).** A session can keep a hash of the text it acted on and
compare it on a later read. That catches an edit between its own two reads, which `owner-comment.sh`
already avoids by acting on the text from the same read that named the editor. It says nothing
about an edit made before the first read, and that is the case that matters.

### What a login with write access could still do under a REST-only rule

The rule would be: take an item as the owner's only when the author passes `owner-check.sh` and
the item was never edited (`updated_at == created_at`). Anyone with write access can edit any
comment, review body or issue body in the repo.

- **Issue and PR comments:** they can replace the words of the owner's comment and have them read
  as the owner's, if the edit lands in the same wall-clock second the comment was created in
  (tested above). That is a race against a window averaging half a second. The attacker has to
  learn of the comment inside it, which polling REST rarely manages but a client on GitHub's
  live-updating PR page might (reasoned). If it wins, a child lands the attacker's words as an
  owner request: changes within its issue's scope, which the owner still reviews before merging
  (reasoned from *The owner's comments*). An edit outside that second moves `updated_at`, whoever
  makes it (observed above for 16 edits by another login). The rule also costs the owner
  something: any edit of their own, a typo fix included, makes their comment fail closed, since no
  editor can be read.
- **Line comments:** the same race applies, but the rule barely works for them anyway: their
  `updated_at` moves with no edit (874 of 875 above), so nearly every one would fail closed.
- **Review bodies (approvals):** no edit is visible at all, so a REST-only rule can't trust a
  review body. Approvals stay failing closed in cloud (tested above).
- **Issue bodies (#416):** `updated_at == created_at` holds only for an issue with no activity at
  all since it was filed. START's own self-assignment breaks it. So a REST-only rule would reject
  nearly every issue: in practice it fails closed, and the higher-stakes `Base branch:` line,
  which makes the implementer run the named branch's code, gets no trusted path in cloud (tested
  above, reasoned for the consequence).

## 4. How the live check was made

**Local, not cloud.** This session can't become a cloud session, and the spawn skill's cloud
backend (`create_session`) isn't among its tools. A scheduled cloud agent was the other route, and
it was left out for three reasons:

- its report would have had to come back as a comment in this public repo, carrying the probe's
  ids;
- it would have run a whole cloud session to re-confirm what the source settles;
- the source's full history (section 2) already rules the fields out for every version a cloud
  session could run.

So the server was run locally:

- **Image:** `ghcr.io/github/github-mcp-server:v2.3.0` (digest
  `sha256:f8ee4dedc7d5c8cb32854ab91cc92a31c55a8a5510708cf8742e9f9427588ca6`, built 2026-11-24),
  in `stdio` mode under Docker.
- **Calls:** JSON-RPC from a small driver: `initialize`, `tools/list`, then `issue_read` (`get`,
  `get_comments`) and `pull_request_read` (`get_reviews`, `get_review_comments`, `get_comments`).
- **Token:** the sessions' own `gh` token, passed to the container by name only.

Section 3's results came from this run and from REST.

**Not tested:**

- the cloud instance itself;
- an edit by a different login than the author on the probe items (every probe edit was the
  author's own). For the MCP tools that doesn't matter, since none returns any editor. For the
  never-edited rule it does, and section 3 covers it by observing 16 such edits in public repos
  rather than by making one;
- GitHub Enterprise hosts;
- the hosted server at GitHub's MCP endpoint (the same source).

## 5. Recommendation

**Nothing to wire in from the MCP tools.** No tool returns an editor, and none can be made to from
the caller's side (sections 2 and 4). Close that option on #419.

**Ask Anthropic, through `/feedback`, the channel the docs leave.** Proposed text:

> Claude Code on the web: cloud sessions need a way to read who last edited a GitHub comment,
> review or issue body in the session's own repositories. The GitHub proxy refuses all GraphQL,
> REST names no editor, REST's `updated_at` has one-second resolution, and reviews have no
> `updated_at` at all. So a session can't tell the owner's words from words another collaborator
> put in them. The text and its last editor have to come from one read, or an edit between two
> reads goes unseen. Any one of these would do, in order of preference:
>
> 1. A `ccr/` REST route per item, scoped under the repo path as the existing `ccr/` routes are,
>    and keyed by the item's repo-scoped REST id, so an item from another repository can't be
>    named: for example
>    `GET /repos/{owner}/{repo}/issues/comments/{id}/ccr/last_edit`, and the same under
>    `pulls/comments/{id}`, `pulls/{n}/reviews/{id}` and `issues/{n}`. It would return, from one
>    read, `{body, created_at, last_edited_at, editor: {login, type}, newest_edit: {edited_at,
>    editor: {login, type}}}` (GraphQL's `body`, `lastEditedAt`, `editor`, and the newest
>    `userContentEdits` entry), and for a review also its `state`, `commit_id`, and its line
>    comments with the same fields.
> 2. The proxy allowing read-only `node(id:)` queries on IssueComment, PullRequestReviewComment,
>    PullRequestReview and Issue nodes of the session's repositories, selecting `__typename`,
>    `body`, `lastEditedAt`, `editor` and `userContentEdits(first:1)`, plus a review's `state`,
>    `commit { oid }` and `comments` with those same fields.
> 3. The built-in GitHub tools returning `last_edited_at`, `editor` (login and account type) and
>    the newest edit entry beside the body they already return, on `issue_read` (`get`,
>    `get_comments`) and `pull_request_read` (`get_reviews`, `get_review_comments`,
>    `get_comments`). Their GraphQL-backed thread read has worked in cloud sessions.

Option 1 or 2 keeps `owner-comment.sh`'s exact local rule. The text comes from the same read that
names its editor, and the editor is checked against the newest edit, so that an `editor` that ever
lagged behind the last edit fails closed (the script's header). That covers comments, line
comments and #416's issue bodies.

Approvals need more. `owner-approval.sh` reads the review's state, commit and line comments in
that same read, which the asks include. It also runs two more GraphQL queries to find the base an
approved commit had: the PR's base-change timeline events, and merged PRs by head branch. A cloud
path for approvals needs those two too, opened the same way or rewritten on REST. Whether REST
has both wasn't checked.

Option 3 needs the same change in `github/github-mcp-server` (GitHub's repo) before Anthropic can
ship it. Without the newest edit entry, it would drop that cross-check and be weaker than the local
rule, which is why the ask includes it.

**Until then, keep failing closed** for review bodies, line comments and issue bodies. REST can't
express the first and last, and line comments' `updated_at` moves without an edit. For #416 there
is no workaround inside the workflow either: only a cloud session can launch a cloud child
(`create_session` isn't available locally, the spawn skill says), so the session that resolves a
cloud child's base sits behind the same proxy. What's left is a person, or a local session the
owner asks, checking the issue's `Base branch:` line and writing the base into the cloud child's
briefing by hand. START already ranks a briefing `Base branch:` above the issue body's (reasoned).

**Never-edited issue and PR comments are the owner's call.** Taking them closes part of the cloud
gap for those comments only. Its exact weakness: an edit that lands in the same wall-clock second
as the comment's creation leaves `created_at == updated_at` (reproduced, section 3). So a login
with write access that sees the owner's comment within that second can replace its words and have
them read as the owner's. It rests on an edit outside that second always moving `updated_at`,
whoever makes it: seen for every edit checked here, another login's included, but observed rather
than guaranteed. It also drops any comment the owner edits themself. The cost of staying closed
is small: the owner says it in the child's session or through its spawner, as today. So the lean
here is to wait for Anthropic's answer.

**Filed now:** #426, to check which PR-edit MCP tool a cloud session has (section 1's side
observation) and fix the three places that name `update_pull_request` if it's missing.

**Follow-ups, depending on the owner's pick (not filed):**

- *If never-edited comments are taken:* "ticket-workflow: take a never-edited comment as the
  owner's in cloud sessions". It would change `owner-comment.sh`'s GraphQL-refused branch: for an
  `issuecomment-` URL, keep the author's verdict when REST `created_at == updated_at`, with a
  stderr line naming the rule. Line comments stay at exit 1, since their `updated_at` moves
  without an edit. Its one REST read would select
  `created_at`, `updated_at` and `body` beside what it reads today, and the text it prints would
  come from that same read: a second read would open the gap between reads. Every other case,
  review bodies included, keeps exit 1. It would add tests for the proxy's 403 with equal and
  unequal times, say
  what a cloud session now accepts in the profile's *The owner's comments*, `messaging.md` and
  `notifier.md`, and take a minor version bump.
- *If Anthropic ships a route or a field:* "ticket-workflow: read the last editor through
  `<route or field>` in cloud". `owner-comment.sh` and `owner-approval.sh` would gain the cloud
  path with the same agreement check as their GraphQL path, and #416's issue-body check would
  reuse it.
