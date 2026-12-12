#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
profile="$here/../skills/ticket-workflow/profiles/review-families.jq"
base=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
head=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
check() {
	local result
	result=$(jq -nc --arg base "$base" --arg head "$head" '
		{base:$base,head:$head,authors:["gpt"],substantive:true,
		 routes:[{reviewer:"claude",provider:"seat-a",model:"claude-opus-5",allowed:true},
		         {reviewer:"codex",provider:"seat-b",model:"gpt-6",allowed:true},
		         {reviewer:"t3",provider:"seat-c",model:"gemini-4",allowed:true}]}
		| .runs=[.routes[] | . + {base:$base,head:$head,executedModel:.model,outcome:"reviewed"}]
		| '"$2" | jq -cf "$profile" | jq -c "${4:-.covered}")
	record "$3" "$1" "$result"
}
check GPT . '["claude","gemini"]'
check Claude '.authors=["claude"]' '["gpt","gemini"]'
check Gemini '.authors=["gemini"]' '["claude","gpt"]'
check mixed '.authors+=["claude"]' '["gemini"]'
check unknown '.authors=[]' '[]' '.launch'
check partial '.authors+=["unknown"]' '[]'
check trivial '.substantive=false' '[]' '.launch'
check forced '.substantive=false | .policy="always"' '["claude","gemini"]'
check disabled '.policy="off"' '[]' '.launch'
check malformed '.policy="agy, bogus"' '[]' '.launch'
check explicit '.policy="claude (claude-opus-5), codex" | .substantive=false' '["claude"]'
check "prefer evidence" '.routes=([.routes[2]+{reviewer:"agy"}]+.routes)' '["claude","t3"]' '[.launch[].reviewer]'
check "explicit advisory" '.routes[2].reviewer="agy" | .policy="agy"' '["agy"]' '[.launch[].reviewer]'
check "no grants" 'del(.routes)' '[["claude","gemini"],2]' '[.missing,.shortfall]'
check "null grants" '.routes=null | .policy="claude"' '2' '.shortfall'
check "mixed gap" '.authors+=["claude"]' '1' '.shortfall'
check "skip is intentional" '.policy="off"' '[[],0]' '[.missing,.shortfall]'
check "trivial gap" '.substantive=false' '0' '.shortfall'
check "one paid call" '.policy="claude, claude"' '[1,1]' '[(.launch|length),(.report|length)]'
check "no inherited substitution grant" '.routes[0].substitutionAllowed=true' '["base","head","model","provider","reviewer"]' '.launch[0]|keys'
for invalid in null '""' 7 '"-flag"'; do
	check "invalid explicit model $invalid" '.policy="claude" | .routes[0].model='"$invalid" '[]' '.launch'
done
check budget '.policy="claude"' '["gemini"]' '.missing'
check restricted '.routes[0].allowed=false' '["t3"]' '[.launch[].reviewer]'
check denied '.policy="claude" | del(.routes[0].allowed)' '[]' '.launch'
check "missing reviewer" 'del(.routes[0].reviewer,.runs[0].reviewer)' '["gemini"]'
check "empty reviewer" '.routes[0].reviewer=""' '["t3"]' '[.launch[].reviewer]'
check "unsupported reviewer" '.routes[0].reviewer="other" | .runs[0].reviewer="other"' '["gemini"]'
check unavailable 'del(.routes[0])' '["claude"]' '.missing'
check quota '.runs[0].outcome="quota"' '["gemini"]'
check stale '.runs[0].head=.base' '["gemini"]'
check range '.runs[0].base=.head' '["gemini"]'
check provider '.runs[0].provider="other"' '["gemini"]'
check requested 'del(.runs[0].executedModel)' '["gemini"]'
check same '.runs[0].executedModel="gpt-6"' '["gemini"]'
check duplicate '.runs[0].executedModel="gemini-4"' '["gemini"]'
check unapproved '.runs[0].executedModel="claude-sonnet-5"' '[]' '[.covered[] | select(.=="claude")]'
check substitute '.runs[0].substitutionAllowed=true | .runs[0].executedModel="claude-sonnet-5"' '["claude","gemini"]'
check pinned '.runs[0].substitutionAllowed=true | .policy="claude (claude-opus-5)" | .runs[0].executedModel="claude-sonnet-5"' '[]'
check pending '.runs=[]' '["claude","gemini"]' '.missing'
# Exercise the documented Antigravity launch fields, independent of the seat.
guide="${profile%/*}/t3-review.md"
record true "Antigravity with authorized Auto keeps Default interaction" "$(
	extract_block "$guide" '"runtimeMode"' | jq -s 'length==1 and
		.[0]=={role:"review",runtimeMode:"auto",interactionMode:"default"}'
)"
check blocked '.runs[0].outcome="blocked"' '["gemini"]'
check incomplete '.runs[0].outcome="partial"' '["gemini"]'
check t3 '.routes |= map(.reviewer="t3") | .runs |= map(.reviewer="t3")' '["claude","gemini"]'
default_run='.policy="claude" | .routes[0].model="unknown" | .runs[0].model="unknown"'
check "verified CLI default" "$default_run | .runs[0].substitutionAllowed=true" '["claude"]'
check "unconfirmed CLI default" "$default_run" '[]'
check "unknown CLI execution" "$default_run | .runs[0].substitutionAllowed=true | .runs[0].executedModel=null" '[]'
check "pinned model suffix" '.policy="claude (claude-sonnet-5:2026)" | .routes[0].model="claude-sonnet-5:2026" | .runs[0].model=.routes[0].model | .runs[0].executedModel=.routes[0].model' '["claude"]'
finish
