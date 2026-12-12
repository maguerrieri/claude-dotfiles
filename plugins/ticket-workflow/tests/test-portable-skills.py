"""Offline packaging checks by default. Pass CLI names to exercise clean installs."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
MARKET = "maguerrieri-toolbox"
WRAPPERS = "make-ticket start-ticket finish-ticket spawn-tickets start-epic spawn-epic role".split()
SKILLS = {
    "ticket-workflow": WRAPPERS + ["ticket-workflow", "foreign-implementer"],
    "spawn": ["spawn"],
    "conventions": ["commit-conventions", "pr-conventions", "repo-instructions"],
}
PROBE = "--check 42 two words"


def check_t3_start(skill, portable):
    phase = "phases/t3-start.md"
    assert portable.index("--check") < portable.index(phase) < portable.index("Otherwise report")
    assert "t3-assignment.md" in portable[:portable.index(phase)]
    assert "`plan`" in portable and "`delegate-bounded`" in portable
    document = (skill / phase).read_text()
    assert document.index("t3-assignment.md") < document.index("FETCH")
    assert "Step 0" in document and "Step 2" in document and "SPAWN_CAP" in document
    assert "REVIEW_BOT" in document and "owner-review.sh" in document
    assert "A delegate never registers a stack or invokes FINISH" in document
    assert "`unwatch_pull_request`" in document and "`watch_pull_request`" in document

    # Exercise the installed first-match rules, including conflicting signals.
    def select(header, facts):
        table = document.split("| " + header + " |", 1)[1].split("\n\n", 1)[0]
        for line in table.splitlines()[2:]:
            required, action = [cell.strip() for cell in line.strip("|").split("|")]
            if set(required.split()) <= set(facts.split()):
                return action
        raise AssertionError(facts)

    for facts, expected in [
        ("supervised", "stop"), ("verified", "stop"), ("", "stop"),
        ("verified supervised local", "local"),
        ("verified supervised", "stop"), ("verified delegate", "stop"),
        ("verified supervised reviewHandoff", "deliver"),
        ("verified delegate local", "local"),
        ("verified delegate local draftPR", "stop"),
        ("verified supervised local reviewHandoff", "stop"),
        ("verified delegate reviewHandoff", "stop"),
        ("verified delegate draft", "stop"), ("delegate draftPR", "stop"),
        ("verified delegate draftPR", "draftPR"),
        ("verified delegate supervised draftPR", "stop"),
        ("verified supervised reviewHandoff landing", "stop"), ("verified delegate landing draftPR", "stop"),
    ]:
        assert select("Assignment facts", facts) == expected, facts
    for facts, expected in [
        ("capable bound exclusive", "proceed"), ("bound exclusive", "stop"),
        ("capable exclusive", "stop"), ("capable bound shared", "stop"),
        ("capable bound shared exclusive", "proceed"),
    ]:
        assert select("Workspace facts", facts) == expected, facts
    for facts, expected in [
        ("delegate checks", "return"), ("delegate review", "return"),
        ("terminal checks", "release"), ("blocked ready", "report"),
        ("blocked waiting review", "until: merged"), ("blocked waiting checks", "until: checks"),
        ("blocked checks", "report"), ("terminal blocked waiting review", "release"),
        ("review checks", "until: merged"), ("checks", "until: checks"),
        ("ready", "handoff"), ("", "report"),
    ]:
        assert select("PR facts", facts) == expected, facts


def check_files(roots):
    for plugin, names in SKILLS.items():
        for name in names:
            rel = Path("skills", name, "SKILL.md")
            assert (roots[plugin] / rel).read_bytes() == (ROOT / "plugins" / plugin / rel).read_bytes(), rel
    assert "Outside Claude Code" in (roots["spawn"] / "skills/spawn/SKILL.md").read_text()
    skills = roots["ticket-workflow"] / "skills"
    for name in WRAPPERS:
        wrapper = (skills / name / "SKILL.md").read_text()
        assert "$ARGUMENTS" in wrapper and "Outside Claude Code" in wrapper, name
        if name != "role":
            assert "../ticket-workflow/SKILL.md" in wrapper, name
        if name not in ("role", "spawn-epic"):
            assert "via the Skill tool" in wrapper, name
    assert "disable-model-invocation: true" in (skills / "foreign-implementer/SKILL.md").read_text()
    sibling = (skills / "start-ticket" / "../ticket-workflow/SKILL.md").resolve(strict=True)
    assert sibling.parent.parent == skills.resolve()
    assert "--check" in (skills / "start-ticket/SKILL.md").read_text()
    workflow = sibling.read_text()
    portable = workflow.split("## Portable entry", 1)[1].split("## Invocation discipline", 1)[0]
    assert "--check" in portable and "../foreign-implementer/SKILL.md" in portable
    assert "Never start a second issue or merge" in portable
    check_t3_start(sibling.parent, portable)
    for resource, title in (("trackers/github.md", "# Tracker adapter: GitHub Issues"),
                            ("profiles/default.md", "# Profile: default")):
        assert resource in portable
        assert (sibling.parent / resource).read_text().splitlines()[0] == title
    assert (skills.parent / "scripts/role-marker.sh").is_file()
    assert (roots["spawn"] / "skills/spawn/backends/local.md").is_file()


def smoke(cli, tmp):
    # Claude loads local marketplaces straight from their folder. Stage a copy.
    market = tmp / "market"
    shutil.copytree(ROOT / ".claude-plugin", market / ".claude-plugin")
    manifest = json.loads((market / ".claude-plugin/marketplace.json").read_text())
    assert manifest["name"] == MARKET
    sources = {entry["name"]: entry["source"] for entry in manifest["plugins"]}
    for plugin in SKILLS:
        assert sources[plugin] == "./plugins/" + plugin
        shutil.copytree(ROOT / sources[plugin], market / sources[plugin])
    ticket = market / sources["ticket-workflow"]
    assert "spawn" in json.loads((ticket / ".claude-plugin/plugin.json").read_text())["dependencies"]
    work = tmp / "empty"
    work.mkdir()
    home = tmp / "home"
    home.mkdir()
    (home / ".codex").mkdir()
    (tmp / "tmp").mkdir()
    env = dict(PATH=os.environ["PATH"], HOME=str(home), CODEX_HOME=str(home / ".codex"),
               CLAUDE_CONFIG_DIR=str(home / ".claude"), TMPDIR=str(tmp / "tmp"))

    def run(*args, check=True):
        return subprocess.run([cli, *args], cwd=work, env=env, text=True,
                              stdout=subprocess.PIPE, timeout=45, check=check).stdout

    def cache(dirname):
        return {p: home / dirname / "plugins/cache" / MARKET / p /
                json.loads((market / "plugins" / p / ".claude-plugin/plugin.json").read_text())["version"]
                for p in SKILLS}

    if cli == "offline":
        roots = {p: market / "plugins" / p for p in SKILLS}
    elif cli == "agy":
        for plugin in SKILLS:
            run("plugin", "install", str(market / "plugins" / plugin))
            if plugin == "ticket-workflow":
                assert [p["name"] for p in json.loads(run("plugin", "list", "--json"))] == [plugin]
        installed = json.loads(run("plugin", "list", "--json"))
        roots = {p["name"]: Path(p["path"]) for p in installed if p["enabled"]}
        for p in installed:
            assert sorted(p["skills"]) == sorted(SKILLS[p["name"]])
        print("agy plugin inventory only")
    else:
        run("plugin", "marketplace", "add", str(market))
        if cli == "codex":
            roots = cache(".codex")
            run("plugin", "add", "ticket-workflow@" + MARKET)
            assert not roots["spawn"].parent.exists()
            for plugin in ("spawn", "conventions"):
                run("plugin", "add", plugin + "@" + MARKET)
            listing = run("debug", "prompt-input")
            print("codex prompt listing only")
        else:
            roots = cache(".claude")
            run("plugin", "install", "ticket-workflow@" + MARKET)
            assert roots["spawn"].is_dir()
            run("plugin", "install", "conventions@" + MARKET)
            # Signed out. Check the local dispatch before the login error.
            stream = run("-p", "--strict-mcp-config", "--tools", "", "--verbose",
                         "--output-format", "stream-json", "/start-ticket " + PROBE, check=False)
            listing = next(e["skills"] for e in map(json.loads, stream.splitlines())
                           if e.get("subtype") == "init")
            assert any("Start work on issue: **" + PROBE + "**" in f.read_text()
                       and str(market / "plugins/ticket-workflow/skills/start-ticket") in f.read_text()
                       for f in (home / ".claude/projects").glob("*/*.jsonl"))
            print("claude init and bare command expansion only")
        for plugin, names in SKILLS.items():
            for name in names:
                assert plugin + ":" + name in listing, name
    for folder in roots.values():
        assert tmp in folder.resolve().parents, folder
    check_files(roots)
    print(cli, "installed files and resource paths OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("clients", nargs="*", default=["offline"])
    for client in parser.parse_args().clients:
        if client not in ("offline", "claude", "codex", "agy"):
            parser.error("expected offline, claude, codex or agy")
        with tempfile.TemporaryDirectory(prefix="toolbox-") as directory:
            smoke(client, Path(directory).resolve())
