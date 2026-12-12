"""Offline CLI doubles by default. --live uses signed-out native CLIs in disposable homes."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
LIVE = "--live" in sys.argv
if LIVE:
    sys.argv.remove("--live")
PLUGINS = ("spawn", "conventions", "ticket-workflow")
MARKET = "maguerrieri-toolbox"

FAKE = r'''
import json, os, shutil, sys
from pathlib import Path
host = Path(sys.argv[0]).name
args = sys.argv[1:]
home = Path.home()
if args == ["--version"]:
    print("0.177.3" if host == "codex" else "2.1.346" if host == "claude" else "1.5.29")
    sys.exit()
state = home / (host + ".json")
data = json.loads(state.read_text()) if state.exists() else {"market": [], "plugins": []}
if "list" in args:
    key = "market" if "marketplace" in args else "plugins"
    rows = data[key]
    print(json.dumps({("marketplaces" if key == "market" else "installed"): rows}
                     if host == "codex" else rows))
    sys.exit()
with (home / "calls").open("a") as log:
    print(host, *args, file=log)
if "marketplace" in args:
    data["market"].append(dict(name="maguerrieri-toolbox", source="directory", path=args[-1],
        root=args[-1], installLocation=args[-1], marketplaceSource=dict(sourceType="local",source=args[-1])))
else:
    name = Path(args[-1]).name.split("@")[0]
    if name == os.getenv("FAIL"):
        sys.exit(2)
    src = Path(args[-1]) if host == "agy" else Path(data["market"][0]["root"]) / "plugins" / name
    version = json.loads((src / ".claude-plugin/plugin.json").read_text())["version"]
    dest = (home / ".gemini/config/plugins" / name if host == "agy" else
            home / ("." + host) / "plugins/cache/maguerrieri-toolbox" / name / version)
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(src, dest)
    data["plugins"] = [p for p in data["plugins"] if p["name"] != name]
    data["plugins"].append(dict(name=name, id=args[-1], pluginId=args[-1], scope="user",
        readFromFolder=str(src), installPath=str(dest), version=version, enabled=True,
        path=str(dest), source=("antigravity" if name=="ticket-workflow" else "claude-code")
        if host=="agy" else dict(source="local", path=str(src)), hooks=[name]))
state.write_text(json.dumps(data))
'''


class Provision(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.home = self.base / "home"
        self.repo = self.base / "market place"
        for folder in ("home/.codex", "empty", "tmp", "bin"):
            (self.base / folder).mkdir(parents=True)
        for folder in [".claude-plugin", *("plugins/" + p for p in PLUGINS)]:
            shutil.copytree(ROOT / folder, self.repo / folder)
        (self.repo / "scripts").mkdir()
        shutil.copy(ROOT / "scripts/provision.py", self.repo / "scripts")
        self.env = dict(HOME=str(self.home), TMPDIR=str(self.base / "tmp"),
                        CODEX_HOME=str(self.home / ".codex"),
                        CLAUDE_CONFIG_DIR=str(self.home / ".claude"),
                        PATH=os.environ["PATH"] if LIVE else str(self.base / "bin"))
        if not LIVE:
            for host in ("claude", "codex", "agy"):
                exe = self.base / "bin" / host
                exe.write_text("#!" + sys.executable + "\n" + FAKE)
                exe.chmod(0o755)

    def invoke(self, *args, ok=True):
        result = subprocess.run([sys.executable, self.repo / "scripts/provision.py", *args],
                                cwd=self.base / "empty", env=self.env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode == 0, ok, result.stdout)
        return result.stdout

    def test_lifecycle(self):
        settings = self.home / ".claude/settings.json"
        settings.parent.mkdir()
        settings.write_text('{"alwaysThinkingEnabled":true}')
        codex = self.home / ".codex/config.toml"
        codex.write_text('model_reasoning_effort = "medium"\n')
        flags = ["--dedicated-agy-home"]
        calls = self.home / "calls"
        self.invoke(*flags)
        self.invoke("--verify", ok=False)
        self.assertFalse(calls.exists())
        self.invoke("--apply", *flags)
        before = calls.read_text() if not LIVE else None
        self.invoke("--verify")
        self.invoke("--apply", *flags)
        if not LIVE:
            self.assertEqual(calls.read_text(), before)
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.invoke("--verify", ok=False)
        self.invoke("--apply", *flags, ok=False)
        self.invoke("--apply", "--update", *flags)
        self.invoke("--verify")
        self.assertTrue(json.loads(settings.read_text())["alwaysThinkingEnabled"])
        self.assertIn('model_reasoning_effort = "medium"', codex.read_text())
        installed = self.home / ".gemini/config/plugins/spawn/skills/spawn/SKILL.md"
        installed.write_text("custom")
        self.invoke("--apply", "--update", "agy", *flags, ok=False)
        self.assertEqual(installed.read_text(), "custom")

    @unittest.skipIf(LIVE, "synthetic inventory")
    def test_duplicate_and_unowned(self):
        self.invoke("--apply", "claude")
        state = self.home / "claude.json"
        data = json.loads(state.read_text())
        data["plugins"].append(data["plugins"][0])
        state.write_text(json.dumps(data))
        self.assertIn("duplicate", self.invoke("--verify", "claude", ok=False))
        data["plugins"].pop()
        state.write_text(json.dumps(data))
        (self.home / ".claude/maguerrieri-toolbox-receipts.json").unlink()
        self.invoke("--verify", "claude")
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.assertIn("unmanaged", self.invoke("--apply", "--update", "claude", ok=False))

    @unittest.skipIf(LIVE, "injected errors")
    def test_resume_and_missing(self):
        (self.base / "bin/agy").unlink()
        self.env["FAIL"] = "conventions"
        self.assertIn("missing agy", self.invoke("--apply", ok=False))
        del self.env["FAIL"]
        self.invoke("--apply", "claude", "codex")
        self.invoke("--verify", "claude", "codex")
        self.assertEqual((self.home / "calls").read_text().count("spawn@"), 2)

    @unittest.skipIf(LIVE, "synthetic inventory")
    def test_conflicts(self):
        self.invoke("--apply", "agy", ok=False)
        state = self.home / "claude.json"
        for plugins in ([dict(id="spawn@other", enabled=True)],
                        [dict(id="spawn@" + MARKET, enabled=True, scope="project")]):
            state.write_text(json.dumps(dict(market=[], plugins=plugins)))
            self.invoke("--apply", "claude", ok=False)
        (self.home / ".codex/config.toml").write_text('[plugins."spawn@other"]\nenabled=false\n')
        self.invoke("--apply", "codex", ok=False)
        folder = self.home / ".gemini/config"
        folder.mkdir(parents=True)
        (folder / "import_manifest.json").write_text(json.dumps(
            {"imports": [{"name": "ticket-workflow", "source": "claude-code"}]}))
        self.assertIn("conflicting import", self.invoke("--apply", "agy", "--dedicated-agy-home", ok=False))
        (folder / "plugins.json").write_text("{}")
        self.invoke("--apply", "agy", "--dedicated-agy-home", ok=False)
        exe = self.base / "bin/claude"
        exe.write_text(exe.read_text().replace("2.1.346", "1.0.0"))
        self.assertIn("unsupported", self.invoke("--apply", "claude", ok=False))
        self.assertFalse((self.home / "calls").exists())


if __name__ == "__main__":
    unittest.main()
