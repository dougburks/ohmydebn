#!/bin/bash
#
# Unit tests for install/config/lazygit.sh, which turns off lazygit's own
# check for new versions once (apt updates it). dpkg is mocked and HOME is a
# scratch directory.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/config/lazygit.sh ==="

OURS="# Set by OhMyDebn: lazygit is updated through apt (ohmydebn-update).
update:
  days: 0"

# setup [config content]: lazygit installed; no config without an argument
setup() {
  mock_init
  mock_bin dpkg <<'EOF'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "lazygit" && -z "${MOCK_NO_LAZYGIT:-}" ]]
EOF
  SCRATCH_HOME="$MOCK_DIR/home"
  CONFIG="$SCRATCH_HOME/.config/lazygit/config.yml"
  STATE="$SCRATCH_HOME/.local/state/ohmydebn-config/lazygit-update-check-off"
  mkdir -p "$(dirname "$CONFIG")"
  [ $# -eq 0 ] || printf '%s' "$1" >"$CONFIG"
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$REPO_ROOT/install/config/lazygit.sh" >"$MOCK_DIR/lazygit.sh"
}

# Sourced with errexit, as install/config/all.sh does.
run() {
  env -u XDG_CONFIG_HOME HOME="$SCRATCH_HOME" PATH="$(mock_path)" "$@" \
    bash -c 'set -e; source "$1"; echo reached-the-end' _ "$MOCK_DIR/lazygit.sh" </dev/null >"$MOCK_DIR/out" 2>&1
  OUTPUT=$(cat "$MOCK_DIR/out")
}
exists() { [ -e "$1" ] && echo yes || echo no; }

# check <what> <config before> <config after>
check() {
  setup "$2"
  run
  assert_eq "$1" "$3" "$(cat "$CONFIG")"
  assert_eq "$1: finishes quietly" "reached-the-end" "$OUTPUT"
  assert_eq "$1: marker set" "yes" "$(exists "$STATE")"
  mock_cleanup
}

setup
rmdir "$(dirname "$CONFIG")"
run
assert_eq "no config yet: written" "$OURS" "$(cat "$CONFIG")"
assert_eq "no config yet: marker set" "yes" "$(exists "$STATE")"
# The user turns the check back on: later updates leave it.
printf 'update:\n  days: 7\n' >"$CONFIG"
run
assert_eq "turned back on: stays on" $'update:\n  days: 7' "$(cat "$CONFIG")"
rm "$CONFIG"
run
assert_eq "lines removed by the user: not written again" "no" "$(exists "$CONFIG")"
mock_cleanup

setup
run MOCK_NO_LAZYGIT=1
assert_eq "lazygit not installed: nothing written" "no" "$(exists "$CONFIG")"
assert_eq "lazygit not installed: no marker, so a later run does it" "no" "$(exists "$STATE")"
mock_cleanup

check "empty config, as lazygit creates it" "" "$OURS"
check "only comments" $'# mine\n' $'# mine\n'"$OURS"
check "other settings: kept, ours added" $'gui:\n  nerdFontsVersion: "3"\n' $'gui:\n  nerdFontsVersion: "3"\n\n'"$OURS"
check "no newline at the end: still its own line" $'gui:\n  border: single' $'gui:\n  border: single\n\n'"$OURS"
check "a nested update isn't lazygit's setting" $'keybinding:\n  update: u\n' $'keybinding:\n  update: u\n\n'"$OURS"

for own in $'update:\n  days: 7' $'update:\n  method: prompt' $'update:\n  method: background' \
  $'update:\n  method: never\n  days: 3' $'update: {days: 7}' $'"update":\n  days: 7' \
  $'  gui:\n    border: single' '{"gui": {"border": "single"}}' $'---\ngui:\n  border: single'; do
  check "left alone: ${own//$'\n'/ }" "$own"$'\n' "$own"
done

check "method: never alone: gets what now means the same" \
  $'update:\n    method: never # no nagging\ngui:\n  border: single\n' \
  $'update:\n    # Set by OhMyDebn: lazygit is updated through apt (ohmydebn-update).\n    days: 0\n    method: never # no nagging\ngui:\n  border: single'

# --- a config linked from a dotfiles repo stays a link ---
setup
mkdir -p "$SCRATCH_HOME/dotfiles"
printf 'update:\n  method: never\n' >"$SCRATCH_HOME/dotfiles/lazygit.yml"
ln -s "$SCRATCH_HOME/dotfiles/lazygit.yml" "$CONFIG"
run
assert_eq "linked config: still a link" "yes" "$([ -L "$CONFIG" ] && echo yes || echo no)"
assert_contains "linked config: changed in the dotfiles" "$(cat "$SCRATCH_HOME/dotfiles/lazygit.yml")" "days: 0"
mock_cleanup

# --- a config that can't be written: left alone, and the update goes on ---
if [ "$(id -u)" -ne 0 ]; then
  setup
  chmod a-w "$(dirname "$CONFIG")"
  run
  assert_eq "read-only folder: the update goes on" "reached-the-end" "$OUTPUT"
  assert_eq "read-only folder: nothing written" "no" "$(exists "$CONFIG")"
  chmod u+w "$(dirname "$CONFIG")"
  mock_cleanup
  for own in $'gui:\n  border: single' $'update:\n  method: never'; do
    setup "$own"
    chmod a-w "$CONFIG"
    run
    assert_eq "read-only config: unchanged (${own%%:*})" "$own" "$(cat "$CONFIG")"
    assert_eq "read-only config: the update goes on (${own%%:*})" "reached-the-end" "$OUTPUT"
    mock_cleanup
  done
fi
setup
ln -s "$SCRATCH_HOME/gone/lazygit.yml" "$CONFIG"
run
assert_eq "broken link: the update goes on" "reached-the-end" "$OUTPUT"
mock_cleanup

# --- lazygit's old folder, which it reads first ---
setup
OLD="$SCRATCH_HOME/.config/jesseduffield/lazygit/config.yml"
mkdir -p "$(dirname "$OLD")"
: >"$OLD"
run
assert_eq "old folder: the setting goes there" "$OURS" "$(cat "$OLD")"
assert_eq "old folder: no second config" "no" "$(exists "$CONFIG")"
mock_cleanup

test_summary
