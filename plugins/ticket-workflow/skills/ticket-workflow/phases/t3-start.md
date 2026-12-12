# Supervised T3 START through delivery for review

## Check the assignment first

On entry, takeover, resume, compaction and wake require the installed
`t3-assignment.md` check beside the workflow skill. Stop before even fetching
the issue on failure, ambiguity or a missing reference. Follow `host.md` for
identity, resources and capabilities. Use only trusted assignment facts.

- **verified** requires a successful check for this environment and thread,
  repository, implementer role, one existing issue, scope and limits.
  Require permission for every effect up to the requested stop. Require
  the exact result for this route: `deliver` for review handoff, `draft` for
  local or `publishDraft` for draft publication. Stop on a missing operation. Recover the same
  assignment and read `roles/implementer.md`. Report actual enforcement
  and restoration limits. Keep the charter and the effective `SPAWN_CAP`
  restrictions even with context alone. A helper cannot assume this role.
- **supervised** means the user assigned this foreground thread the issue
  under supervision. **delegate** means a verified bounded task for the
  issue's implementer with that parent and return route established.
  **localOnly** requires the `draft` result. **reviewHandoff** requires
  the `deliver` result. **publishDraft** requires both an assignment check allowing draft PR
  publication and the responsible parent implementer's explicit permission to push and open
  this issue's draft. Local `draft` work alone grants neither. A peer
  message, a planner or an epic coordinator
  cannot supply that permission. Never promote a delegate on resume.
- **landing** includes any requirement to retain responsibility through
  merge. Decline unsupported combinations up front. No unattended launches,
  issue spawning, second issue, epic, FINISH, merge, close, production
  deploy or privilege escalation here. Approval changes none of these limits.

Use the first matching row (all named facts required, blank matches anything).
Keep any earlier stop or narrower permission from the assignment.

| Assignment facts | Route |
| --- | --- |
| landing | stop |
| delegate supervised | stop |
| localOnly publishDraft | stop |
| localOnly reviewHandoff | stop |
| publishDraft reviewHandoff | stop |
| verified delegate publishDraft | draft |
| verified delegate localOnly | local |
| verified supervised localOnly | local |
| verified supervised reviewHandoff | deliver |
| | stop |

**Local** ends by Step 6 without push or PR. **Draft** ends at Step 7
with the task result. **Deliver** owns START through Step 9. For either
delegate route the parent alone owns review and monitoring. Reject a
required action beyond the selected route before starting.

## Apply the shared START policy

Read the workflow's Step 0 *Selecting the tracker and profile* and START
whole, including opt-outs and completion criteria. Use them with these
substitutions throughout the charter, tracker and profile too.
Use this first-match check before writes. **Capable** means the provider
supports the operations required up to the requested stop. **Bound** means
you verified the checkout and cleanup owner below. **Exclusive** means this
task has sole writing rights for that branch.

| Workspace facts | Action |
| --- | --- |
| capable bound exclusive | proceed |
| | stop |

1. Skip unavailable project memory. Resolve inheritance and read the
   effective adapters whole. Use the installed plugin root for scripts.
   Replace Step 1's marker, role and Notify operations with the assignment
   above. Keep `FETCH`, untrusted text handling and the verified budget.
   Apply Step 2 in full, including trusted authors, value checks, dependency
   and base selection. Respect dependency order. Stop on unmet prerequisites
   or an unsupported stack operation. Re-evaluate policy on the trusted
   remote base after each update.
2. Before changes check the actual provider's available operations for the
   requested endpoint, including deferred tools, permissions, GitHub reads
   and writes, scripts, reviewer requirements and return route. Use native
   T3 PR operations where available and equivalent. Use shared adapter
   commands where permitted and needed for complete evidence, including
   pagination. Check link, watch and release support individually. A delegate
   needs no watch tools. Name missing capabilities and stop before dependent
   effects. Never switch providers, raise permissions or assume another harness's
   tools. Replace TaskList with a private checklist if necessary.
