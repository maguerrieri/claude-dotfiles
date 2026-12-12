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
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value), f"unsupported version {value}")
    return tuple(map(int, value.split(".")))


def same_directory(reported, expected):
    # Hosts may retain a config alias or print its physical path.
    if not isinstance(reported, str):
        return False
    try:
        path = Path(reported)
        return (path.is_absolute() and expected.is_dir()
                and path.resolve(strict=True) == expected.resolve(strict=True))
    except (OSError, RuntimeError, ValueError):
        return False


def config_root(folder):
    require(folder.is_absolute(), "use an absolute config directory")
    for part in (*reversed(folder.parents), folder):
        if part.is_symlink():
            require(part.is_dir(), f"broken config link {part}")
        elif part.exists():
            require(part.is_dir(), f"config path is not a directory {part}")
    return folder.resolve()


def guard_paths(host, config):
    # Permit a linked config root, never redirect a plugin write below it.
    root = config / "plugins"
    paths = [root, config / "maguerrieri-toolbox-receipts.json"]
    if host != "agy":
        paths.extend([root / "cache", root / "cache" / MARKET])
        root = root / "cache" / MARKET
    for name in PLUGINS:
        paths.append(root / name)
    for path in paths:
        require(not path.is_symlink(), f"linked install or receipt path {path}")
    files = {"claude": ("settings.json",), "codex": ("config.toml",),
             "agy": ("plugins.json", "import_manifest.json")}
    for file in files[host]:
        path = config / file
        require(not path.is_symlink() or path.is_file(), f"broken config link {path}")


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
        local = entry["source"] == "directory" and same_directory(entry["path"], ROOT)
        location = entry["installLocation"]
    else:
        source = entry["marketplaceSource"]
        local = source["sourceType"] == "local" and same_directory(source["source"], ROOT)
        location = entry["root"]
    require(len(matches) == 1 and local and same_directory(location, ROOT),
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
        version(item["version"])
        if host == "agy":
            native = name == "ticket-workflow"
            require(item["source"] == ("antigravity" if native else "claude-code")
                    and (not native or name in item["hooks"]), f"unexpected import or hooks for {name}")
            folder = config / "plugins" / name
            require(same_directory(item["path"], folder), f"unexpected location for {name}")
        else:
            require(key == name + "@" + MARKET, f"conflicting plugin {key}")
            folder = config / "plugins/cache" / MARKET / name / item["version"]
            if host == "claude":
                require(item["scope"] == "user" and same_directory(item["installPath"], folder)
                        and same_directory(item.get("readFromFolder"), src),
                        f"unexpected scope/source for {key}")
            else:
                require(item["source"]["source"] == "local" and same_directory(item["source"]["path"], src),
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
    if host == "agy" and name != "ticket-workflow":
        generated = read(folder / "plugin.json")
        require(generated["name"] == name and generated["version"] == current,
                f"wrong converted manifest for {name}")
    if report:
        print(f"  {name} {current} verified at {folder}")


def codex_settings(config):
    try:
        import tomllib
    except ImportError:
        try:
            import tomli as tomllib
        except ImportError:
            raise ValueError("Codex requires Python 3.11+ or tomli for config.toml") from None
    file = config / "config.toml"
    return tomllib.loads(file.read_text(encoding="utf-8")) if file.exists() else {}


def conflicts(host, config, entries, registered):
    # Native inventories can omit settings whose cache or source has disappeared.
    if host == "claude":
        file = config / "settings.json"
        settings = read(file) if file.exists() else {}
        declaration = settings.get("extraKnownMarketplaces", {}).get(MARKET)
        if declaration is not None:
            source = declaration.get("source") if isinstance(declaration, dict) else None
            require(registered and isinstance(source, dict) and source.get("source") == "directory"
                    and same_directory(source.get("path"), ROOT),
                    f"conflicting marketplace in {file}")
        for key, enabled in settings.get("enabledPlugins", {}).items():
            name = key.split("@")[0]
            if name in PLUGINS:
                require(name in entries and enabled is True and key == name + "@" + MARKET,
                        f"conflicting setting for {key} in {file}")
    elif host == "codex":
        settings = codex_settings(config)
        declaration = settings.get("marketplaces", {}).get(MARKET)
        if declaration is not None:
            require(registered and isinstance(declaration, dict)
                    and declaration.get("enabled", True) is True
                    and declaration.get("source_type") == "local"
                    and same_directory(declaration.get("source"), ROOT),
                    f"conflicting marketplace {MARKET} in config.toml")
        for key, plugin in settings.get("plugins", {}).items():
            name = key.split("@")[0]
            if name in PLUGINS:
                require(key == name + "@" + MARKET and name in entries
                        and isinstance(plugin, dict) and plugin.get("enabled", True) is True,
                        f"conflicting setting for {key} in config.toml")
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
                require(not copy.exists() and not copy.is_symlink() and not copy.parent.is_symlink(),
                        f"duplicate user skill {copy}")


def identity(host, config, name, entry):
    current, folder = entry
    record = [str(ROOT), current, digest(folder)]
    if host == "agy":
        # A later import can have identical files. Include its import metadata.
        manifest = config / "import_manifest.json"
        imports = read(manifest)["imports"] if manifest.exists() else []
        record.append([row for row in imports if row["name"] == name])
    return record


def plan(host, config, targets, registered, entries, receipts, update, adopt):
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
                if not adopt and receipts.get(name) != identity(host, config, name, entry):
                    print("    unmanaged copy, review before using --adopt")
                continue
            require(version(current) < version(target[0]), f"refusing downgrade of {name} {current}")
            if host != "agy":
                destination = folder.parent / target[0]
                require(not destination.exists() and not destination.is_symlink(),
                        f"unlisted upgrade destination at {destination}")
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


def write_receipts(file, records):
    tmp = tempfile.NamedTemporaryFile(mode="w", dir=file.parent, delete=False)
    try:
        with tmp:
            json.dump(records, tmp, indent=2)
        os.replace(tmp.name, file)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def provision(host, options, targets):
    require(shutil.which(host), f"missing {host} on PATH")
    home = Path.home()
    config = {"claude": Path(os.environ.get("CLAUDE_CONFIG_DIR", home / ".claude")),
              "codex": Path(os.environ.get("CODEX_HOME", home / ".codex")),
              "agy": home / ".gemini/config"}[host]
    config = config_root(config)
    guard_paths(host, config)
    raw = run(host, "--version").strip()
    match = re.fullmatch(r"(?:codex-cli )?(\d+\.\d+\.\d+)(?: \(Claude Code\))?", raw)
    require(match and version(match[1]) >= version(MINIMUM[host]),
            f"unsupported {raw}, need {MINIMUM[host]} or newer")
    print(f"{host} {raw} in {config}")
    if host == "agy" and not options.verify:
        print("  Three plugins disable agy local review. Use a separate non-reviewer account.")
        require(not options.apply or options.dedicated_agy_home, "requires --dedicated-agy-home")
    receipt = config / "maguerrieri-toolbox-receipts.json"
    receipts = read(receipt) if receipt.exists() else {}
    require(isinstance(receipts, dict) and set(receipts) <= set(PLUGINS), f"invalid receipt file {receipt}")
    registered = marketplace(host)
    entries = installed(host, config)
    actions = plan(host, config, targets, registered, entries, receipts, options.update, options.adopt)
    if options.adopt:
        require(not actions, "adoption requires all three matching installations")
        records = {name: identity(host, config, name, entries[name]) for name in PLUGINS}
        if records != receipts:
            print("  recording existing copies" if options.apply else "  would record existing copies")
            if options.apply:
                write_receipts(receipt, records)
        return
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
        write_receipts(receipt, receipts)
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
    operation = parser.add_mutually_exclusive_group()
    operation.add_argument("--adopt", action="store_true", help="record three matching manual installs")
    operation.add_argument("--update", action="store_true", help="allow upgrades of unchanged managed copies")
    parser.add_argument("--dedicated-agy-home", action="store_true",
                        help="confirm this account is never used for agy local review")
    parser.add_argument("hosts", nargs="*", help="claude codex agy (default all)")
    options = parser.parse_args()
    if options.verify and (options.adopt or options.update):
        parser.error("--verify cannot be combined with --adopt or --update")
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
        except (OSError, ValueError, KeyError, TypeError, AttributeError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f"{host} failed: {error}", file=sys.stderr)
            failed = True
    print("Inventory and files only. Check discovery and invocation in a fresh session.")
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"source error: {error}")
