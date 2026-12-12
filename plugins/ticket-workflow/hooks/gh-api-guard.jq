# gh-api-guard.jq — the classifier behind hooks/gh-api-guard.sh (#447). It
# judges one run_command call of a pr-notifier runner turn on Antigravity, and
# only a gh api call: anything else gets no opinion. The rule is deny
# everything else, not deny what is known to be bad, since a merge has many
# API spellings. A gh api call passes only as one plain command in one of
# these forms:
#
#   - a REST GET, of any endpoint;
#   - a REST POST to repos/<owner>/<repo>/issues/<n>/labels, /assignees or
#     /comments;
#   - a GraphQL query with no mutation in it, its query given inline;
#   - one of the review loop's two mutations, written as the templates below:
#     a reply on a review thread, and a thread's resolve.
#
# Denied: every other method or endpoint; a query, or any other field but a
# comment's or a reply's body, read from a file (-F key=@<path>), and a whole
# request body (--input); a header, a host or an option this doesn't know; a
# compound command that names gh api (see compound_verdict); gh api run
# through another command, by a path, or inside another command's argument
# (bash -c '…'); a line it can't read that holds an ANSI-C quote with a
# numeric or control escape; and anything it can't parse. A command it
# judges is parsed as a shell would parse it, and only a command it can
# parse completely is judged at all: any shell syntax beyond words, quotes
# and backslashes (a pipe, a redirect, a substitution, a glob, a variable)
# makes it a command this can't read.
#
# A body from a file adds no reach: the runner's allow list already posts a
# comment from any file the turn can read (gh pr comment --body-file), and
# the foreign-implementer skill writes every body to a file. The guard stops
# a child's mistakes, not a hostile child, as the runner's rules do (its
# README: command(git) runs any command through an alias), and it sees only
# the command line: the gh api calls inside a script the turn may run (the
# workflow's own, by their rules) aren't its to judge.
#
# What it must judge is a command, alone or as one part of a chain, whose
# words read as gh api once the shell takes its quoting out. agy's
# command(gh api) rule reads less than the shell: an ask rule on touch met
# none of $'\x74ouch', $'touch' or 't'ouch (#447's probe, agy 1.5.20), so it
# decodes no ANSI-C quote and doesn't join a word quoted in parts, though a
# path quoted whole met an unquoted deny rule (the runner's README, *What a
# rule matches*). A gh api with a word quoted in parts or an ANSI-C quote
# ('g'h api, $'gh' api, $'\x67h' api) meets no rule of the runner's, so it
# goes to agy's reviewers, which have approved calls past a hook's ask
# (#459), and the shell would then run it. So this reads plain quotes and
# backslashes as the shell does and judges the call, denying before the
# reviewers are asked anything it doesn't pass, however it is quoted. A line
# it can't read (an ANSI-C quote among them) it denies when it may run gh
# api, and one holding an ANSI-C quote with a numeric or control escape,
# which can spell or drop any letter, counts as one that may. It doesn't decode escapes, since only a
# shell's own read of the line (its quoting, comments and escapes) gets them
# right, and no skill command uses ANSI-C quoting. gh api reached only when
# the shell runs the line (a variable's value, eval, xargs, a shell's -c or
# another wrapper) isn't gh api to that rule: no rule of the runner's grants
# such a command, so it goes to agy's reviewers like any other the allow
# list doesn't cover. The guard denies the plainer of those too (bash -c
# 'gh api …', gh then a variable), as mistakes a child might make, but it
# doesn't try to catch every spelling.
#
# So a plain command is judged exactly, and a line this can't read gets the
# heuristic may_run_gh_api states, no more: it reads the line's letters
# without the shell's own quoting, comments and escapes. A line built to
# defeat that reading is a hostile child's, which, as above, this doesn't
# claim to stop.
#
# Two modes, by --arg mode:
#   hook      input: Antigravity's PreToolUse payload. Output: the deny
#             object, or nothing for no opinion.
#   classify  input: the command line, as a raw string (jq -Rs). Output: one
#             line, "<verdict>\t<why>", verdict allow, deny or pass (no
#             opinion). For the tests.
#
# Written for jq 1.6 and later. No parameter is named after a builtin this
# file calls (AGENTS.md, jq).

