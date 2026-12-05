# Is this PreToolUse payload an issue-spawning launch? Called by role-guard.sh
# (with -e) for a pinned implementer's Bash and create_session calls.
#
# An issue spawn is a session whose prompt *leads* with an issue-spawning
# command: /start-ticket, /start-epic, /spawn-tickets, /spawn-epic (or their
# /ticket-workflow: forms), or /make-ticket with a --spawn or --start routing
# flag, or the Antigravity runner's launch of a prompt that sends a foreign
# child to the foreign-implementer skill (`pr-notifier antigravity launch`,
# #396). A helper session's prompt leads with its task, so it passes.
#
# For Bash this is a small tokenizer, not a shell parser. Comments, quoted
# strings, and heredoc bodies are single tokens, so a command that is only
# mentioned in a message (a commit message, a PR body, a helper's prompt) or a
# comment never counts. The test finds a bare `claude` word run with --bg or
# -p and takes the words that may be its prompt: the first positional
# argument, skipping each option's value as `claude --help` defines them, and
# the word after any option that list doesn't name. It follows a "$var" in
# such a word to the last value the command gave it. With no positional
# prompt it reads stdin as far as the command text shows it: a heredoc, a
# here-string, or the words of an echo or printf piped in.

def spawn_lead: "\\A\\s*/(?:ticket-workflow:)?(?:start-ticket|start-epic|spawn-tickets|spawn-epic)(?![\\w-])";
# /make-ticket's routing flag sits right after the command, at the end of the
# command's line (directive lines can follow it), or at the end.
def make_route: "\\A\\s*/(?:ticket-workflow:)?make-ticket(?:\\s+--(?:spawn|start)(?![\\w-])|(?![\\w-])[^\\n]*\\s--(?:spawn|start)[ \\t]*(?:\\n|\\z)|(?![\\w-])[\\s\\S]*\\s--(?:spawn|start)\\s*\\z)";
def leads: test(spawn_lead) or test(make_route);

# The body of a heredoc token (<<'EOF' ... EOF) or of a heredoc command
# substitution ($(cat <<'EOF' ... EOF)): everything between the operator's
# line and the closing delimiter's line, whatever the delimiter holds (#409's
# launch templates give it a suffix, `LAUNCH_PROMPT_EOF_<suffix>`).
def heredoc_body:
  sub("\\A(?:\\$\\(cat[ \\t]*)?<<[^\\n]*\\n"; "")
  | sub("(?:\\A|\\n)[^\\n]*(?:\\n[ \\t]*\\))?\\s*\\z"; "");

# A word's text: a heredoc command substitution replaced by its body, or else
# the quoting removed piece by piece ("/start-ticket "$id reads as one text).
def text:
  if test("\\A\"?\\$\\(cat[ \\t]*<<") then ltrimstr("\"") | rtrimstr("\"") | heredoc_body
  else [ match("\"(?:[^\"\\\\]|\\\\[\\s\\S])*\"|\\$?'[^']*'|\\\\[\\s\\S]|[^\"'\\\\]+"; "g").string
      | if startswith("\"") then .[1:-1] | gsub("\\\\(?<c>[\"\\\\$`])"; .c)
        elif test("\\A\\$?'") then sub("\\A\\$?'"; "") | .[:-1]
        elif startswith("\\") then .[1:]
        else . end ]
    | join("")
  end;

# What a heredoc or here-string token feeds to stdin (a here-string may name
# fd 0, 0<<<"text").
def stdin_text:
  if test("\\A0?<<<") then sub("\\A0?<<<[ \\t]*"; "") | text else heredoc_body end;

