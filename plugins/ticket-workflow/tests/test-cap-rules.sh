#!/usr/bin/env bash
# Tests for the review-round cap's prose rules that several ticket-workflow
# docs carry at once (#359), so a restack or a later edit can't leave one file
# on an old rule. They check the docs' text, not a script: the spawner's
# convergence test is a judgment call made in prose.
#
# - the profile's SPAWN_CAP payload ends with its Budget: line and carries
#   each sentence a child needs to accept what its charter lets it do, the
#   held-findings sentence included (the launch feeds it through a quoted
#   heredoc since #409, so its characters no longer matter: test-text-value.sh
#   checks the launches);
# - FINISH Step 1's held-findings check is the one definition of what a grant
#   covers at the cap (its floor, home and record), each doc that lands a
#   capped PR or relays a clearance points to it, and none keeps the old stop
#   on any held finding;
# - REVIEW_BOT's *A spawner's call* is the one definition of when a spawner
#   raises, with its convergence test, ceiling, three-way choice and
#   too-fiddly trigger, and the charters, EPIC Step 6 and messaging.md point
#   to it.
#
#   bash plugins/ticket-workflow/tests/test-cap-rules.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
skill="$here/../skills/ticket-workflow"
. "$here/lib.sh"

profile="$skill/profiles/default.md"
finish_md="$skill/phases/finish.md"
epic_md="$skill/phases/epic.md"

# Prints 1 when <file> has a line holding the fixed string <text>, else 0.
has() { # has <file> <text>
	if grep -qF -- "$2" "$1"; then echo 1; else echo 0; fi
}

# Print yes when <string> starts (or ends) with the fixed <text>, else no. A
# case statement inside $(...) is a syntax error in macOS's bash 3.2, so these
# keep it in a function body.
starts_with() { # starts_with <string> <text>
	case "$1" in "$2"*) echo yes ;; *) echo no ;; esac
}
ends_with() { # ends_with <string> <text>
	case "$1" in *"$2") echo yes ;; *) echo no ;; esac
}

# --- SPAWN_CAP's payload ---------------------------------------------------

# The payload is the quoted text of the op's first bullet, from `briefing: "`
# through its trailing Budget: line. Join its wrapped lines first.
payload=$(awk '/^## SPAWN_CAP/ { on = 1; next } on { print } on && /Budget: rounds=[0-9]+"/ { exit }' "$profile" |
	tr '\n' ' ' | sed -E -e 's/ +/ /g' -e 's/^.*briefing: "//' -e 's/(Budget: rounds=[0-9]+)".*$/\1/')
record yes "SPAWN_CAP payload found" "$(starts_with "$payload" 'Implement and test, then stop')"
record yes "SPAWN_CAP payload ends with its Budget: line" "$(ends_with "$payload" 'Budget: rounds=5')"
for sentence in \
	'So does a finish clearance for your own PR from your Notify spawner' \
	"so does the owner's own approving review of your PR's current head" \
	'Findings you held at your review-round cap block your merge until each' \
	'Do not arm a periodic PR check-in' \
	"wait on CI and on a review bot's requested review of your head" \
	'parked on the pr-notifier where it holds the wait, else in-turn, as START Step 8 says' \
	'a parked turn is no hand-back' \
	"never the owner's review request, which your hand-back makes so the PR waits on them" \
	'a cap there above your round count is a raise, whoever wrote it' \
	'Act too on a cap call your spawner sends about your own PR' \
	'while a stop call on your PR still stands, no raise resumes you' \
	'Land what the owner asks for on your PR'; do
	record 1 "SPAWN_CAP payload carries: $sentence" \
		"$(printf '%s\n' "$payload" | grep -cF -- "$sentence")"
