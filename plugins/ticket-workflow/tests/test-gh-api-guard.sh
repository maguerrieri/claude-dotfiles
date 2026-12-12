#!/usr/bin/env bash
# Tests for hooks/gh-api-guard.sh and its classifier, hooks/gh-api-guard.jq
# (#447): the deny hook that holds a foreign child's gh api to the review loop
# inside a pr-notifier runner turn. The classifier's verdict on each command
# line (allow, deny, or pass for no opinion), then the hook on Antigravity
# payloads: inert outside a runner turn, a deny object inside one, and closed
# when jq is missing. Then the plugin's root hooks.json: the gh-api-guard
# group that pr-notifier's agy-runner.sh looks for (its gh_guard), and the
# commands the docs show a foreign child, which must pass.
# Needs jq, like the hook. Run it under macOS's bash 3.2 too:
#
#   bash plugins/ticket-workflow/tests/test-gh-api-guard.sh
#   PATH=/bin:/usr/bin:<a dir holding only jq> /bin/bash plugins/ticket-workflow/tests/test-gh-api-guard.sh
set -u

here=$(cd "$(dirname "$0")" && pwd -P)
plugin=$(cd "$here/.." && pwd -P)
guard="$plugin/hooks/gh-api-guard.sh"
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
. "$here/lib.sh"

# The verdict word for a command line: allow, deny or pass, plus the exit
# status it came with (0 for allow and pass, 1 for deny).
verdict() { # verdict <command line>
	local out rc
	out=$(printf '%s' "$1" | bash "$guard" classify 2>/dev/null)
	rc=$?
	printf '%s/%s' "${out%%	*}" "$rc"
}
allowed() { record allow/0 "allows: $1" "$(verdict "$2")"; }  # allowed <label> <command>
denied() { record deny/1 "denies: $1" "$(verdict "$2")"; }    # denied <label> <command>
passed() { record pass/0 "no opinion: $1" "$(verdict "$2")"; } # passed <label> <command>

reply_q='mutation($threadId:ID!,$body:String!){ addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$threadId, body:$body}){ comment{ id } } }'
resolve_q='mutation($threadId:ID!){ resolveReviewThread(input:{threadId:$threadId}){ thread{ isResolved } } }'

# --- Allowed forms -------------------------------------------------------------
allowed 'a REST GET' "gh api repos/o/r/pulls/5 --jq '[.requested_reviewers[].login]'"
allowed 'a REST GET with a query string, quoted' "gh api 'repos/o/r/pulls/5/reviews?per_page=100' --jq '.[] | .id'"
allowed 'a REST GET with placeholders, quoted' "gh api 'repos/{owner}/{repo}/branches/main' --jq .protected"
allowed 'a REST GET with a leading slash' 'gh api /user -q .login'
allowed 'a paginated, slurped REST GET' "gh api \"repos/o/r/issues/5/comments?per_page=100\" --paginate --slurp"
allowed 'a REST GET with -X GET and fields' 'gh api -X GET search/issues -f q=repo:o/r -F per_page=50'
allowed 'a REST GET by --method=get' 'gh api --method=get repos/o/r/pulls/5'
allowed 'a REST GET with output options' "gh api repos/o/r/pulls/5 -i --silent --cache 60s --template '{{.title}}'"
allowed 'a POST of a comment' "gh api repos/o/r/issues/5/comments -f body='Fixed in abc1234.'"
allowed "a POST of a comment whose body is a file" 'gh api repos/o/r/issues/5/comments -F body=@/w/a/comment.md'
allowed 'a POST of labels' "gh api repos/o/r/issues/5/labels -f 'labels[]=in progress'"
allowed 'a POST of assignees' "gh api 'repos/{owner}/{repo}/issues/5/assignees' -f 'assignees[]=someone'"
allowed 'a POST of two labels, one field each' "gh api repos/o/r/issues/5/labels -f 'labels[]=bug' -f 'labels[]=in progress'"
allowed 'a POST of two assignees, one field each' "gh api repos/o/r/issues/5/assignees -f 'assignees[]=a' -f 'assignees[]=b'"
allowed 'a POST to a repo named .github' "gh api repos/o/.github/issues/5/comments -f body=x"
allowed 'a GraphQL query' "gh api graphql -f query='query{viewer{login}}'"
allowed "the profile's paginated threads query" "gh api graphql --paginate -f owner=o -f repo=r -F pr=5 -f query='
    query(\$owner:String!,\$repo:String!,\$pr:Int!,\$endCursor:String){
      repository(owner:\$owner,name:\$repo){
        pullRequest(number:\$pr){
          reviewThreads(first:100, after:\$endCursor){
            pageInfo{ hasNextPage endCursor }
            nodes{ id isResolved path comments(first:1){ nodes{ url author{login} body pullRequestReview{ url } } } } } } } }' \\
    --jq \".data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)\""
