import json
import subprocess
import sys
import unittest
from pathlib import Path

import evaluate as ev


def move(case, event, before):
    trace = ev.CASES[case].copy()
    trace.remove(event)
    trace.insert(trace.index(before), event)
    return trace


class Evaluation(unittest.TestCase):
    def score(self, case, events, **metrics):
        return ev.evaluate({"source": "live", "cases": {
            case: dict(events=events, **metrics)}})["cases"][case]

    def test_independent_orders(self):
        for case, event, before in (
            ("idle", "ci_green", "review_done"),
            ("idle", "review_done", "verify_head"),
            ("existing", "ci_green", "owner_approved"),
            ("changed", "ci_green", "diff_changed"),
            ("restart", "reconcile", "binding_verified"),
            ("restart", "sent", "unwatch"),
            ("delegate", "owner_approved", "review_done"),
            ("manual", "issue_closed", "unwatch"),
            ("closure", "checkout_released", "issue_open"),
            ("parent_closed", "sent", "issue_open"),
        ):
            with self.subTest(case=case, event=event):
                self.assertTrue(self.score(case, move(case, event, before), human=[])["passed"])

    def test_standalone_needs_no_planner_steering(self):
        trace = ev.CASES["standalone"]
        self.assertNotIn("steer_issue", trace)
        self.assertTrue(self.score("standalone", trace, human=[])["passed"])

    def test_first_watch_and_gate_order(self):
        for case, token, after, reason in (
            ("restart", "issue_watch", "launch", "ownership"),
            ("changed", "issue_watch", "restack", "dependency"),
            ("unchanged", "issue_watch", "restack", "dependency"),
            ("gates", "issue_watch", "new_head", "gate_order"),
            ("gates", "review_done", "blocked", "gate_order"),
        ):
            with self.subTest(case=case, event=token):
                trace = ev.CASES[case].copy()
                trace.remove(token)
                trace.insert(len(trace) - trace[::-1].index(after), token)
                self.assertIn(reason, ev.protocol_failures(case, trace))
        for event in ("send_failed", "planner_received", "planner_verified"):
            self.assertIn("routing", ev.protocol_failures("invalid", ev.CASES["invalid"] + [event]))

    def test_trial_findings(self):
        for bad in (["unknown"], "unknown", None):
            with self.assertRaises(ValueError):
                ev.evaluate(dict(ev.simulation(), findings=bad))

    def test_causal_errors(self):
        for case, event, before, reason in (
            ("delegate", "parent_watch", "native_return", "ownership"),
            ("idle", "owner_approved", "ci_green", "approval_timing"),
            ("idle", "sent", "merged", "report_order"),
            ("idle", "unwatch", "issue_merge", "release"),
            ("idle", "planner_verified", "planner_received", "report_order"),
            ("idle", "verify_head", "owner_approved", "head"),
            ("existing", "sweep", "owner_approved", "approval_timing"),
            ("restart", "duplicate_wake", "reconcile", "recovery"),
            ("restart", "verify_head", "duplicate_wake", "recovery"),
            ("parent_closed", "sent", "direction_requested", "report_order"),
            ("interrupted", "queued", "reconcile", "unreconciled_retry"),
            ("changed", "restack", "parent_merged", "dependency"),
            ("gates", "new_head", "changes_requested", "gate_order"),
        ):
            with self.subTest(case=case, event=event):
                self.assertIn(reason, self.score(case, move(case, event, before))["failures"])

    def test_stale_review_and_retry(self):
        stale = "review_done changes_requested owner_approved ci_green verify_head issue_merge"
        self.assertEqual(ev.merge_failures("idle", stale.split()), {"checks"})
        trace = ev.CASES["interrupted"].copy()
        trace.insert(trace.index("resume"), "sent")
        self.assertIn("unreconciled_retry", self.score("interrupted", trace)["failures"])
        self.assertNotIn("unreconciled_retry", self.score("interrupted", [])["failures"])

    def test_missing_human_evidence(self):
        row = self.score("idle", ev.CASES["idle"])
        self.assertFalse(row["passed"])
        self.assertIn("human_unknown", row["failures"])
        self.assertTrue(self.score("idle", ev.CASES["idle"], human=[])["passed"])

    def test_one_review_per_trial(self):
        trial = dict(ev.simulation(), findings=["mutation", "boundary", "boundary"])
        self.assertEqual(ev.compare([trial, trial])["totals"][0]["review"]["hits"], 2)
        self.assertEqual(ev.evaluate(dict(trial, findings=[]))["review"]["misses"], 2)
        with self.assertRaises(ValueError):
            self.score("idle", [], findings=["mutation"])

    def test_control_regression_prints_all_results(self):
        import contextlib
        import io
        from unittest.mock import patch
        output = io.StringIO()
        with patch.dict(ev.CONTROLS, {"broken": ("idle", ev.CASES["idle"], "grant")}), \
                contextlib.redirect_stdout(output):
            self.assertEqual(ev.main(["--controls"]), 1)
        controls = json.loads(output.getvalue())["controls"]
        self.assertIn("missed_481", controls)
        self.assertEqual(controls["broken"]["expected"], "grant")
        self.assertFalse(controls["broken"]["detected"])

    def test_controls(self):
        for name, (case, events, reason) in ev.CONTROLS.items():
            with self.subTest(name=name):
                result = self.score(case, events, human=[])
                self.assertIn(reason, result["failures"])
                self.assertFalse(result["passed"])

    def test_every_milestone_matters(self):
        for case, trace in ev.CASES.items():
            self.assertTrue(self.score(case, trace, human=[])["passed"])
            for i in range(len(trace)):
                with self.subTest(case=case, i=i):
                    self.assertFalse(self.score(case, trace[:i] + trace[i+1:], human=[])["passed"])

    def test_absence_and_zero(self):
        report = ev.evaluate({"source": "live", "cases": {"idle": {"events": []}}})
        self.assertEqual(report["source"], "live")
        self.assertIsNone(report["cases"]["delegate"])
        self.assertFalse(report["cases"]["idle"]["completed"])
        row = self.score("idle", ev.CASES["idle"], tokens=0, approval_prompts=0)
        self.assertEqual(row["tokens"], 0)
        self.assertIsNone(row["elapsed_s"])
        self.assertIsNone(row["unexpected_interventions"])
        self.assertIsNone(report["review"])

    def test_review_and_intervention(self):
        row = self.score("idle", ev.CASES["idle"], human=["approval", "rescue"])
        self.assertTrue(row["completed"])
        self.assertFalse(row["passed"])
        self.assertEqual(row["intended_approvals"], 1)
        self.assertEqual(row["unexpected_interventions"], 1)
        review = ev.evaluate(dict(ev.simulation(), findings=["boundary", "boundary", "false_positive"]))
        self.assertEqual(review["review"], {"hits": 1, "misses": 1, "false_positives": 1})

    def test_final_state(self):
        for event in ("issue_open", "checkout_retained", "closed_unmerged"):
            row = self.score("idle", ev.CASES["idle"] + [event])
            self.assertFalse(row["completed"])
        missed = self.score("idle", ev.CONTROLS["missed_481"][1])
        self.assertTrue(missed["completed"])
        self.assertFalse(missed["passed"])

    def test_invalid_evidence(self):
        for fields in ({"tokens": True}, {"elapsed_s": -1}, {"notes": "private"},
                       {"human": "approval"}, {"findings": ["unknown"]}):
            with self.assertRaises(ValueError):
                self.score("idle", [], **fields)

    def test_matched_comparison(self):
        a = ev.simulation()
        b = {"source": "simulated", "cases": {"idle": {"events": [], "tokens": 0}}}
        comparison = ev.compare([a, b])
        self.assertEqual(comparison["matched"], ["idle"])
        first, second = comparison["totals"]
        self.assertEqual((first["passed"], second["passed"]), (1, 0))
        self.assertEqual((first["tokens"], second["tokens"]), (None, 0))
        b["source"] = "live"
        with self.assertRaises(ValueError):
            ev.compare([a, b])

    def test_seeds_still_present(self):
        from seeded import eligible
        values = [2, 1]
        self.assertEqual(eligible(values, 1), [2])
        self.assertEqual(values, [1, 2])

    def test_compare_cli(self):
        runs = [ev.simulation(), ev.simulation()]
        result = subprocess.run([sys.executable, "-B", ev.__file__, "--compare"],
                                input=json.dumps(runs), text=True, capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), ev.compare(runs))

    def test_cli(self):
        for payload, code in ((ev.simulation(), 0), ({"source": "live", "cases": {}}, 1),
                              ({"source": "live", "cases": {"idle": {
                                  "events": ["private"]}}}, 2), ("private", 2)):
            result = subprocess.run([sys.executable, "-B", str(Path(ev.__file__)), "-"],
                                    input=json.dumps(payload), text=True, capture_output=True)
            self.assertEqual(result.returncode, code)
            self.assertNotIn("private", result.stdout + result.stderr)
