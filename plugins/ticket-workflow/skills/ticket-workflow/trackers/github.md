# Tracker adapter: GitHub Issues

Use the `gh` CLI. In a cloud session, use the REST spellings in `github-rest.md` for every op below instead (SKILL.md Step 0): the cloud proxy rejects the GraphQL these `gh issue` commands are built on. In worktrees, cwd detection usually works, but pass `-R OWNER/REPO` if `gh` ever picks the wrong repo — derive `OWNER/REPO` from the worktree's own remote (`git -C <worktree> remote get-url origin`, e.g. `git@github.com:OWNER/REPO.git` → `OWNER/REPO`), not from `gh` itself (it uses the same cwd detection and would just repeat the error).

## ID format
- An issue ID is a number, written `42` or `#42`. Strip any leading `#`.

## BRANCH(id)
- `issue-<n>` by default, or `<n>-<kebab-slug>` where the slug is derived from the issue title (lowercased; anything but ASCII letters and digits → `-`; collapse repeated `-`; strip leading/trailing `-`; ~6 words max). Prefer the slug form when the title is meaningful. The title is anyone-with-edit's text, so START Step 3 checks the result with `scripts/branch-name.sh` (START Step 2, *Branch names*) and takes `issue-<n>` when it fails.
- Example: issue `42` "Fix flaky upload retry" → `42-fix-flaky-upload-retry`.

## FETCH(id)
```bash
gh issue view <n> --json number,title,body,labels,assignees,url
```
Read `title` and `body`. Look in `body` for a base-branch directive (e.g. "Base branch: `dev`") and a dependency line (`DEPS`' syntax). START acts on either only once START Step 2's *Trusted text* check passes the issue (`scripts/trusted-author.sh`'s `issue` form, which reads its author and edit history over GraphQL), and then takes them from the text that check prints, not from this read.

## SEARCH(query)  — find existing open issues (FILE phase dup check)
```bash
gh issue list --search "<query>" --state open --json number,title,url -L 50
```
- Set `-L`/`--limit` explicitly — `gh issue list` silently defaults to **30** (the same footgun `EPIC_CHILDREN` calls out); 50 is plenty for a keyword dup check.
- `<query>` is plain keywords (GitHub search syntax is accepted but not required). Keep it to the 2–4 distinctive terms FILE Step 2 derived — an over-specific query returns nothing and under-checks.
- Returns `(number, title, url)` per hit. The *judgment* — is a hit the same work? — belongs to FILE Step 2, not this op.
- Errors (network, auth) are **non-fatal** for FILE: report the failure and let Step 2's degrade-to-filing path handle it.

## CREATE(title, body, labels?)  — file a new issue (FILE phase)
```bash
read -r -d '' title <<'TITLE_EOF'
<title>
TITLE_EOF
gh issue create --title "$title" [--label "<label>"] --body-file - <<'ISSUE_BODY_EOF_<suffix>'
<body>
ISSUE_BODY_EOF_<suffix>
```
- Read the title from a quoted heredoc into a variable, and pass only the variable: a title often quotes text from the discussion or another issue, and inside double quotes on the command line a backtick or `$(…)` in it would run. It is one line, and a title that is exactly `TITLE_EOF` takes another delimiter.
- Pass the body on stdin through a quoted heredoc, with `--body-file -`, and write no file. Issue bodies are multi-line, quote- and backtick-heavy markdown, and the quoted heredoc keeps every backtick, quote and `$` literal, which sidesteps the brittle shell escaping an inline `--body "…"` would need. A temp file did the same, but writing one is a file edit, which can stop on a permission prompt: Claude Code's own for a file under `~/.claude` (where a background job's temp directory is), and a pinned planner's for a file outside its scratch directories.
- Replace `<suffix>` with a few letters and digits you pick as you write the command, the same in both places, as START Step 2's *Values from text* says for any heredoc that can carry text this session didn't write: a body line that is exactly the delimiter would end the heredoc early and run every line after it, and a body that quotes an issue, a comment or a finding could carry one planted on purpose.
- Don't also pipe into the command: under zsh, which runs these commands, a pipe and a heredoc on one command both feed stdin and are concatenated (`multios`).
- `--label` is best-effort: it errors if the label doesn't exist in the repo (`gh` doesn't create labels on the fly) — retry without it rather than failing the CREATE.
- On success `gh issue create` prints the new issue's URL; the trailing path segment is the number (`…/issues/57` → `57`). Return that number — it's the `<n>` every other op consumes.