done
record 1 "SPAWN_CAP's notes explain the held-findings sentence" "$(has "$profile" '- The **held-findings sentence** puts')"
record 1 "SPAWN_CAP's notes explain the cap-call sentence" "$(has "$profile" '- The **cap-call sentence** does')"
record 1 "an override of SPAWN_CAP is told to carry the payload's sentences" \
	"$(has "$profile" "An override of \`SPAWN_CAP\` also carries the payload's sentences")"

# --- FINISH Step 1's held-findings check -------------------------------------

record 1 "FINISH Step 1's heading names the held-findings check" \
	"$(grep -c '^## Step 1 — Pre-merge gate (.* + held findings)$' "$finish_md")"
record 1 "FINISH Step 1 has the held-findings bullet" "$(grep -c '^- \*\*Held findings\.\*\* ' "$finish_md")"
for item in '  1. **Who is cleared to decide.** ' '  2. **What a decision is.** ' '  3. **The floor.** '; do
	record 1 "the held-findings check has its item:$item" "$(grep -c "^$(printf '%s' "$item" | sed 's/[.*]/\\&/g')" "$finish_md")"
done
record 1 "held findings block the merge until each is decided" \
	"$(has "$finish_md" '**Held findings block the merge until each one is decided** by someone cleared to decide it')"
for shape in '— not changing — declined by <who>: <why>' '— not changing — on #<follow-up>, by <who>: <why>'; do
	record 1 "a decision is recorded in the shape: $shape" "$(has "$finish_md" "$shape")"
done
record 1 "a clearance means its sender has decided, so an undecided one is blocked:" \
	"$(has "$finish_md" 'replies `blocked: <header> — held finding undecided: <anchor>` and')"
record 1 "the owner's approval doesn't clear its session to decide" \
	"$(grep '^4\. \*\*START is complete\.\*\*' "$finish_md" | grep -cF "The approval doesn't clear this session to decide one")"
record 1 "notifier.md leaves an approval open on item 4's held-findings comment" \
	"$(has "$skill/notifier.md" "except that section's item 4 comment for held findings still undecided")"
record 1 "EPIC Step 7 decides held findings rather than halting on item 4's comment" \
	"$(grep '^Only if the request carries a \*\*finish flag\*\*' "$epic_md" | grep -cF "unless it is *The owner's approval*'s item 4 comment")"
record 1 "a Cap call: comment counts only from the tree's login" \
	"$(has "$profile" 'a stop and a lift alike, counts only from the login the spawn tree')"
record 1 "a child launched before the check settles the same way" \
	"$(has "$finish_md" 'A child launched before this check behaves the same way, since a decided line no longer reads as held')"

# Each place that decides a merge of a capped PR points to the check. Two of
# them are single lines in finish.md, so check those lines themselves.
record 1 "FINISH intro's implementer bullet points to the check" \
	"$(grep '^- an \*\*implementer\*\* runs its own FINISH' "$finish_md" | grep -cF "Step 1's held-findings check")"
record 1 "The owner's approval item 4 points to the check" \
	"$(grep '^4\. \*\*START is complete\.\*\*' "$finish_md" | grep -cF "Step 1's held-findings check")"
record 1 "EPIC Step 7 lands a capped layer under the check" \
	"$(grep '^Only if the request carries a \*\*finish flag\*\*' "$epic_md" | grep -cF "lands only once each is decided")"
for f in roles/implementer.md roles/epic-coordinator.md roles/planner.md messaging.md profiles/default.md SKILL.md; do
	record 1 "$f points to the held-findings check" "$(has "$skill/$f" 'held-findings check')"
done

# No doc keeps the old rule, that a grant stops at any held finding, nor the
# first fix's, that the merging session judges them at merge and files every
# one on a follow-up (#360, replaced at the owner's request).
old=$(grep -rnoF -e 'not held findings' -e 'covers reviewed work, not' -e 'fails the gate here' \
	-e 'worth another round' -e 'Held findings →' -e 'Merging with findings held' \
	-e 'also covers findings you held' -e 'on a follow-up issue first' "$here/../skills")
record "" "no doc keeps an old rule on held findings" "$old"

# --- REVIEW_BOT's *A spawner's call* -----------------------------------------

record 1 "REVIEW_BOT defines A spawner's call" "$(grep -c "^- \*\*A spawner's call: " "$profile")"
for part in '**When.**' '**Decide the held findings.**' '**The convergence test, before each raise.**' \
	'**The ceiling.**' '**Not converging: no raise, and one of three, said on the PR.**' \
	'**Rewrite.**' '**Split.**' '**Stop and re-evaluate.**' '**Telling the child.**' \
	'**Too fiddly, before the cap.**'; do
	record 1 "A spawner's call has its part $part" "$(has "$profile" "$part")"
done
record 1 "the too-fiddly trigger carries the owner's thresholds" \
	"$(has "$profile" 'are at least 5 and outnumber the commits it opened with, or are 10 or more whatever the ratio,')"
record 1 "a too-fiddly flag means look, not act" "$(has "$profile" '**A flag means look, not act.**')"
record 1 "a converging review under a flag carries on, said in a Cap call: converging comment" \
	"$(tr '\n' ' ' <"$profile" | sed -E 's/ +/ /g' | grep -cF '`Cap call: converging — <the counts that flagged it, and the rounds'"'"' numbers>`, and the child carries on')"
