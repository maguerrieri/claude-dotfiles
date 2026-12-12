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
        self.assertIn("empty or literal", wrapper)
        self.assertIn("argument-hint: <show", wrapper)
        skill = (entry.parent / ref).resolve(strict=True)
        self.assertEqual(skill.parent, plugin / "skills/ticket-workflow")
        self.doc = skill.read_text()
        self.entry = (skill.parent / "SKILL.md").read_text()
        self.phase = (skill.parent / "phases/t3-start.md").read_text()
        spawn = Path(tmp.name) / "separate spawn"
        shutil.copytree(Path(__file__).resolve().parents[2] / "spawn", spawn)
        self.backend = (spawn / "skills/spawn/backends/t3.md").read_text()
        for role in ("planner", "implementer"):
            charter = f"roles/{role}.md"
            self.assertIn("S/" + charter, self.doc)
            self.assertTrue((skill.parent / charter).is_file())
        self.plan = dict(environmentId="local", threadId="root", harness="claude",
                         repository="toolbox", checkout="/assigned", branch="main",
                         source="foreground", role="planner", scope="design",
                         limits="read only", active=True)
        self.task = dict(self.plan, threadId="child", taskId="task", runId="first",
                         parentEnvironmentId="local", parentThreadId="parent", issue=485,
                         parentRole="implementer", parentDelivery="review",
                         writerTransfer="exclusive", delivery="local",
                         source="delegated", role="implementer", branch="feature",
                         scope="tests", limits="one round", harness="codex")

    def rows(self, heading, document=None):
        table = (document or self.doc).split("| " + heading + " |", 1)[1].split("\n\n", 1)[0]
        return [[cell.strip() for cell in line.strip("|").split("|")]
                for line in table.splitlines()[2:]]

    def decide(self, original, current, operation):
        source = current["source"]
        matches = all(current.get(key) and current[key] == original.get(key)
                      for applies, fields in self.rows("Applies to")
                      if applies in ("both", source, current["role"]) for key in fields.split())
        if original.get("launch") or current.get("launch"):
            allowed = dict(self.rows("Launch source"))["independent"].split()
            fields = dict(self.rows("Launch record"))["independent"].split()
            matches = (matches and original.get("launch") == current.get("launch") == "independent"
                       and current.get("originEnvironmentId") == current["environmentId"]
                       and current.get("delivery") in allowed and all(
                           current.get(k) and current[k] == original.get(k) for k in fields))
        if current.get("delivery") == "landing":
            matches = matches and current["harness"] in ("claude", "codex") and current["environmentId"] == "local"
        binding = "verified" if matches and current["active"] else "lost"
        facts = [source, current["role"], binding, current.get("delivery"), operation]
        for *conditions, result in self.rows("Source"):
            self.assertEqual(len(conditions), len(facts))
            if all(c in ("*", fact) for c, fact in zip(conditions, facts)):
                return result
        self.fail(facts)

    def test_independent_limits(self):
        work = dict(self.plan, role="implementer", issue=484, delivery="review",
                    launch="independent", originEnvironmentId="local", ownerRequest="request", projectId="project",
                    provider="codex", model="chosen", plannerCheck="check independent",
                    reporting=True, harness="codex", scope="review delivery")
        self.assertEqual(self.decide(work, work, "deliver"), "deliver")
        remote = dict(work, originEnvironmentId="remote")
        self.assertEqual(self.decide(remote, remote, "deliver"), "refuse")
        local = dict(work, delivery="local")
        self.assertEqual(self.decide(local, local, "local"), "local")
        landing = dict(work, delivery="landing", scope="land")
        for original in (landing, work):
            self.assertEqual(self.decide(original, landing, "land"), "refuse")
        for key in ["launch"] + dict(self.rows("Launch record"))["independent"].split():
            self.assertEqual(self.decide(work, dict(work, **{key: None}), "deliver"), "refuse")
        for action in ("launch", "steer", "resume", "stop"):
            op = action + "-independent"
            self.assertIn(op, self.entry)
            self.assertIn(op, self.backend)
            self.assertEqual(self.decide(self.plan, self.plan, op), "check independent")
            self.assertEqual(self.decide(self.plan, dict(self.plan, active=False), op), "refuse")
            self.assertEqual(self.decide(work, work, op), "refuse")
            self.assertEqual(self.decide(self.task, self.task, op), "refuse")

    def test_recovery(self):
        resumed = dict(self.task, runId="next", CLAUDE_CODE_SESSION_ID="inherited")
        for op, result in (("inspect", "context"), ("local", "local")):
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
        self.assertEqual(self.decide(local, local, "local"), "local")
        self.assertEqual(self.decide(local, local, "deliver"), "refuse")
        landing = dict(owner, delivery="landing", scope="stay through approval and land")
        self.assertEqual(self.decide(landing, landing, "land"), "land")
        for bad in (dict(landing, harness="agy"), dict(landing, environmentId="remote")):
            self.assertEqual(self.decide(bad, bad, "land"), "refuse")
        for original, current in [(owner, owner), (owner, landing), (landing, owner),
                                  (self.task, self.task), (landing, dict(landing, active=False))]:
            self.assertEqual(self.decide(original, current, "land"), "refuse")
        for op in ("merge", "close", "deliver"):
            self.assertEqual(self.decide(landing, landing, op), "refuse")
        child = dict(self.task, delivery="draftPR", scope="implement, push and open draft")
        for assignment, op in [(owner, "deliver"), (child, "draftPR")]:
            self.assertEqual(self.decide(assignment, assignment, op), op)
            for key, value in [("issue", None), ("issue", 99), ("delivery", "local"),
                               ("delivery", None), ("role", "planner")]:
                self.assertEqual(self.decide(assignment, dict(assignment, **{key:value}), op),
                                 "refuse", key)
            for forbidden in ("merge", "close", "spawn", "deploy", "FINISH", "register stack"):
                self.assertEqual(self.decide(assignment, assignment, forbidden), "refuse")
        self.assertEqual(self.decide(self.task, self.task, "draftPR"), "refuse")
        self.assertEqual(self.decide(self.task, child, "draftPR"), "refuse")
        self.assertEqual(self.decide(child, child, "deliver"), "refuse")
        self.assertEqual(self.decide(owner, owner, "delegate-bounded"), "refuse")

    def test_launch_through_receipt(self):
        def select(heading, facts, document):
            for required, result in self.rows(heading, document):
                if set(required.split()) <= facts:
                    return result
            self.fail(facts)

        for parent, endpoint in [("local", "local"), ("review", "local"), ("review", "draftPR")]:
            owner = dict(self.plan, role="implementer", issue=485, threadId="parent",
                         branch="feature", scope="tests", limits="one round", delivery=parent)
            self.assertEqual(self.decide(owner, owner, "handoff-" + endpoint), "check handoff")
            required = set("foregroundOwner authorized sameIssue bounded exclusive".split())
            if endpoint == "draftPR":
                required.update(("reviewOwner", "push", "newDraft", "draftPR"))
            else:
                required.add("local")
            delivery = select("Handoff facts", required, self.doc)
            self.assertEqual(delivery, endpoint)
            for fact in required:
                self.assertEqual(select("Handoff facts", required - {fact}, self.doc), "refuse", fact)
            for conflict in ({"local", "draftPR"}, {"local", "push"}, {"local", "newDraft"}):
                self.assertEqual(select("Handoff facts", required | conflict, self.doc), "refuse")
            conditions = {"verified same-issue handoff", "otherwise"}
            self.assertEqual(next(result for condition, result in self.rows("Condition", self.backend)
                                  if condition in conditions), "handoff")
            permission = dict(self.rows("Endpoint", self.backend))[delivery]
            self.assertEqual(permission, "local only, no push or PR" if endpoint == "local"
                             else "push and open a new draft PR only")
            task = dict(self.task, delivery=delivery, parentDelivery=parent,
                        parentThreadId=owner["threadId"], parentEnvironmentId=owner["environmentId"])
            op = self.decide(task, task, delivery)
            self.assertEqual(op, endpoint)
            self.assertEqual(self.decide(task, task, "handoff-" + endpoint), "refuse")
            for key in ("parentRole", "parentDelivery", "parentThreadId", "writerTransfer",
                        "taskId", "branch", "checkout", "issue", "delivery"):
                self.assertEqual(self.decide(task, dict(task, **{key: "changed"}), op), "refuse")
            facts = {"verified", "delegate", op}
            self.assertEqual(select("Assignment facts", facts, self.phase), endpoint)
            self.assertEqual(select("PR facts", {"delegate", "ready"}, self.phase), "return")
        local = dict(owner, delivery="local")
        self.assertEqual(self.decide(local, local, "handoff-draftPR"), "refuse")
        self.assertEqual(self.decide(self.plan, self.plan, "handoff-local"), "refuse")

    def test_supervision(self):
        plan = dict(self.plan, autoApprove=True, sender="peer")
        self.assertEqual(self.decide(plan, plan, "plan"), "plan")
        self.assertEqual(self.decide(plan, plan, "inspect"), "context")
        self.assertEqual(self.decide(plan, plan, "delegate-bounded"), "check spawn")
        self.assertEqual(self.decide(self.task, self.task, "delegate-bounded"), "refuse")
        self.assertEqual(self.decide(plan, plan, "launch-independent"), "check independent")
        for other in (self.task, dict(plan, role="implementer"), dict(plan, active=False)):
            self.assertEqual(self.decide(other, other, "launch-independent"), "refuse")
        for op in ("edit", "worktree", "local", "pin", "unpin", "launch"):
            self.assertEqual(self.decide(plan, plan, op), "refuse", op)
        for op in ("second issue", "spawn", "plan", "watch", "publish", "merge", "deploy",
                   "pin", "unpin", "delegate_task", "t3_thread_launch", "create_threads"):
            self.assertEqual(self.decide(self.task, self.task, op), "refuse", op)
        for role, op in [("helper", "pin"), ("epic-coordinator", "coordinate"),
                         ("planner", "plan"), ("helper", "local")]:
            other = dict(self.task, role=role)
            self.assertEqual(self.decide(other, other, op), "refuse")
        peer = dict(self.task, source="peer")
        self.assertEqual(self.decide(peer, peer, "local"), "refuse")


if __name__ == "__main__":
    unittest.main()
