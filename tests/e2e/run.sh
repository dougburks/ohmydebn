#!/bin/bash
#
# run.sh: the pre-release end-to-end run. Runs each test on each distro
# template in the pool, several at a time, and ends with one table of
# results. Run it on the controller VM.
#
# Templates are found in the pool: every template there (tpl-debian13 and
# whatever is added later), unless --templates names some. The tests are
# smoke.sh, install-test.sh and update-test.sh, with their defaults: the
# install test installs from the testing repo with dev's install.sh, and
# the update test starts from stable with main's.
#
# Everything goes to ~/e2e-results/<time>-run/: summary.txt (the table)
# and one directory per test and template (<test>-<template>/) with that
# test's own log, screenshots and reports.
#
# Usage: tests/e2e/run.sh [options]
#   --tests <list>       comma-separated, from smoke,install,update (default all)
#   --templates <list>   comma-separated template VM IDs (default every
#                        template in the pool)
#   --jobs <n>           tests running at once (default E2E_JOBS from the
#                        config, else 4); each VM takes 4 cores and 8 GB
#   --keep-failed        leave the VMs of failed tests running, to look at

set -euo pipefail

E2E_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/e2e/lib.sh
. "$E2E_DIR/lib.sh"
e2e_load_config

TESTS=smoke,install,update
TEMPLATES=""
JOBS="${E2E_JOBS:-4}"
EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
  --tests)
    TESTS="${2:-}"
    shift
    ;;
  --templates)
    TEMPLATES="${2:-}"
    shift
    ;;
  --jobs)
    JOBS="${2:-}"
    shift
    ;;
  --keep-failed) EXTRA+=(--keep-failed) ;;
  *) e2e_die "unknown option $1 (see the usage at the top of $0)" ;;
  esac
  shift
done
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || e2e_die "--jobs must be a number of tests, not '$JOBS'"

script_of() {
  case "$1" in
  smoke) echo smoke.sh ;;
  install) echo install-test.sh ;;
  update) echo update-test.sh ;;
  *) e2e_die "unknown test '$1' (the tests are smoke, install and update)" ;;
  esac
}
IFS=, read -r -a TEST_LIST <<<"$TESTS"
for test in "${TEST_LIST[@]}"; do script_of "$test" >/dev/null; done