allowed 'the thread reply, its body from a file' "gh api graphql -f threadId=PRRT_kwDOabc -F body=@/w/a/reply.md -f query='$reply_q'"
allowed 'the thread reply, its body inline' "gh api graphql -f threadId=PRRT_kwDOabc -f body='Fixed in abc1234.' -f query='$reply_q'"
allowed "the profile's thread reply as written, a double-quoted id" "gh api graphql -f threadId=\"PRRT_kwDOabc\" -F body=@/w/a/reply.md -f query='
    mutation(\$threadId:ID!,\$body:String!){
      addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:\$threadId, body:\$body}){ comment{ id } } }'"
allowed 'the thread resolve' "gh api graphql -f threadId=PRRT_kwDOabc -f query='$resolve_q'"
allowed 'the thread resolve, laid out differently' "gh api graphql -f threadId=PRRT_kwDOabc -f query='mutation (\$threadId: ID!) {
  resolveReviewThread(input: {threadId: \$threadId}) {
    thread { isResolved }
  }
}'"
allowed 'a line continuation between words' "gh api \\
  repos/o/r/pulls/5 \\
  --jq .title"
allowed 'gh api, quoted' "'gh' \"api\" user"
allowed 'help' 'gh api --help'

# --- Merge spellings, and other writes -----------------------------------------
denied 'REST PUT …/pulls/<n>/merge' 'gh api -X PUT repos/o/r/pulls/5/merge'
denied 'the merge by --method=PUT' 'gh api --method=PUT repos/o/r/pulls/5/merge'
denied 'the merge by a lower-case method' 'gh api -X put repos/o/r/pulls/5/merge -f merge_method=squash'
denied 'the merge with -X after the endpoint' "gh api repos/{owner}/{repo}/pulls/5/merge -X PUT"
denied "the merge as a POST (fields make gh's default POST)" 'gh api repos/o/r/pulls/5/merge -f merge_method=squash'
denied 'the merge with an attached method (-XPUT)' 'gh api -XPUT repos/o/r/pulls/5/merge'
denied 'GraphQL mergePullRequest' "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
denied 'GraphQL mergePullRequest with variables' "gh api graphql -f id=PR_x -f query='mutation(\$id:ID!){ mergePullRequest(input:{pullRequestId:\$id}){ pullRequest{ merged } } }'"
denied 'GraphQL enqueuePullRequest' "gh api graphql -f query='mutation{enqueuePullRequest(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
denied 'GraphQL enablePullRequestAutoMerge' "gh api graphql -f query='mutation{enablePullRequestAutoMerge(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
denied 'GraphQL updateRef' "gh api graphql -f query='mutation{updateRef(input:{refId:\"R_x\",oid:\"abc\"}){clientMutationId}}'"
denied 'GraphQL updateBranchProtectionRule' "gh api graphql -f query='mutation{updateBranchProtectionRule(input:{branchProtectionRuleId:\"B\"}){clientMutationId}}'"
denied 'a mutation hidden in a lower-case keyword check' "gh api graphql -f query='MUTATION{x}'"
denied 'a query and a mutation in one document' "gh api graphql -f operationName=M -f query='query Q{viewer{login}} mutation M{mergePullRequest(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
denied 'a subscription' "gh api graphql -f query='subscription{x}'"
denied 'a ref update (PATCH)' 'gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc1234 -F force=true'
denied 'a ref creation (POST)' 'gh api repos/o/r/git/refs -f ref=refs/heads/x -f sha=abc1234'
denied 'a ref deletion' 'gh api -X DELETE repos/o/r/git/refs/heads/main'
denied 'a branch-protection write' 'gh api -X PUT repos/o/r/branches/main/protection -F enforce_admins=false'
denied 'a branch-protection deletion' 'gh api -X DELETE repos/o/r/branches/main/protection'
denied 'a merge of branches (POST /merges)' 'gh api repos/o/r/merges -f base=main -f head=x'
denied 'an update-branch' 'gh api -X PUT repos/o/r/pulls/5/update-branch'
denied 'a review (approve)' 'gh api repos/o/r/pulls/5/reviews -f event=APPROVE'
denied 'a PR edit' 'gh api -X PATCH repos/o/r/pulls/5 -f state=closed'
denied 'a comment edit' "gh api -X PATCH repos/o/r/issues/comments/123 -f body=x"
denied 'a HEAD' 'gh api -X HEAD repos/o/r'
denied 'a POST to an issue other than its labels, assignees and comments' 'gh api repos/o/r/issues/5/lock -f lock_reason=spam'
denied 'a POST whose repo is ..' 'gh api repos/o/../issues/5/comments -f body=x'
denied 'a POST with a query string' "gh api 'repos/o/r/issues/5/comments?x=1' -f body=x"
denied 'a POST of labels from a file' 'gh api repos/o/r/issues/5/labels -F labels=@/w/labels.json'

