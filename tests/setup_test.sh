#!/usr/bin/env bash
# Tests that setup.ps1 stops, and never prints "set", when gh cannot store a secret or a variable.
#
# It used to discard gh's exit code, so onboarding a repo without admin rights reported success and
# the first sign of trouble was a review that never came. gh is a stub here: nothing leaves the
# machine.
#
# Usage: tests/setup_test.sh     (needs bash + pwsh)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v pwsh >/dev/null || { echo "FAIL: pwsh not found" >&2; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/gh" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
if [ "$1 $2" = "secret set" ]; then cat >/dev/null; fi
if [ -n "${FAIL_ON:-}" ] && [ "$1 $2 $3" = "$FAIL_ON" ]; then echo "HTTP 403: no admin rights" >&2; exit 1; fi
exit 0
G
chmod +x "$TMP/gh"

run() { # FAIL_ON -> sets $out, $rc and $TMP/calls
  : > "$TMP/calls"
  out="$(PATH="$TMP:$PATH" CALLS="$TMP/calls" FAIL_ON="$1" GEMINI_API_KEY=gm-SECRET OPENROUTER_API_KEY=or-SECRET \
    pwsh -NoLogo -NoProfile -File "$HERE/../setup.ps1" -Repos o/r -Reviewers 'gemini,z-ai/glm' 2>&1)"; rc=$?
  # PowerShell colours an error and wraps it at the terminal width, which splits the text at a
  # different place on each machine. Undo both, so a check can look for a phrase.
  out="$(sed -E 's/\x1b\[[0-9;]*m//g; s/^ +\| //' <<<"$out" | tr -s '\n ' ' ')"
}
fails=0
expect() { if eval "$2"; then printf 'ok    %s\n' "$1"; else printf 'FAIL  %s\n%s\n' "$1" "$out"; fails=1; fi; }

run ''
expect 'all calls succeed: exits 0'                 '[ "$rc" -eq 0 ]'
expect 'all calls succeed: reports both keys set'   '[[ "$out" == *"GEMINI_API_KEY set"* && "$out" == *"OPENROUTER_API_KEY set"* ]]'
expect 'a key is never on the gh command line'      '! grep -q SECRET "$TMP/calls"'

run 'secret set OPENROUTER_API_KEY'
expect 'a failed secret: exits non-zero'            '[ "$rc" -ne 0 ]'
expect 'a failed secret: is not reported as set'    '[[ "$out" != *"OPENROUTER_API_KEY set"* ]]'
expect 'a failed secret: shows the reason'          '[[ "$out" == *"no admin rights"* ]]'
expect 'a failed secret: no caller is committed'    '! grep -q "contents/" "$TMP/calls"'

run 'variable set REVIEWERS'
expect 'a failed variable: exits non-zero'          '[ "$rc" -ne 0 ]'
expect 'a failed variable: shows the reason'        '[[ "$out" == *"no admin rights"* ]]'

[ "$fails" -eq 0 ] && echo "All setup tests passed." || echo "Some setup tests FAILED." >&2
exit "$fails"
