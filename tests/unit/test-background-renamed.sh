#!/bin/bash
#
# Unit tests for install/finalization/background-renamed.sh: when a theme
# update renumbers a background (Omarchy 4.6 swapped Nord's 0-black-moon.jpg
# and 1-city-view.webp), the current stock theme's copies in
# ~/.config/ohmydebn/current/theme get the new names (so the renamed
# backgrounds' intros, found by name, play again), the background in use
# moves to its own new copy, and each theme's remembered background moves to
# the new name (so switching back keeps it). Anything else is left alone.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STEP="$REPO_ROOT/install/finalization/background-renamed.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/finalization/background-renamed.sh ==="

# setup <current theme name>: Nord's and Tokyo Night's 4.6 backgrounds in the
# package, and the current theme applied before the update, with Nord's 4.5
# names in its copies.
setup() {
  mock_init
  STOCK="$MOCK_DIR/stock"
  mkdir -p "$STOCK/nord/backgrounds/intros" "$STOCK/tokyo-night/backgrounds"
  echo city >"$STOCK/nord/backgrounds/0-city-view.webp"
  echo moon >"$STOCK/nord/backgrounds/1-black-moon.jpg"
  echo hawks >"$STOCK/nord/backgrounds/2-night-hawks.webp"
  echo road >"$STOCK/tokyo-night/backgrounds/1-winding-road.webp"
  echo quattro >"$STOCK/tokyo-night/backgrounds/2-quattro.webp"
  H="$MOCK_DIR/home"
  CUR="$H/.config/ohmydebn/current"
  COPIES="$CUR/theme/backgrounds"
  LINK="$CUR/background"
  MEMORIES="$H/.local/state/ohmydebn-theme-backgrounds"
  URI="$MOCK_DIR/picture-uri"
  mkdir -p "$COPIES" "$MEMORIES" "$H/.config/ohmydebn/themes"
  echo "$1" >"$CUR/theme.name"
  if [[ "$1" == nord ]]; then
    echo old-moon >"$COPIES/0-black-moon.jpg"
    echo old-city >"$COPIES/1-city-view.webp"
    echo hawks >"$COPIES/2-night-hawks.webp"
  else
    echo road >"$COPIES/1-winding-road.webp"
    echo quattro >"$COPIES/2-quattro.webp"
  fi
  URI_LIST="$MOCK_DIR/picture-uri-list"
  export URI URI_LIST
  # ohmydebn-theme-bg-set moves the link, then sets picture-uri (which
  # fails without a session: MOCK_NO_SESSION). On Cinnamon 6.8, where
  # picture-uri-list exists, Cinnamon then moves it there and empties
  # picture-uri, unless it isn't running to do so (MOCK_NOT_MOVED).
  mock_bin ohmydebn-theme-bg-set <<'EOF'
#!/bin/bash
mock_log "bg-set $*"
ln -nsf "$1" "$HOME/.config/ohmydebn/current/background"
[[ -n "${MOCK_NO_SESSION:-}" ]] && exit 1
echo "'file://$1'" >"$URI"
if [[ -f "$URI_LIST" && -z "${MOCK_NOT_MOVED:-}" ]]; then
  echo "[{'picture-uri': <'file://$1'>, 'picture-options': <'zoom'>}]" >"$URI_LIST"
  echo "''" >"$URI"
fi
EOF
  mock_bin gsettings <<'EOF'
#!/bin/bash
[[ -n "${MOCK_NO_SESSION:-}" ]] && exit 1
[[ "$1 $2 $3" == "get org.cinnamon.desktop.background picture-uri" ]] && exec cat "$URI"
[[ "$1 $2 $3" == "get org.cinnamon.desktop.background picture-uri-list" ]] && exec cat "$URI_LIST"
exit 1
EOF
  sed -e "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" -e "s#/usr/share/ohmydebn-themes#$STOCK#g" "$STEP" >"$MOCK_DIR/step.sh"
}

# use_background <file in the copies>: the background in use, as
# ohmydebn-theme-bg-set leaves it.
use_background() {
  ln -nsf "$COPIES/$1" "$LINK"
  echo "'file://$COPIES/$1'" >"$URI"
}

