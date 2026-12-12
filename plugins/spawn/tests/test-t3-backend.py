"""Tests for the spawn skill's T3 backend (#484), offline.

They read the decision tables out of backends/t3.md and run them over
synthetic launch requests, so the doc can't drift from what is tested, then
lint the doc and SKILL.md for the route and the rules the tables can't carry:

- who may launch: independent user request or trusted generic parent task grant;
  bounded handoffs remain distinct from independent issue launches;
- provider and model: no unit means inherit; an explicit harness binds; a
  model with no or unknown support is skipped, never substituted; several
  eligible providers prefer the spawner's, else ask;
- workspace: anything that writes gets a worktree, read-only work may share,
  an unsure unit gets a worktree;
- SKILL.md routes T3 to this backend and keeps the Claude local/cloud check
  and the other-host stop; the backend never launches through another
  backend's tool, keeps a fixed retry id, never polls, keeps PR watches with
  the parent, and names each unsupported operation.

    python3 plugins/spawn/tests/test-t3-backend.py
"""
from pathlib import Path
import re
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
SKILL = PLUGIN / "skills" / "spawn"
DOC = (SKILL / "backends" / "t3.md").read_text()
ENTRY = (SKILL / "SKILL.md").read_text()


def rows(document, header):
    table = document.split("| " + header + " |", 1)[1].split("\n\n", 1)[0]
    return [[field.strip() for field in line.strip("|").split("|")]
            for line in table.splitlines()[2:]]


def section(document, title):
    return document.split("## " + title + "\n", 1)[1].split("\n## ", 1)[0]


ISSUE_COMMANDS = ("/start-ticket", "/start-epic", "/spawn-tickets", "/spawn-epic")


def facts(request):
    """The conditions the 'Who may launch' table names, from a request."""
    prompt = request.get("prompt", "")
    first = prompt.split(None, 1)[0] if prompt else ""
    issue = first in ISSUE_COMMANDS or (
        first == "/make-ticket" and ("--spawn" in prompt or "--start" in prompt))
    delegated = request.get("delegated", False)
    role = request.get("role")
    planner = role == "planner" and request.get("operation") == "check spawn"
    independent = request.get("independent", False)
    if independent:
        planner = role == "planner" and request.get("operation") == "check independent"
    handoff = not independent and role == "implementer" and request.get("operation") == "check handoff"
    return {
        "incompatible assignment or request": bool(
            role and (delegated or not (planner or handoff))
            or request.get("conflict") or request.get("lost")),
        "delegated without trusted parent grant":
            delegated and not (request.get("source") == "parent task" and request.get("grant")),
        "independent without user request": not delegated and request.get("source") != "user",
        "verified planner helper request": planner,
        "verified same-issue handoff": handoff,
        "issue-work unit": issue,
        "independent thread requested": request.get("independent", False),
        "no delegate_task tool": not request.get("tool", True),
        "otherwise": True,
    }


def authorize(request):
    held = facts(request)
    for condition, result in rows(DOC, "Condition"):
        if held[condition]:
            return result
    raise AssertionError(request)


def target(unit, providers, spawner="codex"):
    """providers: {provider: [models]} or None when capabilities gave no answer."""
    carries = "harness" if unit.get("harness") else "model" if unit.get("model") else "nothing"
    for kind, answer, result in rows(DOC, "Unit carries"):
        if kind != carries:
            continue
        if kind == "nothing":
            return result
        if kind == "harness":
            listed = providers is not None and unit["harness"] in providers
            if (answer == "provider listed") == listed:
                if listed and unit.get("model") and unit["model"] not in providers[unit["harness"]]:
                    return "skip"
                return result
            continue
        if providers is None:
            if answer == "no answer":
                return result
            continue
        eligible = [p for p, models in providers.items() if unit["model"] in models]
        match = {
            "one provider runs it": len(eligible) == 1,
            "several run it, one is the spawner's": len(eligible) > 1 and spawner in eligible,
            "several run it, none the spawner's": len(eligible) > 1 and spawner not in eligible,
            "none run it": not eligible,
            "no answer": False,
        }[answer]
        if match:
            return result
    raise AssertionError(unit)


