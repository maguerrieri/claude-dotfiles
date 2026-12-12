"""Offline CLI doubles by default. --live uses signed-out native CLIs in disposable homes."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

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
    print("codex-cli 0.177.3" if host == "codex" else "2.1.346 (Claude Code)" if host == "claude" else "1.5.29")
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
    if host == "agy":
        if name != "ticket-workflow":
            (dest / "plugin.json").write_text(json.dumps(dict(name=name, version=version)))
        manifest = home / ".gemini/config/import_manifest.json"
        imports = json.loads(manifest.read_text())["imports"] if manifest.exists() else []
        if not any(i["name"] == name for i in imports):
            imports.append(dict(name=name, source="antigravity" if name=="ticket-workflow" else "claude-code"))
        manifest.write_text(json.dumps(dict(imports=imports)))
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
        for folder in (self.home / ".claude", self.home / ".codex", self.home / ".gemini/config"):
            folder.mkdir(parents=True, exist_ok=True)
            physical = self.base / ("physical-" + folder.name)
            folder.rename(physical)
            folder.symlink_to(physical, target_is_directory=True)
        obsolete = self.repo / "plugins/ticket-workflow/obsolete.txt"
        obsolete.write_text("old release")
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
        obsolete.unlink()
        for name in ("spawn", "ticket-workflow"):
            manifest = self.repo / "plugins" / name / ".claude-plugin/plugin.json"
            manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.invoke("--verify", ok=False)
        self.invoke("--apply", *flags, ok=False)
        self.invoke("--apply", "--update", *flags)
        self.invoke("--verify")
        self.assertFalse((self.home / ".gemini/config/plugins/ticket-workflow/obsolete.txt").exists())
        for config in (self.home / ".claude", self.home / ".codex", self.home / ".gemini/config"):
            records = json.loads((config / "maguerrieri-toolbox-receipts.json").read_text())
            self.assertEqual(records["ticket-workflow"][1], "9.0.0")
        stale = self.home / ".gemini/config/plugins/ticket-workflow/obsolete.txt"
        stale.write_text("unexpected")
        self.invoke("--verify", "agy", ok=False)
        self.invoke("--apply", "--adopt", "agy", *flags, ok=False)
        self.assertEqual(stale.read_text(), "unexpected")
        stale.unlink()
        self.assertTrue(json.loads(settings.read_text())["alwaysThinkingEnabled"])
        self.assertIn('model_reasoning_effort = "medium"', codex.read_text())
        installed = self.home / ".gemini/config/plugins/spawn/skills/spawn/SKILL.md"
        installed.write_text("custom")
        self.invoke("--apply", "--update", "agy", *flags, ok=False)
        self.assertEqual(installed.read_text(), "custom")

    def test_manual_migration_and_project_scope(self):
        # The old documented setup, run without any provisioning receipts.
        def native(*args):
            return subprocess.run(args, env=self.env, cwd=self.base / "empty", check=True,
                                  capture_output=True, text=True).stdout

        project = self.base / "empty/.claude/settings.json"
        project.parent.mkdir()
        project_settings = json.dumps({"extraKnownMarketplaces": {
            MARKET: {"source": {"source": "directory", "path": str(self.base / "other")}}}})
        for host in ("claude", "codex"):
            native(host, "plugin", "marketplace", "add", self.repo)
            for name in PLUGINS:
                native(host, "plugin", "install" if host == "claude" else "add", name + "@" + MARKET)
        for name in PLUGINS:
            native("agy", "plugin", "install", self.repo / "plugins" / name)
        shutil.copytree(self.repo, self.base / "other")
        project.write_text(project_settings)
        receipt = self.home / ".claude/maguerrieri-toolbox-receipts.json"
        self.invoke("--verify")
        self.assertNotIn("unmanaged copy", self.invoke("--adopt"))
        self.assertFalse(receipt.exists())
        self.invoke("--apply", "--adopt", "--dedicated-agy-home")
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.invoke("--apply", "--update", "--dedicated-agy-home")
        self.invoke("--verify")
        self.assertEqual(set(json.loads(receipt.read_text())), set(PLUGINS))
        self.assertEqual(project.read_text(), project_settings)
        if LIVE:
            listing = json.loads(native("claude", "plugin", "marketplace", "list", "--json"))
            self.assertEqual(next(m["path"] for m in listing if m["name"] == MARKET), str(self.repo))
        user = self.home / ".claude/settings.json"
        user.write_text(project_settings)
        self.invoke("--apply", "claude", ok=False)
        self.assertEqual(user.read_text(), project_settings)

    def test_codex_config(self):
        file = self.home / ".codex/config.toml"
        file.write_text('# spawn@other and maguerrieri-toolbox\n'
                        '[projects."/tmp/spawn@other"]\ntrust_level="untrusted"\n'
                        '[plugins."other-spawn@elsewhere"]\nenabled=false\n')
        self.invoke("--apply", "codex")
        original = file.read_text()
        for other in ('[plugins."spawn@other"]\nenabled=false',
                      '[plugins."spawn\\u0040other"]\nenabled=true'):
            text = original + "\n" + other + "\n"
            file.write_text(text)
            self.assertIn("spawn@other", self.invoke("--apply", "codex", ok=False))
            self.assertEqual(file.read_text(), text)

    @unittest.skipIf(LIVE, "synthetic inventory")
    def test_marketplace_declaration(self):
        file = self.home / ".codex/config.toml"
        local = (f"[marketplaces.{MARKET}]\nsource_type = \"local\"\n"
                 f"source = {json.dumps(str(self.repo))}\n")
        file.write_text(local)
        self.assertIn("conflicting marketplace", self.invoke("--apply", "codex", ok=False))
        self.assertEqual(file.read_text(), local)
        file.unlink()
        self.invoke("--apply", "codex")
        for kind in ("local", "git"):
            declaration = local.replace('"local"', json.dumps(kind))
            file.write_text(declaration)
            output = self.invoke("--apply", "codex", ok=kind == "local")
            if kind == "git":
                self.assertIn("conflicting marketplace", output)
            self.assertEqual(file.read_text(), declaration)

    @unittest.skipIf(LIVE, "injected partial install")
    def test_adopt_refusals(self):
        receipt = self.home / ".claude/maguerrieri-toolbox-receipts.json"
        for flag in ("--verify", "--update"):
            self.invoke("--adopt", flag, "claude", ok=False)
        self.env["FAIL"] = PLUGINS[1]
        self.invoke("--apply", "claude", ok=False)
        del self.env["FAIL"]
        receipt.unlink(missing_ok=True)
        self.assertIn("requires all three", self.invoke("--apply", "--adopt", "claude", ok=False))
        self.assertFalse(receipt.exists())
        self.invoke("--apply", "claude")
        receipt.unlink()
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.assertIn("unmanaged", self.invoke("--apply", "--adopt", "claude", ok=False))
        self.assertFalse(receipt.exists())

    @unittest.skipIf(LIVE, "synthetic inventory")
    def test_invalid_config_and_sources(self):
        root = self.home / ".claude"
        root.write_text("file")
        self.assertIn("not a directory", self.invoke("--apply", "claude", ok=False))
        self.assertFalse((self.home / "calls").exists())
        root.unlink()
        self.invoke("--apply", "claude")
        inventory = self.home / "claude.json"
        data = json.loads(inventory.read_text())
        for bad in (None, str(self.base / "deleted"), 7):
            data["plugins"][0]["readFromFolder"] = bad
            inventory.write_text(json.dumps(data))
            self.assertIn("unexpected scope/source", self.invoke("--verify", "claude", ok=False))
        self.invoke("--apply", "codex")
        file = self.home / ".codex/config.toml"
        for bad in (f"marketplaces.{MARKET} = false", f"[marketplaces.{MARKET}]",
                    f'[marketplaces.{MARKET}]\nsource_type="local"\nsource="{self.repo}"\nenabled=false'):
            file.write_text(bad)
            self.assertIn("conflicting marketplace", self.invoke("--apply", "codex", ok=False))
            self.assertEqual(file.read_text(), bad)
        for bad in ("[broken", f'[plugins."spawn@{MARKET}"]\nenabled=false'):
            file.write_text(bad)
            self.invoke("--apply", "codex", ok=False)
            self.assertEqual(file.read_text(), bad)

    @unittest.skipIf(LIVE, "synthetic destinations")
    def test_occupied_and_linked_destinations(self):
        root = self.home / ".claude"
        (root / "plugins").mkdir(parents=True)
        dest = self.base / "existing"
        dest.mkdir()
        for link in (root / "plugins/cache", root / "maguerrieri-toolbox-receipts.json"):
            link.symlink_to(dest)
            self.assertIn("linked install", self.invoke("--apply", "claude", ok=False))
            link.unlink()
        self.invoke("--apply", "claude")
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        target = root / "plugins/cache" / MARKET / "spawn/9.0.0"
        target.symlink_to(dest)
        self.assertIn("unlisted upgrade", self.invoke("--apply", "--update", "claude", ok=False))
        target.unlink()
        target.mkdir()
        self.assertIn("unlisted upgrade", self.invoke("--apply", "--update", "claude", ok=False))
        self.assertEqual(list(dest.iterdir()), [])

    @unittest.skipIf(LIVE, "synthetic imports")
    def test_import_evidence(self):
        flags = ("--apply", "--dedicated-agy-home", "agy")
        self.invoke(*flags)
        self.invoke("--apply", "--adopt", "agy", ok=False)
        config = self.home / ".gemini/config"
        converted = config / "plugins/spawn/plugin.json"
        original = converted.read_text()
        converted.write_text(json.dumps(dict(json.loads(original), name="different")))
        self.assertIn("wrong converted manifest", self.invoke("--verify", "agy", ok=False))
        converted.write_text(original)
        imports = config / "import_manifest.json"
        data = json.loads(imports.read_text())
        next(row for row in data["imports"] if row["name"] == "spawn")["changed"] = True
        imports.write_text(json.dumps(data))
        manifest = self.repo / "plugins/spawn/.claude-plugin/plugin.json"
        manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), version="9.0.0")))
        self.assertIn("unmanaged or changed", self.invoke("--update", *flags, ok=False))
        for bad in ([], {"unknown": []}):
            (config / "maguerrieri-toolbox-receipts.json").write_text(json.dumps(bad))
            self.assertIn("invalid receipt", self.invoke("--verify", "agy", ok=False))

    def test_broken_links(self):
        config = self.home / ".claude"
        config.symlink_to(self.base / "missing")
        self.invoke("--apply", "claude", ok=False)
        config.unlink()
        config.mkdir()
        for leaf in ("plugins/cache", "maguerrieri-toolbox-receipts.json", "skills/spawn",
                     "settings.json"):
            link = config / leaf
            link.parent.mkdir(parents=True, exist_ok=True)
            link.symlink_to(self.base / "missing")
            self.invoke("--apply", "claude", ok=False)
            self.assertTrue(link.is_symlink())
            link.unlink()
        self.assertFalse((self.base / "missing").exists())
        self.assertFalse((self.home / "calls").exists())

    def test_failed_receipt_cleanup(self):
        write = runpy.run_path(str(self.repo / "scripts/provision.py"))["write_receipts"]
        file = self.base / "empty/receipt.json"
        file.write_text("{}")
        with patch("os.replace", side_effect=OSError("test")), self.assertRaises(OSError):
            write(file, {"spawn": []})
        self.assertEqual(file.read_text(), "{}")
        self.assertEqual(list(file.parent.iterdir()), [file])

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
        exe.write_text(exe.read_text().replace("1.0.0", "2.1.346-beta"))
        self.assertIn("unsupported", self.invoke("--apply", "claude", ok=False))
        self.assertFalse((self.home / "calls").exists())


if __name__ == "__main__":
    unittest.main()
