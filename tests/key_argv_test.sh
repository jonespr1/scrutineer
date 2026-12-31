#!/usr/bin/env bash
# Tests that the API keys never appear on curl's command line in review.yml, and never on disk.
#
# Why this file exists: a running process's argv is readable by every user on the machine (ps,
# /proc/<pid>/cmdline), and a model call keeps curl running for minutes. On a self-hosted CI_RUNNER
# other jobs and users can be there to read it. The keys therefore reach curl as
# `-H @<(printf ...)` - a pipe. A temp file was tried first and rejected in review: a cancelled
# run or a killed runner skips the cleanup and leaves the key for the next job. So this test also
# pins that nothing is written to disk, on the failure path as well as the success path.
#
# Same approach as tests/thinking_test.sh: the functions are extracted verbatim from the workflow,
# and curl is stubbed so nothing leaves the machine. The stub records its argv and what it reads
# from each `-H @source`, which is exactly what another user could and could not see.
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
for fn in call_gemini call_openrouter curl_ok; do
  part="$(extract "$fn")"
  [ -n "$part" ]                               || bad "$fn() matched nothing (indentation changed?)"
  [ "$(printf '%s' "$part" | tail -n1)" = '}' ] || bad "$fn() does not end at the closing brace"
  SRC="$SRC"$'\n'"$part"
done
printf '%s\n' "$SRC" | bash -n 2>/dev/null     || bad "extracted text is not valid bash"

GKEY="gm-SECRET-$$"; OKEY="or-SECRET-$$"
SCRATCH="$TMP/tmpdir"; mkdir -p "$SCRATCH"

# Runs one caller with curl stubbed, TMPDIR pointed at an empty directory (so anything mktemp'd
# lands where we can see it). The stub writes its argv, one per line, to argv.txt; for each
# "-H @source" it appends what it reads to headers.txt and "regular|other source" to sources.txt.
run() { # caller model http-status
  : > "$TMP/argv.txt"; : > "$TMP/headers.txt"; : > "$TMP/sources.txt"
  TMPDIR="$SCRATCH" bash -c '
    PROMPT="review this"; SLOT_META=""; GEMINI_API_KEY="'"$GKEY"'"; OPENROUTER_API_KEY="'"$OKEY"'"
    curl() {
      local a prev="" src kind
      for a in "$@"; do
        printf "%s\n" "$a" >> "'"$TMP"'/argv.txt"
        # Only "-H @source" is a header source; "--data-binary @-" is the body on stdin.
        if [ "$prev" = "-H" ]; then
          case "$a" in @*) src="${a#@}"; cat "$src" >> "'"$TMP"'/headers.txt"
                           if [ -f "$src" ]; then kind=regular; else kind=other; fi
                           printf "%s %s\n" "$kind" "$src" >> "'"$TMP"'/sources.txt" ;; esac
        fi
        prev="$a"
      done
      cat >/dev/null
      printf "{\"error\":{\"message\":\"x\"},\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]}}],\"choices\":[{\"message\":{\"content\":\"ok\"}}]}\n__HTTP__'"$3"'"
    }
    '"$SRC"'
    '"$1"' "'"$2"'" >/dev/null 2>&1
  ' >/dev/null 2>&1
}

fails=0
expect() { # description  test-expression
  if eval "$2"; then printf 'ok    %s\n' "$1"; else printf 'FAIL  %s\n' "$1"; fails=1; fi
}