# A heredoc, operator through closing delimiter. Group r<n> holds the rest of
# the operator's line, which is still command text (`<<'EOF' | claude -p`).
# A quoted delimiter can hold any character but its quote and a line break
# (`'LAUNCH_PROMPT_EOF_<suffix>'`, a suffix with a `-`); an unquoted one, any
# character the shell doesn't read as syntax.
def heredoc_re($n):
  "<<-?[ \\t]*(?:'(?<q\($n)>[^'\\n]+)'|\"(?<d\($n)>[^\"\\n]+)\"|\\\\?(?<b\($n)>[^\\s'\"<>|&;()`$\\\\]+))(?<r\($n)>[^\\n]*)\\n(?:[\\s\\S]*?\\n)?[ \\t]*(?:\\k<q\($n)>|\\k<d\($n)>|\\k<b\($n)>)";

# A redirection with its target (2>/dev/null, >>log, <in, &>out, 2>&1) or a
# here-string (<<<"text"). << is a heredoc, and <( and >( are process
# substitutions, left to the word rule.
def redirect_re:
  "(?:[0-9]+|&)?(?:<<<|>>|>\\||[<>]&|<>|>(?!\\()|<(?![<(]))[ \\t]*(?:\"(?:[^\"\\\\]|\\\\[\\s\\S])*\"|'[^']*'|[^\\s\"'`;&|()<>]+)*";

# A comment, a heredoc, a redirection, a separator, or a word: a run of
# heredoc command substitutions, unquoted chunks, quoted strings, and
# backslash escapes.
def token_re:
  "#[^\\n]*"
  + "|" + heredoc_re("") + "(?=[ \\t]*(?:\\n|\\z))"
  + "|" + redirect_re
  + "|&&|\\|\\||[;&|\\n()`]"
  + "|(?:\"?\\$\\(cat[ \\t]*" + heredoc_re("s") + "[ \\t]*\\n[ \\t]*\\)\"?"
  + "|(?:[^\\s\"'`;&|()<>\\\\$]|\\$(?!\\())+|\"(?:[^\"\\\\]|\\\\[\\s\\S])*\"|'[^']*'|\\\\[\\s\\S])+";

