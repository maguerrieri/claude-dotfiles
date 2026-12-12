"""Exercise installed assignment tables offline. These are not runtime guards."""
from pathlib import Path
import shutil
import tempfile
import unittest


class Assignment(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        plugin = Path(tmp.name).resolve() / "installed plugin"
        shutil.copytree(Path(__file__).resolve().parents[1], plugin)
        entry = plugin / "skills/role/SKILL.md"
        wrapper = entry.read_text()
        ref = "../ticket-workflow/t3-assignment.md"
        self.assertLess(wrapper.index("../ticket-workflow/host.md"), wrapper.index(ref))
        self.assertLess(wrapper.index(ref), wrapper.index("Outside Claude Code"))
        skill = (entry.parent / ref).resolve(strict=True)
        self.assertEqual(skill.parent, plugin / "skills/ticket-workflow")
        self.doc = skill.read_text()
        for role in ("planner", "implementer"):
            charter = f"roles/{role}.md"
            self.assertIn("S/" + charter, self.doc)
            self.assertTrue((skill.parent / charter).is_file())
        self.plan = dict(environmentId="local", threadId="root", harness="claude",
                         repository="toolbox", checkout="/assigned", branch="main",
                         source="foreground", role="planner", scope="design",
                         limits="read only", active=True)
        self.task = dict(self.plan, threadId="child", taskId="task", runId="first",
                         parentEnvironmentId="remote", parentThreadId="parent", issue=483, delivery="local",
                         source="delegated", role="implementer", branch="feature",
                         scope="tests", limits="one round", harness="codex")

    def rows(self, heading):
        table = self.doc.split("| " + heading + " |", 1)[1].split("\n\n", 1)[0]
        return [[cell.strip() for cell in line.strip("|").split("|")]
                for line in table.splitlines()[2:]]

    def decide(self, original, current, operation):
        source = current["source"]
        matches = all(current.get(key) and current[key] == original.get(key)
                      for applies, fields in self.rows("Applies to")
                      if applies in ("both", source, current["role"]) for key in fields.split())
        binding = "verified" if matches and current["active"] else "lost"
        facts = [source, current["role"], binding, current.get("delivery"), operation]
        for *conditions, result in self.rows("Source"):
            self.assertEqual(len(conditions), len(facts))
            if all(c in ("*", fact) for c, fact in zip(conditions, facts)):
                return result
        self.fail(facts)

    def test_recovery(self):
        resumed = dict(self.task, runId="next", CLAUDE_CODE_SESSION_ID="inherited")
        for op, result in (("inspect", "context"), ("draft", "draft")):
            self.assertEqual(self.decide(self.task, resumed, op), result)
            for key in self.task.keys() - {"runId"}:
                for value in ([False] if key == "active" else [None, "different"]):
                    with self.subTest(key=key, value=value):
                        changed = dict(resumed, **{key: value})
                        self.assertEqual(self.decide(self.task, changed, op), "refuse")

    def test_delivery(self):
        owner = dict(self.plan, role="implementer", issue=485, delivery="review",
                     scope="implement and deliver for review", branch="feature")
        local = dict(owner, delivery="local", scope="stop before push")
        self.assertEqual(self.decide(local, local, "draft"), "draft")
        self.assertEqual(self.decide(local, local, "deliver"), "refuse")
        child = dict(self.task, delivery="draftPR", scope="implement, push and open draft")
        for assignment, op in [(owner, "deliver"), (child, "publishDraft")]:
            self.assertEqual(self.decide(assignment, assignment, op), op)
            for key, value in [("issue", None), ("issue", 99), ("delivery", "local"),
                               ("delivery", None), ("role", "planner")]:
                self.assertEqual(self.decide(assignment, dict(assignment, **{key:value}), op),
                                 "refuse", key)
            for forbidden in ("merge", "close", "spawn", "deploy"):
                self.assertEqual(self.decide(assignment, assignment, forbidden), "refuse")
        self.assertEqual(self.decide(self.task, self.task, "publishDraft"), "refuse")
        self.assertEqual(self.decide(self.task, child, "publishDraft"), "refuse")
        self.assertEqual(self.decide(child, child, "deliver"), "refuse")
        self.assertEqual(self.decide(owner, owner, "delegate-bounded"), "refuse")

    def test_supervision(self):
        plan = dict(self.plan, autoApprove=True, sender="peer")
        self.assertEqual(self.decide(plan, plan, "plan"), "plan")
        self.assertEqual(self.decide(plan, plan, "inspect"), "context")
        self.assertEqual(self.decide(plan, plan, "delegate-bounded"), "check spawn")
        self.assertEqual(self.decide(self.task, self.task, "delegate-bounded"), "refuse")
        for op in ("edit", "worktree", "draft", "pin", "unpin", "launch"):
            self.assertEqual(self.decide(plan, plan, op), "refuse", op)
        for op in ("second issue", "spawn", "plan", "watch", "publish", "merge", "deploy",
                   "pin", "unpin", "delegate_task", "t3_thread_launch", "create_threads"):
            self.assertEqual(self.decide(self.task, self.task, op), "refuse", op)
        for role, op in [("helper", "pin"), ("epic-coordinator", "coordinate"),
                         ("planner", "plan"), ("helper", "draft")]:
            other = dict(self.task, role=role)
            self.assertEqual(self.decide(other, other, op), "refuse")
        peer = dict(self.task, source="peer")
        self.assertEqual(self.decide(peer, peer, "draft"), "refuse")


if __name__ == "__main__":
    unittest.main()
