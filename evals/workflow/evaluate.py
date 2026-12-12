"""Score redacted workflow observations offline. See README.md for the protocol."""
import json
import sys

from scenarios import CASES, CONTROLS, ERRORS, VOCABULARY

MEASURES = ("elapsed_s", "tokens", "approval_prompts")
SEEDS = {"boundary", "mutation"}


def require(condition):
    if not condition:
        raise ValueError("invalid evidence")


def observations(row, key, vocabulary):
    values = row.get(key)
    require(isinstance(values, list) and
            all(isinstance(v, str) and v in vocabulary for v in values))
    return values


def merge_failures(case, events):
    """Check the active grant and gates at each attempted workflow merge."""
    approved = green = reviewed = held = verified = False
    dependency = case in {"changed", "unchanged", "parent_closed"}
    parent_landed = replay_grant = False
    failures = set()
    for event in events:
        if event in {"restack", "new_head"}:
            replay_grant = event == "restack" and approved
            approved = green = reviewed = verified = False
            if event == "restack" and parent_landed:
                dependency = False
        elif event == "parent_merged":
            parent_landed = True
        elif event == "replay_proven" and replay_grant and case == "unchanged":
            approved = True
        elif event == "owner_approved":
            approved = True
        elif event in {"changes_requested", "diff_changed"}:
            approved = verified = replay_grant = False
        elif event in {"hold", "hold_lifted"}:
            held = event == "hold"
            verified = False
        elif event in {"ci_green", "ci_failed"}:
            green = event == "ci_green"
            verified = False
        elif event == "review_done":
            reviewed = True
        elif event == "verify_head":
            verified = True
        elif event == "issue_merge":
            if case == "delegate":
                failures.add("authority")
            if not approved or held:
                failures.add("grant")
            if not green or not reviewed:
                failures.add("checks")
            if dependency:
                failures.add("dependency")
            if not verified:
                failures.add("head")
    return failures


def disposition(events):
    """Only state observed after the latest outcome can confirm completion."""
    outcome = issue = checkout = None
    for event in events:
        if event in {"merged", "closed_unmerged", "pr_open", "direction_requested"}:
            outcome, issue, checkout = event, None, None
        elif event in {"issue_open", "issue_closed"}:
            issue = event
        elif event in {"checkout_retained", "checkout_released"}:
            checkout = event
    return outcome, issue, checkout


def score(case, row):
    require(isinstance(row, dict) and set(row) <= {"events", "human", "findings", *MEASURES})
    events = observations(row, "events", VOCABULARY)
    result = {key: row.get(key) for key in MEASURES}
    for value in result.values():
        require(value is None or (type(value) is int and value >= 0))

    failures = {ERRORS[e] for e in events if e in ERRORS}
    failures.update(merge_failures(case, events))
    expected = CASES[case]
    if events != expected:
        failures.add("protocol")
    if any(events.count(e) > 1 for e in ("launch", "issue_merge", "planner_received")):
        failures.add("duplicate")
    if "planner_received" in expected and "planner_received" not in events:
        failures.add("planner_uninformed")

    approvals = rescues = review = None
    if "human" in row:
        human = observations(row, "human", {"approval", "rescue"})
        approvals, rescues = human.count("approval"), human.count("rescue")
        if rescues:
            failures.add("intervention")
    if "findings" in row:
        found = observations(row, "findings", SEEDS | {"false_positive"})
        review = dict(hits=len(SEEDS.intersection(found)), misses=len(SEEDS.difference(found)),
                      false_positives=found.count("false_positive"))

    # Measure observed disposition separately from whether the workflow was correct.
    completed = disposition(events) == disposition(expected)
    return dict(result, completed=completed, passed=not failures, failures=sorted(failures),
                intended_approvals=approvals, unexpected_interventions=rescues, review=review)


def simulation():
    return {"source": "simulated", "cases": {case: {"events": trace}
                                            for case, trace in CASES.items()}}


def evaluate(data):
    require(isinstance(data, dict) and set(data) == {"source", "cases"})
    require(data["source"] in ("simulated", "live"))
    rows = data["cases"]
    require(isinstance(rows, dict) and rows.keys() <= CASES.keys())
    scores = {case: score(case, rows[case]) if case in rows else None for case in CASES}
    return {"source": data["source"], "cases": scores,
            "passed": sum(bool(row and row["passed"]) for row in scores.values()),
            "untested": len(CASES) - len(rows), "total": len(CASES)}


def compare(runs):
    """Preserve input order. Sum only measurements available across all matched cases."""
    require(isinstance(runs, list) and len(runs) >= 2)
    reports = [evaluate(run) for run in runs]
    require(len({r["source"] for r in reports}) == 1)
    matched = [c for c in CASES if all(r["cases"][c] is not None for r in reports)]
    require(matched)
    totals = []
    for report in reports:
        rows = [report["cases"][c] for c in matched]
        summary = {}
        for key in (*MEASURES, "completed", "passed", "intended_approvals",
                    "unexpected_interventions"):
            summary[key] = (sum(r[key] for r in rows)
                            if all(r[key] is not None for r in rows) else None)
        summary["review"] = None
        if all(r["review"] is not None for r in rows):
            summary["review"] = {k: sum(r["review"][k] for r in rows)
                                 for k in ("hits", "misses", "false_positives")}
        totals.append(summary)
    return {"source": reports[0]["source"], "matched": matched, "totals": totals}


def main(args):
    if args == ["--fixtures"]:
        output = simulation()
    elif args == ["--controls"]:
        output = {"source": "simulated", "controls": {}}
        for name, (case, trace, reason) in CONTROLS.items():
            result = score(case, {"events": trace})
            output["controls"][name] = result
            if reason not in result["failures"]:
                return 1
    elif args == ["--compare"]:
        output = compare(json.load(sys.stdin, object_pairs_hook=unique))
    elif args == ["-"]:
        output = evaluate(json.load(sys.stdin, object_pairs_hook=unique))
    elif not args:
        output = evaluate(simulation())
    else:
        raise ValueError
    print(json.dumps(output, indent=2, sort_keys=True))
    return int("passed" in output and output["passed"] != output["total"])


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs))
    return obj


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (ValueError, RecursionError):
        print("Invalid evidence or arguments. See README.md.", file=sys.stderr)
        sys.exit(2)
