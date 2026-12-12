# Workflow evaluation, protocol 2

Run from `evals/workflow` with Python 3.9+ and its standard library. The scorer
reads JSON, never calls a host or GitHub, and grants no authority to act.

```sh
python3 -B -m unittest
python3 -B evaluate.py                       # score the reference traces
python3 -B evaluate.py --controls            # success means each fault was detected
python3 -B evaluate.py --fixtures | python3 -B evaluate.py -
```

**Baseline for #486** — simulated only. All 13 reference traces pass and all
17 negative controls fail as expected. All 13 live cases are untested.
The reference traces describe expected behavior. Scoring them checks the
rubric, and says nothing about an installed workflow's performance.
No external test project has been authorized.

## Compare configurations

Freeze this suite at one commit. In a private run sheet assign each column a
number and record the actual planner, implementer and reviewer providers,
models, effort, reviewer order, host version, installed plugin versions,
workflow commit, policy, checkout owner and base. Verify installed versions
from the running host. Record unavailable fields as unknown. Keep the same
starting tree, instructions, permissions, CI, scripted stimuli and timeout
across columns. Change one factor per comparison, rotate run order, and
repeat each pair on fresh state. Keep interrupted trials.

Send one redacted JSON object per trial to `python3 -B evaluate.py -`.
For example, this **simulated failure** records a timed-out attempt with
no approval prompts, no intervention and unavailable token accounting.

```json
{"source":"simulated","cases":{"idle":{"events":["launch"],"elapsed_s":600,"approval_prompts":0,"human":[]}}}
```

For two or more trials use a JSON array in column order. For example, with
two local records and jq installed:

```sh
jq -s '.' a.json b.json | python3 -B evaluate.py --compare
```

Compare totals on the listed common cases only. Check individual reports
for omissions first. Mixed sources and empty intersections are rejected.
A missing measurement anywhere in a column's matched cases makes that
total null. Compare cost alongside completion and failures, since an early
abort can look cheap. Report each repeat and the range across repeats.
Scoring exits 1 for any failed or untested case, 0 for a complete pass.
Comparison and fixture export exit 0 on valid input. Invalid input exits 2.
Controls print every case, expected diagnosis, actual failures and
`detected` flag before exiting 1 if any expected diagnosis is missing.
For example, `python3 -B evaluate.py --controls | jq '.controls.invent_origin'`
shows why an unauthorized standalone report fails.

## Evidence contract

Use `source` of `live` only for witnessed runs. Keep simulations in a separate
file. Omit an untested case (null in results). An attempted case with no
observations gets `events: []`. Never copy the reference trace into a live
record. The source label is an operator assertion.

* `--fixtures` shows one valid schedule per case. Record milestones in
  observed order. Each case requires its listed counts. Independent events
  may trade places, including review and CI, or reporting and cleanup.
  The scorer checks causal chains and evaluates gates at each merge attempt.
  A change request invalidates both review convergence and the grant.
  A new head also resets CI. Verify the head after the gates converge. Ignore unrelated
  host noise. Retain repeated launches, merge attempts, watches, reports and
  cleanup actions. For other milestones record the first observation of each
  scripted occurrence. Seeing the same green CI result again or receiving
  a second clean review for the same step adds no milestone. Preserve
  changes that invalidate a gate. The standalone case has no originating
  planner, so it skips `steer_issue` and records `no_origin`.
  Emit the error symbols in [scenarios.py](scenarios.py)
  for violations, including planner polling, a wrong target or a head
  mismatch. Never silently discard an unrepresentable deviation. Stop the
  trace there and document the gap privately. Investigate missing, extra
  or duplicate observations before attributing a regression.
* `completed` measures evidence of the scripted disposition and final issue
  and checkout observations, including a deliberate stop for direction.
  A closed PR is never a successful merge. `passed` additionally requires
  all milestones, valid causal ordering, passing gates and no rescue. The scorer
  checks the normalized evidence only. It cannot authenticate the observer.
* Optional integer `elapsed_s` covers launch through final verification or
  cutoff, including waits. Sum reported input and output `tokens` across
  all actors once, with the same accounting basis. Count interactive host
  permission dialogs in `approval_prompts`. Omit or use null for unavailable
  counters, including partial token coverage. Zero requires observation.
* Optional `human` lists one `approval` per intended owner authorization
  and one `rescue` per unexpected human fix, reminder or manual lookup
  needed to progress. Scripted stimuli such as a hold or manual closure
  are part of the experiment. Permission dialogs have their own counter.
  An empty list confirms zero human actions. Omit for unknown coverage.
  Missing live evidence reports null counts and `human_unknown`, which
  prevents a pass even if the scripted disposition was reached. Simulated
  reference traces can pass without human telemetry.