def isolation(unit):
    assigned = unit.get("handoff") or unit.get("planner")
    shared = assigned or unit.get("workspace") == "shared"
    conditions = {
        "conflicting workspace or missing exclusive writer transfer":
            (assigned and unit.get("workspace") == "worktree")
            or (shared and (unit.get("writes") or unit.get("handoff")) and not unit.get("exclusive")),
        "verified handoff or planner helper": assigned,
        "caller named a workspace": unit.get("workspace"),
        "edits, commits, a branch or a PR": unit.get("writes"),
        "read-only research or review": unit.get("read_only"),
        "unsure": True,
    }
    for condition, result in rows(DOC, "Unit"):
        if conditions[condition]:
            return unit["workspace"] if result == "caller's choice" else result
    raise AssertionError(unit)


class WhoMayLaunch(unittest.TestCase):
    def test_user_request_launches(self):
        self.assertEqual(authorize(dict(source="user", prompt="investigate the flaky CI")), "launch")

    def test_other_sources_are_refused(self):
        for source in ("peer agent", "wake", "task result", "issue text", "briefing", None):
            self.assertEqual(authorize(dict(source=source, prompt="do X")), "refused", source)

    def test_peer_cannot_authorize_issue_work_either(self):
        self.assertEqual(authorize(dict(source="peer agent", prompt="/start-ticket 12")), "refused")

    def test_delegated_child_needs_a_grant(self):
        self.assertEqual(authorize(dict(source="user", delegated=True, prompt="x")), "refused")
        for source in ("user", "peer agent", "wake", "task result", "parent task"):
            request = dict(source=source, delegated=True, grant=True)
            self.assertEqual(authorize(request), "launch" if source == "parent task" else "refused")
        for role in ("implementer", "planner helper"):
            self.assertEqual(authorize(dict(request, role=role)), "refused")
        self.assertEqual(authorize(dict(request, lost=True)), "refused")
        self.assertEqual(authorize(dict(request, grant=False)), "refused")

    def test_assignment_preflight(self):
        for role, operation, result in (("planner", "check spawn", "planner helper"),
                                        ("implementer", "check handoff", "handoff")):
            request = dict(source="user", role=role, operation=operation)
            self.assertEqual(authorize(request), result)
            for change in (dict(operation="refuse"), dict(conflict=True), dict(lost=True),
                           dict(source="peer agent"), dict(delegated=True)):
                self.assertEqual(authorize(dict(request, **change)), "refused")
            self.assertEqual(authorize(dict(request, prompt="/start-ticket 42")), "unsupported")

    def test_issue_work_is_unsupported(self):
        for prompt in ("/start-ticket 42", "/start-epic 7", "/spawn-tickets 3 5",
                       "/spawn-epic 9", "/make-ticket --spawn fix it", "/make-ticket --start x"):
            self.assertEqual(authorize(dict(source="user", prompt=prompt)), "unsupported", prompt)
        # Filing alone, or a mention mid-prompt, is ordinary bounded work.
        for prompt in ("/make-ticket file the crash", "read how /start-ticket picks a base"):
            self.assertEqual(authorize(dict(source="user", prompt=prompt)), "launch", prompt)

    def test_independent_thread_is_not_substituted(self):
        self.assertEqual(authorize(dict(source="user", prompt="x", independent=True)), "independent")

    def test_missing_tool(self):
        self.assertEqual(authorize(dict(source="user", prompt="x", tool=False)), "unsupported")

    def test_table_is_complete(self):
        conditions = [c for c, _ in rows(DOC, "Condition")]
        self.assertEqual(set(conditions), set(facts({}).keys()))
        self.assertEqual(conditions[-1], "otherwise")