# The command's tokens. A heredoc token holds the rest of its operator's line,
# so that rest is tokenized again and follows it.
def tokenize:
  [ match(token_re; "g")
    | .string, ([ .captures[] | select(.name == "r" and .string != null and .string != "") | .string ] | first // empty | tokenize[]) ];

def is_sep: test("\\A(?:&&|\\|\\||[;&|\\n()`])\\z");
def is_redirect: test("\\A(?:[0-9]+|&)?[<>]");
# A heredoc or here-string on stdin (<<, <<<, 0<<<). A heredoc on fd 0
# (0<<'EOF') tokenizes as a word 0 and the heredoc.
def is_stdin_doc: test("\\A0?<<");
# The claude binary by any path, the quoting removed ("$HOME"/bin/claude).
def is_claude: (is_redirect | not) and (text | test("\\A(?:.*/)?claude\\z"));
def is_launch_flag: . == "--bg" or . == "--background" or . == "-p" or . == "--print";

# claude options that take a value, per `claude --help`: required, optional
# (taken when the next word isn't an option), and variadic (every following
# word that isn't an option). Anything else is a boolean flag or an option
# `--help` doesn't list (--max-turns), so the word after it may be either a
# value or the prompt.
def required_value_flags: ["--agent", "--agents", "--append-system-prompt", "--append-system-prompt-file", "--autocompact", "--debug-file", "--effort", "--environment", "--fallback-model", "--input-format", "--json-schema", "--max-budget-usd", "--model", "-n", "--name", "--output-format", "--permission-mode", "--permission-prompts", "--plugin-dir", "--plugin-url", "--remote-control-session-name-prefix", "--session-id", "--setting-sources", "--settings", "--system-prompt", "--system-prompt-file", "--system-prompt-snapshot"];
def optional_value_flags: ["-d", "--debug", "--cloud", "--from-pr", "--prompt-suggestions", "--remote-control", "-r", "--resume", "--teleport", "-w", "--worktree"];
def variadic_flags: ["--add-dir", "--allowedTools", "--allowed-tools", "--betas", "--disallowedTools", "--disallowed-tools", "--file", "--mcp-config", "--tools"];

# The words of a claude invocation's arguments that may be its prompt: the
# first positional argument, and the word after each unlisted option.
# Redirections and stdin tokens are never the prompt.
def prompt_words:
  def go($k; $mode):
    if $k >= length then empty
    else .[$k] as $w
      | if $w | is_redirect then go($k + 1; $mode)
        elif $mode == "rest" then $w
        elif $mode == "value" then go($k + 1; "")
        elif ($mode == "optional" or $mode == "variadic") and ($w | startswith("-") | not)
          then go($k + 1; if $mode == "variadic" then "variadic" else "" end)
        elif $mode == "unlisted" and ($w | startswith("-") | not) then $w, go($k + 1; "")
        elif $w == "--" then go($k + 1; "rest")
        elif $w | startswith("-") then
          if $w | contains("=") then go($k + 1; "")
          elif any(required_value_flags[]; . == $w) then go($k + 1; "value")
          elif any(optional_value_flags[]; . == $w) then go($k + 1; "optional")
          elif any(variadic_flags[]; . == $w) then go($k + 1; "variadic")
          else go($k + 1; "unlisted")
          end
        else $w
        end
    end;
  go(0; "");

# Where the simple command holding token $j starts.
def command_start($tokens; $j):
  ([ range(0; $j) | select($tokens[.] | is_sep) ] | last // -1) + 1;

# The tokens of the simple command piped into the one that starts at token $s,
# or null when nothing is: `a | b`, a pipe whose line ends after the `|`
# (`a |` then `b` on the next line), and `a |& b`.
def piped_into($tokens; $s):
  ([ range(0; $s) | select($tokens[.] != "\n") ] | last) as $p
  | if $p == null then null
    elif $tokens[$p] == "|" then $tokens[command_start($tokens; $p):$p]
    elif $tokens[$p] == "&" and $p > 0 and $tokens[$p - 1] == "|" then $tokens[command_start($tokens; $p - 1):$p - 1]
    else null
    end;

# The last value the command gives variable $v before token $i: an assignment
# (v=..., including v="$(cat <<'EOF' ...") or a heredoc or here-string read
# into it.
def var_value($tokens; $i; $v):
  [ range(0; $i) as $j
    | $tokens[$j] as $t
    | if $t | startswith($v + "=") then $t[($v | length) + 1:] | text
      elif ($t | startswith("<<")) and $j > 0 and $tokens[$j - 1] == $v
        and any($tokens[command_start($tokens; $j):$j][]; . == "read")
      then $t | stdin_text
      else empty
      end ]
  | last;

# A prompt word's text, with a leading $var or ${var} replaced by the last
# value the command gave it before token $i ("$cmd 3 5").
def prompt_text($tokens; $i):
  text as $t
  | ([ $t | capture("\\A\\$\\{?(?<v>\\w+)\\}?(?<r>[\\s\\S]*)\\z") ] | first) as $m
  | if $m == null then $t else (var_value($tokens; $i; $m.v) // "") + $m.r end;

# What a heredoc or here-string token on the command at token $i feeds to
# stdin, a here-string's leading $var replaced as prompt_text does (<<< "$p").
def stdin_prompt($tokens; $i):
  if test("\\A0?<<<") then sub("\\A0?<<<[ \\t]*"; "") | prompt_text($tokens; $i) else heredoc_body end;

# Does the claude word at token $i launch a session whose prompt leads with an
# issue spawn? With no positional prompt, a claude -p reads it from stdin: a
# heredoc or here-string on the command, before its name or after, or the
# words of the command piped into it (echo, printf, a cat of a heredoc).
def launch_spawns($tokens; $i):
  ($tokens[$i + 1:]) as $rest
  | ([ $rest | to_entries[] | select(.value | is_sep) | .key ] | first // ($rest | length)) as $end
  | $rest[:$end] as $args
  | command_start($tokens; $i) as $s
  | if any($args[]; is_launch_flag) | not then false
    else [ $args | prompt_words ] as $ps
      | any($ps[]; prompt_text($tokens; $i) | leads)
        or any(($tokens[$s:$i] + $args)[] | select(is_stdin_doc); stdin_prompt($tokens; $i) | leads)
        or (($ps | length) == 0
          and (piped_into($tokens; $s) as $piped
            | $piped != null
              and any($piped[1:][];
                if is_stdin_doc then stdin_text else prompt_text($tokens; $i) end | leads)))
    end;

# The Antigravity runner's launch of a foreign implementer (#396): `pr-notifier
# antigravity launch …` by the stable path or any path to it, or the runner's
# own `agy-runner.sh launch …`. It takes its prompt on stdin, and a foreign
# implementer's prompt sends the child to the foreign-implementer skill, or
# leads with an entry point, which Antigravity lists as a skill that hands off
# to the same place. So a launch is an issue spawn when the prompt it can be
# seen to read (a heredoc or here-string on the command, a variable's value
# included, or the words an echo or printf pipes in, or a heredoc a piped
# command reads) names that skill anywhere or leads with an entry point, or
# when its stdin is one the command text can't show: a file, or a pipe from
# any other command (`cat <file> |`, a `cat` that reads a file as well as a
# heredoc). Stdin's redirections count wherever they sit in the simple command,
# before its name too (`< <file> pr-notifier …`). A word that begins with a
# redirection is never the runner, and redirections are skipped when reading
# its subcommand (`pr-notifier 2>/dev/null antigravity launch`). The runner is
# matched by any path and quoting (`'…/pr-notifier'`, `"$HOME"/…/pr-notifier`).
def is_notifier: (is_redirect | not) and (text | test("\\A(?:.*/)?pr-notifier\\z"));
def is_runner_script: (is_redirect | not) and (text | test("\\A(?:.*/)?agy-runner\\.sh\\z"));
def runner_spawn_prompt: test("foreign-implementer/SKILL\\.md") or leads;
def is_input_file: test("\\A[0-9]*<(?![<(])");
def runner_launch_spawns($tokens; $i):
  ($tokens[$i + 1:]) as $rest
  | ([ $rest | to_entries[] | select(.value | is_sep) | .key ] | first // ($rest | length)) as $end
  | $rest[:$end] as $args
  | [ $args[] | select(is_redirect | not) | text ] as $words
  | command_start($tokens; $i) as $s
  | ($tokens[$s:$i] + $args) as $simple
  | if (($tokens[$i] | is_notifier) and ($words[0] == "antigravity") and ($words[1] == "launch"))
       or (($tokens[$i] | is_runner_script) and ($words[0] == "launch"))
    then any($simple[] | select(is_stdin_doc); stdin_prompt($tokens; $i) | runner_spawn_prompt)
      or any($simple[]; is_input_file)
      or (piped_into($tokens; $s) as $piped
        | $piped != null
          and ([ $piped[] | select(is_redirect | not) ] as $pw
            | ($pw[0] // "" | text) as $cmd
            | if $cmd == "echo" or $cmd == "printf" then
                any($pw[1:][]; prompt_text($tokens; $i) | runner_spawn_prompt)
              elif $cmd == "cat" and all($pw[1:][]; text == "-") and any($piped[]; is_stdin_doc)
                and (any($piped[]; is_input_file) | not) then
                any($piped[] | select(is_stdin_doc); stdin_prompt($tokens; $i) | runner_spawn_prompt)
              else true
              end))
    else false
    end;

def bash_spawns:
  [ (.tool_input.command // "") | tokenize[]
    | select(startswith("#") | not) | gsub("\\\\\\n"; "") | select(. != "") ] as $tokens
  | any(range(0; $tokens | length); . as $i
      | (($tokens[$i] | is_claude) and launch_spawns($tokens; $i))
        or ((($tokens[$i] | is_notifier) or ($tokens[$i] | is_runner_script)) and runner_launch_spawns($tokens; $i)));

if .tool_name == "Bash" then bash_spawns
else (.tool_input.prompt // "") | leads
end
