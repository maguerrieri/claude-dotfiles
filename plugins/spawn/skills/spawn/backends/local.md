# Backend: local (`claude --bg`)

The spawner is running on a machine the user has a shell on. Sessions are
background jobs of the local CLI, recorded under the Claude config directory's
`jobs/` (`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs/`; each config root has its
own), and the user inspects them with `claude agents`, `claude attach`, and
`claude logs`.

## Resolve a durable launch directory

The bg job records its launch cwd (in `jobs/<id>/state.json`, above), and later
attach/resume re-enters that directory. **Never spawn a background session from
inside a disposable worktree** — once the worktree is cleaned up (e.g. when the
spawning ticket session finishes), the recorded cwd dangles and attaching to the
spawned job fails with "session ended", even if the job completed fine.

- **In a git checkout:** launch from the repo's **main checkout** — the first entry
  of `git worktree list`:
  ```bash
  launch_dir=$(git worktree list --porcelain 2>/dev/null | head -1 | sed 's/^worktree //'); launch_dir=${launch_dir:-$PWD}
  ```
  (`--porcelain` keeps paths with spaces intact; in typical layouts the parent of
  `git rev-parse --git-common-dir` gives the same answer.) The `${launch_dir:-$PWD}`
  fallback makes the line safe to run unconditionally — inside a main checkout it's
  a no-op, and outside any git repo it resolves to the current dir instead of
  erroring. The spawned session sets up its own workspace anyway; the launch cwd
  only needs to be **stable**.
- **Not in a git repo:** the fallback above gives the current dir — fine, unless
  it's itself temporary (a job tmp dir, `/tmp`), in which case pick a durable one
  (e.g. `$HOME` or the relevant project dir).

## Find and resume before you spawn

