#!/bin/bash
#
# Unit tests for bin/ohmydebn-disk-speedtest-worker. On Ubuntu 26.04 (and
# Linux Mint 27 and Pop!_OS 26.04 on it) the dd on PATH is uutils' Rust
# rewrite, whose iflag=direct reads fail, so the disk speed test's READ
# dial stayed at 0. GNU's dd is installed there too, as /usr/bin/gnudd,
# and the worker uses it when it's there. Here both dd and gnudd are
# stand-ins that log their arguments and fail, which ends the worker's
# loop after one pass; the copy of the worker looks for gnudd in the
# mock directory instead of /usr/bin.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/ohmydebn-disk-speedtest-worker"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-disk-speedtest-worker ==="

# setup <yes|no: is gnudd installed>
setup() {
  mock_init
  sed "s|/usr/bin/gnudd|$MOCK_DIR/gnudd|g" "$SCRIPT" >"$MOCK_DIR/worker"
  printf '#!/bin/bash\nmock_log "dd $*"\nexit 1\n' | mock_bin dd
  if [[ "$1" == yes ]]; then
    printf '#!/bin/bash\nmock_log "gnudd $*"\nexit 1\n' >"$MOCK_DIR/gnudd"
    chmod +x "$MOCK_DIR/gnudd"
  fi
}

# run_worker <phase>: one pass of the worker; its dd fails, so it exits.
run_worker() {
  PATH="$(mock_path)" timeout 5 bash "$MOCK_DIR/worker" "$1" "$MOCK_DIR/test.dat" "$MOCK_DIR/chunk.src" </dev/null
  STATUS=$?
  CALLS=$(cat "$MOCK_CALLS")
}

setup yes
run_worker read
assert_eq "gnudd installed: a failed read ends the worker cleanly" "0" "$STATUS"
assert_contains "gnudd installed: reads use GNU's dd" "$CALLS" "gnudd if=$MOCK_DIR/test.dat of=/dev/null bs=4M iflag=direct"
assert_eq "gnudd installed: only gnudd runs, once, then the loop ends" "gnudd" "$(cut -d' ' -f1 "$MOCK_CALLS")"
: >"$MOCK_CALLS"
run_worker write
assert_contains "gnudd installed: writes use GNU's dd too" "$CALLS" "gnudd if=$MOCK_DIR/chunk.src of=$MOCK_DIR/test.dat bs=4M oflag=direct conv=notrunc"
mock_cleanup

setup no
run_worker read
assert_eq "no gnudd: a failed read ends the worker cleanly" "0" "$STATUS"
assert_contains "no gnudd: reads use the dd on PATH" "$CALLS" "dd if=$MOCK_DIR/test.dat of=/dev/null bs=4M iflag=direct"
assert_not_contains "no gnudd: no gnudd run" "$CALLS" "gnudd"
: >"$MOCK_CALLS"
run_worker write
assert_contains "no gnudd: writes use the dd on PATH" "$CALLS" "dd if=$MOCK_DIR/chunk.src of=$MOCK_DIR/test.dat bs=4M oflag=direct conv=notrunc"
mock_cleanup

test_summary
