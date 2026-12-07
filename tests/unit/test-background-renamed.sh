#!/bin/bash
#
# Unit tests for install/finalization/background-renamed.sh: when a theme
# update renumbers a background (Omarchy 4.6 swapped Nord's 0-black-moon.jpg
# and 1-city-view.webp), the background in use and the one remembered for
# each theme are moved to the same picture under its new name, instead of
# going blank or back to the theme's first. Anything else is left alone.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STEP="$REPO_ROOT/install/finalization/background-renamed.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/finalization/background-renamed.sh ==="

# setup: shipped themes with Nord's 4.6 backgrounds, plus Tokyo Night's,
# and a home with no current background or memories yet.
setup() {
  mock_init
  mock_bin ohmydebn-theme-bg-set <<'EOF'
#!/bin/bash
mock_log "bg-set $*"
ln -nsf "$1" "$HOME/.config/ohmydebn/current/background"
EOF
  STOCK="$MOCK_DIR/stock"
  mkdir -p "$STOCK/nord/backgrounds" "$STOCK/tokyo-night/backgrounds"
  : >"$STOCK/nord/backgrounds/0-city-view.webp"
  : >"$STOCK/nord/backgrounds/1-black-moon.jpg"
  : >"$STOCK/nord/backgrounds/2-night-hawks.webp"
  : >"$STOCK/tokyo-night/backgrounds/1-winding-road.webp"
  : >"$STOCK/tokyo-night/backgrounds/2-quattro.webp"
  sed -e "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" -e "s#/usr/share/ohmydebn-themes#$STOCK#g" "$STEP" >"$MOCK_DIR/step.sh"
  H="$MOCK_DIR/home"
  LINK="$H/.config/ohmydebn/current/background"
  MEMORIES="$H/.local/state/ohmydebn-theme-backgrounds"
  mkdir -p "$H/.config/ohmydebn/current" "$MEMORIES" "$H/.config/ohmydebn/backgrounds/nord"
}

run_step() {
  OUTPUT=$(HOME="$H" PATH="$(mock_path)" bash -e "$MOCK_DIR/step.sh" </dev/null 2>&1)
  STATUS=$?
}

# Using Nord's Black Moon under its 4.5 name: moved to its new one.
setup
ln -s "$STOCK/nord/backgrounds/0-black-moon.jpg" "$LINK"
run_step
assert_eq "renamed current background: exits 0" "0" "$STATUS"
assert_eq "renamed current background: prints nothing" "" "$OUTPUT"
assert_contains "renamed current background: set to its new name" "$(cat "$MOCK_CALLS")" \
  "bg-set $STOCK/nord/backgrounds/1-black-moon.jpg"
assert_eq "renamed current background: the link points at it" \
  "$STOCK/nord/backgrounds/1-black-moon.jpg" "$(readlink "$LINK")"
mock_cleanup

# City View, whose extension stayed: moved too.
setup
ln -s "$STOCK/nord/backgrounds/1-city-view.webp" "$LINK"
run_step
assert_contains "renamed City View: set to 0-city-view.webp" "$(cat "$MOCK_CALLS")" \
  "bg-set $STOCK/nord/backgrounds/0-city-view.webp"
mock_cleanup

# The same picture with a new extension as well as a new number.
setup
ln -s "$STOCK/tokyo-night/backgrounds/0-winding-road.jpg" "$LINK"
run_step
assert_contains "renamed and re-encoded: set to the new file" "$(cat "$MOCK_CALLS")" \
  "bg-set $STOCK/tokyo-night/backgrounds/1-winding-road.webp"
mock_cleanup

# Remembered backgrounds: the renamed one is moved, the others are kept.
setup
echo "$STOCK/nord/backgrounds/0-black-moon.jpg" >"$MEMORIES/nord"
echo "$STOCK/tokyo-night/backgrounds/2-quattro.webp" >"$MEMORIES/tokyo-night"
echo "$STOCK/lumon/backgrounds/02-opinions-equally.webp" >"$MEMORIES/lumon"
run_step
assert_eq "renamed memory: moved to the new name" "$STOCK/nord/backgrounds/1-black-moon.jpg" "$(cat "$MEMORIES/nord")"
assert_eq "existing memory: kept" "$STOCK/tokyo-night/backgrounds/2-quattro.webp" "$(cat "$MEMORIES/tokyo-night")"
assert_eq "memory of a removed background: kept (falls back to the first)" \
  "$STOCK/lumon/backgrounds/02-opinions-equally.webp" "$(cat "$MEMORIES/lumon")"
assert_eq "memories: no current background, no bg-set" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# Left alone: a background that still exists, one of the user's own, one
# that's gone with no replacement, and no background at all.
setup
ln -s "$STOCK/nord/backgrounds/2-night-hawks.webp" "$LINK"
run_step
assert_eq "existing background: untouched" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

setup
ln -s "$H/.config/ohmydebn/backgrounds/nord/0-black-moon.jpg" "$LINK"
run_step
assert_eq "the user's own missing background: untouched" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

setup
ln -s "$STOCK/nord/backgrounds/3-gone.webp" "$LINK"
run_step
assert_eq "removed with no replacement: untouched" "" "$(cat "$MOCK_CALLS")"
assert_eq "removed with no replacement: exits 0" "0" "$STATUS"
mock_cleanup

setup
run_step
assert_eq "no background yet: exits 0" "0" "$STATUS"
assert_eq "no background yet: nothing done" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# Two candidates for one name: ambiguous, so left alone.
setup
: >"$STOCK/nord/backgrounds/5-black-moon.webp"
ln -s "$STOCK/nord/backgrounds/0-black-moon.jpg" "$LINK"
run_step
assert_eq "two candidates: untouched" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# bg-set failing (no session for gsettings) doesn't stop the install.
setup
mock_bin ohmydebn-theme-bg-set <<'EOF'
#!/bin/bash
exit 1
EOF
ln -s "$STOCK/nord/backgrounds/0-black-moon.jpg" "$LINK"
echo "$STOCK/nord/backgrounds/0-black-moon.jpg" >"$MEMORIES/nord"
run_step
assert_eq "bg-set fails: exits 0" "0" "$STATUS"
assert_eq "bg-set fails: memories still moved" "$STOCK/nord/backgrounds/1-black-moon.jpg" "$(cat "$MEMORIES/nord")"
mock_cleanup

test_summary
