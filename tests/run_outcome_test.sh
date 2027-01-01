#!/usr/bin/env bash
# Tests for the inline blocks of review.yml that decide what a run DOES with its result: the CI
# status it calibrates against, which reviewers "@review <arg>" selects, the context budget, and
# whether a review that could not be posted turns the check red.
#
# Each of these failed silently: a wrong answer looked like a normal, green run. The blocks are
# extracted verbatim from the workflow, as in the other suites, so they cannot drift from it.
#
# Usage: tests/run_outcome_test.sh     (needs bash + jq)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WF="$HERE/../.github/workflows/review.yml"

fails=0
eq() { if [ "$2" = "$3" ]; then printf 'ok    %s\n' "$1"; else printf "FAIL  %s (got='%s' want='%s')\n" "$1" "$2" "$3"; fails=1; fi; }
bad() { echo "FAIL: bad extraction from $WF - $1" >&2; exit 1; }
range() { awk "/$1/,/$2/" "$WF" | sed 's/^          //'; }  # first line regex, last line regex
whole() { [ -n "$1" ] && printf '%s\n' "$1" | bash -n 2>/dev/null || bad "$2"; }

# --- CI status ---------------------------------------------------------------------------------
CI_SRC="$(range '^          CI_STATE="none"$' '^          fi$')"; whole "$CI_SRC" "the CI_STATE block"
ci() { # check-runs JSON array -> CI_STATE, as seen by run 77
  RUNS="$1" SRC="$CI_SRC" bash -c '
    set -euo pipefail
    REPO=o/r HEAD_SHA=abc GITHUB_RUN_ID=77
    gh() { printf "{\"check_runs\":%s}" "$RUNS"; }
    eval "$SRC"; printf "%s" "$CI_STATE"'
}
OWN='{"status":"in_progress","conclusion":null,"details_url":"https://github.com/o/r/actions/runs/77/job/1"}'
PASS='{"status":"completed","conclusion":"success","details_url":"https://github.com/o/r/actions/runs/5/job/2"}'
FAILED='{"status":"completed","conclusion":"failure","details_url":"https://github.com/o/r/actions/runs/5/job/3"}'
# Run 777 shares a prefix with run 77 and must still count.
OTHER='{"status":"in_progress","conclusion":null,"details_url":"https://github.com/o/r/actions/runs/777/job/4"}'
eq "CI: this run's own check does not hide a passing suite" "$(ci "[$OWN,$PASS]")" passing
eq "CI: this run's own check alone is no signal"            "$(ci "[$OWN]")" none
eq "CI: another run in progress is pending"                 "$(ci "[$OWN,$PASS,$OTHER]")" pending
eq "CI: a failure is failing"                               "$(ci "[$OWN,$PASS,$FAILED]")" failing
CANCELLED='{"status":"completed","conclusion":"cancelled","details_url":"https://github.com/o/r/actions/runs/5/job/6"}'
STARTUP='{"status":"completed","conclusion":"startup_failure","details_url":"https://github.com/o/r/actions/runs/5/job/8"}'
WAITING='{"status":"completed","conclusion":"action_required","details_url":"https://github.com/o/r/actions/runs/5/job/9"}'
eq "CI: a check that could not start is failing"            "$(ci "[$OWN,$PASS,$STARTUP]")" failing
eq "CI: a check that waits for a person is no signal"       "$(ci "[$OWN,$PASS,$WAITING]")" none
SKIPPED='{"status":"completed","conclusion":"skipped","details_url":"https://github.com/o/r/actions/runs/5/job/7"}'
eq "CI: a cancelled check is neither failing nor passing"   "$(ci "[$OWN,$PASS,$CANCELLED]")" none
eq "CI: a cancelled check alone is no signal"               "$(ci "[$OWN,$CANCELLED]")" none
eq "CI: a cancelled check does not hide unfinished ones"    "$(ci "[$OWN,$CANCELLED,$OTHER]")" pending
eq "CI: a cancelled check does not hide a failure"          "$(ci "[$OWN,$CANCELLED,$FAILED]")" failing
eq "CI: a skipped check does not stop a pass"               "$(ci "[$OWN,$PASS,$SKIPPED]")" passing
eq "CI: a check with no details_url still counts"           "$(ci '[{"status":"completed","conclusion":"success"}]')" passing

# --- Reviewer filter ---------------------------------------------------------------------------
F_SRC="$(range '^          FILTER="' '^          case "\$FILTER" in ')"; whole "$F_SRC" "the FILTER block"
filter() { COMMENT_BODY="$1" SRC="$F_SRC" bash -c 'set -euo pipefail; eval "$SRC"; printf "%s" "$FILTER"'; }
eq "filter: a bare command selects everyone"          "$(filter '@review')" ''
eq "filter: an argument selects by keyword"           "$(filter '@Review GLM')" glm
eq "filter: 'all' selects everyone"                   "$(filter '@review all')" ''
eq "filter: the command on a later line keeps its argument" "$(filter $'thanks\n@review gemini')" gemini
eq "filter: an earlier mention does not narrow a bare command" \
   "$(filter $'I ran @review glm last time, now everyone:\n@review')" ''

# --- Context budget ----------------------------------------------------------------------------
B_SRC="$(range '^          CONTEXT_BUDGET="' '^          CONTEXT_BUDGET=\$\(\(')"; whole "$B_SRC" "the CONTEXT_BUDGET block"
budget() { CONTEXT_BUDGET="$1" SRC="$B_SRC" bash -c 'set -euo pipefail; eval "$SRC"; printf "%s" "$((CONTEXT_BUDGET + 0))"' 2>/dev/null; }
eq "budget: unset is the default"               "$(budget '')" 600000
eq "budget: a leading zero is decimal"          "$(budget 0800000)" 800000
eq "budget: a non-number is the default"        "$(budget lots)" 600000
eq "budget: too long for arithmetic is the default" "$(budget 9999999999999999999)" 600000

# --- A review that could not be posted ---------------------------------------------------------
P_SRC="$(range '^          pids=\(\)$' '^          echo "Done\."$')"; whole "$P_SRC" "the slot loop"
slots() { # names of the slots that fail to post -> "exit code|output"
  local out rc
  out="$(LOSE="$1" SRC="$P_SRC" bash -c '
    set -euo pipefail
    SELECTED=(gemini z-ai/glm minimax/m3)
    run_slot() { case " $LOSE " in *" $1 "*) return 1 ;; esac; echo "posted $1"; }
    eval "$SRC"' 2>&1)"; rc=$?
  printf '%s|%s' "$rc" "$out"
}
got="$(slots '')"
eq "slots: all posted exits 0" "${got%%|*}" 0
got="$(slots 'z-ai/glm')"
eq "slots: one lost review exits 1" "${got%%|*}" 1
case "$got" in *'::error::Could not post the review from: z-ai/glm.'*) eq "slots: the error names the lost slot" y y ;;
  *) eq "slots: the error names the lost slot" "$got" "an error naming z-ai/glm" ;; esac
case "$got" in *'posted gemini'*'posted minimax/m3'*|*'posted minimax/m3'*'posted gemini'*) eq "slots: the others still post" y y ;;
  *) eq "slots: the others still post" "$got" "both other slots posted" ;; esac

[ "$fails" -eq 0 ] && echo "All run-outcome tests passed." || echo "Some run-outcome tests FAILED." >&2
exit "$fails"
