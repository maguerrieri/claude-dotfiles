# Waits on a PR: `scripts/pr-wait.sh`, parked or in-turn

A skill step that waits on a PR (its CI, a review bot's review, GitHub's
mergeability) names ticket-workflow's `scripts/pr-wait.sh`. It never
describes a loop for the session to write, since a loop whose check errors
spins silently: one built on `gh --jq … --arg`, which `gh` rejects
(`accepts at most 1 arg(s)`), waited 5.5 hours on a green, reviewed PR
(sprue-works/cbeams#104, #351). The script pins the head, ends a read that
keeps failing with exit 2, and times out. A GitHub outage ends it with exit 7
instead, which the session waits out from a few one-shot wakes of its own, not
from a longer wait (START Step 8). A new review bot's wait is one
`bot_<name>` function in it (Codex's is #260). Its tests:
`bash plugins/ticket-workflow/tests/test-pr-wait.sh`.

Where the pr-notifier is installed, START parks on CI and review waits
instead (#358): `scripts/pr-subscription.sh wait` hands the wait to the
notifier, the session ends its turn, and the notifier wakes it with the
outcome. The notifier reads each wait with its vendored copy of
`pr-wait.sh`, in the one-read mode (`--once --state <file>`), so "done" has
one definition and one test suite, and it runs the same outage ladder
(`pr-wait.sh outage-ladder`). So **a change to `pr-wait.sh` or
`gh-rest-list.sh` is copied to `plugins/pr-notifier/scripts/` in the same
PR, with a pr-notifier version bump**; the notifier's tests fail while the
copies differ, as they do for `owner-check.sh`. A registration exits 0 only
when the notifier holds the wait, and anything else falls back to the
in-turn wait, never to no wait.
