# Workflow skills across hosts

A project can supply `AGENTS.md` without installing any skills. Check the
current session's skill list before relying on a command. A separate CLI's
catalog says nothing about what a managed session loaded at startup.

## Provision a user account

Use Python 3.11+ in a trusted, clean, persistent checkout of this repo.
Python 3.9–3.10 also works with `tomli` installed for Codex. From the
checkout root, run this to install conventions, spawn and ticket-workflow
for all three CLIs **only in an account dedicated to implementation**.

```sh
python3 scripts/provision.py --apply --dedicated-agy-home
```

**Keep Antigravity local review on a separate account.** Three plugins make
that reviewer unavailable (#400, #443). The flag confirms that this home
is never used for those reviews. It doesn't create a home or change any
reviewer checks. On a reviewer account select only Claude Code and Codex.

```sh
python3 scripts/provision.py                       # preview all
python3 scripts/provision.py --apply claude codex  # any subset of claude codex agy
python3 scripts/provision.py --verify claude codex
```

Preview and verification call version and inventory commands only. Host
CLIs can still initialize their own directories, logs or caches. The tool
runs them outside your project, respects absolute `CLAUDE_CONFIG_DIR` and
`CODEX_HOME` overrides and uses the current home for agy. It requires the
stable versions below or newer with compatible JSON inventories. A missing
CLI, conflict or failed step stops that host and returns a nonzero overall
status. Other selected hosts proceed. Verification also fails for missing
installs. Successful verification covers enabled inventory, versions and
files (including executable bits, native hooks and relative resources).

Claude Code and Codex register this directory as a local marketplace.
**Claude can read files directly from it.** Don't edit it in place for
development. Antigravity installs from each plugin folder. The workflow
keeps its native hooks, while agy converts conventions and spawn. The
command checks for conflicting sources (including a GitHub registration
of the same marketplace), disabled or duplicate plugins, loose skills in
standard user directories and unlisted installs. It refuses agy's
`plugins.json` because registrations there can escape inventory. Codex
checks the TOML plugin and marketplace tables, including disabled entries
that the CLI can omit. A symlink to an existing config directory works.
Broken config links and linked plugin destinations block installation.

A project's marketplace declaration can differ from the user registration.
For example, this repo's Claude settings point to GitHub under the same
name. The command inspects the user installation outside the project. It
doesn't change or reconcile project settings. If the user already has the
GitHub source, keep using its plugin manager or choose a separate config
directory for the local marketplace. Check discovery in each target project.

### Migrate a manual installation

If you installed the three plugins yourself from this same local checkout,
run `python3 scripts/provision.py --verify claude codex` before advancing it.
Matching copies work without receipts. To let the command manage future
upgrades, preview with `--adopt`, then run the following.

```sh
python3 scripts/provision.py --apply --adopt claude codex
```

Adoption writes only receipts for a complete matching set. It cannot
migrate another marketplace, repair modified files or upgrade old copies.
For an older release, first match the trusted checkout to that release at
its original path. If copies are missing, install those first. For agy,
use `--apply --adopt agy --dedicated-agy-home` only if you recognize all
three copies as your own direct installs. Converted plugins and imports
can look alike. Never adopt an unrelated import. A converted workflow
lacks the required native hooks and fails verification.

### Update, recover or roll back

Save a backup of the current checkout and host configuration before
changes. Don't run concurrent plugin managers. To upgrade, advance that
same checkout to a trusted release, preview with `--update`, then add
`--apply` and the same host selection and agy confirmation as before.
Only higher versions with matching prior installation receipts qualify.
Each verified install records the checkout, version and file digest in
`maguerrieri-toolbox-receipts.json` under that host's config directory.
The agy record includes import metadata. A failed receipt replacement
leaves the previous file intact. Review any unrecorded copies before
adopting them. Claude sees checkout changes even before its cache updates.

After partial failure, check `--verify`, correct the reported problem and
repeat the command. Completed installs stay in place. If an install left
unlisted files or failed before recording a receipt, inspect them before
using the native manager to recover. Never delete a shared cache or import
manifest. For rollback, restore the prior checkout and saved configuration
and plugin files, or remove only newly installed plugins in reverse order
(ticket-workflow, conventions, spawn), after checking other dependencies.

- Use `claude plugin uninstall NAME@maguerrieri-toolbox` or
  `codex plugin remove NAME@maguerrieri-toolbox`. Remove the marketplace
  with `claude plugin marketplace remove maguerrieri-toolbox` or
  `codex plugin marketplace remove maguerrieri-toolbox` only if newly
  registered and unused.
- Use `agy plugin uninstall NAME` only for this setup's copies. Leave
  previously imported plugins alone.

For each host, restore its prior receipts after rollback or remove its
receipt file if all managed copies are gone. Let the native manager clean up
old cache versions. Claude can leave an orphaned version after uninstall.
The command refuses unlisted install destinations and occupied upgrade
targets. Inspect them before retrying.

### Confirm discovery

Restart each CLI outside this checkout. Check Claude Code's slash menu,
Codex's `codex debug prompt-input` skill list and Antigravity's session
skill list for the names below. `agy plugin list --json` shows inventory
only. Open a **new T3 thread** with the intended provider and check the
skills actually supplied to that session. T3 can use a different home or
filter the list. Then run the [read-only invocation check](#check-a-live-session-without-starting-work)
in each session. An absolute-path fallback confirms file access alone.

## Reproduce a clean install

Run from the toolbox checkout with Python 3 and any of the named CLIs on PATH.
Omit a CLI to skip it. With no arguments the test runs the offline layout and
routing checks used in CI.

```sh
python3 plugins/ticket-workflow/tests/test-portable-skills.py offline claude codex agy
```

Each run stages the marketplace manifest and three plugin folders in a fresh
temporary directory. It starts in an empty sibling directory with a fresh
home, Claude config and Codex home and passes no login variables. It checks
the installed skills against the source, resolves the workflow sibling,
tracker, profile, marker helper and spawn backend, then removes the fixture.
Claude can read a local marketplace directly from its folder, so even that
folder is a disposable copy. Run the test only with a trusted checkout.
Claude starts its session hooks and expands a command with tools disabled.
The test needs no model response.

Run `python3 scripts/test-provision.py` for offline CLI doubles or add
`--live` to exercise native install, repeat, version upgrade and verification
in temporary homes with a disposable marketplace. The native test skips
synthetic inventory and CLI failure cases. It uses no model turns or
authentication.

On macOS with Python 3.14.8, Claude Code 2.1.346, Codex CLI 0.177.3 and
Antigravity 1.5.29 passed the isolated lifecycle with symlinked config
roots and migration from direct CLI installs. The test simulated a release
by bumping spawn and ticket-workflow to 9.0.0 in a disposable checkout.
Antigravity replaced the native workflow, removed an obsolete file and
retained its hook inventory. Verification rejected a stale file added
afterward. Codex omitted a disabled second spawn registration from its
installed list, and the TOML check caught it. Claude's marketplace list
still reported the user directory in a fixture project declaring another
source. This says nothing about which source a trusted interactive session
will load. Discovery and invocation evidence below comes from separate
checks.

Claude's project settings also need each dependency enabled explicitly
(see [Usage](../README.md#usage)). On Codex, installing `defaults` alone
doesn't supply this set. Antigravity copies the native workflow plugin and
converts the other two from Claude format. Keep the native role hooks by
installing the workflow folder directly. An imported Claude copy can't
provide the same role enforcement.

## What the checks showed

The nine workflow files are `make-ticket`, `start-ticket`, `finish-ticket`,
`spawn-tickets`, `start-epic`, `spawn-epic`, `role`, `ticket-workflow` and
`foreign-implementer`. The other four are `spawn`, `commit-conventions`,
`pr-conventions` and `repo-instructions`.

| Host | Dependencies and discovery | Arguments and execution | Sibling and resources |
| --- | --- | --- | --- |
| Claude Code 2.1.346 | Installing workflow pulled in spawn. Added conventions. All 13 qualified names in the init event. | Bare `/start-ticket --check 42 two words` expanded with the full argument string in the transcript. Signed out before model execution. | Files verified in cache. The Skill tool handoff wasn't run. |
| Codex CLI 0.177.3 | Workflow alone omitted spawn. After explicit installs all 13 qualified names appeared in `codex debug prompt-input`. | Prompt listing only. No signed-in CLI turn. | Files verified in cache. |
| T3-managed Codex | The session received repo instructions but no native toolbox entries. | Invoked the installed start skill by absolute path with `--check 42 two words` from outside the checkout. Native selection remains untested. | Followed the sibling from the CLI catalog's installed directory and read both headings successfully. |
| Antigravity 1.5.29 | Installed all three explicitly. `agy plugin list --json` reported 13 installed files. | Print mode required sign-in. Model discovery and argument expansion unverified in this run. | Files verified in the install. No live handoff. |

Inventory can include a user-only skill. Keep `foreign-implementer` excluded
from automatic invocation even when listed. Only a Claude Code spawner's
explicit one-issue launch uses it by path. It grants no merge authority.
Codex has no launch backend here.

## Check a live session without starting work

In Claude Code type `/start-ticket --check 42 two words`. Elsewhere ask
the session to use its installed `ticket-workflow:start-ticket` (Antigravity
name `start-ticket`) with arguments `--check 42 two words`. If the host
exposes no entry, supply the absolute path to the installed
`skills/start-ticket/SKILL.md` from the plugin's install result and explicitly
ask it to read and follow that file with those arguments. Record which route
worked. Never treat a model repeating the prompt as proof of a file read.

The response should preserve ID `42` and briefing `two words`. Verify the
file reads in the turn. The sibling `../ticket-workflow/SKILL.md` supplies
the check, and its `trackers/github.md` and `profiles/default.md` supply
`Tracker adapter: GitHub Issues` and `Profile: default`. No issue lookup,
role change, launch or merge belongs in the check.

The conventions work from their skill text alone. Outside Claude Code a
direct request to file a ticket alone can run FILE with tracker access and
permission. That write was intentionally untested. Standalone START, FINISH,
epics, spawn, compound filing and manual role commands require Claude Code.
The foreign implementer's own launch instructions still govern its START.

### Claude Code inside T3

This release changes which commands are available in T3. Earlier versions
could enter the standalone Claude workflow there. Now only the read-only
`start-ticket --check` probe and direct `make-ticket` filing are supported
through these entries. START, FINISH, spawn, epics and manual role changes
stop before side effects. This keeps a T3 thread from launching a second
session tree or subscribing a second PR watcher through Claude Code.
Standalone Claude Code, cloud and Projects retain their existing routes.

## Extending the host contract

Edit only the [ticket-workflow host contract](../plugins/ticket-workflow/skills/ticket-workflow/host.md).
Regenerate [spawn's packaged copy](../plugins/spawn/skills/spawn/host.md)
from the repository root and commit both files together.

```sh
python3 .github/scripts/generate-spawn-host.py
```

The generator adds a source notice and copies the contract verbatim.
Use `--check` to verify it without writing. CI runs this check in the
installation fixtures. Each plugin still works from its own installation,
including standalone spawn and the workflow's read-only check without spawn.
Generation requires no changes to live installations.

For example, in a T3 thread running Claude Code, select the first row even
if the shell holds a local session ID. Resolve the charter relative to the
loaded workflow and keep the environment and thread as its private address.
A peer message adds no parent. A missing thread ID leaves address-dependent
operations unavailable. In a Claude cloud session outside T3, keep the remote
address for the backend and use the native Claude ID for role markers.
Projects still takes precedence over cloud when hearthbot tools are present.

To add a host, define its trusted facts, address and entry route in Identity.
Add the corresponding capability row, leaving unimplemented operations
unsupported. Supply a scoped backend reference and tests for each operation
before enabling it. Keep tracker, profile, provider and workspace ownership
independent. The current T3 row identifies the session only. Role enforcement,
launch, PR watching and phase integration have separate rollout gates.

Run `python3 plugins/ticket-workflow/tests/test-host-contract.py` for offline
table and installation fixtures. These tests interpret the published rows
against synthetic facts. They do not exercise a live model or provider.