for f in roles/planner.md roles/epic-coordinator.md; do
	record 1 "$f carries the too-fiddly thresholds" \
		"$(tr '\n' ' ' <"$skill/$f" | sed -E 's/ +/ /g' | grep -cF 'at least 5 fix commits and more than it opened with, or 10 or more')"
	record 1 "$f looks before it acts on a too-fiddly flag" \
		"$(tr '\n' ' ' <"$skill/$f" | sed -E 's/ +/ /g' | grep -cF 'is a flag to look: run the convergence test first')"
done
record 1 "Who raises says a spawner needs no word from the owner" \
	"$(has "$profile" 'A spawner needs no word from the owner: it raises')"
record 1 "the profile's authoring note lists A spawner's call with the cap's mechanics" \
	"$(has "$profile" "*Raising the cap* and *A spawner's call* — live in this profile")"
for f in roles/planner.md roles/epic-coordinator.md roles/implementer.md phases/epic.md messaging.md; do
	record 1 "$f points to A spawner's call" "$(has "$skill/$f" "*A spawner's call*")"
done
record 1 "messaging.md defines the cap call: redirect" "$(grep -c '^- \*\*`cap call:`\*\* ' "$skill/messaging.md")"
record 1 "EPIC Step 6's cloud redirects carry the cap call: hint" \
	"$(has "$epic_md" '`cap call: #<issue> → PR #<pr> <comment URL>` hint')"
record 1 "a stop call holds the merge in FINISH Step 1's merge-blocker scan" \
	"$(has "$finish_md" "a spawner's \`Cap call: stop\` comment that no later \`Cap call:\` comment has lifted")"
record 1 "A spawner's call says how a stop is lifted" "$(has "$profile" '**A stop holds the PR until it is lifted.**')"
record 1 "At the cap carries every unfixed held finding forward" \
	"$(has "$profile" '  - the same comment **carries forward** every finding an earlier disposition comment held')"
record 1 "the held-findings check reads the newest disposition comment's lines" \
	"$(has "$finish_md" '`<m>` counts that comment'"'"'s held lines and never `## Self-review`'"'"'s')"
record 1 "EPIC reports a stopped row as terminal" "$(has "$epic_md" 'reported **stuck** with what was tried, **stopped** by your')"

# The fixes the raise to cap 11 bought (#360's held findings, case by case).
# Prose wraps, so match these on the joined text.
joined() { tr '\n' ' ' <"$1" | sed -E 's/ +/ /g'; }
record 1 "a stop of any age keeps a raised child handed back (Raising the cap)" \
	"$(joined "$profile" | grep -cF 'A stop outweighs it: when the newest `Cap call:` comment on its PR from the login its spawn tree posts as is a stop, whatever its age, the child doesn')"
record 1 "a stop of any age keeps a raised child handed back (implementer charter)" \
	"$(joined "$skill/roles/implementer.md" | grep -cF 'A stop outweighs any raise: while the newest `Cap call:` comment on your PR from your spawn tree')"
record 1 "a lift is never relayed" "$(joined "$profile" | grep -cF 'A lift is never relayed:')"
record "" "no doc keeps the relayed lift" \
	"$(cat "$skill"/*.md "$skill"/*/*.md | tr '\n' ' ' | sed -E 's/ +/ /g' |
		grep -oF -e "relays it to that epic's coordinator" -e 'and the coordinator posts the lift')"
record 1 "a lift returns a stopped row's blocked-by rows to Step 5's gate" \
	"$(has "$epic_md" "and each row blocked-by it goes back to Step 5's gate")"
record 1 "on cloud a late lift needs a new EPIC run" "$(has "$epic_md" 'needs a new EPIC run')"
record 1 "a split defers the findings that moved out" \
	"$(joined "$profile" | grep -cF '`<anchor> — not changing — on #<follow-up>, by <spawner>: split`')"
record 1 "a converging call never lifts a stop, and is skipped when reading the newest call" \
	"$(joined "$profile" | grep -cF 'A `Cap call: converging` never lifts a stop, and wherever a rule reads the newest `Cap call:`, it skips that kind')"
record 1 "the implementer charter skips converging calls when reading for a stop" \
	"$(joined "$skill/roles/implementer.md" | grep -cF 'skipping `converging` ones, is a stop')"
record 1 "FINISH's merge-blocker scan says a converging call never lifts a stop" \
	"$(has "$finish_md" 'has lifted (a `converging` one never does:')"
record 1 "FINISH item 2 names the decisions the child records" \
	"$(grep '^  2\. \*\*What a decision is\.\*\*' "$finish_md" | grep -cF 'except that the child records two:')"
record 1 "messaging.md's raise: entry names the one round a rewrite or split takes" \
	"$(joined "$skill/messaging.md" | grep -cF 'converging (or by the one round a rewrite or split takes) and no higher')"