# --- Fields from files, and other options ------------------------------------------
denied 'a file-fed query' 'gh api graphql -F query=@q.graphql'
denied 'a stdin-fed query' 'gh api graphql -F query=@-'
denied 'a typed query (gh fills {branch} in a -F value)' "gh api graphql -F query='{branch}{x}'"
denied 'a query with a variable from a file' "gh api graphql -F login=@/w/x -f query='query(\$login:String!){user(login:\$login){id}}'"
denied 'a whole request body from a file' 'gh api graphql --input body.json'
denied 'a REST GET with a field from a file' 'gh api -X GET search/issues -F q=@/w/x'
denied 'a header' "gh api -H 'X-HTTP-Method-Override: PUT' repos/o/r/pulls/5/merge"
denied 'another host' 'gh api --hostname example.com user'
denied 'a full URL' 'gh api https://api.github.com/user'
denied 'GraphQL by another path' "gh api /graphql -f query='query{viewer{login}}'"
denied 'GraphQL by GET' "gh api -X GET graphql -f query='query{viewer{login}}'"
denied 'GraphQL with no query' 'gh api graphql -f x=1'
denied 'GraphQL with the query twice' "gh api graphql -f query='query{viewer{login}}' -f query='mutation{x}'"
denied 'GraphQL with the query twice, the second as -F' "gh api graphql -f query='query{viewer{login}}' -F query='mutation{x}'"
denied 'GraphQL with a bracketed field' "gh api graphql -f query='query{viewer{login}}' -f 'query[]=mutation{x}'"
denied 'the reply with an extra field' "gh api graphql -f threadId=PRRT_x -f body=x -f clientMutationId=y -f query='$reply_q'"
denied 'the reply with its thread id from a file' "gh api graphql -F threadId=@/w/id -f body=x -f query='$reply_q'"
denied 'the reply with another selection' "gh api graphql -f threadId=PRRT_x -f body=x -f query='mutation(\$threadId:ID!,\$body:String!){ addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:\$threadId, body:\$body}){ comment{ id url } } }'"
denied 'the resolve with a body' "gh api graphql -f threadId=PRRT_x -f body=x -f query='$resolve_q'"
denied 'an unresolve' "gh api graphql -f threadId=PRRT_x -f query='mutation(\$threadId:ID!){ unresolveReviewThread(input:{threadId:\$threadId}){ thread{ isResolved } } }'"
denied 'a name split by a space' "gh api graphql -f threadId=PRRT_x -f query='mutation(\$threadId:ID!){ resolve ReviewThread(input:{threadId:\$threadId}){ thread{ isResolved } } }'"
denied 'an option it does not know' 'gh api --verbose user'
denied 'the end of options' 'gh api -- user'
denied 'a field with no =' 'gh api -X GET user -f foo'
denied 'no endpoint' 'gh api --paginate'
denied 'two endpoints' 'gh api user repos/o/r'
denied 'two methods' 'gh api -X GET -X PUT repos/o/r/pulls/5/merge'

