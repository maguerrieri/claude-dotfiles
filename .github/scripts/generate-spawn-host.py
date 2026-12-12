"""Package the ticket-workflow host contract for standalone spawn installs."""
import argparse
from pathlib import Path

PLUGINS = Path(__file__).resolve().parents[2] / "plugins"
SOURCE = PLUGINS / "ticket-workflow/skills/ticket-workflow/host.md"
OUTPUT = PLUGINS / "spawn/skills/spawn/host.md"
COMMAND = "python3 .github/scripts/generate-spawn-host.py"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail on drift without writing")
    args = parser.parse_args()
    header = f"<!-- Generated from {SOURCE.relative_to(PLUGINS.parent)} by {COMMAND}. -->\n\n"
    expected = header.encode() + SOURCE.read_bytes()
    if args.check:
        if not OUTPUT.is_file() or OUTPUT.read_bytes() != expected:
            raise SystemExit(f"Missing or stale spawn host.md. Run {COMMAND}")
    else:
        OUTPUT.write_bytes(expected)


if __name__ == "__main__":
    main()