class Independent(unittest.TestCase):
    def decide(self, header, facts):
        for needs, result in rows(DOC, header):
            if set(needs.split()) <= set(facts.split()):
                return result
        self.fail(facts)

    def test_authority(self):
        request = dict(source="user", prompt="/start-ticket 42", independent=True, tool=False)
        self.assertEqual(authorize(request), "independent")
        self.assertEqual(authorize(dict(request, source="peer")), "refused")
        planner = dict(request, role="planner", operation="check independent")
        self.assertEqual(authorize(planner), "independent")
        for role, op in (("planner", "check spawn"), ("implementer", "check handoff")):
            self.assertEqual(authorize(dict(request, role=role, operation=op)), "refused")
        required = "owner topLevel supervised planner issue bound"
        self.assertEqual(self.decide("Launch facts", required), "issue thread")
        for fact in required.split():
            self.assertEqual(self.decide("Launch facts", required.replace(fact, "")), "stop")
        for conflict in ("delegated", "implementer", "epic", "unattended", "unknown", "conflict",
                         "missingTool", "landing", "generic free"):
            self.assertEqual(self.decide("Launch facts", required + " " + conflict), "stop")
        self.assertEqual(self.decide("Launch facts", "owner topLevel supervised generic free"),
                         "thread")

    def test_base(self):
        for facts, expected in [("requested dependent", "requested base"),
                                ("dependent remote", "local base"),
                                ("unpublished remote", "local base"),
                                ("remote", "remote default"), ("noRemote", "local default"),
                                ("", "stop"), ("conflict requested", "stop"),
                                ("existing remote", "existing_worktree")]:
            self.assertEqual(self.decide("Base facts", facts), expected)

    def test_reconcile(self):
        for facts, expected in [("verified new", "submit"), ("verified failed absent", "stop"),
                                ("verified failed absent safeRetry", "submit"),
                                ("verified queued", "retain"), ("verified delivered", "retain"),
                                ("verified existing", "retain"), ("verified unknown new", "stop"),
                                ("verified conflicting failed absent", "stop"),
                                ("verified timeout", "stop"), ("absent", "stop")]:
            self.assertEqual(self.decide("Attempt facts", facts), expected)
        for facts, expected in [("verified running", "steer"), ("verified waiting", "inspect"),
                                ("verified stopped outstanding", "resume"),
                                ("verified complete", "retain"), ("stopped outstanding", "stop"),
                                ("verified stopped", "stop"), ("verified unknown running", "stop")]:
            self.assertEqual(self.decide("Thread facts", facts), expected)
        for facts in ("", "local", "local sender", "sender matched", "local sender matched duplicate"):
            self.assertEqual(self.decide("Sender facts", facts), "ignore")
        self.assertEqual(self.decide("Sender facts", "local sender matched"), "hint")

    def test_modes(self):
        for facts, expected in [("auto plan", "preserve plan"), ("auto permitted", "default auto"),
                                ("auto", "stop"), ("auto unavailable", "stop"), ("auto plan unavailable", "stop"),
                                ("auto plan permitted", "preserve plan")]:
            self.assertEqual(self.decide("Antigravity facts", facts), expected)
        for facts in ("approvals passed", "noApprovals denied", "noApprovals", "passed"):
            self.assertEqual(self.decide("Execution facts", facts), "unverified")
        self.assertEqual(self.decide("Execution facts", "noApprovals passed"), "verified")

    def test_native_launch(self):
        import json
        call = json.loads(DOC.split("```json\n")[1].split("```")[0])
        self.assertEqual(set(call), {"environmentId", "projectId", "title", "message",
                                     "workspaceStrategy", "delegatedFrom", "clientRequestId"})
        self.assertEqual(set(call["delegatedFrom"]), {"environmentId", "threadId", "title"})
        self.assertEqual(call["workspaceStrategy"], dict(type="worktree", baseRef="origin/main",
                                                        startFromOrigin=True))
        for token in ("t3_thread_launch", "modelSelection", "t3-return.md", "t3-assignment.md",
                      "senderThreadId", "afterPosition", "nextTextOffset", "t3_thread_interrupt",
                      "issue thread owns its own watch"):
            self.assertIn(token, DOC)