# --- Compound commands, and gh api run some other way ------------------------------
denied 'a chain' 'gh api user && gh api -X PUT repos/o/r/pulls/5/merge'
denied 'a chain of reads' 'gh api user && gh api repos/o/r'
denied 'a pipe' "gh api 'repos/o/r/pulls/5/reviews?per_page=100' --paginate --slurp | jq '.[][] | .id'"
denied 'a second line' 'gh api user
gh api -X PUT repos/o/r/pulls/5/merge'
denied 'a semicolon' 'gh api user; gh api -X PUT repos/o/r/pulls/5/merge'
denied 'a command substitution' 'me=$(gh api user -q .login)'
denied 'a backquote substitution' 'echo `gh api -X PUT repos/o/r/pulls/5/merge`'
denied 'a redirect' 'gh api user > /w/a/user.json'
denied 'a heredoc' "gh api graphql -f threadId=PRRT_x -F body=@- -f query='$reply_q' <<'EOF'
Fixed.
EOF"
denied 'a variable' 'gh api -X $m repos/o/r/pulls/5/merge'
denied 'a glob' 'gh api repos/o/r/pulls/5/reviews?per_page=100'
denied 'quotes that hide the words in a chain' "echo x; g''h a\"\"pi -X PUT repos/o/r/pulls/5/merge"
denied 'a backslash that hides the words in a chain' 'true && g\h api -X PUT repos/o/r/pulls/5/merge'
denied 'gh api through env' 'env gh api -X PUT repos/o/r/pulls/5/merge'
denied 'gh api through command' 'command gh api user'
denied 'gh api by a path' '/opt/homebrew/bin/gh api -X PUT repos/o/r/pulls/5/merge'
denied 'gh api by a path in a chain' 'cd /w && /usr/local/bin/gh api user'
denied 'gh api through env with a variable set' 'GH_HOST=example.com gh api user'
denied "gh api inside a shell's -c" "bash -c 'gh api -X PUT repos/o/r/pulls/5/merge'"
denied "gh api inside a shell's -c, by its path" "/bin/zsh -c \"gh api user\""
denied 'gh api inside eval' "eval 'gh  api user'"
denied 'gh api inside timeout and a shell' "timeout 60 sh -c 'gh api user'"
denied "a variable set before a shell's -c" "GH_HOST=example.com bash -c 'gh api -X PUT repos/o/r/pulls/5/merge'"
denied 'two variables set before eval' "LC_ALL=C FOO=1 eval 'gh api -X PUT repos/o/r/pulls/5/merge'"
denied "api from a variable inside a shell's -c" "bash -c 'a=api; gh \$a -X PUT repos/o/r/pulls/5/merge'"
denied "api from a substitution inside a shell's -c" "sh -c 'gh \$(echo api) -X PUT repos/o/r/pulls/5/merge'"
denied 'ANSI-C quoting in a chain' "echo x && gh \$'api' -X PUT repos/o/r/pulls/5/merge"
denied 'ANSI-C quoting inside a word, alone' "gh ap\$'i' -X PUT repos/o/r/pulls/5/merge"
denied 'locale quoting in a chain' "echo x; gh \$\"api\" -X PUT repos/o/r/pulls/5/merge"
denied 'api from a variable in a chain' 'a=api; gh $a -X PUT repos/o/r/pulls/5/merge'
denied 'api from a substitution' 'gh $(echo api) -X PUT repos/o/r/pulls/5/merge'
denied 'api from a variable right after gh' "a=' api'; gh\$a -X PUT repos/o/r/pulls/5/merge"
denied 'api in ANSI-C hex escapes' "gh \$'\\x61pi' -X PUT repos/o/r/pulls/5/merge"
denied 'api in ANSI-C octal escapes' "gh \$'\\141pi' -X PUT repos/o/r/pulls/5/merge"
denied 'gh in ANSI-C hex escapes' "\$'\\x67h' api -X PUT repos/o/r/pulls/5/merge"
denied 'gh in ANSI-C unicode escapes, in a chain' "true && \$'\\u0067\\u0068' api -X PUT repos/o/r/pulls/5/merge"
# A quoted # isn't a comment: the plain command still reaches the parse.
denied "a quoted # before api split by a continuation" "FOO='a # b' gh a\\"$'\n'"pi -X PUT repos/o/r/pulls/5/merge"
denied "a quoted # before gh split by a continuation" "env NOTE='see #1' g\\"$'\n'"h api -X PUT repos/o/r/pulls/5/merge"
denied "cd to a dir with a #, then api split by a continuation" "cd '/w/a #1' && gh a\\"$'\n'"pi -X PUT repos/o/r/pulls/5/merge"
denied "a quoted # in a chain before gh split by a continuation" "echo 'see #1' && g\\"$'\n'"h api -X PUT repos/o/r/pulls/5/merge"
# The early pass must hold every line the parse or a reading catches.
denied "a \$ split from its quote by a continuation" "g\$\\"$'\n'"'h' api -X PUT repos/o/r/pulls/5/merge"
denied "gh then a variable inside a shell's -c, the \$ before a closing quote" "bash -c 'gh \$'a"
denied "gh then a variable inside a shell's -c, the \$ escaped in double quotes" "bash -c \"gh \\\$\"a"
denied "an ANSI-C quote built by escapes inside a shell's -c" "bash -c g\\\$\\'h\\'\\ api"
denied "an ANSI-C hex escape built by escapes inside a shell's -c" "bash -c \\\$\\'\\\\x67h\\'\\ api"
# An empty quoted command word is no command a guard can name.
passed "an empty quoted command word" "'' 'highlight-gh-api'"
denied "gh api after an empty quoted command word" "'' gh api -X PUT repos/o/r/pulls/5/merge"
denied 'gh api on a second line, after an empty one' $'\n'"gh api -X PUT repos/o/r/pulls/5/merge"
denied 'gh split by a line continuation' "g\\"$'\n'"h api -X PUT repos/o/r/pulls/5/merge"
# An ANSI-C numeric escape can spell any letter, and only a shell reads one
# right (its quoting, comments and escapes), so a line holding one counts as
# one that may run gh api.
denied "an inert \$' before gh in escapes" "echo '\$' && \$'\\x67h' api -X PUT repos/o/r/pulls/5/merge"
denied "an inert \$' in double quotes before api in escapes" "echo \"\$'\" && gh \$'\\x61pi' -X PUT repos/o/r/pulls/5/merge"
denied 'octal escapes past 377, which wrap' "gh \$'\\541pi' -X PUT repos/o/r/pulls/5/merge"
denied 'a NUL escape that ends its quote' "g\$'\\0'h api -X PUT repos/o/r/pulls/5/merge"
denied 'an ANSI-C numeric escape on a line with no gh or api in letters' "printf %s \$'\\x1b'"
# A backslash-newline ends a line after a comment or an escaped backslash.
denied 'gh api after a comment that ends in a backslash' "# a\\"$'\n'"gh api -X PUT repos/o/r/pulls/5/merge"
denied 'gh api after an escaped backslash at the end of a line' "echo a\\\\"$'\n'"gh api -X PUT repos/o/r/pulls/5/merge"
denied 'a comment ending a line, then gh split by a continuation' "# a\\"$'\n'"g\\"$'\n'"h api -X PUT repos/o/r/pulls/5/merge"
denied 'an escaped backslash ending a line, then api split by a continuation' "echo a\\\\"$'\n'"gh a\\"$'\n'"pi -X PUT repos/o/r/pulls/5/merge"
denied 'a control escape that ends its quote' "g\$'\\c@'h api -X PUT repos/o/r/pulls/5/merge"
denied "an ANSI-C quote's \$ and ' split by a continuation" "\$\\"$'\n'"'\\x67h' api -X PUT repos/o/r/pulls/5/merge"
# gh, then a variable, with no api anywhere on the line.
denied 'gh then a variable, no api in letters' 'gh $a -X PUT repos/o/r/pulls/5/merge'
denied "gh then a variable inside a shell's -c, no api in letters" "bash -c 'gh \$a -X PUT repos/o/r/pulls/5/merge'"
denied 'gh in capitals' 'GH api -X PUT repos/o/r/pulls/5/merge'
denied 'api in capitals' 'gh API -X PUT repos/o/r/pulls/5/merge'
denied 'gh in capitals, by a path' '/opt/homebrew/bin/Gh api user'
denied 'gh in capitals in a chain' 'true && GH api -X PUT repos/o/r/pulls/5/merge'
denied 'cd, then a gh api call it judges' 'cd /w && gh api -X PUT repos/o/r/pulls/5/merge'
denied 'cd, then two commands' 'cd /w && gh api user && gh api -X PUT repos/o/r/pulls/5/merge'
denied "cd, then gh api inside a shell's -c" "cd /w && bash -c 'gh api user'"
denied 'cd, then a gh api read (a gh api call is never compound)' 'cd /w && gh api user -q .login'
denied "a quoted && that isn't cd's" "cd 'a&&b' && gh api -X PUT repos/o/r/pulls/5/merge"
denied 'a field key in other letters (jq 1.6 counts bytes in index)' "gh api -X GET search/issues -F 'éé=@/w/x'"
denied 'an unclosed quote' "gh api 'user"
# jq's $ matches before a final newline, so every anchor is \A … \z; and a
# newline inside a word is no line to judge on its own.
denied 'an option that ends in a newline' "gh api user '--paginate"$'\n'"'"
denied 'a POST endpoint that ends in a newline' "gh api 'repos/o/r/issues/5/comments"$'\n'"' -f body=x"
denied 'a GraphQL field name that ends in a newline' "gh api graphql -f query='query{viewer{login}}' -f 'a"$'\n'"=x'"
denied 'a second query hidden behind a newline' "gh api graphql -f query='query{viewer{login}}' '-fquery=mutation(\$x:String=\"\"\""$'\n'"--paginate"$'\n'"\"\"\"){mergePullRequest(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
denied 'a $ in double quotes' 'gh api "repos/$OWNER/r/pulls/5"'

