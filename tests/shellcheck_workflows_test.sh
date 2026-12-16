#!/usr/bin/env bash
# Tests for tests/shellcheck_workflows.sh, the shellcheck pass CI runs in place of
# actionlint's (which hangs on any run: script over 64 KiB). Each case writes a
# small workflow into a temp dir and checks the pass/fail verdict and output.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/shellcheck_workflows.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }

# run_case NAME EXPECT(pass|fail) [GREP]: lints $tmp/NAME.yml; on success GREP (if
# given) must appear in the output.
run_case() {
  local name="$1" expect="$2" want="${3:-}" out rc
  out="$(timeout 60 bash "$lint" "$tmp/$name.yml" 2>&1)"; rc=$?
  if [ "$rc" -eq 124 ]; then bad "$name: timed out"; return; fi
  if { [ "$expect" = pass ] && [ "$rc" -eq 0 ]; } || { [ "$expect" = fail ] && [ "$rc" -eq 1 ]; }; then
    if [ -n "$want" ] && ! grep -qF -- "$want" <<<"$out"; then
      bad "$name: expected output to contain '$want'"; printf '%s\n' "$out" | sed 's/^/    /'
    else
      ok "$name ($expect)"
    fi
  else
    bad "$name: expected $expect, exit $rc"; printf '%s\n' "$out" | sed 's/^/    /'
  fi
}

wf() { cat > "$tmp/$1.yml"; }

wf clean <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo "hello"
Y
run_case clean pass "1 script(s) checked, 0 with findings"

# A real finding fails the pass and names the file, job and step - not the temp path.
wf unquoted <<'Y'
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Greet
        run: |
          x="a b"
          echo $x
Y
run_case unquoted fail "SC2086"
run_case unquoted fail "In $tmp/unquoted.yml jobs.build step 1 (Greet) line 2:"
out="$(bash "$lint" "$tmp/unquoted.yml" 2>&1)"
if grep -q '/0001\.sh' <<<"$out"; then bad "unquoted: temp file path leaked into output"; else ok "unquoted: no temp path in output"; fi

# ${{ }} is blanked as actionlint does; left raw, shellcheck reports SC1083.
wf expr <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo ${{ github.sha }}
Y
run_case expr pass

# Non-bash steps are skipped, by step shell, job default and workflow default.
wf pwsh_step <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - shell: pwsh
        run: $x = @(1, 2); if ($x.Count) { Write-Host $x }
Y
run_case pwsh_step pass "0 script(s) checked"

wf pwsh_job <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    defaults:
      run:
        shell: pwsh
    steps:
      - run: $x = @(1, 2); if ($x.Count) { Write-Host $x }
Y
run_case pwsh_job pass "0 script(s) checked"

wf pwsh_wf <<'Y'
on: push
defaults:
  run:
    shell: pwsh
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: $x = @(1, 2); if ($x.Count) { Write-Host $x }
Y
run_case pwsh_wf pass "0 script(s) checked"

# "bash -e {0}"-style custom shells count as bash.
wf bash_custom <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - shell: bash -e {0}
        run: echo $1
Y
run_case bash_custom fail "SC2086"

# sh steps are checked as sh: [[ ]] is fine in bash, a finding in sh.
wf sh_step <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - shell: sh
        run: if [[ -n "$HOME" ]]; then echo y; fi
Y
run_case sh_step fail "SC3010"

wf bash_dbl <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: if [[ -n "$HOME" ]]; then echo y; fi
Y
run_case bash_dbl pass

# actionlint's exclusions hold: env vars set outside the script are not SC2154.
wf env_var <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo "$lower_case_from_env"
Y
run_case env_var pass

# The regression: a script over 64 KiB is checked, not hung on.
{
  printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: |\n'
  for i in $(seq 1 3000); do printf '          echo "line %05d of a long script"\n' "$i"; done
} > "$tmp/big.yml"
run_case big pass "1 script(s) checked, 0 with findings"

# Several files in one call: one bad file fails the whole pass.
wf multi_ok <<'Y'
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
Y
out="$(bash "$lint" "$tmp/multi_ok.yml" "$tmp/unquoted.yml" 2>&1)"; rc=$?
if [ "$rc" -eq 1 ] && grep -qF "2 script(s) checked, 1 with findings" <<<"$out"; then
  ok "multi-file: one bad file fails the pass"
else
  bad "multi-file: exit $rc"; printf '%s\n' "$out" | sed 's/^/    /'
fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