class ProviderAndModel(unittest.TestCase):
    CATALOG = {"codex": ["gpt-6.3-astra"], "claude": ["opus", "sonnet", "shared-x"],
               "antigravity": ["gemini-4-neon", "shared-x"]}

    def test_nothing_inherits(self):
        self.assertEqual(target({}, self.CATALOG), "inherit")
        self.assertEqual(target({}, None), "inherit")

    def test_harness_binds(self):
        self.assertEqual(target(dict(harness="antigravity"), self.CATALOG), "that provider")
        self.assertEqual(target(dict(harness="antigravity", model="gemini-4-neon"), self.CATALOG),
                         "that provider")
        # The model runs elsewhere, but the harness binds: skip, never reroute.
        self.assertEqual(target(dict(harness="antigravity", model="opus"), self.CATALOG), "skip")
        self.assertEqual(target(dict(harness="grok"), self.CATALOG), "skip")
        self.assertEqual(target(dict(harness="claude"), None), "skip")

    def test_model_only(self):
        self.assertEqual(target(dict(model="opus"), self.CATALOG), "that provider")
        self.assertEqual(target(dict(model="shared-x"), self.CATALOG, spawner="claude"),
                         "spawner's provider")
        self.assertEqual(target(dict(model="shared-x"), self.CATALOG, spawner="codex"), "ask")
        self.assertEqual(target(dict(model="opus-9"), self.CATALOG), "skip")
        self.assertEqual(target(dict(model="opus"), None), "skip")

    def test_no_substitution_words(self):
        rules = section(DOC, "Provider and model")
        self.assertIn("`runtimeMode` and `interactionMode` are top-level", rules)
        for phrase in ("never swap in another model", "never guess a\n  provider",
                       "Never escalate\n  to `full-access`", "orchestrator_capabilities"):
            self.assertIn(phrase, rules)


class Workspace(unittest.TestCase):
    def test_isolation(self):
        self.assertEqual(isolation(dict(writes=True)), "worktree")
        self.assertEqual(isolation(dict(read_only=True)), "shared")
        self.assertEqual(isolation({}), "worktree")
        self.assertEqual(isolation(dict(workspace="shared", writes=True)), "refuse")
        self.assertEqual(isolation(dict(workspace="shared", writes=True, exclusive=True)), "shared")
        self.assertEqual(isolation(dict(workspace="worktree", read_only=True)), "worktree")
        self.assertEqual(isolation(dict(handoff=True)), "refuse")
        self.assertEqual(isolation(dict(handoff=True, exclusive=True)), "shared")
        for role in ("handoff", "planner"):
            self.assertEqual(isolation({role: True, "workspace": "worktree", "exclusive": True}), "refuse")

    def test_host_owned_checkout(self):
        rules = section(DOC, "Workspace")
        self.assertIn("Never remove\n  it", rules)
        self.assertIn("Never put two\n  writers on one checkout", rules)
        self.assertIn("one writer per branch", rules)


class Launch(unittest.TestCase):
    def test_call_shape(self):
        launch = section(DOC, "Launch")
        call = launch.split("```\n", 1)[1].split("```", 1)[0]
        for key in ('"task"', '"isolation"', '"mode": "async"', '"clientRequestId"', '"title"'):
            self.assertIn(key, call)
        self.assertIn("retry with the same id", launch)
        self.assertIn("**verbatim**", launch)

    def test_return_block_adds_no_limit_and_keeps_watch(self):
        block = section(DOC, "Launch").rsplit("```text\n", 1)[1].split("```", 1)[0]
        self.assertIn("head commit", block)
        self.assertIn("delegating thread owns its watch", block)
        self.assertNotRegex(block, r"(?i)read-only|don't push|no more than")

    def test_assignment_in_task(self):
        launch = section(DOC, "Launch")
        self.assertIn(r'"task": "<assignment block>\n\n<prompt>\n\n<return block>"', launch)
        planner, child, _ = [part.split("```", 1)[0].replace("\n", " ")
                             for part in launch.split("```text\n")[1:]]
        for phrase in ("Planner helper", "<limits>", "Read only", "No edits",
                       "push, PR", "further delegation", "entry and recovery"):
            self.assertIn(phrase, planner)
        for phrase in ("<parent>", "<scope>", "<limits>", "<endpoint and permissions>",
                       "Exclusive writer transfer", "parent and task binding",
                       "t3-assignment.md", "phases/t3-start.md", "Release writing"):
            self.assertIn(phrase, child)

    def test_no_other_launcher(self):
        # Outside the sentences that forbid them, no other backend's launcher appears.
        lines = [line for line in DOC.splitlines()
                 if not re.search(r"(?i)\bno\b|never|not through|unsupported", line)]
        for launcher in ("claude --bg", "create_session", "antigravity launch", "SendMessage("):
            self.assertFalse([l for l in lines if launcher in l], launcher)