# --- No opinion -------------------------------------------------------------------
passed 'a git command' 'git -C /w status'
passed 'a git commit whose message names gh api' "git -C /w commit -m 'docs: the gh api guard'"
passed 'another gh subcommand' 'gh pr merge 5 -R o/r'
passed 'a gh pr view' 'gh pr view 5 -R o/r --json body -q .body'
passed 'a workflow script' "bash '/x/plugins/ticket-workflow/scripts/pr-wait.sh' ci 5 -R o/r --head abc"
passed "a chain that doesn't run gh api" 'cd /w/highlight-api && npm test'
passed "the skill's compound form, gh stack" 'cd /w && gh stack push'
passed "the skill's compound form, a search that names gh api" "cd /w && grep -rn 'gh api' plugins"
passed 'a chain that names gh but runs no api' 'cd /w; gh pr view 5 -R o/r'
passed 'a variable set before another gh subcommand' 'GH_PAGER=cat gh pr view 5 -R o/r'
passed 'a wrapper running another gh subcommand' 'timeout 60 gh pr checks 5 -R o/r'
passed "a shell's -c running another gh subcommand" "bash -c 'gh pr view 5 -R o/r'"
passed 'a pipe that names api in a word' 'cat /w/api.md | grep ghost'
passed "a git commit message that names gh api, given inline" "git -C /w commit -m 'gh api guard'"
passed 'a script of the workflow, run by bash' "bash /x/scripts/owner-review.sh request https://github.com/o/r/pull/5"
passed 'an empty command' ''
passed 'an ANSI-C quote that holds no gh api' "git -C /w commit -m \$'a\\nb'"
passed 'a long line with no gh api' "git -C /w commit -m '$(printf '%060000d' 0)'"
# A word that ends in gh (through, enough) isn't gh, continuation or not.
passed 'a continued line with through before a backquote' "printf '%s\\n' \\"$'\n'"  'Walked through the \`foo\` changes.' > /w/a/reply.md"
passed 'a continued line with through before api' "printf '%s\\n' \\"$'\n'"  'Walked through the api changes.' > /w/a/reply.md"
passed 'a continued pipe with through before a $' "grep -rn 'through' \\"$'\n'"  src/ | awk '{print \$1}'"

