"""Exercise the installed decision tables with synthetic runtime facts, offline."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

PLUGINS = Path(__file__).resolve().parents[2]
WORKFLOW = "ticket-workflow"


def rows(document, header):
    table = document.split("| " + header + " |", 1)[1].split("\n\n", 1)[0]
    return [[field.strip() for field in line.strip("|").split("|")]
            for line in table.splitlines()[2:]]


def decide(document, header, facts):
    for required, action in rows(document, header):
        if set(required.split()).issubset(facts):
            return action
    raise AssertionError((header, facts))


class HostContract(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "installed plugins" / "plugins"
        for name in (WORKFLOW, "spawn"):
            shutil.copytree(PLUGINS / name, self.root / name)
        self.plugin = self.root / WORKFLOW
        self.skill = self.plugin / "skills" / WORKFLOW
        self.contract = (self.skill / "host.md").read_text()

    def test_generation(self):
        script = Path(".github/scripts/generate-spawn-host.py")
        generator = self.root.parent / script
        generator.parent.mkdir(parents=True)
        shutil.copy(PLUGINS.parent / script, generator)
        command = [sys.executable, str(generator)]
        output = self.root / "spawn/skills/spawn/host.md"
        subprocess.run([*command, "--check"], check=True)
        original = output.read_bytes()
        self.assertTrue(original.endswith(self.contract.encode()))
        for stale in (None, b"old copy"):
            if stale is None:
                output.unlink()
            else:
                output.write_bytes(stale)
            check = subprocess.run([*command, "--check"], capture_output=True)
            self.assertNotEqual(check.returncode, 0)
            self.assertIn(str(script).encode(), check.stderr)
            self.assertEqual(output.read_bytes() if output.exists() else None, stale)
            subprocess.run(command, check=True)
            self.assertEqual(output.read_bytes(), original)

    def test_entry(self):
        spawn = self.root / "spawn/skills/spawn"
        for entry in [*self.plugin.glob("skills/*/SKILL.md"), spawn / "SKILL.md"]:
            body = entry.read_text()
            if entry.parent in (self.skill, spawn):
                self.assertIn("`host.md`", body)
            elif entry.parent.name in ("role", "foreign-implementer", "spawn-epic"):
                self.assertIn("`../ticket-workflow/host.md`", body)
            else:
                self.assertIn("../ticket-workflow/SKILL.md", body)
            self.assertNotIn("cache/*/ticket-workflow", body)
            if entry.parent.name == "spawn-epic":
                self.assertIn("P/scripts/role-marker.sh", body)
                self.assertIn("P/scripts/launch-harness.sh", body)
            self.assertIn("T3", body)

    def test_remote_projects_keep_rest_fallback(self):
        workflow = (self.skill / "SKILL.md").read_text()
        step = workflow.split("**GitHub in a cloud session**", 1)[1].split("\n\n", 1)[0]
        trigger, _ = step.split("**read `github-rest.md`**", 1)
        self.assertIn("`cloud`", trigger)
        self.assertIn("`projects` with the `remote` fact", trigger)
        self.assertIn("GitHub GraphQL is not available", trigger)
        self.assertIn("MCP tools come first", step)

    def test_identity(self):
        # First matching row. Only the selected row's identity sources are read.
        table = rows(self.contract, "Required facts")
        facts = dict(CLAUDE_CODE_SESSION_ID="native", CLAUDE_SESSION_ID="old",
                     CLAUDE_CODE_REMOTE_SESSION_ID="remote", ANTIGRAVITY_CONVERSATION_ID="agy",
                     environmentId="env", threadId="thread", taskId="task", runId="run",
                     sender="peer", sessionId="session", projectThread="project")

        def select(signals, **override):
            data = dict(facts, **override)
            for required, host, sources, route in table:
                if set(required.split()) <= set(signals.split()):
                    for group in sources.split(" or "):
                        values = tuple(data.get(key) for key in group.split("+"))
                        if all(values):
                            return host, values, route
                    return host, (), route
            self.fail(signals)

        self.assertEqual(select("claude"), ("local", ("native",), "Claude"))
        self.assertEqual(select("claude", CLAUDE_CODE_SESSION_ID=""), ("local", ("old",), "Claude"))
        self.assertEqual(select("claude", CLAUDE_CODE_SESSION_ID="", CLAUDE_SESSION_ID="")[1], ())
        self.assertEqual(select("claude remote"), ("cloud", ("remote",), "Claude"))
        self.assertEqual(select("claude remote hearthbot"), ("projects", ("project",), "Projects"))
        for signals in ("t3 codex", "t3 claude", "t3 claude remote hearthbot", "t3 codex delegated"):
            self.assertEqual(select(signals), ("t3", ("env", "thread"), "portable"))
        self.assertEqual(select("t3 codex", threadId=""), ("t3", (), "portable"))
        self.assertEqual(select("t3 codex", environmentId="")[1], ())
        self.assertEqual(select("codex remote"), ("standalone", ("session",), "portable"))
        self.assertEqual(select("codex runner"), ("runner", ("session",), "foreign"))
        self.assertEqual(select("codex", sessionId=""), ("standalone", (), "portable"))
        self.assertEqual(select("agy runner"), ("runner", ("agy",), "foreign"))
        self.assertEqual(select("agy"), ("standalone", ("agy",), "portable"))
        self.assertEqual(select(""), ("unknown", (), "portable"))

    def test_resources(self):
        resources = dict(rows(self.contract, "Resource"))
        self.assertEqual(len(resources), len(rows(self.contract, "Resource")))
        roots = dict(P=self.plugin, S=self.skill, B=self.root / "spawn/skills/spawn")
        checks = dict(rows(self.contract, "Check"))

        def resolve(resource, candidates):
            if not candidates:
                return checks["no trusted root"]
            if len(candidates) != 1:
                return checks["multiple candidate roots"]
            anchor, = candidates
            if anchor.resolve() not in resource.resolve().parents:
                return checks["outside selected root"]
            if not resource.is_file():
                return checks["unreadable or missing"]
            return checks["verified file"]

        for operation, template in resources.items():
            anchor = roots[template.split("/")[0].strip("{}")]
            resource = Path(template.format(**roots, role="implementer", backend="cloud"))
            self.assertEqual(resolve(resource, [anchor]), "success", operation)
            self.assertEqual(resolve(resource, []), "unsupported", operation)
            # Leave a readable file in another version, even behind a link.
            other = self.root / "older" / anchor.relative_to(self.root)
            stale = other / resource.relative_to(anchor)
            stale.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(resource, stale)
            self.assertEqual(resolve(resource, [anchor, other]), "refused")
            resource.unlink()
            self.assertEqual(resolve(resource, [anchor]), "unsupported", operation)
            resource.symlink_to(stale)
            self.assertEqual(resolve(resource, [anchor]), "refused", operation)
        self.assertTrue({"workflow", "spawn", "marker", "charter", "messaging", "backend",
                         "tracker", "profile", "assignment", "supervised START"} <= resources.keys())

    def test_t3_lifetime(self):
        doc = (self.skill / "phases/t3-start.md").read_text()
        for facts, expected in [
            ("verified supervised eligible landing", "land"),
            ("verified supervised eligible plannerLaunched landing", "stop"),
            ("verified supervised landing", "stop"),
            ("verified delegate eligible landing", "stop"),
            ("verified supervised eligible landing reviewHandoff", "stop"),
            ("verified supervised eligible landing local", "stop"),
            ("verified supervised eligible landing draftPR", "stop"),
        ]:
            self.assertEqual(decide(doc, "Assignment facts", facts.split()), expected, facts)
        for facts, expected in [
            ("delegate landing ready candidate", "return"),
            ("ready candidate", "handoff"),
            ("landing checks", "until: merged"),
            ("landing review", "until: merged"),
            ("landing ready reported", "until: merged"),
            ("landing ready held candidate", "until: merged"),
            ("landing ready reported candidate", "verify"),
            ("landing ready", "await owner"),
            ("landing ready candidate", "verify"),
            ("landing pending ready candidate", "until: merged"),
            ("landing terminal ready candidate", "release"),
            ("landing blocked ready candidate", "report"),
            ("landing lost ready candidate", "verify"),
            ("landing blocked waiting checks", "until: merged"),
            ("blocked waiting checks", "until: checks"),
            ("landing lost blocked checks", "report"),
            ("landing ready candidate review", "until: merged"),
        ]:
            self.assertEqual(decide(doc, "PR facts", facts.split()), expected, facts)

    def test_approval_and_recovery(self):
        doc = (self.skill / "phases/t3-start.md").read_text()

        def action(table, facts):
            return decide(doc, table, facts.split())

        for facts, result in [
            ("single equivalent pinned", "native"),
            ("single equivalent pinned auto", "stop"),
            ("single equivalent pinned stack", "stop"),
            ("single equivalent", "stop"),
            ("stacked pinned", "shared"),
            ("single stacked pinned equivalent", "stop"),
            ("stacked pinned stack", "stop"),
        ]:
            self.assertEqual(action("Merge facts", facts), result, facts)
        verified = "landing owner current clean ready gate pinned"
        self.assertEqual(action("Final facts", verified), "finish")
        for missing in verified.split():
            self.assertEqual(action("Final facts", verified.replace(missing, "")), "stop", missing)
        for blocker in ("hold", "changes", "parent", "failed", "unknown", "moved", "released"):
            self.assertEqual(action("Final facts", verified + " " + blocker), "stop", blocker)

        for facts, expected in [
            ("landing merged outstanding", "complete"),  # manual or confirmed async merge
            ("landing merged", "release"),  # duplicate after cleanup
            ("landing merged outstanding revoked", "release"),
            ("landing closedUnmerged outstanding", "release"),
            ("merged outstanding", "release"),  # delivery only
            ("landing unknown outstanding", "report"),
        ]:
            self.assertEqual(action("Terminal facts", facts), expected, facts)

        for facts, expected in [
            ("owner active", "reconcile"), ("swept absent", "reconcile"),
            ("owner swept unavailable", "gap"), ("owner swept uncertain", "gap"),
            ("owner active release", "unwatch"),
            ("owner swept active wrongMode", "unwatch"),
            ("owner swept active release", "unwatch"),
            ("owner active release", "unwatch"), ("owner absent release", "done"),
            ("owner lost release", "done"),
            ("owner swept absent release", "done"),
            ("owner swept uncertain release", "gap"),
            ("owner swept lost release", "done"),
        ]:
            self.assertEqual(action("Watch facts", facts), expected, facts)

    def test_quiet_registration_gap(self):
        doc = (self.skill / "phases/t3-start.md").read_text()
        for coverage in ("absent", "lost", "absent releasedByPrevious"):
            for event in ("approval", "hold"):
                for catch_up in (True, False):
                    with self.subTest(coverage=coverage, event=event, wake=catch_up):
                        self.simulate_gap(doc, coverage, event, catch_up)

    def simulate_gap(self, doc, coverage, event, catch_up):
        def action(table, facts):
            return decide(doc, table, facts.split())

        # The last read predates both the review and any accompanying hold.
        github = []
        effects = []
        self.assertEqual(action("Watch facts", coverage), "reconcile")
        self.assertEqual(action("PR facts", "landing ready"), "await owner")
        github.append("approval")
        if event == "hold":
            github.append("hold")
        self.assertEqual(action("Watch facts", coverage + " swept owner"), "register")
        # A host may baseline existing events with no wake. Model both cases.
        turns = (["wake"] if catch_up else []) + ["resume", "duplicate"]
        for turn in turns:
            pr = "landing ready reported"
            if "merged" in github:
                pr += " terminal"
            elif "answered" in github:
                pr += " held"
            elif "approval" in github and "answered" not in github:
                pr += " candidate"
            step = action("PR facts", pr)
            if step == "verify":
                facts = "landing owner current clean ready gate pinned"
                if "hold" in github:
                    facts += " hold"
                result = action("Final facts", facts)
                effects.append((turn, result))
                github.append("merged" if result == "finish" else "answered")
            elif step == "release":
                self.assertIn("merged", github)
            else:
                self.assertEqual(step, "until: merged")
            if "merged" in github:
                terminal = "landing merged"
                if "cleaned" not in github:
                    terminal += " outstanding"
                if action("Terminal facts", terminal) == "complete":
                    effects.append((turn, "cleanup"))
                    github.append("cleaned")
                    self.assertEqual(action("Watch facts", "owner active release"), "unwatch")
                    self.assertEqual(action("Watch facts", "owner swept absent release"), "done")
            else:
                self.assertEqual(action("Watch facts", "active owner swept"), "reuse")
        first = "wake" if catch_up else "resume"
        expected = [(first, "stop")] if event == "hold" else [(first, "finish"), (first, "cleanup")]
        self.assertEqual(effects, expected)

    def test_return_binding(self):
        doc = (self.skill / "t3-return.md").read_text()
        for ref in ("SKILL.md", "t3-assignment.md", "phases/t3-start.md"):
            self.assertIn("t3-return.md", (self.skill / ref).read_text())
        binding = dict(originEnvironmentId="remote", originThreadId="planner",
                       environmentId="local", threadId="issue", repository="repo",
                       issue=65, launch="launch-1")
        fields = dict(rows(doc, "Record"))["binding"].split()
        self.assertEqual(set(fields), set(binding))

        def recover(source, current):
            facts = {source}
            if all(current.get(k) == binding[k] for k in fields):
                facts.add("matched")
            return decide(doc, "Source facts", facts)

        for conflict in ("standalone authorized matched", "delegated authorized matched",
                         "standalone delegated"):
            self.assertEqual(decide(doc, "Source facts", conflict.split()), "local")
        assignment = (self.skill / "t3-assignment.md").read_text()
        extra = dict(rows(assignment, "Launch record"))["independent"].split()
        original = dict(binding, ownerRequest="item", projectId="project", provider="codex",
                        model="chosen", plannerCheck="check independent", reporting=True)
        self.assertEqual(set(extra), original.keys() - binding.keys())

        def report_binding_matches(current):
            return recover("authorized", current) == "notify" and all(
                current.get(k) == original[k] for k in extra)

        self.assertTrue(report_binding_matches(dict(original, runId="new")))
        for key in original:
            for value in (None, "changed"):
                self.assertFalse(report_binding_matches(dict(original, **{key: value})), key)

        resumed = dict(binding, runId="new", title="other", peer="other")
        self.assertEqual(recover("authorized", resumed), "notify")
        for key in binding:
            for value in (None, "other"):
                self.assertEqual(recover("authorized", dict(resumed, **{key: value})),
                                 "local", key)
        for source, action in [("delegated", "completion"), ("standalone", "none"),
                               ("peer", "local"), ("unknown", "local")]:
            self.assertEqual(recover(source, resumed), action)

    def test_idle_planner_after_481(self):
        doc = (self.skill / "t3-return.md").read_text()
        # The independent implementer's separately authorized merge already
        # happened. The planner has no watch or polling step.
        self.assertIn('`mode: "queue"`', doc)
        self.assertIn("`t3_thread_send`", doc)
        self.assertIn("T3 issue report v1", (self.skill / "SKILL.md").read_text())
        template = next(line.strip() for line in doc.splitlines()
                        if line.startswith("    T3 issue report v1"))
        self.assertEqual(template.split(" | "), ["T3 issue report v1", "repository #issue",
                                                "PR URL", "event", "SHA", "next action"])
        # A watch wake and a resume straddle the planner's processing turn.
        inbox, dispositions = [], set()
        for wake in ("self-merge", "duplicate", "resume"):
            event = decide(doc, "PR facts", {"merged", "closed", "approved"})
            key = (65, 481, event, "merge-sha")
            previous = "delivered" if key in dispositions else "queued" if key in inbox else "new"
            if decide(doc, "Delivery facts", {"verified", previous}) == "queue":
                inbox.append(key)
            if wake == "duplicate":
                for incoming in inbox:
                    facts = {"sender", "intent", "current", "unseen"}
                    if decide(doc, "Receipt facts", facts) == "record":
                        dispositions.add(incoming)
        self.assertEqual(inbox, [(65, 481, "merged", "merge-sha")])
        self.assertEqual(dispositions, set(inbox))

    def test_report_entry_and_receipt(self):
        doc = (self.skill / "t3-return.md").read_text()
        prefix = "T3 issue report v1 | "
        self.assertIn(prefix, (self.skill / "SKILL.md").read_text())
        for role, source, payload, expected in [
            ("planner", "peer", prefix + "repo #65", "verify"),
            ("planner", "user", prefix + "repo #65", "skip"),
            ("implementer", "peer", prefix + "repo #65", "skip"),
            ("planner", "peer", "quoted " + prefix, "skip"),
            ("planner", "peer", "T3 issue report v10 | ", "skip"),
        ]:
            facts = {role, source}
            if payload.startswith(prefix):
                facts.add("prefix")
            self.assertEqual(decide(doc, "Entry facts", facts), expected)

        # A planner may run before the sender has saved the tool result.
        for facts, expected in [
            ("sender racing", "pending"),
            ("sender intent current unseen", "record"),
            ("sender intent current duplicate", "ignore"),
            ("sender intent stale", "ignore"),
            ("intent stale", "flag"),
            ("sender duplicate", "flag"),
            ("sender intent conflicting duplicate", "flag"),
            ("sender intent unverified duplicate", "flag"),
            ("sender intent unseen", "flag"),
        ]:
            self.assertEqual(decide(doc, "Receipt facts", facts.split()), expected, facts)

    def test_release_and_recovery(self):
        doc = (self.skill / "t3-return.md").read_text()
        # Review handoff releases coverage even if the ready report is pending.
        for facts, expected in [
            ("ready", "ready"), ("ready cleanupFailed", "blocked"),
            ("released", "none"), ("resumed merged cleanupFailed", "merged"),
            ("resumed closed", "closed"),
        ]:
            self.assertEqual(decide(doc, "PR facts", facts.split()), expected, facts)
        # An ended run with no receipt must never cause another send.
        for facts, expected in [
            ("verified new narrower", "local"),
            ("verified delivered narrower", "retain"),
            ("verified queued narrower", "retain"),
            ("stale narrower", "retain"),
            ("verified new", "queue"),
            ("verified queued", "retain"),
            ("verified queued releasing", "surface"),
            ("verified queued ended", "local"),
            ("verified ended delivered", "retain"),
            ("verified failed absent narrower", "local"),
            ("verified failed absent safeRetry unknown", "local"),
        ]:
            self.assertEqual(decide(doc, "Delivery facts", facts.split()), expected, facts)

    def test_notification_failures(self):
        doc = (self.skill / "t3-return.md").read_text()
        for facts, result in [("closed", "closed"), ("blocked ready", "blocked"),
                              ("ready", "ready"), ("approved", "none"),
                              ("pending", "none")]:
            self.assertEqual(decide(doc, "PR facts", facts.split()), result)
        for facts, result in [("new", "local"), ("verified unknown", "local"),
                              ("verified failed", "local"), ("verified queued", "retain"),
                              ("verified delivered", "retain"),
                              ("verified failed absent", "local"),
                              ("verified failed absent safeRetry", "queue"),
                              ("verified unknown absent", "local"),
                              ("verified unknown new", "local"),
                              ("verified conflicting failed absent", "local"),
                              ("verified unknown queued", "local"),
                              ("verified stale new", "retain")]:
            self.assertEqual(decide(doc, "Delivery facts", facts.split()), result, facts)

    def test_capabilities(self):
        routes = {host: columns for host, *columns in rows(self.contract, "Host")}
        self.assertEqual(routes["t3"], ["context", "bounded delegation or explicit independent threads",
                                       "task completion or verified reports", "foreground START and authorized landing"])
        self.assertIn("local, cloud, antigravity, t3", self.contract)
        backend = self.root / "spawn/skills/spawn/backends/t3.md"
        self.assertIn("delegate_task", backend.read_text())
        for host in ("standalone", "unknown"):
            self.assertEqual(routes[host], ["context", "unsupported", "unsupported", "unsupported"])
        self.assertEqual(routes["runner"], ["foreign charter", "unsupported", "runner", "runner waits"])
        self.assertEqual(routes["projects"], ["none", "project chat", "thread", "harness"])
        self.assertEqual(routes["local"][1:3], ["local", "SendMessage"])
        self.assertEqual(routes["cloud"][1:3], ["cloud", "unsupported"])


if __name__ == "__main__":
    unittest.main()
