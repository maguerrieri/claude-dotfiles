#!/usr/bin/env bash
# launch-harness.sh — the harness a launch runs on, from the `Session harness:`
# lines (the skill's launch-model.md, *The harness*; epic #374, #396).
#
#   launch-harness.sh <implementer|epic-coordinator> [--checkout <dir>] [--memory <dir>] [--user-file <file>]
#
# Prints one word on stdout: claude, antigravity or codex. On stderr, one
# `launch-harness: …` line for each thing the launch report names: the line
# that decided, a line skipped for its value, a line for a role that applies
# to nothing, and a source that couldn't be read. With no line anywhere it
# prints claude and nothing on stderr. It exits 0 whenever it resolved, and 2
# on a usage error.
#
# The sources, highest priority first, as launch-model.md lists them for the
# model lines:
#   1. project memory: <memory dir>/MEMORY.md, then the memory files it
#      links, in its order (launch-model.md's "the memory index and the
#      memory it points to"; a file it no longer links is retired and not
#      read). --memory names the directory; by default it is the one
#      Claude Code keys on the checkout's path,
#      ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<the physical path, each
#      character but a letter or digit turned into a dash>/memory. Pass
#      --memory where Claude Code's key differs (a path it shortens, or one
#      reached through a symlink);
#   2. <checkout>/AGENTS.md;
#   3. <checkout>/CLAUDE.md, then <checkout>/.claude/CLAUDE.md;
#   4. the user-level file, ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md
#      (--user-file names another; never another config root's).
# <checkout> defaults to the repo's main checkout (the first entry of
# `git worktree list`), else the current directory, since a ticket worktree's
# own copy may be on another branch.
#
# A line is `Session harness: <value>` or `Session harness (<role>): <value>`
# at the start of a line (leading whitespace allowed). Two passes over the
# sources, each in the order above: the role's own line first, and only when
# no source has a valid one, the plain line. The first valid value of a pass
# wins. Valid values are exactly claude, antigravity, codex and default;
# anything else (a capital letter, a trailing comment) counts as absent and is
# named. default ends the pass it is found in with claude, so on the role line
# it is final.
#
# Only an implementer may run on another harness. For epic-coordinator the
# answer is always claude: a coordinator stays on Claude Code, and its own
# line, like a planner's or a misspelled role's, applies to nothing and is
# named. A plain line isn't named then, since it covers the coordinator's
# children.
#
# codex is a valid value, so it ends the pass, but it has no launch backend
# yet (epic #374): the caller launches nothing on it. Written for macOS's
# /bin/bash 3.2.
set -uo pipefail

usage() {
	echo "usage: launch-harness.sh <implementer|epic-coordinator> [--checkout <dir>] [--memory <dir>] [--user-file <file>]" >&2
	exit 2
}

[ $# -ge 1 ] || usage
role=$1
shift
case $role in implementer | epic-coordinator) ;; *) usage ;; esac
checkout=
memory=
user_file=
user_file_set=no
while [ $# -gt 0 ]; do
	[ $# -ge 2 ] || usage
	case $1 in
	--checkout) checkout=$2 ;;
	--memory) memory=$2 ;;
	--user-file) user_file=$2; user_file_set=yes ;;
	*) usage ;;
	esac
	shift 2
done

config=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [ -z "$checkout" ]; then
	checkout=$(git worktree list --porcelain 2>/dev/null | head -n 1 | sed 's/^worktree //')
	[ -n "$checkout" ] || checkout=$PWD
fi
# Absolute and physical, as Claude Code's own working directory is when it
# keys project memory. CDPATH is cleared so cd prints nothing and can't
# resolve a relative path elsewhere. A checkout it can't enter keeps the path
# as given: its files read as missing.
abs=$(CDPATH='' cd -- "$checkout" 2>/dev/null && pwd -P) && checkout=$abs
checkout=${checkout%/}
if [ -z "$memory" ]; then
	memory="$config/projects/$(printf '%s' "$checkout" | sed 's/[^A-Za-z0-9]/-/g')/memory"
fi
[ "$user_file_set" = yes ] || user_file="$config/CLAUDE.md"

note() { printf 'launch-harness: %s\n' "$*" >&2; }

# Fields are joined with the ASCII unit separator, stripped from every field
# first, so no character of a line or a file name can shift a field.
us=$'\037'
strip() { printf '%s' "${1//$us/}"; }