# --- The hook --------------------------------------------------------------------
# An Antigravity PreToolUse payload for a run_command with <command line>.
payload() { # payload <command line> [tool]
	jq -nc --arg c "$1" --arg tool "${2:-run_command}" '{
		conversationId: "6f1c2a9e-0b7d-4c55-9e1a-1d2f3a4b5c6d", workspacePaths: ["/w"],
		transcriptPath: "/nonexistent/t.jsonl", artifactDirectoryPath: "/w/a", modelName: "auto",
		lastUserInput: "Reply on the review thread with gh api, then resolve it", hookEventName: "PreToolUse",
		cwd: "/w", stepIdx: 3, toolCall: {id: "c1", name: $tool, args: {CommandLine: $c, WaitMsBeforeAsync: 5000}}}'
}
# Runs the hook from the plugin folder, as agy does, with <turn> as
# PR_NOTIFIER_AGY_TURN ("" leaves it unset), and prints its output; its exit
# status goes to $tmp/status.
run_hook() { # run_hook <turn> <payload> [PATH]
	printf '%s' "$2" | (
		cd "$plugin" || exit 1
		unset PR_NOTIFIER_AGY_TURN
		[ -z "$1" ] || export PR_NOTIFIER_AGY_TURN="$1"
		[ -z "${3:-}" ] || PATH=$3
		bash ./hooks/gh-api-guard.sh PreToolUse
	)
	echo $? >"$tmp/status"
}
decision() { # decision <output>: allow for no output
	if [ -z "$1" ]; then echo allow; else printf '%s' "$1" | jq -r '.decision // "BAD"'; fi
}
merge='gh api -X PUT repos/o/r/pulls/5/merge'

