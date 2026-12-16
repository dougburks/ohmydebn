#!/bin/bash
#
# Unit tests for install/config/theme.sh's once-only step that points
# ~/.local/share/omarchy/themes at /usr/share/ohmydebn-themes for the
# Aether theme builder. It used to `rm -rf ~/.local/share/omarchy` first on
# every new install, deleting whatever a user kept there (an Omarchy
# checkout, themes of their own). It may now clear the folder only when
# it's missing, empty or already OhMyDebn's own layout (just the themes
# link). The block is taken from the script and run on a scratch home, so
# nothing here touches the real one.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/config/theme.sh: ~/.local/share/omarchy ==="

mock_init
sed -n '/^OMARCHY_THEME_SYMLINK_STATE=/,/^fi$/p' "$REPO_ROOT/install/config/theme.sh" >"$MOCK_DIR/block.sh"

run_block() {
  HOME="$H" bash -e "$MOCK_DIR/block.sh" >"$MOCK_DIR/out" 2>&1
  echo $?
}
fresh_home() {
  H="$MOCK_DIR/home-$1"
  mkdir -p "$H/.local/state/ohmydebn-config"
  SHARE="$H/.local/share/omarchy"
}

fresh_home new
assert_eq "new install: exits 0" "0" "$(run_block)"
assert_eq "new install: themes linked to OhMyDebn's" "/usr/share/ohmydebn-themes" "$(readlink "$SHARE/themes")"

fresh_home users
mkdir -p "$SHARE/themes/my-theme" "$SHARE/bin"
echo keep >"$SHARE/bin/omarchy-tool"
assert_eq "user's own folder: exits 0" "0" "$(run_block)"
assert_eq "user's own folder: kept" "keep" "$(cat "$SHARE/bin/omarchy-tool" 2>/dev/null)"
assert_eq "user's own folder: their themes kept" "yes" "$([[ -d "$SHARE/themes/my-theme" ]] && echo yes || echo no)"
assert_contains "user's own folder: says why" "$(cat "$MOCK_DIR/out")" "Leaving ~/.local/share/omarchy as it is"

fresh_home ours
mkdir -p "$SHARE"
ln -s /somewhere/old "$SHARE/themes"
assert_eq "OhMyDebn's own layout: exits 0" "0" "$(run_block)"
assert_eq "OhMyDebn's own layout: relinked" "/usr/share/ohmydebn-themes" "$(readlink "$SHARE/themes")"

fresh_home empty
mkdir -p "$SHARE"
run_block >/dev/null
assert_eq "empty folder: linked" "/usr/share/ohmydebn-themes" "$(readlink "$SHARE/themes")"

mock_cleanup
test_summary
