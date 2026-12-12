---
name: role
description: Inspect a supervised assignment on T3. In standalone Claude Code, pin this session to a role charter (planner / epic-coordinator / implementer) or drop it with "none" — persists across resume and compaction, reminds a planner or coordinator of its actor test on every prompt, and arms a drift guard for planner (edits and entering a worktree prompt for approval) and implementer (issue-spawning launches are denied)
argument-hint: <show | planner | epic-coordinator | implementer | none>
---
Pin (or unpin) this session's role charter: **$ARGUMENTS**

Read `../ticket-workflow/host.md` from this installed directory first.
Use its Identity and Resources tables. Stop if missing.

**On T3**, including Claude Code inside T3, read the installed
`../ticket-workflow/t3-assignment.md` whole using the same resource checks.
If the placeholder is empty or literal, recover the actual arguments
from the invocation. Stop on ambiguity. With no argument or `show`, inspect the current assignment only. For any
change, including `none`, refuse it and report the missing enforcement.
Stop here even if the reference or assignment is missing.

**Outside Claude Code**, stop here. Report that this host lacks a
supported role marker and hook integration. Never change a marker through this entry.

In a Claude Project (any `mcp__hearthbot__` tool present), don't pin or unpin anything: the harness's coordinator/thread split is the altitude there, and the skill's Step 0 *Projects mode* never writes the marker. Say so in one line and stop.

A role set here is durable: it's recorded in a per-session marker file that the
plugin's hooks consume — the SessionStart hook re-injects the charter after
`--resume` and compaction, the UserPromptSubmit hook adds a one-line reminder
of the tier's actor test to every prompt while `planner` or `epic-coordinator`
is pinned, and the PreToolUse guard turns file edits and `EnterWorktree`
into a permission prompt while the `planner` charter is pinned (edits under the
job directory, `/tmp`, `$TMPDIR` or an auto-memory directory excepted), and denies a
`claude --bg`/`-p` or `create_session` launch that leads with an issue-spawning
command while `implementer` is. This is the
manual step `roles/planner.md` describes for the top session; the tiers below
are normally injected by spawn edges (`Role:` directives), not by hand.
It is also how a session gets its pin back where the marker doesn't follow
it (the skill's `role-marker.md`, *Session identity*). `/clear` and forks
(`--fork-session`, `/branch`, and `/fork` with agent view on) start a new
session id that nothing links to the old one. With agent view off, `/fork`
runs in-process under this session's pin, so there's nothing to re-pin. After
`claude --teleport` the marker is still on the machine the session ran on (a
teleport launch doesn't deliver SessionStart output either). Re-run
`/role <role>` in the new or teleported session. An in-process subagent (or
any other agent running inside the session) can't pin at all: it shares its
parent's session, so the PreToolUse hook denies its marker write.

Every marker read and write goes through the plugin's `scripts/role-marker.sh`
(the skill's Session roles; `role-marker.md` has the detail), which finds this session's id itself: the
harness's `CLAUDE_CODE_SESSION_ID` (Claude Code 2.1.132+), else the
`CLAUDE_SESSION_ID` this plugin's SessionStart hook exports on older CLIs.
`/role` is for Claude Code: don't run these commands from another harness,
whose shell can hold its spawner's Claude Code id and so reach the spawner's
marker, even where that harness lists this skill (Antigravity lists this
plugin's skills under their own names). An implementer on Antigravity pins
itself as the `foreign-implementer` skill says, with the script's
`--antigravity` option, and there the human's `/role none` is the
conversation running `role-marker.sh --antigravity unpin`, on that human's
explicit word only (`role-marker.md`, *On Antigravity*). The
commands below run it from `$CLAUDE_TICKET_WORKFLOW_ROOT`, which the same hook
sets. Validate it against P before use. If empty or stale,
use the Glob tool scoped to P/scripts/role-marker.sh and run the same
command by that verified path. Stop if unavailable.

1. Take the first token of "$ARGUMENTS" as the role. Valid: `planner`,
   `epic-coordinator`, `implementer`, `none`. Anything else (or empty): report
   the valid values, plus the current pin when there is one, and stop. The
   pin is what this prints: the role on its first line, then any `issue:`
   lines an implementer recorded and a `notify:` line naming its `Notify:`
   target (nothing, and a note on stderr, when the session has no marker):

   ```bash
   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/role-marker.sh" show
   ```

2. If the script reports no session id (both variables unset), this is a
   Claude Code older than 2.1.132 whose SessionStart hook didn't run (plugin
   installed mid-session, or hooks disabled) — say so, note the fix (upgrade
   Claude Code, or restart the session so SessionStart fires), and note that
   the marker was not written in step 3/4, but still do step 5 so the charter
   at least governs the current context.

3. **`none` — unpin:**

   ```bash
   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/role-marker.sh" unpin
   ```

   This deletes the whole marker, so any `issue:` lines and the `notify:`
   line go with it: after the next compaction the session no longer has its
   `Notify:` target re-injected. State that the role is dropped and no charter
   governs the session; stop.

4. **Pin:** write the marker, unless its first line already names this role:

   ```bash
   bash "${CLAUDE_TICKET_WORKFLOW_ROOT:?}/scripts/role-marker.sh" pin <role>
   ```

   A hand pin writes the role line only. The `issue:` and `notify:` lines a
   spawned session's self-pin adds (START Step 1) have no source here, so a
   fresh hand pin leaves START's one-issue guard unarmed and re-injects no
   `Notify:` target. Re-pinning the role the marker already holds (compared as
   the hooks read it: first line, whitespace stripped) leaves the marker
   untouched, so a spawned implementer that runs `/role implementer` keeps its
   issue and notify lines. Pinning a different role rewrites the marker and
   drops them.

5. Read the charter at
   `$CLAUDE_TICKET_WORKFLOW_ROOT/skills/ticket-workflow/roles/<role>.md` and
   **adopt it as governing for this session**, exactly as START Step 1 does
   for a spawned `Role:` directive. Read it **whole with the Read tool** at the
   absolute path the variable expands to (`echo "$CLAUDE_TICKET_WORKFLOW_ROOT"`
   for the value). If the variable is empty or stale, Read the same
   installation's S/roles/<role>.md instead. Never `cat`, `sed`, `grep`, or `find`
   your way through the plugin cache instead: it's a protected path, and Bash
   commands that read it can stop on a permission prompt that no allow rule
   can pre-approve.

6. Confirm to the user: role pinned, what it binds (`planner` also arms the
   edit guard — edits and entering a worktree prompt for approval until
   `/role none`; `planner` and `epic-coordinator` get a one-line reminder on
   every prompt; `implementer`
   arms the spawn guard — issue-spawning entry points refuse and issue-spawn
   launches are denied until `/role none`), and that it survives
   resume/compaction but not `/clear` or a fork, after which `/role` is run
   again.