# The sources, in order, as "<label><US><path>" lines.
sources=
add_source() { sources="$sources$(strip "$1")$us$2"$'\n'; }
# Project memory is the index and the memory files it links, in the order it
# lists them: a file it no longer links is retired. A link counts only when it
# is a plain file name in the memory directory (no path, so `../` or an
# absolute path reads nothing outside it).
link_re='\]\(([^)]*)\)'
name_re='^[A-Za-z0-9][A-Za-z0-9._-]*\.md$'
if [ -r "$memory/MEMORY.md" ] && [ -f "$memory/MEMORY.md" ]; then
	add_source "project memory (MEMORY.md)" "$memory/MEMORY.md"
	linked=$'\n'
	while IFS= read -r line || [ -n "$line" ]; do
		rest=$line
		while [[ $rest =~ $link_re ]]; do
			target=${BASH_REMATCH[1]}
			rest=${rest#*"${BASH_REMATCH[0]}"}
			# Markdown's other forms of a link to a file here: a title after a
			# space, an #anchor, a leading ./ (`[a](./a.md#x "A")` is a.md).
			target=${target%%[[:space:]]*}
			target=${target%%#*}
			target=${target#./}
			case $target in *://* | '') continue ;; esac
			if ! [[ $target =~ $name_re ]]; then
				note "skipped a link in project memory (MEMORY.md): $(strip "$target") (not a file in the memory directory)"
				continue
			fi
			[ "$target" != MEMORY.md ] || continue
			case $linked in *$'\n'"$target"$'\n'*) continue ;; esac
			linked="$linked$target"$'\n'
			[ -e "$memory/$target" ] && add_source "project memory ($target)" "$memory/$target"
		done
	done <"$memory/MEMORY.md"
elif [ -e "$memory/MEMORY.md" ]; then
	add_source "project memory (MEMORY.md)" "$memory/MEMORY.md"
fi
add_source "AGENTS.md" "$checkout/AGENTS.md"
add_source "CLAUDE.md" "$checkout/CLAUDE.md"
add_source ".claude/CLAUDE.md" "$checkout/.claude/CLAUDE.md"
[ -z "$user_file" ] || add_source "user CLAUDE.md" "$user_file"

# Every harness line of every source, in source order, as
# "<label><US><role or empty><US><value><US><the line, trimmed>".
re='^[[:space:]]*Session harness( \(([^)]*)\))?:(.*)$'
# A line that starts like one but doesn't parse (a space before the colon, no
# space before the role) sets nothing, and is named so the report says why.
loose_re='^[[:space:]]*Session harness'
lines=
while IFS=$us read -r label file_path; do
	[ -n "$label" ] || continue
	[ -e "$file_path" ] || continue
	if [ ! -r "$file_path" ] || [ -d "$file_path" ]; then
		note "can't read $label: it has no line"
		continue
	fi
	while IFS= read -r line || [ -n "$line" ]; do
		line=${line%$'\r'}
		if ! [[ $line =~ $re ]]; then
			if [[ $line =~ $loose_re ]]; then
				shown=${line#"${line%%[![:space:]]*}"}
				shown=${shown%"${shown##*[![:space:]]}"}
				note "unreadable line in $label: $(strip "$shown") (not 'Session harness: <value>' or 'Session harness (<role>): <value>')"
			fi
			continue
		fi
		r=${BASH_REMATCH[2]}
		v=${BASH_REMATCH[3]}
		# Empty parentheses name no role, so they are no plain line either.
		[ -z "${BASH_REMATCH[1]}" ] || [ -n "$r" ] || r='()'
		v=${v#"${v%%[![:space:]]*}"}
		v=${v%"${v##*[![:space:]]}"}
		shown=${line#"${line%%[![:space:]]*}"}
		shown=${shown%"${shown##*[![:space:]]}"}
		lines="$lines$label$us$(strip "$r")$us$(strip "$v")$us$(strip "$shown")"$'\n'
	done <"$file_path"
done <<EOF
$sources
EOF

valid() { case $1 in claude | antigravity | codex | default) return 0 ;; *) return 1 ;; esac; }

# Notes that don't depend on the passes: every line for a role nobody may
# launch on another harness, and every invalid value.
while IFS=$us read -r label r v shown; do
	[ -n "$label" ] || continue
	if [ -n "$r" ] && [ "$r" != implementer ]; then
		note "applies to nothing: $label: $shown (only an implementer may run on another harness)"
	elif ! valid "$v"; then
		# A plain line and an (implementer) one cover implementers only,
		# so a coordinator's resolution leaves naming them to the
		# implementer's, which /spawn-epic runs too.
		[ "$role" = epic-coordinator ] && continue
		note "skipped $label: $shown (not one of claude, antigravity, codex, default)"
	fi
done <<EOF
$lines
EOF

if [ "$role" = epic-coordinator ]; then
	echo claude
	exit 0
fi

# pass <role or empty>: prints "<value><US><label><US><line>" for the first
# valid line of that kind, or nothing (exit 1).
pass() {
	local want=$1 label r v shown
	while IFS=$us read -r label r v shown; do
		[ -n "$label" ] || continue
		[ "$r" = "$want" ] || continue
		valid "$v" || continue
		printf '%s%s%s%s%s\n' "$v" "$us" "$label" "$us" "$shown"
		return 0
	done <<EOF
$lines
EOF
	return 1
}

hit=$(pass implementer) || hit=$(pass "") || hit=
if [ -z "$hit" ]; then
	echo claude
	exit 0
fi
value=${hit%%"$us"*}
rest=${hit#*"$us"}
label=${rest%%"$us"*}
shown=${rest#*"$us"}
harness=$value
[ "$harness" != default ] || harness=claude
note "$harness from $label: $shown"
[ "$harness" != codex ] || note "codex has no launch backend yet (epic #374): launch nothing on it"
echo "$harness"
