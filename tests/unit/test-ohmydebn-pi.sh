#!/bin/bash
#
# Unit tests for the Pi (CLI coding agent) runners - bin/ohmydebn-pi-cli and
# bin/ohmydebn-pi-run. The package (ohmydebn-pi-coding-agent) installs no
# /usr/bin symlink, only /usr/lib/ohmydebn-pi-coding-agent/pi, so both
# runners must exec that exact path with Pi's startup check for new versions
# switched off: apt updates Pi, and the `pi update` that check suggests
# can't update this copy. -cli must forward its args; -run must start each
# session in a fresh ~/pi-sessions directory and pass a starting prompt.
# dpkg/sudo/apt and the binary itself are mocked, and the absolute binary
# path is sed-patched to the mock, so nothing here touches the real system.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-pi-cli / ohmydebn-pi-run ==="

PI_BIN=/usr/lib/ohmydebn-pi-coding-agent/pi

setup() {
  mock_init
  mock_bin dpkg <<'EOF2'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "ohmydebn-pi-coding-agent" ]] && exit 0
exit 1
EOF2
  mock_bin sudo <<'EOF2'
#!/bin/bash
mock_log "sudo $*"
EOF2
  mock_bin pi <<'EOF2'
#!/bin/bash
mock_log "pi $* (cwd=$PWD) (version-check-off=${PI_SKIP_VERSION_CHECK:-})"
exit 0
EOF2
  SCRATCH_HOME=$(mktemp -d)
  for script in ohmydebn-pi-cli ohmydebn-pi-run; do
    sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g; s#$PI_BIN#$MOCK_BIN/pi#g" "$REPO_ROOT/bin/$script" >"$MOCK_BIN/$script"
    chmod +x "$MOCK_BIN/$script"
  done
}

teardown() {
  rm -rf "$SCRATCH_HOME"
  mock_cleanup
}

run() {
  HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_BIN/$1" "${@:2}"
}

# --- -cli: execs the packaged binary with its args, version check off ---
setup
run ohmydebn-pi-cli --continue "fix the bug" </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "-cli: execs the packaged binary with its args forwarded" "$CALLS" "pi --continue fix the bug"
assert_contains "-cli: turns off Pi's version check" "$CALLS" "(version-check-off=1)"
assert_not_contains "-cli: installed, so no apt" "$CALLS" "sudo"
teardown

# --- -run: a fresh session dir, version check off ---
setup
run ohmydebn-pi-run </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "-run: execs the packaged binary in a new session dir" "$CALLS" "pi  (cwd=$SCRATCH_HOME/pi-sessions/session-"
assert_contains "-run: turns off Pi's version check" "$CALLS" "(version-check-off=1)"
teardown

# --- -run with a starting prompt: passed after -- ---
setup
run ohmydebn-pi-run "make me a theme" </dev/null >/dev/null 2>&1
assert_contains "-run: passes a starting prompt after --" "$(cat "$MOCK_CALLS")" "pi -- make me a theme"
teardown

test_summary