# use_background_68 <file in the copies>: the same on Cinnamon 6.8.
use_background_68() {
  ln -nsf "$COPIES/$1" "$LINK"
  echo "''" >"$URI"
  echo "[{'picture-uri': <'file://$COPIES/$1'>, 'picture-options': <'zoom'>}]" >"$URI_LIST"
}

run_step() {
  OUTPUT=$(HOME="$H" PATH="$(mock_path)" bash -e "$MOCK_DIR/step.sh" </dev/null 2>&1)
  STATUS=$?
}

copies() { (cd "$COPIES" && ls | tr '\n' ' '); }

# Nord with Black Moon, applied under 4.5's names.
setup nord
use_background 0-black-moon.jpg
run_step
assert_eq "Black Moon in use: exits 0" "0" "$STATUS"
assert_eq "Black Moon in use: prints nothing" "" "$OUTPUT"
assert_eq "Black Moon in use: copies now have the package's names" \
  "0-city-view.webp 1-black-moon.jpg 2-night-hawks.webp " "$(copies)"
assert_eq "Black Moon in use: copies are the package's files" "moon city" \
  "$(cat "$COPIES/1-black-moon.jpg") $(cat "$COPIES/0-city-view.webp")"
assert_contains "Black Moon in use: background set to its new copy" "$(cat "$MOCK_CALLS")" \
  "bg-set $COPIES/1-black-moon.jpg"
assert_eq "Black Moon in use: the link points at it" "$COPIES/1-black-moon.jpg" "$(readlink "$LINK")"
assert_eq "Black Moon in use: Cinnamon shows it" "'file://$COPIES/1-black-moon.jpg'" "$(cat "$URI")"
# Run again: nothing more to do.
: >"$MOCK_CALLS"
run_step
assert_eq "second run: nothing done" "" "$(cat "$MOCK_CALLS")"
assert_eq "second run: copies unchanged" "0-city-view.webp 1-black-moon.jpg 2-night-hawks.webp " "$(copies)"
mock_cleanup

# A background that kept its name: the renamed copies are renamed, the
# background in use isn't touched.
setup nord
use_background 2-night-hawks.webp
run_step
assert_eq "unrenamed background in use: copies renamed" \
  "0-city-view.webp 1-black-moon.jpg 2-night-hawks.webp " "$(copies)"
assert_eq "unrenamed background in use: background left as it is" "" "$(cat "$MOCK_CALLS")"
assert_eq "unrenamed background in use: link unchanged" "$COPIES/2-night-hawks.webp" "$(readlink "$LINK")"
mock_cleanup

# No session: the link moves but picture-uri can't, so the old copy that
# Cinnamon still shows is kept.
setup nord
use_background 0-black-moon.jpg
MOCK_NO_SESSION=1 run_step
assert_eq "no session: exits 0" "0" "$STATUS"
assert_eq "no session: the old copy is kept" "yes" "$([[ -f "$COPIES/0-black-moon.jpg" ]] && echo yes || echo no)"
assert_eq "no session: the new copy is there too" "yes" "$([[ -f "$COPIES/1-black-moon.jpg" ]] && echo yes || echo no)"
mock_cleanup

# Cinnamon 6.8, which keeps the background in picture-uri-list and leaves
# picture-uri empty.
setup nord
use_background_68 0-black-moon.jpg
run_step
assert_eq "Cinnamon 6.8: exits 0" "0" "$STATUS"
assert_eq "Cinnamon 6.8: copies now have the package's names" \
  "0-city-view.webp 1-black-moon.jpg 2-night-hawks.webp " "$(copies)"
assert_contains "Cinnamon 6.8: Cinnamon shows the new copy" "$(cat "$URI_LIST")" "'file://$COPIES/1-black-moon.jpg'"
mock_cleanup

# Set, but Cinnamon isn't running to move it to the list, which still has
# the old copy: that one stays until an update finds the list without it.
setup nord
use_background_68 0-black-moon.jpg
MOCK_NOT_MOVED=1 run_step
assert_eq "Cinnamon 6.8, list not updated yet: the old copy is kept" "yes" \
  "$([[ -f "$COPIES/0-black-moon.jpg" ]] && echo yes || echo no)"
