#!/bin/bash
#
# Unit tests for the terminal herdr as an AI tool: bin/ohmydebn-herdr
# (install on demand, then open it in a floating terminal),
# bin/ohmydebn-herdr-install (installs, turns off herdr's update check, and
# asks about the default AI assistant), bin/ohmydebn-herdr-cli (runs herdr
# in the current terminal, installing it first) and
# bin/ohmydebn-herdr-remove. dpkg/sudo/apt and herdr are mocked, so nothing
# here touches the real system.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-herdr / -install / -cli / -remove ==="

# setup <installed: yes|no>
setup() {
  mock_init
  [[ "$1" == "yes" ]] && touch "$MOCK_DIR/installed"
  mock_bin dpkg <<'EOF2'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "herdr" && -f "$MOCK_DIR/installed" ]] && exit 0
exit 1
EOF2
  mock_bin sudo <<'EOF2'
#!/bin/bash
mock_log "sudo $*"
[[ "$*" == *"install herdr"* ]] && touch "$MOCK_DIR/installed"
[[ "$*" == *"purge herdr"* ]] && rm -f "$MOCK_DIR/installed"
exit 0
EOF2
  mock_bin herdr <<'EOF2'
#!/bin/bash
mock_log "herdr $*"
EOF2
  mock_bin ohmydebn-launch-floating-terminal-with-presentation <<'EOF2'
#!/bin/bash
mock_log "presentation $1"
"$2"
EOF2
  mock_bin ohmydebn-launch-floating-terminal <<'EOF2'
#!/bin/bash
mock_log "floating $*"
EOF2
  mock_bin ohmydebn-herdr-config <<'EOF2'
#!/bin/bash
mock_log "herdr-config"
EOF2
  mock_bin ohmydebn-ai-set-default <<'EOF2'
#!/bin/bash
mock_log "ai-set-default $*"
EOF2
  for script in ohmydebn-herdr ohmydebn-herdr-install ohmydebn-herdr-cli ohmydebn-herdr-remove; do
    sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g; s#/usr/bin/herdr\b#$MOCK_BIN/herdr#g" \
      "$REPO_ROOT/bin/$script" >"$MOCK_BIN/$script"
    chmod +x "$MOCK_BIN/$script"
  done
}

run() {
  PATH="$(mock_path)" bash "$MOCK_BIN/$1" "${@:2}"
}

# --- installed: opens herdr in a floating terminal ---
setup yes
run ohmydebn-herdr </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "installed: opens herdr in a floating terminal" "$CALLS" "floating herdr herdr"
assert_not_contains "installed: no install attempt" "$CALLS" "sudo"
mock_cleanup

# --- not installed: installs, asks about the default, then opens ---
setup no
run ohmydebn-herdr < <(printf '\n') >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "not installed: installs in a 'herdr' presentation window" "$CALLS" "presentation herdr"
assert_contains "not installed: installs herdr" "$CALLS" "sudo /usr/bin/apt -y install herdr"
assert_contains "not installed: turns off herdr's update check" "$CALLS" "herdr-config"
assert_contains "not installed: asks about the default AI assistant" "$CALLS" "ai-set-default --ask herdr"
assert_contains "not installed: opens it once installed" "$CALLS" "floating herdr herdr"
mock_cleanup

# --- --skip-prompt: installs, never asks ---
setup no
run ohmydebn-herdr-install --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "--skip-prompt: installs" "$CALLS" "sudo /usr/bin/apt -y install herdr"
assert_not_contains "--skip-prompt: never asks about the default" "$CALLS" "ai-set-default"
mock_cleanup

# --- already installed: -install asks nothing (the question follows an install) ---
setup yes
run ohmydebn-herdr-install </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_not_contains "installed: -install installs nothing" "$CALLS" "sudo"
assert_not_contains "installed: -install doesn't ask about the default" "$CALLS" "ai-set-default"
mock_cleanup

# --- -cli, installed: runs herdr here, passing its arguments on ---
setup yes
run ohmydebn-herdr-cli --session work </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_eq "cli, installed: runs herdr with its arguments" "herdr --session work" "$CALLS"
mock_cleanup

# --- -cli, not installed: installs first, then runs herdr ---
setup no
run ohmydebn-herdr-cli < <(printf '\n') >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "cli, not installed: installs herdr" "$CALLS" "sudo /usr/bin/apt -y install herdr"
assert_contains "cli, not installed: then runs it" "$CALLS" "herdr "
mock_cleanup

# --- -remove: purges herdr ---
setup yes
OUTPUT=$(run ohmydebn-herdr-remove < <(printf '\n') 2>&1)
CALLS=$(cat "$MOCK_CALLS")
assert_contains "remove: says settings are kept" "$OUTPUT" "Your herdr settings in ~/.config/herdr"
assert_contains "remove: purges herdr" "$CALLS" "sudo /usr/bin/apt -y purge herdr"
assert_contains "remove: autoremoves" "$CALLS" "sudo /usr/bin/apt -y autoremove"
mock_cleanup

# --- -remove when not installed: says so, changes nothing ---
setup no
OUTPUT=$(run ohmydebn-herdr-remove --skip-prompt </dev/null 2>&1)
assert_contains "remove, not installed: says so" "$OUTPUT" "herdr is not currently installed."
assert_eq "remove, not installed: nothing run" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

test_summary
