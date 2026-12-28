#!/bin/bash
#
# Unit tests for install/config/git.sh: a first install adds four git
# aliases, keeps any the user already has under those names, and an update
# adds nothing.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/config/git.sh ==="

setup() {
  mock_init
  mock_bin ohmydebn-headline <<'EOF'
#!/bin/bash
mock_log "ohmydebn-headline $*"
EOF
  H="$MOCK_DIR/home"
  mkdir -p "$H/.local/state"
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$REPO_ROOT/install/config/git.sh" >"$MOCK_DIR/git.sh"
}

# Real git, on the scratch home's ~/.gitconfig only.
in_home() { env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL HOME="$H" PATH="$(mock_path)" "$@" </dev/null; }
aliases() { in_home git config --global --get-regexp '^alias\.' | sort | tr '\n' ';'; }

setup
in_home bash -e "$MOCK_DIR/git.sh"
assert_eq "first install: exits 0" "0" "$?"
assert_eq "first install: all four added" \
  "alias.br branch;alias.ci commit;alias.co checkout;alias.st status;" "$(aliases)"
mock_cleanup

setup
in_home git config --global alias.st "status -sb"
in_home bash -e "$MOCK_DIR/git.sh"
assert_eq "user's own st: kept, the rest added" \
  "alias.br branch;alias.ci commit;alias.co checkout;alias.st status -sb;" "$(aliases)"
mock_cleanup

setup
touch "$H/.local/state/ohmydebn"
in_home bash -e "$MOCK_DIR/git.sh"
assert_eq "update: nothing added" "" "$(aliases)"
mock_cleanup

test_summary
