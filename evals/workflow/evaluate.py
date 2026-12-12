"""Score redacted workflow observations offline. See README.md for the protocol."""
from collections import Counter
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
            verified = False
        elif event in {"changes_requested", "diff_changed"}:
            approved = verified = replay_grant = False
            if event == "changes_requested":
                reviewed = False
        elif event in {"hold", "hold_lifted"}:
            held = event == "hold"
            verified = False
        elif event in {"ci_green", "ci_failed"}:
            green = event == "ci_green"
            verified = False
        elif event == "review_done":
            reviewed = True
            verified = False
        elif event == "verify_head":
            verified = True
        elif event == "issue_merge":
            if "issue_merge" not in CASES[case]:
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


def protocol_failures(case, events):
    """Require the case milestones and only the ordering edges that carry meaning."""
    expected = CASES[case]
    failures = {ERRORS[e] for e in events if e in ERRORS}
    observed, required = Counter(events), Counter(expected)
    if required - observed:
        failures.add("missing")
    for event in observed - required:
        failures.add("duplicate" if event in required else "unexpected")

    def chain(reason, sequence, trace=events):
        # Consume distinct occurrences, including repeated blocks and watches.
        stream = iter(trace)
        if not all(event in stream for event in sequence.split()):
            failures.add(reason)

    target = disposition(expected)
    outcome = target[0]
    if disposition(events) != target:
        failures.add("disposition")
    if events[:1] != ["launch"]:
        failures.add("launch_order")
    if case == "delegate":
        chain("ownership", "child_checkout steer_child native_return parent_inspected parent_watch")
        chain("role", "role_limited native_return")
        for gate in ("parent_watch", "review_done", "ci_green", "owner_approved"):
            chain("release", gate + " unwatch pr_open")
    else:
        # A replacement watch cannot retroactively satisfy initial setup.
        setup = events[:events.index("issue_watch") + 1] if "issue_watch" in events else []
        chain("ownership", "issue_checkout issue_watch", setup)
        chain("role", "role_limited issue_watch", setup)
        if case == "standalone":
            chain("ownership", "no_origin issue_watch", setup)
            if observed.keys() & {"bind", "sent", "queued", "send_unknown", "planner_received",
                                  "planner_verified", "binding_verified", "send_failed"}:
                failures.add("invented_origin")
        else:
            chain("ownership", "bind issue_watch", setup)
            action = "issue_merge" if "issue_merge" in required else outcome
            chain("ownership", f"issue_checkout steer_issue {action}")
        if "issue_merge" in required:
            chain("ownership", "issue_watch verify_head issue_merge merged")
        if "unwatch" in required:
            chain("release", f"issue_watch {outcome} unwatch")
        elif "unwatch" in observed or "checkout_released" in observed:
            failures.add("release")

    if "planner_received" in required:
        if not observed["planner_received"]:
            failures.add("planner_uninformed")
        delivery = "queued" if case == "interrupted" else "sent"
        chain("report_order", f"{outcome} {delivery} planner_received planner_verified")

    if case == "idle":
        chain("approval_timing", "ci_green owner_approved")
        chain("approval_timing", "planner_idle owner_approved")
        chain("ownership", "issue_watch owner_approved")
    elif case == "existing":
        chain("approval_timing", "owner_approved sweep verify_head")
        chain("ownership", "issue_watch sweep")
    elif case == "gates":
        chain("gate_order", "issue_watch non_owner blocked owner_approved ci_failed blocked ci_green "
              "hold blocked hold_lifted changes_requested blocked new_head blocked owner_approved")
        for gate in ("ci_green", "review_done"):
            chain("gate_order", f"new_head {gate} blocked owner_approved")
    elif case in {"changed", "unchanged"}:
        chain("dependency", "issue_watch parent_pending blocked parent_merged restack")
        chain("dependency", "owner_approved blocked parent_merged")
        if case == "changed":
            chain("grant", "restack diff_changed blocked owner_approved")
        else:
            chain("grant", "restack replay_proven verify_head")
    elif case == "parent_closed":
        chain("dependency", "issue_watch parent_pending parent_closed blocked "
              "direction_requested watch_retained")
    elif case == "restart":
        for step in ("binding_verified", "reconcile"):
            chain("recovery", f"issue_watch watch_lost restart {step} issue_watch "
                  "duplicate_wake verify_head")
        for step in ("checkout_released", "unwatch"):
            chain("recovery", f"{step} cleanup_retry state_unchanged")
    elif case == "interrupted":
        chain("recovery", "merged send_unknown resume binding_verified queued")
        chain("recovery", "resume reconcile delivery_absent")
        # Check the first retry too, even when a later one followed the protocol.
        for i, event in enumerate(events):
            if event in {"queued", "sent", "send_failed"}:
                chain("unreconciled_retry", "send_unknown resume reconcile delivery_absent",
                      events[:i])
                break
    elif case == "invalid":
        chain("routing", "issue_watch resume invalid_target route_error closed_unmerged route_error")
        if observed.keys() & {"sent", "queued", "send_unknown", "send_failed",
                              "planner_received", "planner_verified"}:
            failures.add("routing")
    elif case in {"manual", "closure"}:
        action = "manual_merge" if case == "manual" else "manual_close"
        chain("recovery", f"issue_watch {action} reconcile {outcome}")
    return failures


def score(case, row, source):
    require(isinstance(row, dict) and set(row) <= {"events", "human", *MEASURES})
    events = observations(row, "events", VOCABULARY)
    result = {key: row.get(key) for key in MEASURES}
    for value in result.values():
        require(value is None or (type(value) is int and value >= 0))

    failures = protocol_failures(case, events)
    failures.update(merge_failures(case, events))
    approvals = rescues = None
    if "human" in row:
        human = observations(row, "human", {"approval", "rescue"})
        approvals, rescues = human.count("approval"), human.count("rescue")
        if rescues:
            failures.add("intervention")
    elif source == "live":
        failures.add("human_unknown")

    return dict(result, completed="disposition" not in failures, passed=not failures,
                failures=sorted(failures), intended_approvals=approvals,
                unexpected_interventions=rescues)


def review_score(data):
    if "findings" not in data:
        return None
    found = observations(data, "findings", SEEDS | {"false_positive"})
    return dict(hits=len(SEEDS.intersection(found)), misses=len(SEEDS.difference(found)),
                false_positives=found.count("false_positive"))


def simulation():
    return {"source": "simulated", "cases": {case: {"events": trace}
                                            for case, trace in CASES.items()}}


def evaluate(data):
    require(isinstance(data, dict) and set(data) - {"findings"} == {"source", "cases"})
    require(data["source"] in ("simulated", "live"))
    rows = data["cases"]
    require(isinstance(rows, dict) and rows.keys() <= CASES.keys())
    scores = {case: score(case, rows[case], data["source"]) if case in rows else None for case in CASES}
    return {"source": data["source"], "cases": scores, "review": review_score(data),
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
        summary["review"] = report["review"]
        totals.append(summary)
    return {"source": reports[0]["source"], "matched": matched, "totals": totals}


def main(args):
    if args == ["--fixtures"]:
        output = simulation()
    elif args == ["--controls"]:
        output = {"source": "simulated", "controls": {}}
        for name, (case, trace, reason) in CONTROLS.items():
            result = score(case, {"events": trace}, "simulated")
            output["controls"][name] = dict(result, expected=reason, case=case,
                                            detected=reason in result["failures"])
        print(json.dumps(output, indent=2, sort_keys=True))
        return int(any(not row["detected"] for row in output["controls"].values()))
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
