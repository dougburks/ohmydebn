#!/bin/bash
#
# Unit tests for bin/ohmydebn-pkg-installed, and for what it's there for: an
# app removed without being purged (`apt remove`, a software manager) has to
# count as gone. These ask the real dpkg-query about a scratch dpkg database
# (DPKG_ADMINDIR), so nothing here depends on this machine's packages.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-pkg-installed ==="

mock_init
export DPKG_ADMINDIR="$MOCK_DIR/dpkg"
mkdir -p "$DPKG_ADMINDIR/info" "$DPKG_ADMINDIR/updates"
: >"$DPKG_ADMINDIR/available"
echo 1 >"$DPKG_ADMINDIR/info/format"

# record <package> <state> [architecture]
record() {
  printf 'Package: %s\nStatus: %s\nMaintainer: Test <test@example.com>\nArchitecture: %s\nMulti-Arch: same\nVersion: 1.0\nDescription: test\n%s\n' \
    "$1" "$2" "${3:-amd64}" "${4:-}"
}
{
  record installed-app "install ok installed"
  record removed-app "deinstall ok config-files"
  record tcpdump "deinstall ok config-files"
  record held-app "hold ok installed"
  record waiting-app "install ok triggers-pending" amd64 "Triggers-Pending: something
"
  record two-arch "install ok installed" amd64
  record two-arch "deinstall ok config-files" i386
  record both-removed "deinstall ok config-files" amd64
  record both-removed "deinstall ok config-files" i386
} >"$DPKG_ADMINDIR/status"

# state <package>
state() {
  if bash "$REPO_ROOT/bin/ohmydebn-pkg-installed" "$1" >"$MOCK_DIR/out" 2>&1; then echo installed; else echo no; fi
}

assert_eq "installed: yes" "installed" "$(state installed-app)"
assert_eq "removed but not purged: no" "no" "$(state removed-app)"
assert_eq "... which dpkg -s says yes to (the reason for this script)" "0" \
  "$(dpkg -s removed-app >/dev/null 2>&1; echo $?)"
assert_eq "never installed: no" "no" "$(state unheard-of)"
state unheard-of >/dev/null
assert_eq "never installed: nothing printed" "" "$(cat "$MOCK_DIR/out")"
assert_eq "held: yes" "installed" "$(state held-app)"
assert_eq "waiting for a trigger: yes" "installed" "$(state waiting-app)"
assert_eq "installed for one architecture, removed for another: yes" "installed" "$(state two-arch)"
assert_eq "removed for both: no" "no" "$(state both-removed)"
bash "$REPO_ROOT/bin/ohmydebn-pkg-installed" >/dev/null 2>&1
assert_eq "no package named: a usage error" "2" "$?"

# --- an app that was removed: its menu entry offers it again, and its
# installer installs it. With dpkg -s, neither did anything. ---
mock_bin sudo <<'EOF'
#!/bin/bash
mock_log "sudo $*"
EOF
mock_bin ohmydebn-launch-floating-terminal-with-presentation <<'EOF'
#!/bin/bash
mock_log "presentation $*"
EOF
mock_bin ohmydebn-launch-floating-terminal <<'EOF'
#!/bin/bash
mock_log "opened $1"
EOF
cp "$REPO_ROOT/bin/ohmydebn-pkg-installed" "$MOCK_BIN/"
for script in ohmydebn-tcpdump ohmydebn-tcpdump-install; do
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$REPO_ROOT/bin/$script" >"$MOCK_BIN/$script"
  chmod +x "$MOCK_BIN/$script"
done
PATH="$(mock_path)" "$MOCK_BIN/ohmydebn-tcpdump-install" --skip-prompt </dev/null >/dev/null 2>&1
assert_contains "removed app: its installer installs it" "$(cat "$MOCK_CALLS")" "sudo /usr/bin/apt -y install tcpdump"
: >"$MOCK_CALLS"
PATH="$(mock_path)" "$MOCK_BIN/ohmydebn-tcpdump" </dev/null >/dev/null 2>&1
assert_eq "removed app: its menu entry offers to install it, and opens nothing" \
  "presentation tcpdump $MOCK_BIN/ohmydebn-tcpdump-install" "$(cat "$MOCK_CALLS")"

unset DPKG_ADMINDIR
mock_cleanup
test_summary
