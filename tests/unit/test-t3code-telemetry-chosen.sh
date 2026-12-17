#!/bin/bash
#
# Unit tests for bin/ohmydebn-t3code-telemetry-chosen, which tells T3 Code's
# launcher whether the user chose T3 Code's telemetry setting themselves
# (exit 0) or OhMyDebn should turn it off (exit 1). T3 Code reads
# T3CODE_TELEMETRY_ENABLED from the user's login shell (`$SHELL -ilc`), but
# only when it isn't already set, so a setting in that shell's startup files
# counts, and one in another shell's doesn't. Runs on a scratch home with
# getent mocked, so nothing here reads the real account.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-t3code-telemetry-chosen ==="

setup() {
  mock_init
  SCRATCH_HOME=$(mktemp -d)
  mock_bin getent <<'EOF2'
#!/bin/bash
echo "user:x:1000:1000::/home/user:${MOCK_LOGIN_SHELL:-/bin/bash}"
EOF2
}

teardown() {
  rm -rf "$SCRATCH_HOME"
  mock_cleanup
}

# chosen <shell or ""> : prints the helper's exit status
chosen() {
  env -u T3CODE_TELEMETRY_ENABLED -u ZDOTDIR HOME="$SCRATCH_HOME" SHELL="$1" PATH="$(mock_path)" \
    bash "$REPO_ROOT/bin/ohmydebn-t3code-telemetry-chosen" </dev/null >/dev/null 2>&1
  echo $?
}

setup
assert_eq "nothing set anywhere: turn it off" "1" "$(chosen /usr/bin/zsh)"
assert_eq "set in the environment: the user's choice" "0" \
  "$(T3CODE_TELEMETRY_ENABLED=true HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$REPO_ROOT/bin/ohmydebn-t3code-telemetry-chosen" </dev/null >/dev/null 2>&1; echo $?)"
teardown

setup
echo 'export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/.zshrc"
assert_eq "zsh, set in .zshrc: the user's choice" "0" "$(chosen /usr/bin/zsh)"
assert_eq "bash, which doesn't read .zshrc: turn it off" "1" "$(chosen /bin/bash)"
teardown

setup
echo 'export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/.zprofile"
assert_eq "zsh, set in .zprofile: the user's choice" "0" "$(chosen /bin/zsh)"
teardown

setup
mkdir -p "$SCRATCH_HOME/zdot"
echo 'export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/zdot/.zshrc"
assert_eq "zsh with ZDOTDIR: reads the files there" "0" \
  "$(ZDOTDIR="$SCRATCH_HOME/zdot" HOME="$SCRATCH_HOME" SHELL=/usr/bin/zsh PATH="$(mock_path)" bash "$REPO_ROOT/bin/ohmydebn-t3code-telemetry-chosen" </dev/null >/dev/null 2>&1; echo $?)"
teardown

setup
echo '# export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/.zshrc"
assert_eq "a commented-out line: turn it off" "1" "$(chosen /usr/bin/zsh)"
teardown

setup
echo 'export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/.profile"
assert_eq "bash, set in .profile: the user's choice" "0" "$(chosen /bin/bash)"
assert_eq "zsh, which doesn't read .profile: turn it off" "1" "$(chosen /usr/bin/zsh)"
assert_eq "another shell reads .profile: the user's choice" "0" "$(chosen /usr/bin/fish)"
teardown

setup
echo 'export T3CODE_TELEMETRY_ENABLED=true' >"$SCRATCH_HOME/.bashrc"
assert_eq "no SHELL: falls back to the account's login shell (bash here)" "0" "$(chosen "")"
assert_eq "no SHELL, account's shell is zsh: .bashrc doesn't count" "1" \
  "$(env -u T3CODE_TELEMETRY_ENABLED -u ZDOTDIR MOCK_LOGIN_SHELL=/usr/bin/zsh HOME="$SCRATCH_HOME" SHELL= PATH="$(mock_path)" bash "$REPO_ROOT/bin/ohmydebn-t3code-telemetry-chosen" </dev/null >/dev/null 2>&1; echo $?)"
teardown

test_summary