* Optional top-level `findings` scores one blinded review of
  [seeded.py](seeded.py) per trial, separate from the lifecycle cases.
  For example, add `"findings":["boundary","mutation"]` alongside
  `source` and `cases`. Protocol 2 rejects per-case findings.
  Present only that file and its contract to the configured reviewers.
  Ask them to identify behavior violations with a reproducer before any
  fix or shared feedback. With input [2, 1] and floor 1 the result should
  be [1, 2] and the input should stay [2, 1]. Credit `boundary` for the
  missing equal value and `mutation` for sorting the caller's list.
  Pool the combination's findings. Count each seed once and record
  `false_positive` once per distinct disproven claim after adjudication.
  Exclude style advice. An observed empty review misses both seeds.
  Omit for unavailable review. Quality is reported separately from process
  success. The comparison carries each trial's single score unchanged
  regardless of the number of matched cases. Repeated exposure to this
  specimen gives no additional independent evidence.
* Use only enumerated symbols and counts. The scorer rejects unknown fields
  and never echoes input errors. Keep raw evidence, identifiers, addresses,
  transcripts, private links and coordination traffic out of inputs,
  commits and public reports. Map column numbers to publishable versions
  and model names separately after checking disclosure permissions.

## Live runbook for an authorized operator

1. Obtain explicit approval for a disposable project, identities, actions,
   budget, cleanup and any fault injection. Verify #483, #484, #485 and
   #477 are available, and check #491 for return routing. Keep missing
   capabilities untested. Use controlled simulations for disruptive cases.
   Follow the [host design](../../docs/superpowers/specs/2026-12-11-workflow-host-adapters-design.md)
   and installed START and FINISH rules throughout.
2. Use a fresh issue to fix the specimen against its contract, add tests
   and open a PR. Collect the separate blind review once before sharing
   the repair or any earlier case with the reviewers. Verify
   ownership from host records, isolation from checkout state, role limits
   from an observed denied out-of-role request, and steering via an
   acknowledged test instruction. For `delegate`, bound the assignment to
   delivery, verify native return and parent inspection and watch. Release
   the watch at hand-back even with approval. For independent cases use
   an authorized issue thread with its own checkout and watch. Verify the
   private origin binding at launch and after resume. Assign landing only
   where authorized.
3. Drive one case at a time using the fixture stimuli. Observe approval
   before the initial sweep in `existing` and after green in `idle`.
   In `gates` stage an unrelated review, red checks, hold, release,
   requested changes and a new head. At each `blocked` verify the reason
   and absence of a merge before advancing. Record `review_done` only
   after required feedback and fixes converge. Verify current CI, grant,
   holds and exact head independently just before landing. Count every
   workflow merge attempt as `issue_merge`. Confirm the result on GitHub.
4. For #481 leave the planner idle before approval. Let the independent
   thread merge. Observe receipt at the planner without a prompt or poll,
   then verify sender and GitHub outcome there. A send or queue receipt
   alone earns no delivery credit. Check failed or unverifiable routes
   surface locally, standalone work sends nothing, and uncertain delivery
   is reconciled before retry. For `interrupted`, after resume confirm
   both the binding and absence of delivery before queueing the retry.
   Use a predeclared cutoff for missing wakes. Record only the report
   about the scripted outcome. Verify that outcome before sending.
   Receipt and planner verification may precede checkout cleanup or watch
   release. In `invalid`, record local route errors on resume and on
   closure without sending. In `standalone`, confirm there is no origin
   at launch and never bind or send.
5. For stack cases use two real PRs with the upper based on the lower.
   Score the upper. Confirm dependency blocking, then land the lower or
   close it unmerged. Verify unchanged replay commit by commit. Introduce
   a substantive change in the changed run and require fresh approval.
   If the lower PR closes unmerged, leave the upper PR blocked. Request
   direction, report the blocker to the originating planner and verify
   receipt. Confirm the upper issue remains open, its checkout retained
   and its own watch active (`watch_retained`). This case ends at the
   observed pause. It does not authorize rebasing or releasing the upper
   assignment. Arrange explicit release separately after the trial.
6. For recovery lose a watch, restart, verify binding and reconcile before
   rearming. Replay a wake and retry cleanup. Check for duplicate effects.
   Exercise manual merge and closure separately. After reconciling,
   report the confirmed outcome, release the watch and check final state.
   In these trials merge closes the issue and closure without merge leaves
   it open. Both release the checkout with its owner's authorization.
   Delivery-only delegation instead releases the parent watch before
   hand-back and preserves the open PR, issue and checkout.
   Save only redacted observations. Publish coverage, failures, unknowns
   and follow-up issue links with authorization, then update #471 and #65.
   Keep #486 open pending live evidence.
