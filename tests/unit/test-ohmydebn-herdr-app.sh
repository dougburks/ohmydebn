#!/bin/bash
#
# Unit tests for Herdr's desktop app: bin/ohmydebn-herdr-app (install on
# demand, then open /usr/bin/herdr-app), bin/ohmydebn-herdr-app-install
# (installs herdr-app, which brings herdr-core, then asks about the default
# AI assistant) and bin/ohmydebn-herdr-app-remove (purges it, and
# autoremove takes herdr-core). dpkg/sudo/apt and the app are mocked, so
# nothing here touches the real system.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-herdr-app / -install / -remove ==="

# setup <installed: yes|no>
setup() {
  mock_init
  [[ "$1" == "yes" ]] && touch "$MOCK_DIR/installed"
  # Booted with systemd, unless a test removes it.
  mkdir -p "$MOCK_DIR/systemd"
  mock_bin dpkg <<'EOF2'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "herdr-app" && -f "$MOCK_DIR/installed" ]] && exit 0
exit 1
EOF2
  mock_bin sudo <<'EOF2'
#!/bin/bash
mock_log "sudo $*"
[[ "$*" == *"install herdr-app"* ]] && touch "$MOCK_DIR/installed"
[[ "$*" == *"purge herdr-app"* ]] && rm -f "$MOCK_DIR/installed"
exit 0
EOF2
  mock_bin herdr-app <<'EOF2'
#!/bin/bash
mock_log "herdr-app $*"
EOF2
  mock_bin ohmydebn-launch-floating-terminal-with-presentation <<'EOF2'
#!/bin/bash
mock_log "presentation $1"
"$2"
EOF2
  mock_bin ohmydebn-ai-set-default <<'EOF2'
#!/bin/bash
mock_log "ai-set-default $*"
EOF2
  for script in ohmydebn-herdr-app ohmydebn-herdr-app-install ohmydebn-herdr-app-remove; do
    sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g; s#/usr/bin/herdr-app#$MOCK_BIN/herdr-app#g; s#/run/systemd/system#$MOCK_DIR/systemd#g" \
      "$REPO_ROOT/bin/$script" >"$MOCK_BIN/$script"
    chmod +x "$MOCK_BIN/$script"
  done
}

run() {
  PATH="$(mock_path)" bash "$MOCK_BIN/$1" "${@:2}"
}

# --- installed: opens the app, passing its arguments on ---
setup yes
run ohmydebn-herdr-app ls >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "installed: opens herdr-app" "$CALLS" "herdr-app ls"
assert_not_contains "installed: no install attempt" "$CALLS" "sudo"
mock_cleanup

# --- not installed: installs in the presentation window, then opens ---
setup no
OUTPUT=$(run ohmydebn-herdr-app < <(printf '\n') 2>&1)
CALLS=$(cat "$MOCK_CALLS")
assert_contains "not installed: installs in a 'Herdr' presentation window" "$CALLS" "presentation Herdr"
assert_contains "not installed: says terminals outlive the window and the login" "$OUTPUT" \
  "They keep running when you close its window, and after you log out."
assert_contains "not installed: runs apt update" "$CALLS" "sudo /usr/bin/apt update"
assert_contains "not installed: installs herdr-app" "$CALLS" "sudo /usr/bin/apt -y install herdr-app"
assert_contains "not installed: asks about the default AI assistant" "$CALLS" "ai-set-default --ask herdr-app"
assert_contains "not installed: opens it once installed" "$CALLS" "herdr-app "
mock_cleanup

# --- without systemd (MX Linux with sysvinit): terminals end with the app ---
setup no
rmdir "$MOCK_DIR/systemd"
OUTPUT=$(run ohmydebn-herdr-app-install < <(printf '\n') 2>&1)
assert_contains "no systemd: says terminals stop with the window" "$OUTPUT" "Without systemd, they stop when you close its window."
assert_not_contains "no systemd: doesn't promise they outlast the login" "$OUTPUT" "after you log out"
mock_cleanup

# --- not installed, Ctrl-C at the prompt: nothing installed or opened ---
setup no
run ohmydebn-herdr-app </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_not_contains "cancelled: nothing installed" "$CALLS" "sudo"
assert_not_contains "cancelled: nothing opened" "$CALLS" "herdr-app "
mock_cleanup

# --- --skip-prompt: installs, never asks ---
setup no
OUTPUT=$(run ohmydebn-herdr-app-install --skip-prompt </dev/null 2>&1)
CALLS=$(cat "$MOCK_CALLS")
assert_contains "--skip-prompt: installs" "$CALLS" "sudo /usr/bin/apt -y install herdr-app"
assert_not_contains "--skip-prompt: never asks about the default" "$CALLS" "ai-set-default"
assert_not_contains "--skip-prompt: no Press Enter" "$OUTPUT" "Press Enter"
mock_cleanup

# --- installed: -install is a no-op ---
setup yes
run ohmydebn-herdr-app-install --skip-prompt </dev/null >/dev/null 2>&1
assert_eq "installed: -install does nothing" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# --- -remove: purges herdr-app, and autoremove takes herdr-core ---
setup yes
OUTPUT=$(run ohmydebn-herdr-app-remove < <(printf '\n') 2>&1)
CALLS=$(cat "$MOCK_CALLS")
assert_contains "remove: says settings are kept" "$OUTPUT" "in ~/.config/herdr-app are kept"
assert_contains "remove: purges herdr-app" "$CALLS" "sudo /usr/bin/apt -y purge herdr-app"
assert_contains "remove: autoremoves herdr-core with it" "$CALLS" "sudo /usr/bin/apt -y autoremove"
mock_cleanup

# --- -remove when not installed: says so, changes nothing ---
setup no
OUTPUT=$(run ohmydebn-herdr-app-remove --skip-prompt </dev/null 2>&1)
assert_contains "remove, not installed: says so" "$OUTPUT" "Herdr is not currently installed."
assert_eq "remove, not installed: nothing run" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

test_summary