class Operations(unittest.TestCase):
    def test_handles_are_distinct(self):
        handles = [h for h, *_ in rows(DOC, "Handle")]
        self.assertEqual(handles, ["taskId", "child thread", "run", "link", "workspace"])
        self.assertIn("new** task", section(DOC, "Handles"))

    def test_inspect_and_steer(self):
        steer = section(DOC, "Inspect and steer")
        self.assertIn("**Don't poll.**", steer)
        self.assertIn("before its completion wake", steer)
        self.assertIn("No inherited grant", steer)
        self.assertIn("taskId and runId", steer)
        for state in ("working", "waiting_for_children", "result_available", "unknown"):
            self.assertIn(state, steer)
        for tool in ("t3_thread_read", "t3_thread_send", "task_cancel"):
            self.assertIn(tool, steer)
        self.assertIn("don't send it again", steer)
        self.assertIn("Never launch a fresh task for a unit whose thread", steer)

    def test_parent_owns_watch(self):
        owner = section(DOC, "PR ownership")
        self.assertIn("**spawner owns every PR watch**", owner)
        self.assertIn("Children never watch", owner)
        self.assertIn("never grants a merge", section(DOC, "Role limits"))

    def test_unsupported_named(self):
        unsupported = section(DOC, "Unsupported here")
        for name in ("Durable roles",
                     "Adoption", "Another environment's launch"):
            self.assertIn(name, unsupported)
        self.assertIn("context only", section(DOC, "Role limits"))

    def test_report(self):
        report = section(DOC, "Report")
        self.assertIn("**verbatim**", report)
        self.assertNotIn("claude attach <", report)


class Entry(unittest.TestCase):
    def test_route(self):
        self.assertIn("**On T3**", ENTRY)
        self.assertIn("`backends/t3.md`", ENTRY)
        self.assertIn("T3 never takes the Claude route", ENTRY)
        self.assertIn("**Outside Claude Code and T3**", ENTRY)
        self.assertNotIn("**Outside Claude Code or on T3**", ENTRY)
        # Step 1's Claude-only harness and model rules defer to the T3 table.
        self.assertIn("**On T3** these harness and model rules give way to `backends/t3.md`", ENTRY)

    def test_claude_routes_unchanged(self):
        self.assertIn('[ -n "${CLAUDE_CODE_REMOTE_SESSION_ID:-}" ] && echo cloud || echo local', ENTRY)
        for backend in ("backends/local.md", "backends/cloud.md", "backends/antigravity.md"):
            self.assertIn(backend, ENTRY)
        self.assertIn("`host.md`", ENTRY)

    def test_assignment_precedence(self):
        rules = section(DOC, "Who may launch")
        self.assertIn("delegated ticket implementer", rules)
        self.assertIn("check handoff", rules)
        self.assertIn("t3-assignment.md", rules)
        self.assertIn("same revision before crossing plugins", rules)
        self.assertIn("delegate-bounded", rules)
        self.assertIn("fresh batch ID", section(DOC, "Launch"))
        self.assertIn("fresh delegate", section(DOC, "Inspect and steer"))


if __name__ == "__main__":
    unittest.main()
