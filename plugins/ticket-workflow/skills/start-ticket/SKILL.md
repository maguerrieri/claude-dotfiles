---
name: start-ticket
description: >-
  Use when asked to start, pick up, or begin work on a single issue/ticket ("pick up #42",
  "start on ABC-12"), or when /start-ticket appears anywhere in the message
argument-hint: '[--check] <issue-id> [briefing | "setup only" | "stop before push"]'
---
Start work on issue: **$ARGUMENTS**

**Outside Claude Code or on T3**, take the arguments from the invocation when the
placeholder above is empty or literal. Resolve this skill's directory from
its installed path or catalog root. Read `../ticket-workflow/SKILL.md` there
and follow only *Portable entry* with this command and its arguments. If
unavailable, report that and stop. On T3, `--check` ends after the read-only
probe. START requires the assignment check and single-issue phase in that
entry. Stop there even under Claude Code on T3.

**In Claude Code**, if the first argument is `--check`, invoke
`ticket-workflow` via the Skill tool with the full arguments for *Portable
entry*'s read-only check and stop. Never start work on a check.

**Invoke the `ticket-workflow` skill now via the Skill tool** and run its **START** phase — do not read its `SKILL.md` directly. Treat the first token of "$ARGUMENTS" as the issue ID and the rest as briefing and/or opt-out signals ("setup only", "stop before push").

First do the skill's **Step 0** to select the tracker + profile (project memory → repo `AGENTS.md` → compatibility root `CLAUDE.md` / `.claude/CLAUDE.md` → infer/default), then follow the full START cycle and its completion criteria. Don't hand back until every completion box is checked unless an opt-out applies or START Step 1's one-issue guard refuses the issue.