record 1 "a hand-back carries open held findings forward even after a clean round" \
	"$(joined "$profile" | grep -cF 'Until then, a hand-back posts this comment with the carried lines even after a clean round, so `<m>` still counts them')"
record 1 "START Step 8 keeps <m> above 0 while an earlier held finding is open" \
	"$(has "$skill/SKILL.md" 'and never 0 while an earlier held finding is still open, even after a clean round: *At the cap*')"
record 1 "FINISH item 2 scopes the in-place rewrite to records the child doesn't make" \
	"$(grep '^  2\. \*\*What a decision is\.\*\*' "$finish_md" | grep -cF "each where those rules put it. Anyone else's record rewrites the finding's held line")"
record 1 "only a tree-login disposition comment counts as the newest one" \
	"$(grep '^- \*\*Held findings\.\*\*' "$finish_md" | grep -cF 'The newest disposition comment is the newest one posted by the tree'"'"'s login')"
record 1 "an unreadable author or a count that differs from <m> blocks" \
	"$(grep '^- \*\*Held findings\.\*\*' "$finish_md" | grep -F 'where the author can'"'"'t be read, the merge is blocked' | grep -cF 'a count of that comment'"'"'s held lines that differs from `<m>` also blocks it')"
record 1 "the check is also entered on a held line in the newest disposition comment" \
	"$(grep '^- \*\*Held findings\.\*\*' "$finish_md" | grep -cF 'or whose `## Self-review` section or newest disposition comment has')"
record 1 "a decision by PR comment needs owner-check.sh exit 0" \
	"$(grep '^  1\. \*\*Who is cleared to decide\.\*\*' "$finish_md" | grep -cF 'in a comment whose author `scripts/owner-check.sh` exits 0 for')"
record 1 "where sessions post as the owner's account, the owner decides in a session" \
	"$(grep '^  1\. \*\*Who is cleared to decide\.\*\*' "$finish_md" | grep -cF 'so the owner decides in a session')"
record 1 "the multi-layer pass re-runs the held-findings check before pinning a rebased head" \
	"$(has "$finish_md" "Then run Step 1's held-findings check again, on the PR as it stands then")"
record 1 "FINISH reads the tree's login as the PR's author, not the finishing session's" \
	"$(has "$finish_md" "This gate reads the tree's login as the PR's author")"
record 1 "a PR whose author isn't the tree's account stops the gate" \
	"$(has "$finish_md" 'the gate stops and says so, rather than reading the records under either login')"
record 1 "the held-findings check keys the disposition comment the same way" \
	"$(has "$finish_md" 'read as the merge-blocker scan above reads it (the PR')"
record 1 "the profile's stop and lift rule points FINISH at the PR's author" \
	"$(joined "$profile" | grep -cF 'FINISH reads that login as the PR')"
record 1 "deciding a Self-review line leaves <m> as it is" \
	"$(grep '^  2\. \*\*What a decision is\.\*\*' "$finish_md" | grep -cF 'a `## Self-review` line was never in `<m>`, so its record leaves `<m>` as it is')"
record 1 "the multi-layer pass waits for the bot's review of the rebased head first" \
	"$(has "$finish_md" 'so next wait for the PR')"
record 1 "a wait with no review stops the pass, never reads as nothing held" \
	"$(grep -F 'A missing review never reads as nothing held' "$finish_md" | grep -cF 'a bot `pr-wait.sh` has no wait for yet')"
record 1 "only declines and deferrals keep the owner's approval standing" \
	"$(grep '^4\. \*\*START is complete\.\*\*' "$finish_md" | grep -cF 'Only declines and deferrals keep the approval standing')"

# The local reviewer (#379). A `Local review:` record says only that a review
# ran; its findings are answered as a cloud bot's are, in disposition
# comments, and every record must be answered. The gates read two rules:
# every record answered, and the head reviewed. Each of the six sequences
# below is checked against the sentence that decides it. The docs are
# hard-wrapped, so these read a file flattened to one line.
has_flat() { # has_flat <file> <text>: 1 when <text> is in <file> read as one line
	tr '\n' ' ' <"$1" | tr -s ' ' | grep -cF -- "$2"
}
record 1 "a record is its one line, and nothing else" \
	"$(has_flat "$profile" 'findings the reviewer reported, wrong ones included, and nothing else:')"
record 1 "a record's findings are answered in a disposition comment, under a header naming it" \
	"$(has_flat "$profile" 'Each record is answered by a disposition comment from the tree'"'"'s login, posted after it, under a header naming it, `Answering <the record'"'"'s comment URL>:`')"