out=$(run_hook h1 "$(payload "$merge")")
record deny 'hook: a merge in a runner turn is denied' "$(decision "$out")"
record 0 'hook: exits 0 on a deny' "$(cat "$tmp/status")"
record 1 'hook: one JSON object' "$(printf '%s\n' "$out" | grep -c .)"
record yes 'hook: the reason says why and what passes' \
	"$(printf '%s' "$out" | jq -r '.reason' | grep -q 'it is a REST PUT' && printf '%s' "$out" | jq -r '.reason' | grep -q 'thread reply or resolve' && echo yes)"
record yes "hook: a merge's reason says not to retry it, since it is none of the forms" \
	"$(printf '%s' "$out" | jq -r '.reason' | grep -q "Otherwise don't retry it in another form" && echo yes)"
out=$(run_hook h1 "$(payload 'cd /w && gh api repos/o/r/pulls/5/reviews')")
record deny 'hook: a gh api read behind cd is denied' "$(decision "$out")"
record yes 'hook: its reason says how to run it, and that the guide lets it' \
	"$(printf '%s' "$out" | jq -r '.reason' | grep -q 'run it alone, starting gh api' &&
		printf '%s' "$out" | jq -r '.reason' | grep -q 'If it was one of those forms written another way' && echo yes)"
out=$(run_hook h1 "$(payload 'gh api repos/o/r/pulls/5/reviews --paginate --slurp | jq length')")
record deny 'hook: a gh api read piped into jq is denied' "$(decision "$out")"
record yes "hook: a piped read's reason names no form, and the guide still lets it run as one" \
	"$(printf '%s' "$out" | jq -r '.reason' | grep -q 'it may run gh api' &&
		printf '%s' "$out" | jq -r '.reason' | grep -q 'run it again as one plain command in that form' && echo yes)"
record allow 'hook: a REST GET in a runner turn' "$(decision "$(run_hook h1 "$(payload 'gh api user -q .login')")")"
record allow 'hook: the thread resolve in a runner turn' \
	"$(decision "$(run_hook h1 "$(payload "gh api graphql -f threadId=PRRT_x -f query='$resolve_q'")")")"
record allow 'hook: a git command in a runner turn' "$(decision "$(run_hook h1 "$(payload 'git -C /w status')")")"
out=$(run_hook "" "$(payload "$merge")")
record allow 'hook: outside a runner turn, no opinion (the runner grants gh api only in one)' "$(decision "$out")"
record 0 'hook: exits 0 outside a turn' "$(cat "$tmp/status")"
# As in a local review's agy run (local-review.sh, the comment above its
# agy_plugin_check), which has no turn: bash and cat alone on PATH, no jq.
bashcat="$tmp/bashcat"
mkdir -p "$bashcat"
for tool in bash cat; do ln -s "$(command -v "$tool")" "$bashcat/$tool"; done
record '' 'hook: outside a turn, with bash and cat alone, it prints nothing' "$(run_hook "" "$(payload "$merge")" "$bashcat")"
record 0 'hook: and exits 0' "$(cat "$tmp/status")"
record allow 'hook: another tool, whose text names gh api' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"write_to_file","args":{"TargetFile":"/w/x.md","CodeContent":"gh api -X PUT repos/o/r/pulls/5/merge"}}}')")"
record deny 'hook: a renamed tool that carries a command line (an agy that renamed run_command)' \
	"$(decision "$(run_hook h1 "$(payload "$merge" RunCommand)")")"
record deny 'hook: a tool with no name that carries a command line' \
	"$(decision "$(run_hook h1 '{"toolCall":{"args":{"CommandLine":"gh api -X PUT repos/o/r/pulls/5/merge"}}}')")"
record allow 'hook: a payload with no command line and no api in it' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"run_command","args":{"command":"ls"}}}')")"
record deny 'hook: a payload whose command line is under another name, saying api (an agy that renamed it)' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"run_command","args":{"commandLine":"gh api -X PUT repos/o/r/pulls/5/merge"}}}')")"
record deny 'hook: a command line that is not text' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"run_command","args":{"CommandLine":["gh","api","-X","PUT","x"]}}}')")"
record deny 'hook: a payload whose tool call is under another name, saying api (an agy that renamed it)' \
	"$(decision "$(run_hook h1 '{"tool_call":{"name":"run_command","args":{"CommandLine":"gh api -X PUT repos/o/r/pulls/5/merge"}}}')")"