# `read` gives the last name every remaining field, so $hdr keeps the spaces inside
# "Authorization: Bearer <key>". Do not add names after it.
for c in "call_gemini gemini-flash-latest $GKEY x-goog-api-key: $GKEY" \
         "call_openrouter z-ai/glm-5.3-flash $OKEY Authorization: Bearer $OKEY"; do
  read -r fn model key hdr <<<"$c"
  # The failure path matters as much as the success path: cleanup that only ran on success is
  # exactly how a key would be left behind.
  for status in 200 500; do
    run "$fn" "$model" "$status"
    t="$fn (HTTP $status)"
    expect "$t: curl was called"                  '[ -s "$TMP/argv.txt" ]'
    expect "$t: the key is not in curl's argv"    '! grep -qF "$key" "$TMP/argv.txt"'
    expect "$t: the key is sent as a header"      'grep -qxF "$hdr" "$TMP/headers.txt"'
    expect "$t: from exactly one header source"   '[ "$(wc -l < "$TMP/sources.txt")" -eq 1 ]'
    expect "$t: which is a pipe, not a file"      'grep -q "^other " "$TMP/sources.txt"'
    expect "$t: nothing is left on disk"          '[ -z "$(ls -A "$SCRATCH")" ]'
  done
done
# The Gemini key used to ride in the URL as ?key=. Checked on the URL argument itself, because the
# URL is the one argument a reader would never think of as a header.
run call_gemini gemini-flash-latest 200
expect 'call_gemini: the URL carries no key' \
  '! grep "^https://generativelanguage" "$TMP/argv.txt" | grep -qiE "key|$GKEY"'

# --- The benchmark makes the same calls -----------------------------------------------------------
# Run whole, with a stub curl first on PATH that records its argv and its "-H @source" headers.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'C'
#!/usr/bin/env bash
prev=""
for a in "$@"; do
  printf '%s\n' "$a" >> "$REC/argv.txt"
  if [ "$prev" = "-H" ]; then case "$a" in @*) cat "${a#@}" >> "$REC/headers.txt" ;; esac; fi
  prev="$a"
done
case "$*" in *--data-binary*) cat >/dev/null ;; esac
printf '{}\n__HTTP__200'
C
chmod +x "$TMP/bin/curl"; echo hello > "$TMP/prompt"
for c in "gemini:gemini-flash-latest $GKEY x-goog-api-key: $GKEY" "z-ai/glm-5.2 $OKEY Authorization: Bearer $OKEY"; do
  read -r spec key hdr <<<"$c"
  : > "$TMP/argv.txt"; : > "$TMP/headers.txt"
  PATH="$TMP/bin:$PATH" REC="$TMP" GEMINI_API_KEY="$GKEY" OPENROUTER_API_KEY="$OKEY" \
    bash "$HERE/../benchmark/lib/call_model.sh" "$spec" "$TMP/prompt" >/dev/null 2>&1
  expect "benchmark $spec: the key is not in curl's argv" '[ -s "$TMP/argv.txt" ] && ! grep -qF "$key" "$TMP/argv.txt"'
  expect "benchmark $spec: the key is sent as a header"   'grep -qxF "$hdr" "$TMP/headers.txt"'
done
: > "$TMP/argv.txt"; : > "$TMP/headers.txt"
cp -r "$HERE/../benchmark" "$TMP/bench"   # run.sh writes its results next to itself
PATH="$TMP/bin:$PATH" REC="$TMP" OPENROUTER_API_KEY="$OKEY" bash "$TMP/bench/run.sh" t --only none >/dev/null 2>&1
expect "benchmark run.sh: the key is not in curl's argv" '[ -s "$TMP/argv.txt" ] && ! grep -qF "$OKEY" "$TMP/argv.txt"'
expect "benchmark run.sh: the key is sent as a header"   'grep -qxF "Authorization: Bearer $OKEY" "$TMP/headers.txt"'

curl_ok_t() { bash -c "$SRC"$'\n''curl_ok "$1"' _ "$1"; }
# --- curl_ok: the preflight's version gate (-H @file needs curl 7.55) ---------------------------
for v in 7.55.0 7.88.1 8.5.0 10.0.0; do expect "curl_ok accepts $v" "curl_ok_t '$v'"; done
for v in 7.54.1 6.99.0 '' garbage 7.x; do expect "curl_ok rejects '$v'" "! curl_ok_t '$v'"; done

exit "$fails"