# 1. A fix pending across two heads: the record stays unanswered until the
#    fix is pushed, and an unanswered record shuts the gate on every head,
#    in START, EPIC and FINISH alike.
record 1 "1: an agreed finding's record is answered only once its fix is pushed" \
	"$(has_flat "$profile" 'Below the cap a finding you agree with is fixed, so its record is answered only once the fix is pushed, citing that commit.')"
record 1 "1: an unanswered record shuts the gate whichever head it names" \
	"$(has_flat "$profile" 'A record with no answer, or a fix the head doesn'"'"'t carry, keeps the gate shut, whichever head the record names.')"
record 1 "1: FINISH blocks on an unanswered record" \
	"$(has_flat "$finish_md" 'A `Local review:` record from that login that no disposition comment from that login answers blocks the merge too')"
# 2. Two records on one head: every record needs its answer, not the newest.
record 1 "2: every record on the PR, on any head, needs an answer" \
	"$(has_flat "$profile" 'Every `Local review:` record on the PR, on any head, has an answer')"
record 1 "2: one comment may answer several records, each under its header" \
	"$(has_flat "$profile" 'One comment may answer several records, a header for each, and a record answered more than once is read by its newest answer.')"
# 3. A stop between a record and its push: the record is answered with held
#    lines, which the held-findings machinery then carries.
record 1 "3: a stop answers a record with agree, held lines" \
	"$(has_flat "$profile" 'or, where *At the cap* or a spawner'"'"'s stop has you answer by disposition, `agree, held at the round cap — <the fix>`')"
record 1 "3: FINISH's held-findings check still skips the record itself" \
	"$(has_flat "$finish_md" "posted by the tree's login (never a \`Local review:\` record")"
# 4. A clean record after a raise's fixes: a superseding disposition comment
#    marks each fixed held finding, so no stale held line is the newest.
record 1 "4: a superseding line goes under its own record's header, re-answering it" \
	"$(has_flat "$profile" 'each under the header of the record it came from, so that record'"'"'s newest answer shows where its findings stand.')"
record 1 "5: FINISH reads rule 1; a rebased head's review is FINISH Step 2's (#427)" \
	"$(has_flat "$profile" 'FINISH Step 1 (the skill'"'"'s `phases/finish.md`) reads rule 1: a head a registered stack rebased has no record yet')"
record 1 "4: while held findings stand, each head's answer supersedes them" \
	"$(has_flat "$profile" 'on every head while an earlier disposition comment still holds findings, post one that supersedes it, with each held finding a push has fixed since as `fixed in <sha>`')"
# 5. A server-side rebase with a record on the old head: a fix a rebase
#    rewrote still counts while the head carries the same change.
record 1 "5: a fixed-in sha passes commit-id.sh and must be carried by the head" \
	"$(has_flat "$profile" '`<sha>` (through `scripts/commit-id.sh` first, since it is read from a comment) is an ancestor of the head')"
record 1 "5: a rebased fix counts by its change" \
	"$(has_flat "$profile" 'where a rebase rewrote it since (a restack, a registered stack'"'"'s server-side rebase), `git cherry <head> <sha> <sha>^` marks it `-`')"
# 6. One reviewer unavailable: excused only when another reviewed the head;
#    with none, the round isn't met and goes to the owner.
record 1 "6: unavailable excuses a reviewer only when another reviewed the head" \
	"$(has_flat "$profile" 'excuses that reviewer only when another reviewer the line names, or the cloud bot under `+ cloud`, reviewed the head. When none did, the head isn'"'"'t reviewed and the round isn'"'"'t met')"
record 1 "6: an unavailable line no longer meets the gate alone" \
	"$(has_flat "$profile" 'It excuses that reviewer on the head only when another reviewer reviewed the head (*The gates*).')"
# The old vocabulary is gone: no line states inside a record.
record 0 "no fixing state remains in the profile" "$(has_flat "$profile" '— fixing —')"
record 0 "no record-is-not-a-disposition rule remains" "$(has_flat "$profile" 'A record is not a disposition comment.')"
record 0 "FINISH reads no fixing line" "$(has_flat "$finish_md" '`fixing` line')"
record 0 "no gate says unavailable meets it alone" "$(has_flat "$profile" 'which meets the gate for that reviewer')"
record 1 "a second login's Local review: record stops FINISH as a taken-over PR" \
	"$(has "$finish_md" 'which shows as a `Cap call:`, a disposition comment or a `Local review:` record from a second login with write access')"
record 1 "the local cap marker reads the newest disposition comment's held lines" \
	"$(has_flat "$profile" 'with `<m>` equal to its `agree, held` lines. Rule 1 then gives every finding of every record its line.')"

finish