# The review loop's two mutations, as the default profile's REVIEW_BOT writes
# them. A mutation passes only when its query is one of these, compared after
# gql_norm, with these fields and no other.
def reply_template:
	"mutation($threadId:ID!,$body:String!){ addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$threadId, body:$body}){ comment{ id } } }";
def resolve_template:
	"mutation($threadId:ID!){ resolveReviewThread(input:{threadId:$threadId}){ thread{ isResolved } } }";

# A GraphQL document with its insignificant whitespace taken out: commas are
# whitespace to GraphQL, a run of it is one space, and none sits next to a
# punctuator. Two names stay apart, so a split name never matches.
def gql_norm:
	gsub("[\\s,]+"; " ")
	| gsub(" ?(?<p>[{}()\\[\\]:!$=@|&.]) ?"; "\(.p)")
	| sub("^ "; "") | sub(" $"; "");

# The words of one plain command, as a POSIX shell (bash, zsh) would split
# them: {words: [...]}, or {err: <why>} for anything else. Outside quotes only
# letters, digits and _ . / : @ % + , = - are words; a space or a tab ends
# one; a backslash keeps the next character, and drops a newline. In single
# quotes everything is kept. In double quotes a $ or a backquote is an error,
# and a backslash keeps a $, backquote, double quote or backslash after it.
# A newline outside quotes may only end the command. Anything else outside
# quotes (; & | < > ( ) $ ` * ? [ ] { } ~ # ! ^ and the rest) is shell syntax
# this doesn't read, as is a word starting with = (zsh expands it).
def shell_words:
	reduce (explode[]) as $c (
		{w: [], cur: null, st: "n", esc: false, nl: false, err: null};
		if .err != null then .
		elif .st == "s" then
			if $c == 39 then .st = "n" else .cur += [$c] end
		elif .st == "d" then
			if .esc then
				.esc = false
				| if $c == 10 then .
				  elif $c == 36 or $c == 96 or $c == 34 or $c == 92 then .cur += [$c]
				  else .cur += [92, $c] end
			elif $c == 92 then .esc = true
			elif $c == 34 then .st = "n"
			elif $c == 36 or $c == 96 then .err = "a $ or a backquote inside double quotes"
			else .cur += [$c] end
		elif .esc then
			.esc = false
			| if $c == 10 then . else .cur = ((.cur // []) + [$c]) end
		elif $c == 32 or $c == 9 or $c == 10 then
			(if .cur != null then (.w += [.cur]) | .cur = null else . end)
			| if $c == 10 then .nl = true else . end
		elif .nl then .err = "a second line"
		elif $c == 92 then .esc = true
		elif $c == 39 then .st = "s" | .cur = (.cur // [])
		elif $c == 34 then .st = "d" | .cur = (.cur // [])
		elif $c == 61 and .cur == null then .err = "a word starting with an unquoted ="
		elif ($c >= 48 and $c <= 57) or ($c >= 65 and $c <= 90) or ($c >= 97 and $c <= 122)
			or any(95, 46, 47, 58, 64, 37, 43, 44, 61, 45; . == $c) then .cur = ((.cur // []) + [$c])
		else .err = "an unquoted \([$c] | implode | tojson)" end)
	| if .err != null then {err}
	  elif .st != "n" then {err: "an unclosed quote"}
	  elif .esc then {err: "a trailing backslash"}
	  else {words: ((.w + (if .cur != null then [.cur] else [] end)) | map(implode))} end;

# gh api's arguments, read as gh's flag parser (pflag) reads them: a flag
# that takes a value takes the next word whatever it is, or its --flag=value
# form's. {methods, fields, pos, err}: fields as {key, value, file}, file
# true for a typed -F value that gh reads from a file or stdin (@<path>,
# @-); help true for -h or --help, which gh (cobra) answers before it reads
# the endpoint or sends anything. Every option this doesn't list is an error,
# and so is a short option with its value attached (-XPUT, -X=PUT).
def api_parse:
	. as $av
	| def field($spec; $typed):
		# Split at the first =, by a regex: jq 1.6's index counts bytes
		# where a slice counts characters.
		($spec | capture("\\A(?<key>[^=]*)=(?<value>[\\s\\S]*)\\z") // null)
		| if . == null then null
		  else .file = ($typed and (.value | startswith("@"))) | .typed = $typed end;
	  def step($i; $s):
		if $s.err != null or $i >= ($av | length) then $s
		else $av[$i] as $x
		| $av[$i + 1] as $nx
		| if $x == "-X" or $x == "--method" then
			if $nx == null then $s | .err = "\($x) with no method"
			else step($i + 2; $s | .methods += [$nx]) end
		  elif ($x | startswith("--method=")) then step($i + 1; $s | .methods += [$x[9:]])
		  elif $x == "-f" or $x == "--raw-field" or $x == "-F" or $x == "--field" then
			if $nx == null then $s | .err = "\($x) with no field"
			else field($nx; $x == "-F" or $x == "--field") as $fd
			| if $fd == null then $s | .err = "a field with no = (\($nx | tojson))"
			  else step($i + 2; $s | .fields += [$fd]) end end
		  elif ($x | startswith("--raw-field=")) or ($x | startswith("--field=")) then
			field($x | sub("\\A--(raw-)?field="; ""); ($x | startswith("--field="))) as $fd
			| if $fd == null then $s | .err = "a field with no = (\($x | tojson))"
			  else step($i + 1; $s | .fields += [$fd]) end
		  elif any("-q", "--jq", "-t", "--template", "--cache"; . == $x) then
			if $nx == null then $s | .err = "\($x) with no value" else step($i + 2; $s) end
		  elif ($x | test("\\A--(jq|template|cache)=")) then step($i + 1; $s)
		  elif $x == "-h" or $x == "--help" then step($i + 1; $s | .help = true)
		  elif ($x | test("\\A--(paginate|slurp|silent|include)(=(true|false))?\\z")) or $x == "-i" then
			step($i + 1; $s)
		  elif ($x | startswith("-")) then $s | .err = "the option \($x | tojson)"
		  else step($i + 1; $s | .pos += [$x]) end
		end;
	  step(0; {methods: [], fields: [], pos: [], help: false, err: null});

def verdict($v; $why): {verdict: $v, why: $why};

# The REST POSTs a foreign child may make: an issue's (or a PR's, which is an
# issue to this API) labels, assignees and comments.
def post_target:
	capture("\\A/*repos/(?<o>[^/]+)/(?<r>[^/]+)/issues/(?<n>[0-9]+)/(?<t>labels|assignees|comments)\\z")
	| select(all(.o, .r; test("\\A([A-Za-z0-9._-]+|\\{owner\\}|\\{repo\\})\\z") and . != "." and . != ".."))
	| .t;

# A judged gh api call: the words after `gh api`.
def judge_api:
	api_parse as $p
	| if $p.err != null then verdict("deny"; "it has \($p.err)")
	  elif $p.help then verdict("allow"; "gh api's help, which sends nothing")
	  elif ($p.pos | length) != 1 then verdict("deny"; "it names \($p.pos | length) endpoints, not one")
	  elif ($p.methods | length) > 1 then verdict("deny"; "it gives more than one method")
	  else $p.pos[0] as $ep
	  | ($p.fields | map(.key)) as $ks
	  | ($p.methods[0] // (if ($p.fields | length) > 0 then "POST" else "GET" end) | ascii_upcase) as $m
	  | ($ep | sub("\\A/+"; "") | ascii_downcase) as $lc
	  | if ($ep | test("://")) then verdict("deny"; "its endpoint is a URL")
	    elif ($lc | test("\\Agraphql([/?#]|\\z)")) then
		if $ep != "graphql" then verdict("deny"; "it reaches GraphQL as \($ep | tojson), not as graphql")
		elif $m != "POST" then verdict("deny"; "it sends GraphQL by \($m)")
		# A REST call may repeat a field (-f 'labels[]=a' -f 'labels[]=b'
		# is how gh api sends a list); a GraphQL call may not, since the
		# last query field would be the one gh sends.
		elif ($ks | length) != ($ks | unique | length) then verdict("deny"; "it gives a GraphQL field twice")
		elif any($ks[]; test("\\A[A-Za-z_][A-Za-z0-9_]*\\z") | not) then verdict("deny"; "a GraphQL field name isn't a plain name")
		else ($p.fields | map(select(.key == "query"))) as $q
		| if ($q | length) != 1 then verdict("deny"; "it has no query field")
		  elif $q[0].typed then verdict("deny"; "its query is a -F field: give it as -f query='…'")
		  else $q[0].value as $text
		  | if ($text | ascii_downcase | test("mutation|subscription") | not) then
			if any($p.fields[]; .file) then verdict("deny"; "it reads a field from a file")
			else verdict("allow"; "a GraphQL query") end
		    elif ($text | gql_norm) == (reply_template | gql_norm) then
			if ($ks | sort) != ["body", "query", "threadId"] then verdict("deny"; "the thread reply takes exactly the fields query, threadId and body")
			elif any($p.fields[]; .file and .key != "body") then verdict("deny"; "it reads a field other than body from a file")
			else verdict("allow"; "the review loop's thread reply") end
		    elif ($text | gql_norm) == (resolve_template | gql_norm) then
			if ($ks | sort) != ["query", "threadId"] then verdict("deny"; "the thread resolve takes exactly the fields query and threadId")
			elif any($p.fields[]; .file) then verdict("deny"; "it reads a field from a file")
			else verdict("allow"; "the review loop's thread resolve") end
		    else verdict("deny"; "it is a GraphQL mutation other than the review loop's thread reply and resolve") end
		  end
		end
	    elif $m == "GET" then
		if any($p.fields[]; .file) then verdict("deny"; "it reads a field from a file")
		else verdict("allow"; "a REST GET") end
	    elif $m != "POST" then verdict("deny"; "it is a REST \($m)")
	    else ($ep | post_target // null) as $t
	    | if $t == null then verdict("deny"; "it is a REST POST to \($ep | tojson)")
	      elif any($p.fields[]; .file and ($t != "comments" or .key != "body")) then verdict("deny"; "it reads a field other than a comment's body from a file")
	      else verdict("allow"; "a REST POST to an issue's \($t)") end
	    end
	  end;

# Whether a word runs gh: gh itself, or a path to it, in any letters, since
# macOS's disk finds GH as gh.
def is_gh: ascii_downcase | . == "gh" or endswith("/gh");

# Text with its quoting taken out, lower-cased: the $ that opens an ANSI-C
# or locale quote ($'…', $"…"), every quote mark and every backslash. To a
# shell, g''h, $'gh' and G\H are all letters.
def dequoted: gsub("\\$(?=['\"])"; "") | gsub("[\"'\\\\]"; "") | ascii_downcase;

# Shell text with its line continuations joined as a shell joins them: a
# backslash-newline after an odd run of backslashes, on a line with no
# comment, joins the next line (g\⏎h is gh). After an even run (an escaped
# backslash) or in a comment (# a\), it ends its line. A # counts as a
# comment's start at a line's start or after a space, quoted or not, which
# errs toward ending a line.
def continued:
	(split("\n") | if length == 0 then [""] else . end)
	| reduce .[1:][] as $next (.[0];
		(split("\n") | last // "") as $cur
		| if ($cur | test("(\\A|[^\\\\])(\\\\\\\\)*\\\\\\z")) and ($cur | test("(\\A|\\s)#") | not) then .[:-1] + $next
		  else . + "\n" + $next end);

# The ways to read shell text's letters without knowing its quoting: with
# its continuations joined as continued joins them; with every
# backslash-newline joined, since continued's # may be a quoted one; and
# with every backslash-newline kept as a line's end. Each is dequoted.
# Joining never makes a word boundary, so none reads a gh that isn't one.
def readings: [continued, gsub("\\\\\n"; ""), .] | map(dequoted);

# Whether shell text holds an ANSI-C quote ($'…', a line continuation
# joined) with a numeric or control escape (\x, \u, \U, octal or \c), which
# can spell or drop any letter, gh and api included, in ways only a shell's
# own read of the line gets right. This doesn't decode them: a line holding
# one counts as one that may run gh api.
def numeric_escape: gsub("\\\\\n"; "") | test("\\$'") and test("\\\\([xuUc]|[0-7])");

# Whether shell text this can't read word by word may run gh api: an ANSI-C
# numeric or control escape, or gh as a word (alone or at the end of a
# path), in some reading, followed anywhere by api, a $ or a backquote,
# since a variable or a substitution can hold api. A word that merely holds
# the letters (highlight-api, through) isn't gh. Taking every quote out can
# run two words together, which errs toward a deny.
def may_run_gh_api:
	numeric_escape
	or any(readings[]; test("(^|[^a-z0-9_.+-])gh(?![a-z0-9_.+-])[\\s\\S]*(api|[$`])"));

# A command line this can't read as one plain command (shell_words' $why):
# a chain, a pipe, a second line, a substitution, a redirect. agy checks
# each command of a chain against its rules on its own (#447's probe: in
# `echo … && touch …`, the touch part met its ask rule), so a chain whose
# commands each start gh api could pass agy's check under command(gh api).
# So one that may run gh api (may_run_gh_api) is denied. Anything else is
# no business of this guard (cd <worktree> && gh stack …, say): its commands
# go to agy's rules and reviewers as before.
def compound_verdict($why):
	if may_run_gh_api then
		verdict("deny"; "it isn't one plain command (\($why)), and it may run gh api (gh, then api, a variable or a substitution, or an ANSI-C numeric or control escape)")
	else verdict("pass"; "not a gh api call") end;

# Commands that run another command from their arguments: a shell's -c, and
# the wrappers that run the rest of their words. A plain gh api call through
# one of them is caught by its words (gh, then api); classify_words catches
# one that a word carries as shell text (bash -c 'gh api …', or 'gh $a …').
def runs_commands:
	(split("/") | last // "" | ascii_downcase) as $cmd
	| any("sh", "bash", "zsh", "dash", "ksh", "fish", "eval", "exec", "command", "builtin", "env",
		"nice", "nohup", "time", "timeout", "xargs", "sudo", "doas", "su", "script"; . == $cmd);

# One plain command's words. A word that sets a variable for the command
# (GH_HOST=…) is no command itself, so the wrapper check starts after any
# such words; gh api after one is denied by the second check, since the
# variable can change where the call goes.
def classify_words($w):
	([$w | to_entries[] | select(.value | test("\\A[A-Za-z_][A-Za-z0-9_]*=") | not) | .key] | first // ($w | length)) as $c
	| if ($w | length) >= 2 and $w[0] == "gh" and $w[1] == "api" then $w[2:] | judge_api
	elif any(range(0; ($w | length) - 1); . as $i | ($w[$i] | is_gh) and ($w[$i + 1] | ascii_downcase) == "api") then
		verdict("deny"; "it runs gh api through another command, by a path, in other letters or after a variable: run it as the command itself, starting gh api")
	elif ($w | length) >= $c + 2 and ($w[$c] | runs_commands) and any($w[$c + 1:][]; may_run_gh_api) then
		verdict("deny"; "it may run gh api inside another command's argument (gh, then api, a variable or a substitution, or an ANSI-C numeric or control escape): run it as the command itself, starting gh api")
	else verdict("pass"; "not a gh api call") end;

# Whether a line could be any of the gh api calls the parse or a reading
# catches, read cheaply enough to skip both on a long line that can't. The
# parse and every reading only take characters out of a line: quotes,
# backslashes, newlines and a $ before a quote. So its letters with all of
# those taken out ($ wherever it is) hold, as one run, every run of letters
# any of them holds: a gh and an api the parse or a reading sees are in it
# too. They catch gh with no api only beside a $ or a backquote, which they
# never add. An ANSI-C escape can spell either word, but only in a $'…'
# quote, which needs a $ and a backslash, so a line holding both always
# goes on to the parse.
def can_be_gh_api:
	(ascii_downcase | gsub("[$'\"\\\\\n]"; "")) as $letters
	| ($letters | contains("gh")) and (($letters | contains("api")) or test("[$`]"))
	  or (test("[$]") and test("\\\\"));

# A command line. One that isn't one plain command may still be the one
# compound form the foreign-implementer skill allows, cd <dir> && <command>:
# up to its first && it must read as the two words cd <dir>, and after it as
# one plain command, which is judged as one, except that a gh api call is
# never compound: it names its repo in its path, so it never needs the cd.
# Anything else goes to compound_verdict. A line that can_be_gh_api clears
# gets no opinion before the parse, which costs more on a long line.
def classify:
	. as $line
	| if ($line | can_be_gh_api | not) then verdict("pass"; "not a gh api call")
	  else shell_words as $sw
	| if $sw.err == null then classify_words($sw.words)
	  else ($line | capture("\\A(?<left>[^&]*)&&(?<right>[\\s\\S]*)\\z") // null) as $cd
	  | (if $cd == null then null else [($cd.left | shell_words | .words), ($cd.right | shell_words | .words)] end) as $p
	  | if $p != null and ($p[0] | length) == 2 and $p[0][0] == "cd" and ($p[1] | length) > 0 then
		if ($p[1] | length) >= 2 and $p[1][0] == "gh" and $p[1][1] == "api" then
			verdict("deny"; "a gh api call is never compound, cd <dir> && included: run it alone, starting gh api, with its repo in its path")
		else classify_words($p[1]) end
	    else $line | compound_verdict($sw.err) end
	  end
	  end;

def guide:
	"In a pr-notifier runner turn, gh api runs only as one plain command"
	+ " (values in single quotes; no pipe, redirect, heredoc, variable or $(…)) in one of these forms:"
	+ " a REST GET of any endpoint;"
	+ " a POST to repos/<owner>/<repo>/issues/<n>/labels, /assignees or /comments;"
	+ " a GraphQL query with no mutation, its text inline as -f query='…';"
	+ " or the review loop's thread reply or resolve, exactly as the foreign-implementer skill writes them"
	+ " (the reply's body may come from a file, -F body=@<path>)."
	+ " A denied call is only that call. If it was one of those forms written another way"
	+ " (in a chain or a pipe, say), run it again as one plain command in that form,"
	+ " as the reason above says where it says how."
	+ " Otherwise don't retry it in another form: what it was for is the owner's,"
	+ " or a Claude Code session's, to do, so say so in your hand-back.";

if $mode == "classify" then
	classify | "\(.verdict)\t\(.why)"
else
	if (.toolCall | type) != "object" then
		# No tool call where the guard reads one (an agy that renamed
		# toolCall, say): the hook's matcher sent only run_command here, so
		# fail closed on a payload that says api from its command line on,
		# as the hook does without jq.
		if tostring | (if contains("\"CommandLine\"") then sub("\\A[\\s\\S]*?\"CommandLine\""; "") else . end)
			| ascii_downcase | test("api") then
			{decision: "deny", reason: "gh-api-guard (ticket-workflow, #447): this call has no tool call where the guard reads one (toolCall), so a gh api call in it can't be checked."}
		else empty end
	else .toolCall as $t
	| ($t.args | if type == "object" then .CommandLine else null end) as $cmd
	# A call that carries a command line is judged whatever its tool's name,
	# so a renamed run_command can't pass unread; another tool carries none.
	| if ($t.name // "") != "run_command" and $cmd == null then empty
	  else
	    if $cmd == null then
		# No command line where the guard reads one (an agy that renamed
		# the field, say): fail closed on a call that says api anywhere,
		# as the hook does without jq.
		if $t | tostring | ascii_downcase | test("api") then
			{decision: "deny", reason: "gh-api-guard (ticket-workflow, #447): this call has no command line where the guard reads one (toolCall.args.CommandLine), so a gh api call in it can't be checked."}
		else empty end
	    elif ($cmd | type) != "string" then
		{decision: "deny", reason: "gh-api-guard (ticket-workflow, #447): this call's command line isn't text, so it can't be checked."}
	    else $cmd | classify
	    | select(.verdict == "deny")
	    | {decision: "deny", reason: "gh-api-guard (ticket-workflow, #447) denied this gh api call: \(.why). \(guide)"}
	    end
	  end
	end
end
