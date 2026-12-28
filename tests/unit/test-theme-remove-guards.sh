#!/bin/bash
#
# Unit tests for bin/ohmydebn-theme-remove's guard against a theme name that
# escapes THEMES_DIR on its way into `rm -rf`. The name here comes straight
# from a CLI argument (not derived from a URL, so there's no git
# transport-helper class of bug to cover - see test-theme-install-guards.sh
# and test-theme-install-all-guards.sh for that), but a name like ".." or
# "../etc" would otherwise point THEME_PATH at an ancestor of THEMES_DIR.
# Also covers switching to another theme when the one in use is removed.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/ohmydebn-theme-remove"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-theme-remove ==="

setup_mocks() {
  mock_bin rm <<'EOF'
#!/bin/bash
echo "rm $*" >>"$MOCK_CALLS"
exit 0
EOF
}

remove_theme() {
  : >"$MOCK_CALLS"
  HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$SCRIPT" "$1" >/dev/null 2>&1
}

fresh_scratch_home() {
  [[ -n "${SCRATCH_HOME:-}" ]] && rm -rf "$SCRATCH_HOME"
  SCRATCH_HOME=$(mktemp -d)
  mkdir -p "$SCRATCH_HOME/.config/ohmydebn/themes"
}

mock_init
setup_mocks

# --- A name that could escape THEMES_DIR must never reach rm ---
for name in ".." "." ".git" "../etc" "a/b" "/etc/passwd" ""; do
  fresh_scratch_home
  if remove_theme "$name"; then
    assert_eq "refuses escaping name '$name'" "rejected" "accepted"
  else
    assert_eq "refuses escaping name '$name'" "rejected" "rejected"
  fi
  assert_eq "'$name' never reaches rm" "" "$(cat "$MOCK_CALLS")"
done

# --- A well-formed name for a theme that isn't installed is refused before rm ---
fresh_scratch_home
if remove_theme "not-installed"; then
  assert_eq "refuses a theme that was never installed" "rejected" "accepted"
else
  assert_eq "refuses a theme that was never installed" "rejected" "rejected"
fi
assert_eq "missing theme never reaches rm" "" "$(cat "$MOCK_CALLS")"

# --- The ordinary case still works ---
fresh_scratch_home
mkdir -p "$SCRATCH_HOME/.config/ohmydebn/themes/cool"
remove_theme "cool"
assert_contains "removes an installed theme" "$(cat "$MOCK_CALLS")" "themes/cool"

# --- Removing the theme in use switches to another one ---
# A copy of the script with the shipped themes and ohmydebn-theme-set pointed
# at the scratch home and the mocks, and a real rm, to check the order.
SHIPPED=$(mktemp -d)
PATCHED=$(mktemp)
sed -e "s|/usr/share/ohmydebn/bin|$MOCK_BIN|g" -e "s|/usr/share/ohmydebn-themes|$SHIPPED|g" "$SCRIPT" >"$PATCHED"
command rm -f "$MOCK_BIN/rm"
mock_bin ohmydebn-theme-set <<'EOF'
#!/bin/bash
echo "theme-set $*" >>"$MOCK_CALLS"
[[ -d "$HOME/.config/ohmydebn/themes/cool" ]] && echo "cool still there" >>"$MOCK_CALLS"
exit "${THEME_SET_STATUS:-0}"
EOF

# remove_in_use <current theme>: removes "cool" while that theme is in use
remove_in_use() {
  fresh_scratch_home
  mkdir -p "$SCRATCH_HOME/.config/ohmydebn/themes/cool" "$SCRATCH_HOME/.config/ohmydebn/current"
  [[ -n "$1" ]] && echo "$1" >"$SCRATCH_HOME/.config/ohmydebn/current/theme.name"
  : >"$MOCK_CALLS"
  HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$PATCHED" cool </dev/null >/dev/null 2>&1
}

remove_in_use cool
assert_eq "removing the theme in use succeeds" "0" "$?"
assert_eq "it switches to the default theme, after the removal" "theme-set --no-intro ohmydebn" "$(cat "$MOCK_CALLS")"

remove_in_use nord
assert_eq "removing another theme switches nothing" "" "$(cat "$MOCK_CALLS")"

remove_in_use ""
assert_eq "removing a theme with none set succeeds" "0" "$?"
assert_eq "and switches nothing" "" "$(cat "$MOCK_CALLS")"

mkdir -p "$SHIPPED/cool/backgrounds"
remove_in_use cool
assert_eq "a leftover shipped folder without colors isn't switched to" "theme-set --no-intro ohmydebn" "$(cat "$MOCK_CALLS")"

touch "$SHIPPED/cool/colors.toml"
remove_in_use cool
assert_eq "a user's version of a shipped theme gives way to the shipped one" "theme-set --no-intro cool" "$(cat "$MOCK_CALLS")"

THEME_SET_STATUS=1 remove_in_use cool
assert_eq "a failed switch is reported" "1" "$?"

rm -rf "$SHIPPED" "$PATCHED" "$SCRATCH_HOME"
mock_cleanup
test_summary