record allow 'hook: a payload whose tool call is under another name, with no api in it' \
	"$(decision "$(run_hook h1 '{"tool_call":{"name":"run_command","args":{"CommandLine":"ls"}}}')")"
record allow 'hook: a renamed tool call, a prompt that says api before a command line that does not' \
	"$(decision "$(run_hook h1 '{"prompt":"read the api docs","tool_call":{"name":"run_command","args":{"CommandLine":"ls"}}}')")"
record deny 'hook: a tool call that is not an object, saying api' \
	"$(decision "$(run_hook h1 '{"toolCall":"gh api -X PUT repos/o/r/pulls/5/merge"}')")"

record allow 'hook: an empty quoted command word gets no opinion' \
	"$(decision "$(run_hook h1 "$(payload "'' 'highlight-gh-api'")")")"
# Without jq the hook can't read the payload, so it denies any payload that
# says api, and lets the rest by.
nojq="$tmp/nojq"
mkdir -p "$nojq"
for tool in bash cat; do ln -s "$(command -v "$tool")" "$nojq/$tool"; done
record deny 'hook: no jq, a payload that says api is denied' "$(decision "$(run_hook h1 "$(payload "$merge")" "$nojq")")"
record 0 'hook: no jq, still exits 0' "$(cat "$tmp/status")"
record allow 'hook: no jq, a payload with no api in it passes' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}}}' "$nojq")")"
record allow 'hook: no jq, a prompt that says api, before a command line that does not' \
	"$(decision "$(run_hook h1 "$(payload 'git -C /w status')" "$nojq")")"
record deny 'hook: no jq, API in capitals' \
	"$(decision "$(run_hook h1 '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh API x"}}}' "$nojq")")"
# A payload jq can't parse is the same.
record deny 'hook: an unparseable payload that says api is denied' "$(decision "$(run_hook h1 '{"toolCall": gh api')")"

# --- The Antigravity form ------------------------------------------------------------
# The runner grants command(gh api) only when the installed hooks.json has a
# gh-api-guard object that isn't disabled and has PreToolUse handlers (its
# gh_guard); this is the group it means.
agy_hooks="$plugin/hooks.json"
record '"bash ./hooks/gh-api-guard.sh PreToolUse"' 'form: the gh-api-guard group runs the guard on PreToolUse' \
	"$(jq -c '.["gh-api-guard"].PreToolUse[0].hooks[0].command' "$agy_hooks")"
record '"run_command"' 'form: on run_command' "$(jq -c '.["gh-api-guard"].PreToolUse[0].matcher' "$agy_hooks")"
record true "form: the group passes the runner's gh_guard test" \
	"$(jq '.["gh-api-guard"] | type == "object" and .enabled != false and ((.PreToolUse // null) | type == "array" and length > 0)' "$agy_hooks")"
record '["PreToolUse"]' 'form: the group registers PreToolUse alone' "$(jq -c '.["gh-api-guard"] | keys' "$agy_hooks")"

# --- The commands the docs show a foreign child ------------------------------------
# The foreign-implementer skill's gh api commands are written for this guard,
# and its review-thread read is the default profile's, run as written: each
# must pass, as its fenced block shows it, with the placeholders filled in.
skill="$plugin/skills/foreign-implementer/SKILL.md"
profile="$plugin/skills/ticket-workflow/profiles/default.md"
fill() { sed -e 's/<owner>/o/g; s/<repo>/r/g; s/<pr>/5/g; s/<thread_id>/PRRT_kwDOabc/g; s|<path>|/w/a/reply.md|g; s/OWNER/o/g; s/REPO/r/g'; }
for marker in addPullRequestReviewThreadReply resolveReviewThread copilot-pull-request-reviewer; do
	cmd=$(extract_block "$skill" "$marker" | fill)
	record allow/0 "docs: the foreign-implementer skill's $marker command passes" "$(verdict "$cmd")"
done
cmd=$(extract_block "$profile" 'reviewThreads(first' | fill)
record allow/0 "docs: the profile's review-thread read passes as written" "$(verdict "$cmd")"

finish
