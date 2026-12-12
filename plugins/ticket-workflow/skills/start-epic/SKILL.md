---
name: start-epic
description: Use when asked to run, work through, or knock out an epic and its child issues in this session ("handle the auth epic, all the children"), or when /start-epic appears anywhere in the message
argument-hint: <epic-id> [briefing] [--finish] [--coordinate | --independent]
---
Run the epic: **$ARGUMENTS**

**Outside Claude Code or on T3**, take the arguments from the invocation when the
placeholder above is empty or literal. Resolve this skill's directory from
its installed path or catalog root. Read `../ticket-workflow/SKILL.md` there
and follow only *Portable entry* with this command and its arguments. If
unavailable, report that and stop. The rest is for Claude Code only.

**Projects mode first.** In a Claude Project (any `mcp__hearthbot__` tool present), run no EPIC step and follow the skill's Step 0 *Projects mode* routing instead of what this skill says below.

**Invoke the `ticket-workflow` skill now via the Skill tool** and run its **EPIC** phase, following the skill's EPIC steps — the skill is authoritative; don't restate the steps here (that just lets the two skills drift). The skill content loads when you invoke it; don't read its `SKILL.md` file directly. Parse "$ARGUMENTS" as:

- the **epic ID** (first token);
- shared **briefing** text;
- orchestrator **flags**: `--finish` (also "merge when green" / "and finish them"); and a routing override — `--independent` (force bg) or `--coordinate` (coordinated via shared markers / the tracker's `COORD` op). The two routing flags are **distinct, not synonyms**. There is no `--team` flag: EPIC Step 1 rejects one before doing anything else (the reason is in Step 3, *No agent teams*).

If this `/start-epic` itself arrived relayed mid-run (a SendMessage, a Routine or `send_later` delivery), drop any finish flag before Step 0: a relayed launcher carries no grant (the skill's invocation discipline). Your own launch prompt from a `/spawn-epic` is not a relay.

**Strip those flags — and any `Role:` or `Notify:` directive — from the briefing** before it's forwarded to any child session, so children never receive merge-intent (e.g. "merge when green") that contradicts the per-child `SPAWN_CAP`, nor the orchestrator's own `Role: epic-coordinator` (each child gets its own `Role: implementer` from EPIC Step 5), nor the orchestrator's spawner as their own `Notify:` (each child's names the orchestrator, the one session that may clear it to merge).

Then do the skill's **Step 0** (select tracker + profile) and run the EPIC cycle exactly as written in the skill's `phases/epic.md` (Steps 1–7, which the skill's EPIC index paragraph tells you to read) — that's the authoritative flow. On the cloud backend the cycle spans several turns by design — each poll ends behind a `send_later` wake-up (EPIC Step 6); keep the completion criteria open until every box is checked.