echo "[{'picture-uri': <'file://$COPIES/1-black-moon.jpg'>}]" >"$URI_LIST"
run_step
assert_eq "Cinnamon 6.8, list updated since: the old copy goes" \
  "0-city-view.webp 1-black-moon.jpg 2-night-hawks.webp " "$(copies)"
mock_cleanup

# A second monitor showing one of the renamed backgrounds, which isn't the
# one the link points at.
setup nord
use_background_68 2-night-hawks.webp
echo "[{'index': <0>, 'picture-uri': <'file://$COPIES/2-night-hawks.webp'>}, {'index': <1>, 'picture-uri': <'file://$COPIES/1-city-view.webp'>}]" >"$URI_LIST"
run_step
assert_eq "Cinnamon 6.8, another monitor's background: its copy is kept" "yes" \
  "$([[ -f "$COPIES/1-city-view.webp" ]] && echo yes || echo no)"
assert_eq "Cinnamon 6.8, another monitor's background: unused old copies go" "no" \
  "$([[ -f "$COPIES/0-black-moon.jpg" ]] && echo yes || echo no)"
mock_cleanup

# Remembered backgrounds: paths to the copies, moved to the new name of a
# renamed one; others kept.
setup tokyo-night
use_background 2-quattro.webp
echo "$COPIES/0-black-moon.jpg" >"$MEMORIES/nord"
echo "$COPIES/1-winding-road.webp" >"$MEMORIES/tokyo-night"
echo "$COPIES/02-opinions-equally.webp" >"$MEMORIES/lumon"
echo "$H/.config/ohmydebn/backgrounds/nord/0-black-moon.jpg" >"$MEMORIES/ember"
run_step
assert_eq "renamed memory: moved to the new name" "$COPIES/1-black-moon.jpg" "$(cat "$MEMORIES/nord")"
assert_eq "existing memory: kept" "$COPIES/1-winding-road.webp" "$(cat "$MEMORIES/tokyo-night")"
assert_eq "memory of a theme not shipped: kept" "$COPIES/02-opinions-equally.webp" "$(cat "$MEMORIES/lumon")"
assert_eq "memory of the user's own background: kept" \
  "$H/.config/ohmydebn/backgrounds/nord/0-black-moon.jpg" "$(cat "$MEMORIES/ember")"
assert_eq "another current theme: its copies untouched" "1-winding-road.webp 2-quattro.webp " "$(copies)"
assert_eq "another current theme: background left as it is" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# A Nord of the user's own (~/.config/ohmydebn/themes/nord) isn't the
# package's: its copies and memory are left alone.
setup nord
mkdir -p "$H/.config/ohmydebn/themes/nord"
use_background 0-black-moon.jpg
echo "$COPIES/0-black-moon.jpg" >"$MEMORIES/nord"
run_step
assert_eq "user's own Nord: copies untouched" "0-black-moon.jpg 1-city-view.webp 2-night-hawks.webp " "$(copies)"
assert_eq "user's own Nord: memory untouched" "$COPIES/0-black-moon.jpg" "$(cat "$MEMORIES/nord")"
assert_eq "user's own Nord: background left as it is" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

# Two candidates for one name: ambiguous, so left alone.
setup nord
echo other >"$STOCK/nord/backgrounds/5-black-moon.webp"
use_background 0-black-moon.jpg
run_step
assert_eq "two candidates: background left as it is" "" "$(cat "$MOCK_CALLS")"
assert_eq "two candidates: its copy kept" "yes" "$([[ -f "$COPIES/0-black-moon.jpg" ]] && echo yes || echo no)"
mock_cleanup

# Nothing applied yet (a fresh install): nothing to do.
setup ""
rm -rf "$CUR/theme"
run_step
assert_eq "no theme yet: exits 0" "0" "$STATUS"
assert_eq "no theme yet: nothing done" "" "$(cat "$MOCK_CALLS")"
mock_cleanup

test_summary
