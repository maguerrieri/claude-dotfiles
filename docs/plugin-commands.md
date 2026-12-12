# Claude Code plugin registrations

`/ledger` is a skill (`skills/ledger/`) beside the recording rules
(`skills/record/`). Each is scoped to its reader.
`/ledger` has `disable-model-invocation: true`, so
only the owner runs it: its `resolve` form is the owner marking a need
answered, and its plain form prints the list bare. A session reads and
resolves its ledger through the recording rules instead, which have
`user-invocable: false`, so the model's skill list carries their trigger
description and a bare `/record` doesn't load them.
Verified on Claude Code 2.1.325 while fixing `ledger` (#318).

The rest of the repo follows the rule (#321, #322). `ticket-workflow`'s typed
entry points (`/role`, `/make-ticket`, `/start-ticket`, `/finish-ticket`,
`/spawn-tickets`, `/start-epic`, `/spawn-epic`) are skills of those names,
each handing off to the `ticket-workflow` skill. `spawn` and `generate` each
have one skill, which takes the typed arguments itself (`argument-hint` and
`$ARGUMENTS`), since there the typed form and the model's trigger run the same
procedure. A skill loaded with no arguments, by the model on its own trigger
or by another skill, gets an empty `$ARGUMENTS`, so those two say where their
input comes from then. `gm` keeps its commands: its docs give
only the qualified form (`/gm:play`), which a command answers to, and its
names are too generic to take bare (Claude Code has its own `/rewind`). A
user-level command of the same name, such as a copy in `~/.claude/commands/`,
still takes the bare name before a plugin's skill does; the plugin's stays
reachable as `/<plugin>:<name>`.

A command a plugin's hooks module (a mod) registers with
`$.command.register` is a third kind, and it is bare: `ledger`'s band
toggle is `/ledger-band`, the `init` event below lists it as `ledger-band`
with no prefix, and a headless `claude -p "/ledger-band"` runs it (checked on
2.1.325, #330). Give it a name no skill or command of the plugin has, as
[the naming rule](../AGENTS.md#plugin-commands-and-skills-one-name-each) requires.

To check a plugin's registrations, run a headless session from a directory
outside the repo, so no settings enable the installed copy:
`claude -p --output-format stream-json --verbose --setting-sources project
--strict-mcp-config --plugin-dir <plugin dir> --model haiku "<prompt>"`. Its
`init` event's `skills` and `slash_commands` list what the user can type, in
the `<plugin>:<name>` form only, so they can't show whether a bare `/<name>`
resolves: type it and read the transcript. A skill with `user-invocable:
false` is missing from both, so ask the model to quote its skill list to see
it. The transcript
(`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<cwd slug>/<session id>.jsonl`)
shows which body a prompt such as `/<name>` loaded, since a skill's starts
`Base directory for this skill:`. Add `--tools ""` (before another flag, since
it takes a list) so the session can't act on the prompt. To check a bare name
interactively, launch a throwaway `claude --bg --setting-sources local
--strict-mcp-config --plugin-dir <plugin dir> --tools "" --model haiku
"/<name>"` from a worktree, which is a trusted directory. `--setting-sources
local` leaves out both the project settings that enable the installed copy
and the user-level commands, which `user` would load and let shadow the
plugin. Read its transcript under the worktree's slug, then `claude stop` and
`claude rm` it before the worktree goes: a background session records its
launch directory, which is why lasting ones launch from the main checkout. A
session pinned as an implementer can't launch one that
leads with `/start-ticket`, `/start-epic`, `/spawn-tickets`, `/spawn-epic`, or
`/make-ticket` with `--spawn` or `--start`: the role guard denies it as an
issue spawn, so check those from an unpinned session.
