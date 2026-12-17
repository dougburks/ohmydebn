#!/bin/bash
#
# Unit tests for bin/ohmydebn-menu's menu() when a search result comes from
# outside the list that asked. A list built at runtime (pick_default_agent,
# pick_default_browser, the AI button's...) isn't in the menu tree, so its
# search covers the whole tree. A pick from there, like "Apps > Browsers >
# Firefox" found from Setup > Defaults > Agent, used to be handed to the
# list itself, whose fallback sent the rest of the path down whichever
# menus came next: the default browser changed instead of Firefox opening.
# It must be walked from the top menu instead, exactly as a search there
# would walk it. A menu in the tree (show_*_menu) keeps walking its own
# descendants as before. menu() is taken from the script with the picker
# and the menus stubbed, so nothing here opens a window.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-menu: search results from outside a runtime-built list ==="

mock_init
sed -n '/^menu() {/,/^}/p' "$REPO_ROOT/bin/ohmydebn-menu" >"$MOCK_DIR/menu.sh"

# run_caller <caller function> <picker result>: prints the calls made.
run_caller() {
  (
    MENU_JUMP_QUEUE_FILE="$MOCK_DIR/queue"
    : >"$MENU_JUMP_QUEUE_FILE"
    # Read by the sourced menu(), which shellcheck can't follow.
    # shellcheck disable=SC2034
    MENU_BREADCRUMBS_LOADED=1
    # shellcheck disable=SC2034
    declare -A MENU_BREADCRUMB_OF=([show_apps_menu]="Apps")
    PICK="$2"
    # shellcheck disable=SC1091
    source "$MOCK_DIR/menu.sh"
    # shellcheck disable=SC2034
    get_picker_result() { MENU_PICKER_RESULT="$PICK"; PICK=""; }
    # The top menu, as the real one starts: one menu() call, then whatever
    # its pick leads to (here, just recorded along with the queue left).
    show_main_menu() {
      menu "Go" "items"
      echo "main menu got: $MENU_RESULT"
      echo "queue left: $(tr '\n' ' ' <"$MENU_JUMP_QUEUE_FILE")"
    }
    pick_default_agent() {
      menu "Agent" "items"
      echo "agent list got: $MENU_RESULT"
    }
    show_apps_menu() {
      menu "Apps" "items"
      echo "apps menu got: $MENU_RESULT"
      echo "queue left: $(tr '\n' ' ' <"$MENU_JUMP_QUEUE_FILE")"
    }
    "$1"
  )
}

OUT=$(run_caller pick_default_agent "Apps > Browsers > Firefox")
assert_contains "runtime list, pick from elsewhere: walked from the top menu" "$OUT" "main menu got: Apps"
assert_contains "runtime list, pick from elsewhere: the rest of the path queued for the next menus" "$OUT" "queue left: Browsers Firefox"
assert_not_contains "runtime list, pick from elsewhere: never handed to the list itself" "$OUT" "agent list got"

OUT=$(run_caller pick_default_agent "OpenCode")
assert_eq "runtime list, its own item: returned to the list" "agent list got: OpenCode" "$OUT"

OUT=$(run_caller show_apps_menu "Apps > Browsers > Firefox")
assert_contains "menu in the tree, its own descendant: walked from there" "$OUT" "apps menu got: Browsers"
assert_contains "menu in the tree: the rest queued" "$OUT" "queue left: Firefox"

mock_cleanup
test_summary
