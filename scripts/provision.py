"""Provision user plugins from this trusted checkout. Default to a preview."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MARKET = "maguerrieri-toolbox"
PLUGINS = ("spawn", "conventions", "ticket-workflow")  # dependency first
MINIMUM = {"claude": "2.1.346", "codex": "0.177.3", "agy": "1.5.29"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version(value):
    require(re.fullmatch(r"\d+\.\d+\.\d+", value), f"unsupported version {value}")
    return tuple(map(int, value.split(".")))


def read(file):
    return json.loads(file.read_text())


def digest(folder, converted=False):
    require(folder.is_dir() and not folder.is_symlink(), f"missing or linked folder {folder}")
    files = {}
    for file in sorted(folder.rglob("*")):
        require(not file.is_symlink(), f"linked file {file}")
        if file.is_file():
            files[str(file.relative_to(folder))] = (
                hashlib.sha256(file.read_bytes()).hexdigest(), bool(file.stat().st_mode & 0o111))
    # Antigravity adds a generated manifest to the two converted plugins.
    if converted:
        files.pop("plugin.json", None)
    return hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()


def run(host, *args):
    # Avoid picking up the caller's project settings and workspace plugins.
    with tempfile.TemporaryDirectory() as cwd:
        result = subprocess.run([host, *args], cwd=cwd, text=True, stdin=subprocess.DEVNULL,
                                capture_output=True, timeout=90)
    require(result.returncode == 0,
            f"{host} {' '.join(args)} failed ({result.returncode}): "
            f"{(result.stderr or result.stdout).strip()[-500:]}")
    return result.stdout


def inventory(host, *args):
    result = json.loads(run(host, "plugin", *args, "list", "--json"))
    if host == "codex":
        result = result["marketplaces" if args else "installed"]
    require(isinstance(result, list), "unsupported inventory format")
    return result


def marketplace(host):
    if host == "agy":
        return True
    matches = [m for m in inventory(host, "marketplace") if m["name"] == MARKET]
    if not matches:
        return False
    entry = matches[0]
    if host == "claude":
        local = entry["source"] == "directory" and entry["path"] == str(ROOT)
        location = entry["installLocation"]
    else:
        source = entry["marketplaceSource"]
        local = source["sourceType"] == "local" and source["source"] == str(ROOT)
        location = entry["root"]
    require(len(matches) == 1 and local and location == str(ROOT),
            f"duplicate or conflicting marketplace {MARKET}, expected {ROOT}")
    return True


def installed(host, config):
    if host == "agy":
        require(not (config / "plugins.json").exists(),
                "plugins.json may register invisible plugins, use a separate home")
    entries = {}
    for item in inventory(host):
        key = item[{"claude": "id", "codex": "pluginId", "agy": "name"}[host]]
        name = key.split("@")[0]
        if name not in PLUGINS:
            continue
        require(name not in entries, f"duplicate installations of {name}")
        require(item["enabled"] is True, f"{key} disabled")
        src = ROOT / "plugins" / name
        if host == "agy":
            native = name == "ticket-workflow"
            require(item["source"] == ("antigravity" if native else "claude-code")
                    and (not native or name in item["hooks"]), f"unexpected import or hooks for {name}")
            folder = config / "plugins" / name
            require(item["path"] == str(folder), f"unexpected location for {name}")
        else:
            require(key == name + "@" + MARKET, f"conflicting plugin {key}")
            version(item["version"])
            folder = config / "plugins/cache" / MARKET / name / item["version"]
            if host == "claude":
                require(item["scope"] == "user" and item["installPath"] == str(folder)
                        and item.get("readFromFolder") == str(src), f"unexpected scope/source for {key}")
            else:
                require(item["source"]["source"] == "local" and item["source"]["path"] == str(src),
                        f"unexpected source for {key}")
        entries[name] = (item["version"], folder)
    return entries


def check_source(name):
    src = ROOT / "plugins" / name
    manifest = read(src / ".claude-plugin/plugin.json")
    require(manifest["name"] == name, f"wrong plugin at {src}")
    version(manifest["version"])
    require(not manifest.get("dependencies") or name == "ticket-workflow",
            f"unexpected dependencies for {name}")
    expected = {
        "spawn": ["spawn"],
        "conventions": ["commit-conventions", "pr-conventions", "repo-instructions"],
        "ticket-workflow": ["make-ticket", "start-ticket", "finish-ticket", "spawn-tickets",
                            "start-epic", "spawn-epic", "role", "ticket-workflow", "foreign-implementer"],
    }
    for skill in expected[name]:
        require((src / "skills" / skill / "SKILL.md").is_file(), f"missing skill {skill}")
    if name == "ticket-workflow":
        require(manifest["dependencies"] == ["spawn"], "unexpected workflow dependencies")
        for file in (".antigravity-plugin/plugin.json", "hooks.json", "hooks/hooks.json",
                     "skills/ticket-workflow/trackers/github.md",
                     "skills/ticket-workflow/profiles/default.md", "scripts/role-marker.sh"):
            require((src / file).is_file(), f"missing workflow resource {file}")
    return manifest["version"], digest(src)


def check_copy(host, name, entry, target, report=True):
    current, folder = entry
    require(current == target[0] and digest(folder, host == "agy" and name != "ticket-workflow")
            == target[1], f"{name} stale or modified files at {folder}")
    if report:
        print(f"  {name} {current} verified at {folder}")


def conflicts(host, config, entries, registered):
    # Native inventories can omit settings whose cache or source has disappeared.
    if host == "claude":
        file = config / "settings.json"
        settings = read(file) if file.exists() else {}
        declaration = settings.get("extraKnownMarketplaces", {}).get(MARKET)
        if declaration:
            require(registered and declaration["source"] == {"source": "directory", "path": str(ROOT)},
                    f"conflicting marketplace in {file}")
        for key, enabled in settings.get("enabledPlugins", {}).items():
            name = key.split("@")[0]
            if name in PLUGINS:
                require(name in entries and enabled is True and key == name + "@" + MARKET,
                        f"conflicting setting for {key} in {file}")
    elif host == "codex":
        file = config / "config.toml"
        if file.exists():
            # Conservative text check for Python versions without a TOML reader.
            text = file.read_text()
            for name in PLUGINS:
                require(name in entries or name + "@" not in text, f"inspect {name} in {file}")
            require(registered or MARKET not in text, f"inspect marketplace in {file}")
    else:
        file = config / "import_manifest.json"
        if file.exists():
            imports = read(file)["imports"]
            for name in PLUGINS:
                matches = [row for row in imports if row["name"] == name]
                require(not matches or (len(matches) == 1 and name in entries and
                        matches[0]["source"] == ("antigravity" if name == "ticket-workflow"
                                                 else "claude-code")), f"conflicting import of {name}")
    bases = [config]
    if host == "codex":
        bases.append(Path.home() / ".agents")
    for name in PLUGINS:
        for skill in (ROOT / "plugins" / name / "skills").glob("*/SKILL.md"):
            for base in bases:
                copy = base / "skills" / skill.parent.name / "SKILL.md"
                require(not copy.exists(), f"duplicate user skill {copy}")


def identity(host, config, name, entry):
    current, folder = entry
    record = [str(ROOT), current, digest(folder)]
    if host == "agy":
        # A later import can have identical files. Include its import metadata.
        manifest = config / "import_manifest.json"
        imports = read(manifest)["imports"] if manifest.exists() else []
        record.append([row for row in imports if row["name"] == name])
    return record


def plan(host, config, targets, registered, entries, receipts, update):
    conflicts(host, config, entries, registered)
    actions = []
    if not registered:
        require(not entries, "plugins present without their marketplace")
        actions.append((None, ["marketplace", "add", str(ROOT)]))
    for name, target in targets.items():
        entry = entries.get(name)
        if entry:
            current, folder = entry
            if current == target[0]:
                check_copy(host, name, entry, target)
                if receipts.get(name) != identity(host, config, name, entry):
                    print("    preexisting installation, automatic updates unavailable")
                continue
            require(version(current) < version(target[0]), f"refusing downgrade of {name} {current}")
            print(f"  stale {name} {current} -> {target[0]}")
            require(receipts.get(name) == identity(host, config, name, entry),
                    f"{name} unmanaged or changed, inspect before updating")
            require(update, "pass --update to allow upgrades")
        else:
            dest = (config / "plugins" / name if host == "agy" else
                    config / "plugins/cache" / MARKET / name)
            require(not dest.exists() and not dest.is_symlink(), f"unlisted installation at {dest}")
        if host == "agy":
            args = ["install", str(ROOT / "plugins" / name)]
        else:
            verb = "add" if host == "codex" else "update" if entry else "install"
            args = [verb, name + "@" + MARKET]
        actions.append((name, args))
    return actions


def provision(host, options, targets):
    require(shutil.which(host), f"missing {host} on PATH")
    raw = run(host, "--version").strip()
    match = re.search(r"\b\d+\.\d+\.\d+\b", raw)
    require(match and version(match[0]) >= version(MINIMUM[host]),
            f"unsupported {raw}, need {MINIMUM[host]} or newer")
    home = Path.home()
    config = {"claude": Path(os.environ.get("CLAUDE_CONFIG_DIR", home / ".claude")),
              "codex": Path(os.environ.get("CODEX_HOME", home / ".codex")),
              "agy": home / ".gemini/config"}[host]
    require(config.is_absolute(), "use an absolute config directory")
    config = config.resolve()
    print(f"{host} {raw} in {config}")
    if host == "agy" and not options.verify:
        print("  Three plugins disable agy local review. Use a separate non-reviewer account.")
        require(not options.apply or options.dedicated_agy_home, "requires --dedicated-agy-home")
    receipt = config / "maguerrieri-toolbox-receipts.json"
    receipts = read(receipt) if receipt.exists() else {}
    require(isinstance(receipts, dict), f"invalid receipt file {receipt}")
    registered = marketplace(host)
    entries = installed(host, config)
    actions = plan(host, config, targets, registered, entries, receipts, options.update)
    for name, args in actions:
        print(" ", "running" if options.apply else "would run", host, "plugin", *args)
        if not options.apply:
            continue
        run(host, "plugin", *args)
        if not name:
            require(marketplace(host), "marketplace registration failed")
            continue
        refreshed = installed(host, config)
        require(name in refreshed, f"{name} missing after install")
        entry = refreshed[name]
        check_copy(host, name, entry, targets[name])
        receipts[name] = identity(host, config, name, entry)
        with tempfile.NamedTemporaryFile(mode="w", dir=config, delete=False) as tmp:
            json.dump(receipts, tmp, indent=2)
        os.replace(tmp.name, receipt)
    if options.apply and actions:
        final = installed(host, config)
        for name in PLUGINS:
            require(name in final, f"{name} missing after install")
            check_copy(host, name, final[name], targets[name], report=False)
    require(not options.verify or not actions, "incomplete installation")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--apply", action="store_true", help="perform the planned installs")
    modes.add_argument("--verify", action="store_true", help="fail if installation is incomplete")
    parser.add_argument("--update", action="store_true", help="allow upgrades of unchanged managed copies")
    parser.add_argument("--dedicated-agy-home", action="store_true",
                        help="confirm this account is never used for agy local review")
    parser.add_argument("hosts", nargs="*", help="claude codex agy (default all)")
    options = parser.parse_args()
    if set(options.hosts) - MINIMUM.keys():
        parser.error("expected claude, codex or agy")
    manifest = read(ROOT / ".claude-plugin/marketplace.json")
    require(manifest["name"] == MARKET, "wrong marketplace")
    for name in PLUGINS:
        require([p["source"] for p in manifest["plugins"] if p["name"] == name]
                == ["./plugins/" + name], f"unexpected marketplace entry for {name}")
    targets = {name: check_source(name) for name in PLUGINS}
    print("APPLY" if options.apply else "VERIFY" if options.verify else "PREVIEW")
    failed = False
    for host in dict.fromkeys(options.hosts or MINIMUM):
        try:
            provision(host, options, targets)
        except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.TimeoutExpired) as error:
            print(f"{host} failed: {error}", file=sys.stderr)
            failed = True
    print("Inventory and files only. Check discovery and invocation in a fresh session.")
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"source error: {error}")
