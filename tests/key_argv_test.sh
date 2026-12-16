#!/usr/bin/env bash
# Tests that the API keys never appear on curl's command line in review.yml.
#
# Why this file exists: a running process's argv is readable by every other process on the machine
# (ps, /proc/<pid>/cmdline), and a model call keeps curl running for minutes. On a self-hosted
# CI_RUNNER other jobs and users can be there to read it. The keys therefore go to curl through a
# header file built by auth_header_file(); this test makes sure they stay there.
#
# Same approach as tests/thinking_test.sh: the functions are extracted verbatim from the workflow,
# and curl is stubbed so nothing leaves the machine. The stub records its argv and the contents of
# every -H @file it is handed, which is exactly what another process could and could not see.
#
# Usage: tests/key_argv_test.sh     (needs bash + jq)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WF="$HERE/../.github/workflows/review.yml"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

extract() { # function name -> its source, de-indented
  awk "/^          $1\\(\\) \\{\$/,/^          \\}\$/" "$WF" | sed 's/^          //'
}
bad() { echo "FAIL: bad extraction from $WF - $1" >&2; exit 1; }
SRC=""
for fn in auth_header_file call_gemini call_openrouter; do
  part="$(extract "$fn")"
  [ -n "$part" ]                               || bad "$fn() matched nothing (indentation changed?)"
  [ "$(printf '%s' "$part" | tail -n1)" = '}' ] || bad "$fn() does not end at the closing brace"
  SRC="$SRC"$'\n'"$part"
done
printf '%s\n' "$SRC" | bash -n 2>/dev/null     || bad "extracted text is not valid bash"

GKEY="gm-SECRET-$$"; OKEY="or-SECRET-$$"

# Runs one caller with curl stubbed. The stub writes its argv (one per line) to argv.txt, the
# contents of each -H @file to headers.txt, and each such file's mode and path to files.txt.
run() { # caller model
  : > "$TMP/argv.txt"; : > "$TMP/headers.txt"; : > "$TMP/files.txt"
  bash -c '
    PROMPT="review this"; SLOT_META=""; GEMINI_API_KEY="'"$GKEY"'"; OPENROUTER_API_KEY="'"$OKEY"'"
    curl() {
      local a prev="" f
      for a in "$@"; do
        printf "%s\n" "$a" >> "'"$TMP"'/argv.txt"
        # Only "-H @file" is a header file; "--data-binary @-" is the request body on stdin.
        if [ "$prev" = "-H" ]; then
          case "$a" in @*) f="${a#@}"; cat "$f" >> "'"$TMP"'/headers.txt"
                           printf "%s %s\n" "$(stat -c %a "$f")" "$f" >> "'"$TMP"'/files.txt" ;; esac
        fi
        prev="$a"
      done
      cat >/dev/null
      printf "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]}}],\"choices\":[{\"message\":{\"content\":\"ok\"}}]}\n__HTTP__200"
    }
    '"$SRC"'
    '"$1"' "'"$2"'" >/dev/null 2>&1
  ' >/dev/null 2>&1
}

fails=0
ok()   { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=1; }
expect() { if eval "$2"; then ok "$1"; else fail "$1"; fi; } # description  test-expression

for c in "call_gemini gemini-flash-latest $GKEY x-goog-api-key: $GKEY" \
         "call_openrouter z-ai/glm-5.3-flash $OKEY Authorization: Bearer $OKEY"; do
  read -r fn model key hdr <<<"$c"
  run "$fn" "$model"
  expect "$fn: curl was called"                     '[ -s "$TMP/argv.txt" ]'
  expect "$fn: the key is not in curl's argv"       '! grep -qF "$key" "$TMP/argv.txt"'
  expect "$fn: the key is sent from a header file"  'grep -qxF "$hdr" "$TMP/headers.txt"'
  expect "$fn: exactly one header file"            '[ "$(wc -l < "$TMP/files.txt")" -eq 1 ]'
  expect "$fn: the header file is mode 600"         '[ "$(cut -d" " -f1 "$TMP/files.txt")" = 600 ]'
  expect "$fn: the header file is deleted after"    '[ ! -e "$(cut -d" " -f2- "$TMP/files.txt")" ]'
done
# The Gemini key used to ride in the URL as ?key=. Asserted separately because the URL is the one
# argument a reader would never think of as a header.
run call_gemini gemini-flash-latest
expect 'call_gemini: the URL carries no key parameter' '! grep -q "key=" "$TMP/argv.txt"'

exit "$fails"