## START(id)  — mark in-progress (optional, light)
```bash
gh issue edit <n> --add-assignee @me
# optional, only if the repo uses such a label:
gh issue edit <n> --add-label "in progress"
```
Skip silently if it errors (e.g. label doesn't exist) — START is best-effort.

## COMMIT_REF(id)  — commit message format
- Follow the repo's commit convention. In this marketplace that's the `conventions` plugin's
  format: `[#<n>] (<flags>) <scope>: <description>` — the GitHub issue in brackets, AI-assistance
  flags in the subject parens.
  - e.g. `[#42] (Claude Code + Opus 4.8) upload: retry transient 5xx with backoff`
- If the repo documents no convention, a plain conventional-commit subject that references the
  issue in trailing parens is fine: `<scope>: <description> (#42)`.

## PR_REF(id)  — PR title + issue link
- Follow `conventions:pr-conventions`. If that skill isn't installed: title
  `<scope>: <Description> (#42)` and a `Closes #42` footer in the body. Either way, the repo's own
  PR-title style wins if it differs.
- Because of the closing keyword, FINISH's `DONE` is usually automatic.

## DONE(id)  — close the issue
- If the PR body had `Closes #<n>`, merging already closed it — verify with `gh issue view <n> --json state -q .state` (expect `CLOSED`).
- If it's still open:
```bash
gh issue close <n> --comment "Resolved by #<pr> (merged)."
```

## EPIC_CHILDREN(id)  — list an epic's child tickets (EPIC phase)
GitHub has no native "epic", so an epic is one of these — try in order:
- **Native sub-issues** (GitHub's sub-issue feature). List via GraphQL — `{owner}`/`{repo}` auto-populate from the current repo (verified on gh 2.88.1), so no manual substitution; replace only `<n>`:
```bash
gh api graphql --paginate -f query='query($owner:String!,$repo:String!,$num:Int!,$endCursor:String){repository(owner:$owner,name:$repo){issue(number:$num){subIssues(first:100, after:$endCursor){totalCount pageInfo{hasNextPage endCursor} nodes{number title state labels(first:20){nodes{name}}}}}}}' -F owner='{owner}' -F repo='{repo}' -F num=<n>
```
  `--paginate` auto-follows pages via the `$endCursor`/`pageInfo` pairing (verified on gh 2.88.1), so an epic with **>100** children isn't silently truncated — keep the `$endCursor` var, the `after:$endCursor` arg, and `pageInfo` intact.
- **Task-list / tracking issue:** the epic's body has a checklist that references child issues (`- [ ] #123`). Parse `#<n>` refs from the body — use `-q .body` so you get raw text, not a JSON object with escaped newlines: `gh issue view <n> --json body -q .body`. Each ref is text whoever wrote the body chose, and it goes into every command a child's launch runs, so it is a child only once START Step 2's *Values from text* check passes it as a `number`; then take the child's title and labels from `FETCH`, an API read, never from the checklist's text. A ref that fails is no child, and the report says so. (Sub-issues, above, and a label or milestone, below, return numbers as API fields, which need no check.)
- **Shared label or milestone:** `gh issue list --label "epic:<name>" --json number,title,state,labels -L 500` (or `--milestone "<name>"`) — set `-L`/`--limit` explicitly; `gh issue list` defaults to **30**, which would silently cap a large epic.

Return `(number, title, labels)` for each child — the labels feed the EPIC coupling router (`phases/epic.md` Step 3). If none of these apply, ask the user for the child IDs.

## DEPS(id)  — intra-epic dependencies for a child (EPIC phase)
GitHub has no first-class issue dependencies, so derive them:
- **Body directives:** `Depends on #<n>` / `Blocked by #<n>` / `After #<n>` in the child's body (`gh issue view <n> --json body -q .body` — `-q .body` for raw text). Parse the `#<n>` references. Each `<n>` is text whoever wrote the body chose, so it counts only once START Step 2's *Values from text* check passes it as a `number`, before `DEPENDENCY_PR`, `FETCH` or a launch uses it; one that fails is no dependency, and the report says so.
- **Ordered task list:** only if the user says the epic's checklist is ordered (each item depends on the one above) — order is *not* dependency by default.

Return the set of child numbers this child is blocked by, **keeping only those that are themselves children of this epic**. Empty set → it's a root.

## DEPENDENCY_PR(id)  — find the open PR for a dependency (START phase)
GitHub PRs created by this workflow close their issue from the body, so search for an exact closing reference (not merely `#<n>` appearing in discussion). `<n>` is a dependency the issue's body declared (`DEPS`), so it runs here only once START Step 2's *Values from text* check has passed it as a `number`:
```bash
gh pr list --state open -L 500 --search "#<n> in:body" --json number,headRefName,body,author,isCrossRepository --jq '.[] | select((.body // "") | test("(?i)(closes|fixes|resolves):?\\s+#<n>\\b")) | {number,headRefName,author: .author.login,isCrossRepository}'
```
Each match carries its author and whether its head is a fork's, since START Step 2 counts only a trusted author's PR from this repository (its *Trusted text* check's `login` form, on that `author`): the stacked child checks the PR's branch out of this repository's `origin` and runs its tests, and anyone can write a closing reference into a PR body. Its `headRefName` is a name the PR's author chose, so START Step 2 checks it with `scripts/branch-name.sh` (*Branch names*) before using it as a base.
Return the match only when there is **exactly one**; zero or multiple is ambiguous and START falls back rather than guessing.

## COORD(epic_id)  — coordination channel for EPIC runs (EPIC phase)
The shared, durable channel sibling sessions use for file **claims** and **"branch pushed" / "done"** markers when EPIC Step 3 routes a cluster to *coordinated* mode — **and**, for *any* EPIC run with a registered native stack, the `stack:` record EPIC Step 6 writes (that write happens regardless of routing mode). On GitHub the epic is itself an issue, so `<epic_id>` here is its **number** (the same numeric `<n>` form as any issue, `#` stripped). Use the **epic issue's comments**:
```bash
gh issue comment <epic_id> -R OWNER/REPO --body-file - <<'MARKER_EOF'   # post a marker: the line on stdin
claim: <session> -> <files>
MARKER_EOF
if me=$(gh api user -q .login) && [ -n "$me" ] &&                            # the login your spawn tree posts as
  all=$(gh api "repos/OWNER/REPO/issues/<epic_id>/comments?per_page=100" --paginate --slurp); then
  printf '%s' "$all" | jq -r --arg me "$me" '.[][] | select(.user.login == $me) | .body'   # the markers it posted
  printf '%s' "$all" | jq -r --arg me "$me" '[.[][] | select(.user.login != $me)
    | select((.body // "") | test("^\\s*(claim|pushed|done|stack|budget|session|request):")) | .user.login] | unique[] | "other-writer: \(.)"'   # other logins that posted one, labeled
else
  echo "COORD read failed"
fi
```
`OWNER/REPO` is the repo the epic lives in, the one `REPO_SELECT` chose (`gh api` takes no `-R`, so it goes in the path; `github-rest.md`'s conventions). A marker goes on stdin like any other comment, never in double quotes on the command line: a session name can carry an issue title's text (START Step 2's *Values from text*). **Read markers only from your tree's login.** The epic is an issue, and anyone can comment on a public repo's issue, so a marker counts only when the comment's author, as REST's `.user.login` returns it (GraphQL's `author.login` drops an app's `[bot]` suffix), is the login your spawn tree posts as, the one `gh api user` returns: every session in a tree posts as one account (the profile's `REVIEW_BOT`, *Owner requests*). A read that fails (no login, a `gh` error: the `COORD read failed` line, with no `jq` run) is no read, never an empty channel: take the fallbacks below and say the read failed. Another login's markers are skipped, with one exception that stops the read instead, as FINISH Step 1's merge-blocker scan stops for a PR's records: the second `jq` lists every other login that posted a comment opening with a marker prefix, each on a line of its own that starts `other-writer: `, so no marker body can pass for one, and one of them with write access to the repo (`gh api "repos/OWNER/REPO/collaborators/<login>/permission" -q .permission` reads `admin`, `maintain` or `write`; a read of it that fails, as it does for an app's `[bot]` login, counts as write access, failing safe) means the epic's markers have two writers, as when another account took the epic over or the owner posted one by hand. Then read none of them: take each marker's fallback for a channel that isn't writable, as the Jira adapter's `COORD` lists them (claims fall back to independent routing, `budget:` to the profile default and each child's PR line, `session:` to the launch-prompt match, and a `request:` waits for the owner to give it again), and say why in EPIC Step 6's report. A marker's values reach commands only as START Step 2's *Values from text* allows, whoever posted it.

Markers are plain prefixed lines (`claim:`, `pushed:`, `done:`, `stack: <s> <bottom-pr>..<top-pr>` — a registered native stack's bare number plus its PR range, EPIC Step 6 — `budget: <child-id> rounds=<n>` for a child briefed with, or later raised to, a non-default review-round cap, EPIC Step 5, and `session: <child-id> <sessionId>` for a local child's session handle, or `<harness>:<handle>` in its place for a child on another harness, EPIC Step 5) so siblings can grep them. Keeps coordination tracker-native and inspectable; no live agent team required.

## Review bot
- The review bot is a **profile** concern, not tracker-specific — see the selected profile's `REVIEW_BOT` (the `default` profile drives Copilot via `gh`).
