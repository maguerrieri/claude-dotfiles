# harness-antigravity.sh: Antigravity (agy) sessions, for bin/pr-notifier (#374, #392).
# Sourced by the CLI at start (the harness contract at session_key there).
#
# Antigravity has no push delivery: `agy -p --conversation <id> "<prompt>"`
# runs the turn in whoever calls it. So a wake runs a turn, and the notifier
# must never wait for one: scripts/agy-runner.sh runs each turn detached, one
# per conversation at a time, and keeps its own state (launch records, a lock
# and a pending flag per conversation) in a private directory. A handle is
# the one the runner issued at launch (agy-<8 hex>), since agy reveals its
# conversation id only once the first turn is under way.
#
# deliver_antigravity starts a turn with the wake text as its prompt and
# returns once the turn is seen to start (0), or, while a turn is running for
# that conversation, marks a wake pending and returns 75: the notifier holds
# the events, and the runner's turn-end wake (`pr-notifier wake --turn-ended`)
# delivers them as the next turn, so no wake is dropped and two turns never
# share a conversation. 69 is a session whose launch directory is gone, which
# the notifier drops. Anything else is a failure, retried after a backoff.
# Nothing here holds the notifier's lock for a turn's length: the wait for a
# turn to start is bounded (PR_NOTIFIER_AGY_START_WAIT, 60 seconds), and a turn
# still running past it counts as started.

agy_runner=$root/scripts/agy-runner.sh

handle_ok_antigravity() { # handle_ok_antigravity <handle>: 0 when the runner launched a session with that handle
	PR_NOTIFIER_CLI=$root/bin/pr-notifier bash "$agy_runner" known "$1" >/dev/null 2>&1
}

spawner_path_antigravity() { # spawner_path_antigravity <handle> <spawner session id>: the PATH that handle's launch record holds for that spawner, if any
	# The runner records a spawner's own PATH at launch or adopt, only when
	# the spawner itself ran them (subscribe's rule). A turn-ended wake for
	# that handle reads it from here, never from its caller's environment.
	env -u PR_NOTIFIER_AGY_TURN PR_NOTIFIER_CLI="$root/bin/pr-notifier" bash "$agy_runner" status "$1" 2>/dev/null |
		jq -r --arg s "$2" 'select(.spawner.session_id == $s) | .spawner.path // empty' 2>/dev/null
}

spawner_of_antigravity() { # spawner_of_antigravity <handle>: the session id that handle's launch record names as its spawner, if any
	# A message wake's from= (cmd_wake): spawner only when the caller ran
	# under this id.
	env -u PR_NOTIFIER_AGY_TURN PR_NOTIFIER_CLI="$root/bin/pr-notifier" bash "$agy_runner" status "$1" 2>/dev/null |
		jq -r '.spawner.session_id // empty' 2>/dev/null
}

deliver_antigravity() { # deliver_antigravity <key> <wake file>: the wake text, as the next turn's prompt, on stdin
	# Its prompt is the notifier's rendered wake, so it runs even from a
	# notifier command started inside a turn: the turn's mark, which makes
	# the runner refuse to deliver, is dropped here. The only caller's text
	# it can carry is a message's, which cmd_wake never takes from inside a
	# turn.
	env -u PR_NOTIFIER_AGY_TURN PR_NOTIFIER_CLI="$root/bin/pr-notifier" bash "$agy_runner" deliver "${1#antigravity:}" <"$2"
}
