# text.jq: free text made safe to quote, for lib/wake.jq and for
# bin/pr-notifier's ping, which stores a ping's text cleaned so that the
# runner's status prints none of its control characters (#392). A module:
# wake.jq includes it, and the CLI runs it with -L <plugin>/lib.

# Free text (the owner's, a ping's, a message's) as lines: line breaks
# made plain, tabs and every other kind of space (a no-break one, say,
# which a relay's model would copy as a plain one and so fail its verbatim
# check) made spaces, control and invisible characters (format characters, which include the
# bidirectional overrides and the tag characters, fillers, and variation
# selectors) dropped, trailing space trimmed, and blank runs made one.
def clean:
  gsub("\r\n?|[\u000b\u000c\u0085\u2028\u2029]"; "\n")
  | gsub("\t|\\p{Zs}"; " ")
  | gsub("[\\x{0000}-\\x{0009}\\x{000B}-\\x{001F}\\x{007F}-\\x{009F}]"; "")
  | gsub("[\\p{Cf}\\x{034F}\\x{115F}\\x{1160}\\x{3164}\\x{FFA0}\\x{FE00}-\\x{FE0F}\\x{E0000}-\\x{E0FFF}]"; "")
  | split("\n") | map(sub("\\s+$"; ""))
  | reduce .[] as $l ([]; if $l == "" and (length == 0 or .[-1] == "") then . else . + [$l] end)
  | if length > 0 and .[-1] == "" then .[:-1] else . end;