# The pool's templates, as "<vmid> <name>" lines, lowest ID first.
POOL_TEMPLATES=$(e2e_api GET "/pools?poolid=$PVE_POOL" | python3 -c '
import json, sys
members = [m for p in json.load(sys.stdin) for m in p.get("members", [])]
for m in sorted(members, key=lambda m: m.get("vmid", 0)):
    if m.get("type") == "qemu" and m.get("template"):
        print(m["vmid"], m.get("name", ""))
')
if [ -n "$TEMPLATES" ]; then
  IFS=, read -r -a TEMPLATE_LIST <<<"$TEMPLATES"
  for id in "${TEMPLATE_LIST[@]}"; do
    grep -q "^$id " <<<"$POOL_TEMPLATES" || e2e_die "$id isn't a template in pool $PVE_POOL"
  done
else
  mapfile -t TEMPLATE_LIST < <(cut -d' ' -f1 <<<"$POOL_TEMPLATES")
fi
[ "${#TEMPLATE_LIST[@]}" -gt 0 ] && [ -n "${TEMPLATE_LIST[0]}" ] ||
  e2e_die "no templates in pool $PVE_POOL"
name_of() { sed -n "s/^$1 //p" <<<"$POOL_TEMPLATES"; }

RUN_DIR="$HOME/e2e-results/$(date +%Y%m%d-%H%M%S)-run"
mkdir -p "$RUN_DIR"
export E2E_RUN_DIR="$RUN_DIR"
START=$SECONDS
say() { printf '[%5ds] %s\n' $((SECONDS - START)) "$*"; }

# Every test on every template (as <test>:<template>), a template's tests
# next to each other.
JOB_LIST=()
for id in "${TEMPLATE_LIST[@]}"; do
  for test in "${TEST_LIST[@]}"; do JOB_LIST+=("$test:$id"); done
done
say "${#JOB_LIST[@]} tests on ${#TEMPLATE_LIST[@]} template(s), $JOBS at a time; results in $RUN_DIR"

# Each test's own output goes to its log.txt (vm.sh copies it there); what
# it prints before that, such as a config error, goes to <job>.console.
declare -A PID_JOB=() STARTED=() STATUS=() ELAPSED=()
run_job() {
  local test="${1%:*}" id="${1#*:}" pid
  bash "$E2E_DIR/$(script_of "$test")" "${EXTRA[@]}" "$id" \
    >"$RUN_DIR/$test-$id.console" 2>&1 &
  pid=$!
  PID_JOB[$pid]="$1"
  STARTED[$1]=$SECONDS
  say "started  $test on $(name_of "$id") ($id)"
}
finish_job() {
  local pid="$1" status="$2" job test id
  job=${PID_JOB[$pid]}
  unset "PID_JOB[$pid]"
  test="${job%:*}"
  id="${job#*:}"
  STATUS[$job]=$status
  ELAPSED[$job]=$((SECONDS - STARTED[$job]))
  [ -s "$RUN_DIR/$test-$id/log.txt" ] && rm -f "$RUN_DIR/$test-$id.console"
  say "$([ "$status" = 0 ] && echo "passed  " || echo "FAILED  ") $test on $(name_of "$id") ($id), $((ELAPSED[$job] / 60))m$((ELAPSED[$job] % 60))s"
}

# A stopped run.sh (Ctrl-C) stops its tests, whose own exit traps then
# destroy their VMs.
trap 'kill "${!PID_JOB[@]}" 2>/dev/null; wait; e2e_cleanup' EXIT

for job in "${JOB_LIST[@]}"; do
  while [ "${#PID_JOB[@]}" -ge "$JOBS" ]; do
    status=0
    wait -n -p done_pid || status=$?
    finish_job "$done_pid" "$status"
  done
  run_job "$job"
  # Clones start a few seconds apart, rather than all hitting the API and
  # the disk at once.
  sleep 5
done
while [ "${#PID_JOB[@]}" -gt 0 ]; do
  status=0
  wait -n -p done_pid || status=$?
  finish_job "$done_pid" "$status"
done
trap e2e_cleanup EXIT

# --- Summary --------------------------------------------------------------

# What went wrong, from the test's log: its FAIL lines, or the message it
# stopped with.
problems_of() {
  local log="$RUN_DIR/$1/log.txt"
  [ -s "$log" ] || log="$RUN_DIR/$1.console"
  { grep -h -E '^\[ *[0-9]+s\] FAIL  |^e2e: ' "$log" 2>/dev/null || true; } |
    sed -E 's/^\[ *[0-9]+s\] FAIL  //; s/^e2e: //' | head -3 | paste -sd ';' | cut -c1-90
}

FAILED=0
for job in "${JOB_LIST[@]}"; do [ "${STATUS[$job]}" = 0 ] || FAILED=$((FAILED + 1)); done
# The template column is as wide as the longest name (tpl-mint27-wayland).
W=8
for job in "${JOB_LIST[@]}"; do
  name=$(name_of "${job#*:}")
  [ "${#name}" -le "$W" ] || W=${#name}
done
{
  echo "OhMyDebn end-to-end run, $(date '+%Y-%m-%d %H:%M'), $((SECONDS / 60)) minutes"
  echo
  printf "%-8s %-${W}s %-6s %7s  %s\n" TEST TEMPLATE RESULT TIME PROBLEMS
  for job in "${JOB_LIST[@]}"; do
    test="${job%:*}"
    id="${job#*:}"
    result=pass
    [ "${STATUS[$job]}" = 0 ] || result=FAIL
    printf "%-8s %-${W}s %-6s %4dm%02ds  %s\n" "$test" "$(name_of "$id")" "$result" \
      $((ELAPSED[$job] / 60)) $((ELAPSED[$job] % 60)) "$([ "$result" = pass ] || problems_of "$test-$id")"
  done
  # Questions a test answered with the default (e2e_run_in_session): not
  # failures, but worth a look, since users get them too.
  answers=$(cd "$RUN_DIR" && grep -H -E '^\[ *[0-9]+s\] Answered with the default' -- */log.txt 2>/dev/null |
    sed -E 's#^([^/]*)/log.txt:\[ *[0-9]+s\] Answered with the default \(Enter\): #  \1: #' | cut -c1-120 || true)
  if [ -n "$answers" ]; then
    echo
    echo "Questions answered with their default:"
    echo "$answers"
  fi
  # Boots retried after the known Mesa crash (e2e_settle_desktop): not
  # OhMyDebn's, but counted, in case it gets more frequent or turns up on
  # another distro.
  retries=$(cd "$RUN_DIR" && grep -H -E '^\[ *[0-9]+s\] (Retried after a known crash|The known crash happened again)' -- */log.txt 2>/dev/null |
    sed -E -e 's#^([^/]*)/log.txt:\[ *[0-9]+s\] Retried after.*#  \1: rebooted once more#' \
      -e 's#^([^/]*)/log.txt:\[ *[0-9]+s\] The known crash happened again.*#  \1: crashed again after that reboot#' || true)
  if [ -n "$retries" ]; then
    echo
    echo "Boots retried after Cinnamon's known Mesa crash:"
    echo "$retries"
  fi
  echo
  if [ "$FAILED" = 0 ]; then
    echo "All ${#JOB_LIST[@]} tests passed."
  else
    echo "$FAILED of ${#JOB_LIST[@]} tests failed. Each test's log: $RUN_DIR/<test>-<template>/log.txt"
  fi
} | tee "$RUN_DIR/summary.txt"
[ "$FAILED" = 0 ]
