# GitHub over REST (cloud sessions)

Claude Code's cloud proxy rejects every GitHub GraphQL request with HTTP 403 and the message
*"GitHub GraphQL is not available from Claude Code sessions; use the REST API …"*. That covers
`gh api graphql` and also every `gh` subcommand built on GraphQL: `gh issue view/list/create/edit/close/comment`,
`gh pr view/list/create/edit/merge/checks/comment`, `gh repo view` and `gh search`. The REST API
still works: `gh api repos/{owner}/{repo}/...`, `gh pr diff`, `gh run list/view`. (Reproduced
2026-10-09 on gh 2.89.0; #134.)

**When to use this file.** Step 0 sends you here in a cloud session (`CLAUDE_CODE_REMOTE_SESSION_ID`
is set, the same test the `spawn` skill uses to pick its backend), or as soon as any `gh` call
returns that 403. From then on, use the spelling below for every GitHub call the tracker, the
profile and the phases name, for the rest of the session. Everything
else about each op (what to read off the result, what counts as success, the fallbacks) stays as
its own file says. Local sessions keep the `gh` spellings in those files.

**Conventions for every command here.**

- `{owner}` and `{repo}` in the **path** are filled in by `gh api` from the current directory's
  remote, with no GraphQL call. Outside the repo, or where a step passes `-R OWNER/REPO`, write
  the real `OWNER/REPO` in the path instead, derived from that repo's remote as the github tracker
  says: `git -C <dir> remote get-url origin | sed -E 's#\.git$##; s#.*[:/]([^/]+)/([^/]+)$#\1/\2#'`.
- **Query parameters never go in the URL.** Pass them as `-X GET -f key=value`, which URL-encodes
  each value. `gh api` expands `{owner}`, `{repo}` and `{branch}`, and `:owner`, `:repo` and
  `:branch` ending at a word boundary, anywhere in the endpoint string. So in the URL a label like
  `epic:repo-split` or a head like `<owner>:branch-x` gets mangled, and a space or `&` breaks the
  query.
- Multi-line bodies go on stdin with `-F body=@-` and a quoted heredoc, under the same rules as the
  github tracker's `CREATE` (quoted delimiter, no file, no pipe into the same command). Short
  one-line values use `-f key=value`; arrays use `-f 'key[]=value'`.
- **Lists go through `scripts/gh-rest-list.sh`, never `gh api --paginate`.** `--paginate` follows
  GitHub's next-page link, which points at `repositories/<id>/…`, a path the proxy refuses with
  403. gh still exits 0 with page 1 printed, so a list past 100 items is silently cut. The script
  asks for `page=1, 2, …` itself and prints every item as one JSON array (`--key check_runs` for an
  endpoint that wraps its list in an object). Run it as
  `bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh"`, found as SKILL.md says for
  `role-marker.sh`, and filter its output with standalone `jq`. The same goes for the REST reads
  `REVIEW_BOT` already makes with `--paginate --slurp` (reviews, PR comments, the timeline):
  run `gh-rest-list.sh '<endpoint>' --pages | jq '<the same filter>'`, without the URL's
  `?per_page=100`. `--pages` keeps the array-of-pages shape `--slurp` gives, so the filter is
  unchanged.
- The search API is blocked too (*"sessions are bound to their configured repositories"*), so
  searches become a full list filtered with `jq`.

**Field names.** REST spells the fields the skill reads differently from `gh … --json`:

| `gh --json` field | REST |
|---|---|
| `url` | `.html_url` |
| `headRefName`, `headRefOid`, `baseRefName` | `.head.ref`, `.head.sha`, `.base.ref` |
| `isDraft` | `.draft` |
| `labels` | `[.labels[].name]` |
| an author's `.login` | `.user.login`; bots carry a `[bot]` suffix |
| `state` | lowercase `open`/`closed`; a merged PR is `closed` with a non-null `merged_at` |
| `mergeCommit.oid` | `.merge_commit_sha` |
| `mergeable` | `true` / `false` / `null` for `MERGEABLE` / `CONFLICTING` / `UNKNOWN` |
| `mergeStateStatus` | `.mergeable_state`, lowercase (`clean`, `behind`, `dirty`, `blocked`, `unstable`, `unknown`, …) |

The single-PR read below normalizes `state`, `mergeable` and `mergeStateStatus` to the uppercase
values the skill compares against, so the steps' tests work unchanged.

## Tracker ops (`trackers/github.md`)

The issues list endpoints also return pull requests, which is what `select(.pull_request | not)`
drops below.

**`FETCH`**
```bash
gh api 'repos/{owner}/{repo}/issues/<n>' --jq '{number, title, body, labels: [.labels[].name], assignees: [.assignees[].login], url: .html_url}'
```
START Step 2's *Trusted text* check can't pass an issue here: `trusted-author.sh`'s `issue` form
reads the author and every editor over GraphQL, which REST doesn't name, and the proxy refuses
GraphQL (#419). So an issue's `Base branch:` and dependency lines are never taken in this session:
the base comes from the briefing or the default branch, and the hand-back says which line went
unused. The `login` form reads only REST, so it runs here as written wherever a step checks a
PR's author (SPAWN Step 1's tip walk, say).

**`SEARCH`** — lowercase the 2–4 terms; every term must appear in the title or body. If nothing
matches, drop the least distinctive term and run it once more.
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/issues' -f state=open | jq -c '.[] | select(.pull_request | not)
  | select(((.title + "\n" + (.body // "")) | ascii_downcase) as $t | ["<term1>", "<term2>"] | all(. as $w | $t | contains($w)))
  | {number, title, url: .html_url}'
```

**`CREATE`** — prints the new number itself. Only pass a label that exists (the check under
`START`); REST may create a missing label rather than fail, so `CREATE`'s retry-without-it
never triggers.
```bash
read -r -d '' title <<'TITLE_EOF'
<title>
TITLE_EOF
gh api 'repos/{owner}/{repo}/issues' -f title="$title" [-f 'labels[]=<label>'] -F body=@- --jq .number <<'ISSUE_BODY_EOF_<suffix>'
<body>
ISSUE_BODY_EOF_<suffix>
```

**`START`**
```bash
gh api -X POST 'repos/{owner}/{repo}/issues/<n>/assignees' -f "assignees[]=$(gh api user --jq .login)"
# optional, only if the repo uses such a label:
gh api -X POST 'repos/{owner}/{repo}/issues/<n>/labels' -f 'labels[]=in progress'
```
Check a label exists before adding it, since REST may create a missing one instead of failing
(prints the name if it exists, nothing if not):
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/labels' | jq -r --arg l '<label>' '.[] | select(.name == $l) | .name'
```

**`DONE`** — the state reads `closed` (lowercase) once the merge closed it. If it's still open,
comment, then close:
```bash
gh api 'repos/{owner}/{repo}/issues/<n>' --jq .state
gh api 'repos/{owner}/{repo}/issues/<n>/comments' -f body="Resolved by #<pr> (merged)."
gh api -X PATCH 'repos/{owner}/{repo}/issues/<n>' -f state=closed -f state_reason=completed
```

**`EPIC_CHILDREN`** — sub-issues, then the task-list body (also `DEPS`' body read), then a label:
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/issues/<n>/sub_issues' | jq -c '.[] | {number, title, state, labels: [.labels[].name]}'
gh api 'repos/{owner}/{repo}/issues/<n>' --jq .body
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/issues' -f labels='epic:<name>' -f state=open | jq -c '.[] | select(.pull_request | not) | {number, title, state, labels: [.labels[].name]}'
```
A milestone filter takes the milestone's number, `-f milestone=<num>` in place of `labels`:
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/milestones' -f state=all | jq -r '.[] | select(.title == "<name>") | .number'
```

**`DEPENDENCY_PR`**
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls' -f state=open | jq -c '.[] | select((.body // "") | test("(?i)(closes|fixes|resolves):?\\s+#<n>\\b")) | {number, headRefName: .head.ref, author: .user.login, isCrossRepository: ((.head.repo.full_name // "") != .base.repo.full_name)}'
```
The Jira adapter's `DEPENDENCY_PR` matches the ticket key in the title or body instead:
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls' -f state=open | jq -c '.[] | select((((.title // "") + "\n" + (.body // "")) | test("(^|[^A-Z0-9])<ID>([^A-Z0-9]|$)"; "i"))) | {number, headRefName: .head.ref, author: .user.login, isCrossRepository: ((.head.repo.full_name // "") != .base.repo.full_name)}'
```
Both print each match's author and whether its head is a fork's (a deleted fork counts as one), which START Step 2 checks, as the adapters' do. Their `<n>` and `<ID>` come from an issue body's dependency line, so each runs here only once it passes START Step 2's *Values from text*, as the adapters' `DEPS` say; so does each `#<n>` the `EPIC_CHILDREN` body read above parses.

**`COORD`**
```bash
gh api 'repos/{owner}/{repo}/issues/<epic_id>/comments' -F body=@- <<'MARKER_EOF'   # post a marker: the line on stdin
claim: <session> -> <files>
MARKER_EOF
if me=$(gh api user -q .login) && [ -n "$me" ] &&                                   # the login your spawn tree posts as
  all=$(bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/issues/<epic_id>/comments'); then
  printf '%s' "$all" | jq -r --arg me "$me" '.[] | select(.user.login == $me) | .body'   # the markers it posted
  printf '%s' "$all" | jq -r --arg me "$me" '[.[] | select(.user.login != $me)
    | select((.body // "") | test("^\\s*(claim|pushed|done|stack|budget|session|request):")) | .user.login] | unique[] | "other-writer: \(.)"'   # other logins that posted one, labeled
else
  echo "COORD read failed"
fi
```
Only your tree's login's markers count, a failed read is no read, and a second writer with write access stops the read, as the github tracker's `COORD` says.

## Pull requests (`SKILL.md`, `phases/finish.md`, `phases/epic.md`, `profiles/default.md`)

**Create** (`gh pr create`). Add `-F draft=true` for a draft.
```bash
read -r -d '' title <<'TITLE_EOF'
<title>
TITLE_EOF
gh api 'repos/{owner}/{repo}/pulls' -f base='<base_branch>' -f head='<branch>' -f title="$title" -F body=@- --jq '{number, url: .html_url}' <<'PR_BODY_EOF_<suffix>'
<body>
PR_BODY_EOF_<suffix>
```
Both titles come from a quoted heredoc, as the trackers' `CREATE` and START Step 7 say: written in double quotes, a backtick or `$(…)` in one would run.

**Read one PR** (`gh pr view <pr> --json …`, every field set the skill asks for except the
lists below). The body alone is `--jq .body`.
```bash
gh api 'repos/{owner}/{repo}/pulls/<pr>' --jq '{number, title, body, url: .html_url,
  state: (if .merged_at then "MERGED" else (.state | ascii_upcase) end),
  baseRefName: .base.ref, headRefName: .head.ref, headRefOid: .head.sha, isDraft: .draft,
  mergeCommit: {oid: .merge_commit_sha},
  mergeable: (if .mergeable == true then "MERGEABLE" elif .mergeable == false then "CONFLICTING" else "UNKNOWN" end),
  mergeStateStatus: ((.mergeable_state // "unknown") | ascii_upcase)}'
```
GitHub computes `mergeable` in the background, so the first read after a push can say
`UNKNOWN`. Wait it out with `bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/pr-wait.sh" mergeable <pr>`,
as you would locally: it reads this same REST endpoint, normalized the same way, and ends on both
fields (`MERGEABLE CLEAN`, say).

**Commits, comments and reviews** (the list fields of FINISH Step 1's
`--json commits,title,body,isDraft,comments,reviews`). Read all three, along with the single-PR
read above for the title, body and draft flag. Each commit's full message is `.commit.message`;
its first line is the subject.
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls/<pr>/commits' | jq -c '.[] | {oid: .sha, message: .commit.message}'
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/issues/<pr>/comments' | jq -c '.[] | {author: .user.login, body}'
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls/<pr>/reviews' | jq -c '.[] | {author: .user.login, state, body, commit_id}'
```

**Edit** (`gh pr edit`): the base with `-f base=<new_base>`, the body from stdin as at create.
```bash
gh api -X PATCH 'repos/{owner}/{repo}/pulls/<pr>' -f base='<new_base>'
gh api -X PATCH 'repos/{owner}/{repo}/pulls/<pr>' -F body=@- <<'PR_BODY_EOF_<suffix>'
<body>
PR_BODY_EOF_<suffix>
```

**List by base** (`gh pr list --state open --base <branch>`):
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls' -f state=open -f base='<branch>' | jq -c '.[] | {number, headRefName: .head.ref, isDraft: .draft, author: {login: .user.login}, isCrossRepository: ((.head.repo.full_name // "") != .base.repo.full_name)}'
```

**List by head** (`gh pr list --head <branch>`: EPIC Step 6, *Resume before spawning* with
`state=all`, and FINISH's stacked-parent check). `head` must be `<owner>:<branch>`, where
`<owner>` is the owner of the repo the PR lives in, written out, never `{owner}`. GitHub ignores a
bare branch name and returns every PR. When a step passes `-R <owner>/<repo>`, that same repo goes
in the path and its owner in `head`.
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/<owner>/<repo>/pulls' -f head='<owner>:<branch>' -f state=open | jq -c '.[] | {number, url: .html_url, state: (if .merged_at then "MERGED" else (.state | ascii_upcase) end), isDraft: .draft, baseRefName: .base.ref, body, createdAt: .created_at, headRefOid: .head.sha, author: {login: .user.login}, isCrossRepository: ((.head.repo.full_name // "") != .base.repo.full_name)}'
```
`reviewDecision` has no REST equivalent, and EPIC Step 6 doesn't need it: it reads the threads
and the review body. For `statusCheckRollup`, read CI on `headRefOid` as below.

**Comment** (`gh pr comment <pr> --body-file -`):
```bash
gh api 'repos/{owner}/{repo}/issues/<pr>/comments' -F body=@- <<'COMMENT_EOF_<suffix>'
<comment>
COMMENT_EOF_<suffix>
```

**Reviewers so far** (`gh pr view <pr> --json reviews`). Copilot shows as
`copilot-pull-request-reviewer[bot]`.
```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls/<pr>/reviews' | jq -c '[.[].user.login] | unique'
```

**Request Copilot only when the effective `REVIEW_BOT` calls for it** (opt-in in the default op) (`gh pr edit <pr> --add-reviewer "@copilot"`). Use the GitHub MCP tool
`request_copilot_review` when it's loaded, else the call below. A success response doesn't mean
the request registered: on #222 (2026-10-09) both returned success and left no `review_requested`
event on the PR. So wait for the review (`REVIEW_BOT`'s *Waiting for the review*, whose
`pr-wait.sh` is REST only), and if that wait ends `idle`, run `REVIEW_BOT`'s timeline count. If it
is still zero, the request failed: take `REVIEW_BOT`'s no-bot fallback as for any failed request.
```bash
gh api -X POST 'repos/{owner}/{repo}/pulls/<pr>/requested_reviewers' -f 'reviewers[]=copilot-pull-request-reviewer[bot]'
```

**Request or clear the owner's review** (START Step 9). `scripts/owner-review.sh` calls only
REST, so it runs here as written. It picks the login, checks it with `owner-check.sh`, then makes
one of these calls, the same ones `gh pr edit --add-reviewer` and `--remove-reviewer` stand in for:
```bash
gh api -X POST 'repos/{owner}/{repo}/pulls/<pr>/requested_reviewers' -f 'reviewers[]=<login>'
gh api -X DELETE 'repos/{owner}/{repo}/pulls/<pr>/requested_reviewers' -f 'reviewers[]=<login>'
```

**Merge** (`gh pr merge <pr> --rebase`). FINISH's merge rules apply unchanged. A repo set to
`Merge: merge` passes `merge_method=merge`, and one set to `Merge: signed fast-forward` never
takes this call (FINISH Step 2, *Signed fast-forward*).
Permission rules match commands literally, so one written for `gh pr merge` doesn't match this
command: an allow rule doesn't pre-approve it (a standing allow for the cloud names this
command), and a deny or ask rule binds it anyway, as the next paragraph says.
```bash
gh api -X PUT 'repos/{owner}/{repo}/pulls/<pr>/merge' -f merge_method=rebase
```
A PR in a registered stack refuses this call, as it does `gh pr merge`, and takes FINISH Step 2's async merge instead, `PUT …/pulls/<pr>/merge-async`, a REST call of its own. It hasn't been tried through the cloud proxy, so a refusal there is a blocked merge.

**Merge permission rules.** A deny or ask rule written for `gh pr merge` is the project saying
merges are the human's. Treat it as covering this command too: when the project's settings have
one, don't run the REST merge; hand the merge to the user as FINISH's blocked-merge fallbacks say.

**Other PR and repo calls.**
```bash
gh api 'repos/{owner}/{repo}' --jq .default_branch                 # gh repo view --json defaultBranchRef
gh api -X PATCH 'repos/{owner}/{repo}/pulls/<pr>' -f state=open    # gh pr reopen
```
`gh stack` is a gh extension and isn't installed in cloud containers (checked 2026-10-09), so a
cloud session takes the skill's "no `gh stack`" paths.

**Draft, ready, auto-merge** go through the proxy's own routes:
`POST …/pulls/<pr>/ccr/ready_for_review`, `POST …/pulls/<pr>/ccr/convert_to_draft`, and `PUT`
or `DELETE …/pulls/<pr>/ccr/auto_merge`.

### CI (`gh pr checks`, `statusCheckRollup`)

CI lives on the head commit. Get the sha from the PR (`headRefOid` above), then read both check
runs and legacy commit statuses:

```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/commits/<sha>/check-runs' --key check_runs \
  | jq -c '.[] | {name, status, conclusion}'
gh api 'repos/{owner}/{repo}/commits/<sha>/status' --jq '.statuses[] | {context, state}'
```

Classify the result:

- **No check runs and no statuses at all**: pending for the first five minutes after the head
  commit was pushed, since Actions can take a moment to create the runs. After that, nothing ran
  on this head (no workflows, or ones whose path or event filters skip it), so there is no CI to
  wait for, which is where `gh pr checks`'s "no checks reported" leaves a local session too.
- **Pending:** a check run whose `status` isn't `completed`, one whose `conclusion` is `stale`
  (as `gh pr checks` counts it), or a status whose `state` is `pending`.
- **Failed:** a completed run whose `conclusion` is `failure`, `cancelled`, `timed_out`,
  `action_required` or `startup_failure`, or a status of `failure` or `error`.
  `--fail-fast` stops at the first of these.
- **Green:** at least one run or status, nothing pending, nothing failed. The remaining
  conclusions (`success`, `neutral`, `skipped`) pass.

Copilot's in-flight review shows here as a `copilot-pull-request-reviewer` check run that isn't
`completed`, which is `REVIEW_BOT`'s "pending" signal.

There is no `--watch`, and no loop to write: to wait for CI, run START Step 8's
`bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/pr-wait.sh" ci <pr> --head <sha>`, which makes
these two reads on every pass and classifies them as above, REST only, so it runs here unchanged.
It also holds for the status checks the PR's base branch requires, read once per base from
`rules/branches/<base>` (the `required_status_checks` rules) and from classic branch protection on
`branches/<base>` (its `protection` field, readable without admin): until a check run of each
required name (from the rule's app, when it names one) or a status of that context reports on the
head, it stays pending, naming the check as not reported yet, and a workflow GitHub never created
ends at its timeout rather than at green (#377). Ruleset rules for required workflows or code
scanning name no check, so it only warns about them, once per base: read the PR's merge state
(`pr-wait.sh mergeable`) before taking its green as mergeable there. Its exit 5 is the "no check runs and no statuses
at all" case after five minutes, on a base that requires none (or whose requirements GitHub won't
show, which it warns about on stderr). It reads the
head's check suites as well (`commits/<sha>/check-suites`), and counts a GitHub Actions suite
that hasn't completed as pending, so a job still waiting on another (`needs:`) isn't missed
before GitHub creates its run. It ignores other apps' suites, which can sit `queued` with no runs
for good (seen for Vercel, Cloudflare and Claude apps), and it leaves out Copilot's own
`copilot-pull-request-reviewer` run, which is the review wait's and fails whenever Copilot is out
of quota. It leaves out only the run from GitHub's own workflow for it (its suite's workflow run
has event `dynamic` and a path under `dynamic/`, `actions/runs?check_suite_id=<id>`), so a job a
PR's own workflow names the same still counts as CI.

## Review threads (`REVIEW_BOT`)

**Use the GitHub MCP tools when they're loaded** (`mcp__github__…`, deferred ones included). They
return real thread node ids and handle paging, so they need no join. Use the REST/CCR spelling
below only when the tools aren't in the session.

**Read the threads (MCP).** `pull_request_read` with `method: get_review_comments`,
`perPage: 100`. Follow `pageInfo.endCursor` as `after` until `hasNextPage` is false, since this is
a completion gate and must not under-count. Each entry in `review_threads` carries:

- `id`, the thread node id (`PRRT_…`) that resolve takes;
- `is_resolved` and `is_outdated`;
- `comments`, first comment first, each with `body`, `path`, `author` and `html_url`.

`author` is the GraphQL-style login (`copilot-pull-request-reviewer` for Copilot), and
`html_url` ends in the same `#discussion_r<id>` anchor as the GraphQL query's first-comment
`url`. The tool gives no review id per comment. The valid cap marker's coverage check needs one,
so it reads `pull_request_review_id` off the REST comments list for each thread's first-comment
id (the `<id>` in its anchor):

```bash
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls/<pr>/comments' | jq -c '.[] | {comment_id: .id, review_id: .pull_request_review_id}'
```

**Reply, then resolve (MCP).** Reply with `add_reply_to_pull_request_comment`, giving
`owner`, `repo`, `pullNumber`, `body` and `commentId` (the numeric `<id>` from the first
comment's `#discussion_r<id>` anchor, never the `PRRT_` id). Resolve with `resolve_review_thread`,
giving `owner`, `repo` and `threadId` (the thread's `PRRT_…` id). The MCP tools don't fill in
`{owner}`/`{repo}`, so write the repo's real owner and name.

**Without the MCP tools: read the threads (REST/CCR).** `GET …/ccr/review_threads` returns every
thread in one response, as `{resolved, outdated, path, line, comment_ids: [...]}` with the
thread's first comment first (the join takes the first one still present, in case a reviewer
deleted the opening comment). It isn't paged: it ignores `per_page` (checked on #204, 11 threads
with `per_page=1`). Join it to the PR's review comments for the fields the GraphQL query returned
(needs standalone `jq`, like the round count):

```bash
threads=$(gh api 'repos/{owner}/{repo}/pulls/<pr>/ccr/review_threads')
bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/gh-rest-list.sh" 'repos/{owner}/{repo}/pulls/<pr>/comments' \
  | jq --argjson t "$threads" 'INDEX(.id) as $c
      | $t[] | select(.resolved == false)
      | first((.comment_ids[] | tostring | $c[.] // empty), null) as $f
      | {comment_id: $f.id, path, outdated, url: $f.html_url, author: $f.user.login,
         body: $f.body, review_id: $f.pull_request_review_id}'
```

`comment_id` stands in for the thread's node `id` in the reply and resolve steps. `url` and
`review_id` carry what the GraphQL `url` and `pullRequestReview.url` fragment did, so the
coverage check works as written: drop the `resolved` filter and keep the threads whose
`review_id` is the newest bot review's `id`. Copilot's review comments carry the author login
`Copilot` in REST.

**Without the MCP tools: reply, then resolve (REST/CCR).**

```bash
# reply on the thread, the reply on stdin as the profile's REVIEW_BOT says
gh api 'repos/{owner}/{repo}/pulls/<pr>/comments/<comment_id>/replies' -F body=@- <<'REPLY_EOF_<suffix>'
Fixed in <sha> — …
REPLY_EOF_<suffix>
# resolve it
gh api -X POST 'repos/{owner}/{repo}/pulls/<pr>/ccr/comments/<comment_id>/resolve'
```

The resolve call answers `{"comment_ids": [...], "resolved": true}`. `…/unresolve` reopens a
thread the same way.

## No `gh` at all

Some cloud containers have no `gh` installed. There, use the GitHub MCP tools for the same reads
and writes: `issue_read` / `issue_write` / `add_issue_comment` / `sub_issue_write` for the
tracker ops, `list_pull_requests`, `pull_request_read` (`get`, `get_check_runs`, `get_reviews`,
`get_comments`, `get_review_comments`, which returns thread node ids), `create_pull_request`,
`update_pull_request`, `merge_pull_request`, `add_reply_to_pull_request_comment`,
`resolve_review_thread` and `request_copilot_review` for the PR ones. `phases/epic.md` Step 6
spells out the MCP version of the coordinator's poll, including its pagination. START Step 9's
owner-review request is skipped here, and the hand-back says so: `owner-check.sh`, which must
accept the login first, needs `gh` too.