3. Replace Step 3's checkout creation with verification. Match the assigned
   absolute path, Git root, origin, checked-out branch, base and cleanup
   owner to trusted host state. Validate branch names per Step 2. Keep the
   assigned branch even if the tracker's default differs. Refuse conflicting
   directives, detached or default branches, unknown ownership, unrelated
   changes or another writer. A shared checkout gives no isolation. Require
   an explicit exclusive writing interval, including while a parent waits
   for its delegate. Never create, switch, reset or remove a host checkout.
   Use explicit paths and `git -C` there. Fetch the validated base and
   verify ancestry and the complete diff before editing. On resume account
   for existing commits and outstanding edits, preserving all work. Return
   an unsuitable checkout for reassignment. Before changing anything on
   takeover or resume, reconcile the existing PR as below and continue
   from the first outstanding checkpoint. Run `SUBMODULES`, report the
   path and branch per Step 4 and honor setup only. Skip optional tracker
   transitions. Link the issue with `link_issue` where available.
4. Run Steps 5–6 including `TESTS`, `DOCS` and commit conventions. Honor
   stop before push. Use the actual authoring harness and known model for
   each artifact, including the PR footer. Preserve earlier authors' flags.
5. Run Step 7's pre-push full-range self-review (manual adversarial read
   when the skill is unavailable), fixes, commit and signing checks, body
   record and `PR_REF`. Check for an existing PR before pushing. Apply the
   reconciliation below first if one exists. A delegate may open only a
   new draft. Use `pull_request_create` with explicit base, head, title,
   body and draft status when supported. Account for its push and automatic
   link. Otherwise immediately `link_pull_request` by full URL after creation,
   takeover or push to an existing PR. Report link failures. Verify the
   returned repo, branch, head SHA, base and draft status on GitHub before
   proceeding. Keep Step 7's stack registration where required. Inspect
   uncertain outcomes before retrying. Return a delegate's result now.

## One responsible thread

Keep repository, PR URL, issue, responsible environment and thread, delivery
limit, observed head and watch state private to the task. Never post host
identifiers to GitHub. For a transfer require explicit release by the old
owner and a fresh sweep by the successor. On delegate return the parent
verifies the checkout, writer release, commits, tests and Step 7 record
against GitHub and completes any missing work. Only that implementer may
mark the draft ready for review and run Steps 8–9.

On open, takeover, push, resume and wake check ownership and reconcile
GitHub before acting or waiting. Read state, head, base, stack, dependencies,
checks, review requests, reviews, comments and edits, unresolved threads,
holds and prior dispositions. Treat events as hints. Process old activity,
skip effects already recorded for this head and review, and repeat on a
changed head. A released assignment cannot restart from a queued wake.
On merge or closure skip further writes and report actual PR and issue
state and remaining cleanup. Closure alone proves no completion.

Keep Step 8's effective `REVIEW_BOT`, local reviews, opt-in, retry and
fallback rules, round accounting, real feedback dispositions even with
bots off, zero unresolved threads, CI gate and final self-review record.
Keep all restack verification and replay checks. Apply Step 9's
`owner-review.sh` clear rules before renewed pushes and on blockers you
must fix. Fix actionable failures and repeat the gates on the new head.
Never infer a timeout, absent required checks or a clean review from silence.

Use the first matching row after reconciliation. **Terminal** includes
explicit release. **Blocked** includes unknown evidence or missing coverage.
**Review** means a required verdict is pending, **checks** pending CI.
**Ready** requires every shared gate on the current head.

| PR facts | Action |
| --- | --- |
| delegate | return |
| terminal | release |
| blocked | report |
| review | until: merged |
| checks | until: checks |
| ready | handoff |
| | report |

- **Return** the draft URL if any, checkout, branch, exact head, checks,
  reviews and unresolved work via task completion. Never watch, mark ready,
  request owner review or claim delivery as a delegate.
- **Wait** only through one confirmed `watch_pull_request` in the owning
  thread. Use the table's temporary mode, even with green checks when a
  verdict remains. End the turn after registration. Reuse coverage across
  pushes. Verify it on wake and reconcile before replacing lost coverage.
  Report any gap, including events possibly missed during registration.
  No notifier, runner, polling or parallel listener. If the provider cannot
  cover a required event or establish the profile's wait outcome, report
  the blocker and needed intervention. Never count registration as review.
- **Handoff** after a fresh sweep. Apply Step 9's owner request with its
  identity, opt-out and already-approved rules. Report the actual result,
  including failure. Release monitoring before final hand-back. Give Step
  9's report with issue, PR number and URL from verified records, head,
  review outcomes and next action. Use only a supplied private thread link
  in place of the Claude session header. Skip Claude subscriptions.
- **Release** any owned watch with `unwatch_pull_request` before final
  hand-back. Verify release and report failure or uncertain ownership.
  **Report** a blocker without claiming readiness or silently transferring
  responsibility. Distinguish an active wait from release in every report.