A background session whose process is gone (a machine restart, `claude stop`, a
crash, or a finished session that exited) still exists and can be continued
**with its context**. A
fresh session for the same unit starts from nothing: it re-reads the work from
PRs and the tracker, loses in-flight reasoning, and may redo decisions. So when a
unit may already have a session (a re-spawn after a restart, a retried fan-out, a
caller whose names are deterministic, like ticket-workflow's `<prefix> <ID>: …`),
look it up first and **resume it; spawn fresh only when nothing resumable
matches**.

**Look up with `claude agents --json --all`, and nothing else.** Two lookalikes
give a false "none":

- **`ListAgents`** (the SendMessage directory) lists **live** sessions only. A
  stopped session isn't in it, so its absence proves nothing.
- **Bare `claude agents`** needs a TTY. From a tool call it exits with *"requires
  an interactive terminal (stdout is not a TTY)"*. Sending stderr to `/dev/null`
  and reading the empty output as "no sessions" is exactly how a stopped
  coordinator got replaced by a fresh one (#194).

`--json` prints interactive and background sessions without a TTY, and `--all`
adds the completed ones (without it, `done` sessions are left out). Each row has
`name`, `sessionId`, `state`, `cwd` (the recorded launch dir), `kind`,
`startedAt` (epoch milliseconds), and `id` (the job's short id; resume takes
`sessionId`), and a row whose process is alive adds `pid` and `status`. Both
are verified on Claude Code 2.1.312, where every row with a `pid` was a live
process and no row without one was. **The lifecycle is `state`, not
`status`**: `state` is `working`, `blocked`, `done` or `stopped`, while
`status` (`busy`, `idle`, `waiting`) only says what a live session is doing
right now. A `stopped` row never has a `pid` or a `status`; a `done` row has
them while the session sits idle after its turn, and a `blocked` row loses
them when its process dies at a prompt (a restart, say). **List once per run**
and match every unit against that one listing, rather than re-listing per unit:
the list grows with every session ever run, across every project on the
machine.

**Match on the launch dir as well as the name.** The listing is machine-wide,
and a name alone can collide: two clones, or two repos with the same basename
under different owners, produce the same `<prefix> <ID>: …` names. Every unit is
launched from the durable launch dir (above), so keep only rows whose `cwd` is
exactly that dir (`claude agents --cwd` matches everything *under* a path, which
is too loose). If you recorded a unit's handle at spawn, match that `sessionId`
instead: it survives the user renaming the session, which a name match misses.
Otherwise match by name, exactly or by prefix when only part of the name is
deterministic; `$ps` takes several prefixes for one unit when its name has more
than one spelling (a caller's ID with and without a `#`). A caller whose name
can start differently from one launch to the next matches the part that stays
put instead, with its own filter in place of the name filter below:
ticket-workflow matches the issue ID before the name's first `: `
(its `phases/spawn.md` Step 3).

`$launch_dir` is the durable launch dir from the section above: **resolve it
before the lookup**, since an empty value matches no row and reads as "none".

```bash
agents=$(mktemp) && claude agents --json --all > "$agents"   # once; stop here if it fails
jq --arg dir "$launch_dir" --argjson ps '["<prefix>", "<alternate prefix>"]' \
  '[.[] | select(.cwd == $dir)
        | select((.name // "") as $n | any($ps[]; . as $p | $n | startswith($p)))
        | .class = (if .pid != null then "running"
                    elif IN(.state; "working", "blocked", "done", "stopped") then "resumable"
                    else "unplaced" end)]
   | sort_by(.startedAt)' "$agents"
```

The filter tags each match with a `class`. `running`: the row has a `pid`, so
its process is alive, whatever its `state` (`working`, `blocked` on input or a
permission, or `done` and idle after its turn). `resumable`: no process, and
one of those four `state`s (a `working` or `blocked` row whose process died
mid-turn or at a prompt, a `done` session that exited, or a `stopped` one).
`unplaced`: no process and any other `state`, or none. End a prefix at a
delimiter (`"widgets #26: "`, with the colon and space) so it can't also match
`#263`. If the listing itself fails (non-zero exit, output that isn't JSON),
**you don't know**, so don't spawn fresh on it: report the error and let the
caller decide.

**Drop your own row**, by two checks, both always applied:

- its `sessionId` is the harness's `$CLAUDE_CODE_SESSION_ID` (Claude Code
  2.1.132+ gives every Bash call its own session's id). Never key on the older
  `CLAUDE_SESSION_ID` here: it is an ordinary exported variable, so a child can
  inherit its parent's, and matching it would drop the parent's row and keep
  yours;
- for a `running` row (only a live row has a `pid`; you are running, so your
  row has one), its `pid` is an ancestor of your shell (a Bash tool call runs
  under its session's process), which covers a CLI too old to set
  `CLAUDE_CODE_SESSION_ID`:

```bash
ancestors=" "; p=$$; while [ "${p:-1}" -gt 1 ]; do ancestors="$ancestors$p "; p=$(ps -o ppid= -p "$p" | tr -d ' '); done
# drop a row whose sessionId is this session's id (the first check), or a running row when case "$ancestors" in *" <row pid> "*) matches
```

If neither identifies your row and your own name could match the prefix (a
coordinator looking for an earlier coordinator of the same work), you can't
tell yourself from a live duplicate: stop and report the running matches rather
than carry on. Then **decide by `class`**, never by `status`:

- **A `running` match**: the unit already has a live session, even one that
  is `done` and idle. Resume nothing and don't launch a duplicate; report it,
  and message it via SendMessage if the caller needs it to change course.
- **Only `resumable` matches**: resume one (below), the newest (`startedAt`,
  last after the sort) when there are several, and name the others in the
  report.
- **Several units with one name** ("spawn 3 agents to each do X", retried):
  a row answers at most one unit. Pair units with matching rows one-to-one,
  newest first, applying the rules above per pair, and launch fresh only for
  the units left over.
- **An `unplaced` match**, alone or next to `resumable` ones (a `state` this
  list doesn't name, e.g. a failure state, or a row with none): you can't tell
  whether it is running, so do nothing for that unit and report its rows.
- **No match**: launch fresh (next section).

**Resume** from the row's `cwd`, the directory it was launched from, with a
short **re-briefing** prompt:

```bash
read -r -d '' p <<'LAUNCH_PROMPT_EOF_<suffix>'
<re-brief>
LAUNCH_PROMPT_EOF_<suffix>
( cd "<row cwd>" && env -u CLAUDE_SESSION_ID claude --bg --resume <sessionId> "$p" )
```

`--bg --resume` continues the session in the background **under the same
`sessionId`**, with its saved options (`--name`, `--model`), so its handle and
name stay what the caller recorded. The re-brief is not the original prompt,
which the session already holds: say that it was resumed, what changed while it
was down (a base branch that moved, a PR merged, a restack, a raised budget), and
to re-derive its state from the durable record (branch, PR, tracker) before
carrying on. Feed it through a single-quoted heredoc, and strip `CLAUDE_SESSION_ID`, the way *Launch* below says.

**Pass nothing else on a resume: no `--model`, no `--name`.** Any flag besides
`--bg` next to `--resume` starts a copy of the session instead of continuing it
(found by the #292 spike, `docs/superpowers/specs/2026-10-31-pr-notifier-spike.md`
in the toolbox repo). So a resumed session keeps the model it was launched with,
even when the unit now carries another one: a changed model applies to fresh
launches only. Say so in the report rather than relaunching to change it.

A session belongs to the directory it was launched from, so if that `cwd` no
longer exists, don't resume from somewhere else: launch fresh and say why in the
report. Do the same when the resume command errors. If its output says it
**started a copy** because the session is already running, the session was
live after all: stop the copy (`claude stop <the id it printed>`) and treat the
original as live.

## Launch

One Bash call per unit, **all in a single message** so they launch concurrently —
each wrapped in a subshell so the `cd` to the durable launch dir doesn't leak into
your session:

```bash
read -r -d '' name <<'LAUNCH_NAME_EOF'
<context> <desc>
LAUNCH_NAME_EOF
read -r -d '' p <<'LAUNCH_PROMPT_EOF_<suffix>'
<prompt>
LAUNCH_PROMPT_EOF_<suffix>
( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --name "$name" "$p" )
```

- `<desc>`: under 5 words, recognizable (e.g. `investigate flaky CI`). Spaces and
  special characters are fine, since the name goes through a heredoc too. It is
  one line: drop anything after a line break.
- `<prompt>`: the caller's prompt, verbatim, on the lines between the delimiters.
- **Both go through single-quoted heredocs into variables, and the command passes
  only the variables, always.** Inside a quoted heredoc the shell expands nothing,
  so a `$`, a backtick, `$(...)`, a quote or a backslash anywhere in the name or
  the prompt stays text. Put either in double quotes on the command line instead
  and the shell **runs** what such text holds, as your own command: a prompt often
  carries text someone else wrote (an issue's title or body, a briefing composed
  from one, a PR's state), so never do that, however plain the prompt looks.
  Keep each closing delimiter in column one, even inside an indented list step:
  indented, it doesn't close the heredoc.
- **The prompt's delimiter is yours, picked for this command.** A heredoc ends at
  the first line that is exactly its delimiter, and every line after that one
  runs as a command, so a delimiter anyone can read here could be planted as a
  line of an issue's text to end the prompt early. Replace `<suffix>` with a few
  letters and digits you make up as you write the command (never `<suffix>`
  itself, one from an example, or one you used before), the same in both places,
  and check that no line of the prompt is that word. Text written before you
  picked it can't contain it. The name is one line, so its fixed
  `LAUNCH_NAME_EOF` is safe: only a name that is exactly the word could close it
  early, and then nothing after it would run but the word itself (use another
  word for that name).
- **A unit with a `model`** (SKILL.md step 1; most have none) passes it right after
  `--bg`, quoted, and everything else stays as above:
  ```bash
  ( cd "$launch_dir" && env -u CLAUDE_SESSION_ID claude --bg --model "<model>" --name "$name" "$p" )
  ```
  `<model>` is an alias (`sonnet`, `opus`, `fable`) or a full model name, already
  checked against step 1's pattern. Keep the quotes: under zsh an unquoted
  bracketed suffix (`opus[1m]`) is a glob, and the command fails with `no matches
  found`. Without a model, pass no `--model` at all, never an empty one.
- `env -u CLAUDE_SESSION_ID` keeps the spawner's session identity out of the child.
  On CLIs older than Claude Code 2.1.132, the `ticket-workflow` plugin's
  SessionStart hook exports that variable to key its role markers, and a child
  launched from the Bash tool inherits every exported variable: a child whose own
  hook didn't run would key its marker to the spawner's session. Where the
  variable isn't set, the prefix does nothing.
- `claude --bg` prints a **session handle** at spawn — record it per unit; it
  survives the user renaming the session and is how you inspect a stuck one later.

## Session links

A background session with Remote Control on has a page on claude.ai/code. That
page opens the session in a browser, and the Remote Control docs open the same
address in the Claude app from a QR code. SKILL.md step 5 links each Session
cell to it. **No documented interface gives a spawner that address**: `claude --bg`
prints only the short id, the name and the CLI hints, `claude agents --json`
rows carry no URL, and the agent-view docs say to read session state through
`claude agents --json` rather than the files under `~/.claude/jobs/`, which are
not a stable interface. The one place it shows up is one of those files. The
job's `state.json` (under `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs/<short id>/`)
has a `bridgeSessionId` field, the Remote Control session's `cse_…` id. The
page is `https://claude.ai/code/session_…`, with the same suffix: the
cloud docs name `cse_…` and `session_…` as two spellings of a session's id, and
its claude.ai/code URL as `https://claude.ai/code/session_…`.

What was checked, on Claude Code 2.1.326 (the toolbox's #346):

- **The mapping**, for two jobs. A background session whose `bridgeSessionId`
  was `cse_<x>` was given its own link by the harness as
  `https://claude.ai/code/session_<x>`, with the same `<x>`. An earlier job had
  `cse_<y>`, and the `Claude-Session:` trailers on its commits read
  `https://claude.ai/code/session_<y>`.
- **When it's written.** It wasn't there when `claude --bg` returned, and it
  was there about a second later.
- **Remote Control off.** A job launched with
  `--settings '{"remoteControlAtStartup":false}'` never got the field (it
  stayed `null` for 90 seconds). Every job on a machine with Remote Control
  auto-connect on (`remoteControlAtStartup: true`) had one.
- **A stopped job keeps it, and a resume keeps the same one.** After
  `claude --bg --resume`, which reuses the job's directory, the field still
  held the id it had before, for the 30 seconds it was watched. So a resumed
  unit links the page it already had. What that page shows while its session
  is stopped hasn't been checked.
- **Not seen:** a job with `bridgeOutboundOnly: true`. Every job seen had
  `false`. The read links such a job anyway, and whether its page opens the
  session hasn't been checked.

So the read is best-effort and fails soft: any change to the file in a later
release, or a missing field, leaves the plain name, never a guessed link. That
also means a release that moves the field makes the links stop appearing with
no other sign, so when a documented way to get the address arrives (a URL in
`claude --bg`'s output or a `claude agents --json` field), switch to it and
drop this read. Read the field, never build it. Run this **once**, in a Bash
call of its own after every launch and resume of the fan-out has returned
(that next tool call comes more than a second later in practice), with each
unit's short id: the hex id on the `backgrounded · <id> · …` line its launch
or resume printed, else its listing row's `id`. Don't wait and re-read for a
unit that has no link yet; it keeps the plain name.

```bash
for id in <short id> <short id>; do
  url=$(jq -r '.bridgeSessionId | strings | select(test("\\Acse_[A-Za-z0-9]+\\z"))
               | "https://claude.ai/code/session_" + ltrimstr("cse_")' \
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs/$id/state.json" 2>/dev/null)
  printf '%s\t%s\n' "$id" "${url:--}"
done
```

Each line is a short id and its link, or `-` when there is none (no file, no
field, a value that isn't a plain `cse_…` id, or a read that failed). Where
the link may go (the report, and nowhere public) is SKILL.md step 5's rule.

## Report

Name column = the `--name` you passed (for a resumed unit, its existing name,
marked *resumed*), linked to the session's page from *Session links* above
when the read found one, and the plain name in backticks when it didn't.
Point at the inspect commands: `claude agents` (list),
`claude attach <handle>` (open), `claude logs <handle>` (read-only), each with
the unit's handle (the one `claude --bg` printed, or a resumed row's
`sessionId`), never its name. A name can carry an issue's title, and a title
can hold a `$(...)` or a backtick that the user's shell would run once they
paste a command holding it, quoted or not; a handle is an id the CLI printed.
Show the name as text, in the table, never inside a command. Those commands
are for the user's terminal, and they stay in the report whether or not the
names are linked. From a tool call,
list with `claude agents --json --all` (above).
