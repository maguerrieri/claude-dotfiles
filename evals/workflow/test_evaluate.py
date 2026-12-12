import json
import subprocess
import sys
import unittest
from pathlib import Path

import evaluate as ev


class Evaluation(unittest.TestCase):
    def score(self, case, events, **metrics):
        return ev.evaluate({"source": "live", "cases": {
            case: dict(events=events, **metrics)}})["cases"][case]

    def test_controls(self):
        for name, (case, events, reason) in ev.CONTROLS.items():
            with self.subTest(name=name):
                result = self.score(case, events)
                self.assertIn(reason, result["failures"])
                self.assertFalse(result["passed"])

    def test_every_milestone_matters(self):
        for case, trace in ev.CASES.items():
            self.assertTrue(self.score(case, trace)["passed"])
            for i in range(len(trace)):
                with self.subTest(case=case, i=i):
                    self.assertFalse(self.score(case, trace[:i] + trace[i+1:])["passed"])

    def test_absence_and_zero(self):
        report = ev.evaluate({"source": "live", "cases": {"idle": {"events": []}}})
        self.assertEqual(report["source"], "live")
        self.assertIsNone(report["cases"]["delegate"])
        self.assertFalse(report["cases"]["idle"]["completed"])
        row = self.score("idle", ev.CASES["idle"], tokens=0, approval_prompts=0)
        self.assertEqual(row["tokens"], 0)
        self.assertIsNone(row["elapsed_s"])
        self.assertIsNone(row["unexpected_interventions"])
        self.assertIsNone(row["review"])

    def test_review_and_intervention(self):
        row = self.score("idle", ev.CASES["idle"], human=["approval", "rescue"],
                         findings=["boundary", "boundary", "false_positive"])
        self.assertTrue(row["completed"])
        self.assertFalse(row["passed"])
        self.assertEqual(row["intended_approvals"], 1)
        self.assertEqual(row["unexpected_interventions"], 1)
        self.assertEqual(row["review"], {"hits": 1, "misses": 1, "false_positives": 1})
        self.assertEqual(self.score("idle", [], findings=[])["review"]["misses"], 2)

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

    def test_cli(self):
        for payload, code in ((ev.simulation(), 0), ({"source": "live", "cases": {}}, 1),
                              ({"source": "live", "cases": {"idle": {
                                  "events": ["private"]}}}, 2), ("private", 2)):
            result = subprocess.run([sys.executable, str(Path(ev.__file__)), "-"],
                                    input=json.dumps(payload), text=True, capture_output=True)
            self.assertEqual(result.returncode, code)
            self.assertNotIn("private", result.stdout + result.stderr)
