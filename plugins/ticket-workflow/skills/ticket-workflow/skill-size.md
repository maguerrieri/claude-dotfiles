# SKILL.md size — when to split phases into their own files

ticket-workflow's `SKILL.md` keeps the phases **in one file** by default (~430
lines as of #79): the phases cross-reference each other's steps by number (EPIC →
START Steps 2/3/7, FINISH's gate → START Step 6), and one file keeps full-context
reads the default — splitting reintroduces the #22 bypass failure in a new form
(skim the index, skip the phase file). **Three phases are split out so far**,
each with a one-paragraph index in `SKILL.md` ending "Read `phases/<phase>.md`
now": EPIC (`phases/epic.md`, done in #79 when its cloud port made it
phase-sized), SPAWN (`phases/spawn.md`, done in #202 when `SKILL.md` had reached
536 lines; only `/spawn-tickets`, FILE's `--spawn` and EPIC, which reads it
too, need it, so START and FINISH runs stop loading it) and FINISH
(`phases/finish.md`, done in #240 when #238's untracked change requests took
`SKILL.md` to 502 lines and #239 conflicted with two concurrent PRs in it). EPIC
and SPAWN carry their own completion checklist or "does NOT" list; FINISH had
neither. FINISH was the cleaner cut than the FILE mini-phase: only a merge
(`/finish-ticket` or the owner's own words, Projects mode included), a `finish:`
clearance and EPIC Step 7 need it, while FILE runs
on every untracked change request, so START runs stop loading FINISH and
`SKILL.md` drops to ~410 lines. The phase file carries the merge-authority intro
too, so a session handling a `finish:` clearance reads it before accepting.
**Session roles' reference material is split out too**
(`role-marker.md`, #202), and it isn't a phase: the role-marker stack grew that
section's paragraphs (the marker format, the hooks, session identity, the
guards' known limits) across six PRs until they conflicted with each other,
while most runs need only the commands. `SKILL.md` keeps the roles, how
`Role:` propagates, a short *Pinning* carrying the commands each step runs, and
a pointer saying when to "read `role-marker.md` now". That section was a few
very long paragraphs, so its move cut characters, not lines. **The launch-model
rules are a file of their own as well** (`launch-model.md`, #308): only a session about
to launch another needs them, and `/spawn-epic`, which doesn't load the skill, reads
that one file by path instead of the whole SPAWN phase. Keep them there, not in
`phases/spawn.md`. The harness lines (#396) are a section of that file, not a
sibling: the same three launchers read them at the same moment, from the same
sources in the same passes, so a file of their own would only add a read to
each launch, and the file stays small (under 50 lines). Don't split
another phase preemptively. Split it into a read-on-demand `phases/<phase>.md`
(the same read-on-demand idiom as `trackers/`, `profiles/`, and `roles/`) when
one of these fires:

- a phase-sized addition (e.g. a `--epic` variant of `/make-ticket`, a sixth
  phase) pushes `SKILL.md` past ~500 lines — split as part of that PR, not as a
  standalone refactor;
- two concurrent tickets produce a merge conflict in `SKILL.md`;
- wording micro-tests show agents missing steps mid-file.

Whatever splits, `SKILL.md` keeps the frontmatter, invocation discipline, Step 0,
and a one-paragraph-per-phase index ending in "Read `phases/<phase>.md` now"; the
completion-criteria checklists move with their phase.

The frontmatter `description` has a size limit of its own: 1024 characters, the
Agent Skills limit on skill descriptions. #294's trigger for the pr-notifier's
wake prompt took it to 1112 before a review caught it, and #305's widening of
that trigger to a relayed wake took it to 1048, trimmed to 1011. #393's
"Claude Code only" clause, which points a session on another harness at
`../foreign-implementer/SKILL.md` by path (that skill isn't listed by name),
paid for itself with an example phrase, "with org profiles" and "merges",
leaving 1020.
So a new trigger phrase pays for itself by trimming elsewhere in the
description. Check the length after any edit (parse the frontmatter, as the
`yaml` plugin's skill shows, and print `len()` of the value).
