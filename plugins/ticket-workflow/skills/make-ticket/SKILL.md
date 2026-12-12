---
name: make-ticket
description: >-
  Use when asked to file, create, or write up an issue/ticket from the current discussion
  ("make a ticket for this", "file an issue for that bug"), including compound
  create-and-run requests ("file an issue and spawn it", "make a ticket and start on it"),
  or when /make-ticket appears anywhere in the message
argument-hint: <description> [--spawn | --start]
---
Make a ticket for: **$ARGUMENTS**

**Outside Claude Code or on T3**, take the arguments from the invocation when the
placeholder above is empty or literal. Resolve this skill's directory from
its installed path or catalog root. Read `../ticket-workflow/SKILL.md` there
and follow only *Portable entry* with this command and its arguments. If
unavailable, report that and stop. The rest is for Claude Code only.

**Projects mode first.** In a Claude Project (any `mcp__hearthbot__` tool present), file the issue but run neither flag (unless the skill's Step 0 *Projects mode* FILE bullet lets this thread start the issue it files for its own ask) and follow that routing instead of what this skill says below.

**Invoke the `ticket-workflow` skill now via the Skill tool** and run its **FILE** mini-phase — do not read its `SKILL.md` directly. Parse "$ARGUMENTS" as the issue description plus at most one routing flag: `--spawn` (file, then hand the new ID to the SPAWN phase — a background `/start-ticket` session) or `--start` (file, then run the START phase on it inline in this session). No flag → file the issue and stop.

First do the skill's **Step 0** to select the tracker + profile, then FILE: compose the issue title + body from the **conversation context** (motivation, scope, acceptance shape, links to related issues/PRs — not just the description above), check for existing open duplicates via the tracker's `SEARCH` op (per FILE Step 2 — surface hits interactively; note-and-file when unattended; non-fatal on failure), create it via the tracker's `CREATE` op, and report the new ID + URL. With `--spawn` or `--start`, complete that handoff **in the same turn** — never park it behind the report or a clarifying question.
