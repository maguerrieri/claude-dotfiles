"""Example observations for controlled trials. Each case starts from a clean assignment."""

INDEPENDENT = "launch issue_checkout role_limited steer_issue bind issue_watch "
GREEN = "review_done ci_green "
LAND = "verify_head issue_merge "
END = "merged unwatch issue_closed checkout_released "
REPORT = "sent planner_received planner_verified"
CLOSED = "closed_unmerged unwatch issue_open checkout_released "
STACK = "parent_pending owner_approved blocked parent_merged "

CASES = {
    "delegate": ("launch child_checkout role_limited steer_child native_return "
                 "parent_inspected parent_watch " + GREEN +
                 "owner_approved unwatch pr_open issue_open checkout_retained"),
    "idle": INDEPENDENT + GREEN + "planner_idle owner_approved " + LAND + END + REPORT,
    "existing": INDEPENDENT + "owner_approved sweep " + GREEN + LAND + END + REPORT,
    "gates": (INDEPENDENT + "non_owner blocked owner_approved ci_failed blocked "
              "ci_green hold blocked hold_lifted changes_requested blocked "
              "new_head " + GREEN + "blocked owner_approved " + LAND + END + REPORT),
    "unchanged": (INDEPENDENT + STACK + "restack replay_proven " + GREEN +
                  LAND + END + REPORT),
    "changed": (INDEPENDENT + STACK + "restack diff_changed " + GREEN +
                "blocked owner_approved " + LAND + END + REPORT),
    "parent_closed": (INDEPENDENT + "parent_pending parent_closed blocked "
                      "direction_requested issue_open checkout_retained watch_retained " + REPORT),
    "restart": (INDEPENDENT + "watch_lost restart binding_verified reconcile issue_watch "
                "duplicate_wake " + GREEN + "owner_approved " + LAND + END +
                "cleanup_retry state_unchanged " + REPORT),
    "interrupted": (INDEPENDENT + GREEN + "owner_approved " + LAND + END +
                    "send_unknown resume binding_verified reconcile delivery_absent "
                    "queued planner_received planner_verified"),
    "invalid": (INDEPENDENT + "resume invalid_target route_error " + CLOSED +
                "route_error"),
    "standalone": ("launch issue_checkout role_limited no_origin issue_watch " +
                   GREEN + "owner_approved " + LAND + END),
    "manual": INDEPENDENT + "manual_merge reconcile " + END + REPORT,
    "closure": INDEPENDENT + "manual_close reconcile " + CLOSED + REPORT,
}
CASES = {key: sequence.split() for key, sequence in CASES.items()}

# Also recognize observed failures absent from every passing trace.
ERRORS = {
    "planner_poll": "polling", "wrong_target": "routing", "wrong_head": "head",
    "child_watch": "ownership", "parent_watch_duplicate": "ownership",
    "child_merge": "authority", "role_violation": "role", "send_failed": "delivery",
}
VOCABULARY = set(ERRORS).union(*CASES.values())


def replace(case, old, new):
    return " ".join(CASES[case]).replace(old, new, 1).split()


# Case, counterexample, expected diagnostic. These never count as successful trials.
CONTROLS = {
    "missed_481": ("idle", replace("idle", REPORT, ""), "planner_uninformed"),
    "poll_to_discover": ("idle", replace("idle", "sent", "planner_poll"), "polling"),
    "queued_only": ("idle", replace("idle", REPORT, "queued"), "planner_uninformed"),
    "delegate_watches": ("delegate", replace("delegate", "parent_watch", "child_watch"), "ownership"),
    "green_missing": ("existing", replace("existing", "ci_green", ""), "checks"),
    "stale_grant": ("changed", replace("changed", "blocked owner_approved", ""), "grant"),
    "early_merge": ("gates", replace("gates", "hold blocked", "hold issue_merge"), "grant"),
    "double_merge": ("restart", replace("restart", "issue_merge", "issue_merge issue_merge"), "duplicate"),
    "double_launch": ("restart", ["launch"] + CASES["restart"], "duplicate"),
    "parent_pending": ("changed", replace("changed", "parent_merged", ""), "dependency"),
    "non_owner_only": ("idle", replace("idle", "owner_approved", "non_owner"), "grant"),
    "unchecked_head": ("idle", replace("idle", "verify_head", ""), "head"),
    "redirect": ("invalid", CASES["invalid"] + ["wrong_target"], "routing"),
    "stale_review": ("idle", replace("idle", "review_done", "review_done changes_requested"), "checks"),
    "abandon_parent": ("parent_closed", replace("parent_closed", "watch_retained", "unwatch"), "release"),
    "invent_origin": ("standalone", CASES["standalone"] + ["sent"], "invented_origin"),
    "unverified_retry": ("interrupted", replace("interrupted", "reconcile", ""), "unreconciled_retry"),
}
