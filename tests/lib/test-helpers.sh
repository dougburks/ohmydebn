#!/bin/bash
#
# test-helpers.sh: Shared mocking + assertion helpers for ohmydebn's test
# suite. Source this from a test file. The mocking approach here (a scratch
# PATH directory full of fake dpkg/apt/sudo stubs, run the real script
# against it, assert on what got called) is the same technique used
# throughout development to verify fixes without touching the real system -
# these files just make that pattern reusable instead of ad hoc.
#
# Usage in a test file:
#   source "$(dirname "${BASH_SOURCE[0]}")/../lib/test-helpers.sh"
#   mock_init
#   mock_bin dpkg <<'EOF'
#   #!/bin/bash
#   exit 1
#   EOF
#   OUTPUT=$(PATH="$(mock_path)" bash /path/to/script-under-test 2>&1)
#   assert_contains "does the thing" "$OUTPUT" "expected substring"
#   mock_cleanup
#   test_summary

TESTS_RUN=0
TESTS_FAILED=0

# Create a fresh scratch dir with an empty bin/ for stubs and a call log.
# Exports MOCK_DIR/MOCK_BIN/MOCK_CALLS so stub scripts (run as subprocesses)
# can see them too.
mock_init() {
  MOCK_DIR=$(mktemp -d)
  MOCK_BIN="$MOCK_DIR/bin"
  MOCK_CALLS="$MOCK_DIR/calls.log"
  mkdir -p "$MOCK_BIN"
  : >"$MOCK_CALLS"
  export MOCK_DIR MOCK_BIN MOCK_CALLS
  # Stubs run as their own bash process (not sourced), so without this,
  # `mock_log` called from inside a stub is just a missing command - export
  # -f is what makes the "call mock_log from inside a stub" usage below
  # actually work there instead of silently doing nothing.
  export -f mock_log
  stub_pkg_installed
}

mock_cleanup() {
  [[ -n "${MOCK_DIR:-}" ]] && rm -rf "$MOCK_DIR"
}

# mock_bin <command-name>: writes stdin (a full script, shebang included)
# to $MOCK_BIN/<command-name> and makes it executable. Use `mock_log "$*"`
# inside the stub body to record invocations to $MOCK_CALLS.
mock_bin() {
  local name="$1"
  cat >"$MOCK_BIN/$name"
  chmod +x "$MOCK_BIN/$name"
}

# Stand-in for ohmydebn-pkg-installed, which most scripts ask whether a
# package is there: it passes the question to the test's own dpkg stub
# (`dpkg -s <package>`), so a test says what's installed in one place. The
# real one's rules have their own test (test-pkg-installed.sh). mock_init
# puts it in the mock bin; a test whose scripts look elsewhere names that
# directory.
# Usage: stub_pkg_installed [dir]
# shellcheck disable=SC2120 # the tests that source this pass one
stub_pkg_installed() {
  local dir="${1:-$MOCK_BIN}"
  mkdir -p "$dir"
  printf '#!/bin/bash\ndpkg -s "$1" >/dev/null 2>&1\n' >"$dir/ohmydebn-pkg-installed"
  chmod +x "$dir/ohmydebn-pkg-installed"
}

# Prints the path of a copy of a script that asks the stand-in above, for a
# test that otherwise runs the script as it is.
# Usage: with_pkg_stub <script>
with_pkg_stub() {
  local copy
  copy="$MOCK_DIR/with-pkg-stub-$(basename "$1")"
  sed "s#/usr/share/ohmydebn/bin/ohmydebn-pkg-installed#$MOCK_BIN/ohmydebn-pkg-installed#g" "$1" >"$copy"
  chmod +x "$copy"
  echo "$copy"
}

# Stand-ins for the checks installers run before anything else
# (ohmydebn-require-systemd, ohmydebn-pkg-available), into the directory
# the script under test calls them from (default: the mock bin). Each
# passes: a test of something else shouldn't depend on this machine's
# init system or apt lists. The checks have their own tests.
# Usage: stub_install_checks [dir]
stub_install_checks() {
  local dir="${1:-$MOCK_BIN}" name
  for name in ohmydebn-require-systemd ohmydebn-pkg-available; do
    printf '#!/bin/bash\nexit 0\n' >"$dir/$name"
    chmod +x "$dir/$name"
  done
}

# Call from inside a stub script to record its invocation.
mock_log() {
  echo "$*" >>"$MOCK_CALLS"
}

# Returns a PATH string with the mock bin directory first.
mock_path() {
  echo "$MOCK_BIN:$PATH"
}

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [[ "$expected" == "$actual" ]]; then
    echo "  ok - $desc"
  else
    echo "  FAIL - $desc"
    echo "    expected: $expected"
    echo "    actual:   $actual"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_contains() {
  local desc="$1" haystack="$2" needle="$3"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [[ "$haystack" == *"$needle"* ]]; then
    echo "  ok - $desc"
  else
    echo "  FAIL - $desc"
    echo "    expected to contain: $needle"
    echo "    actual: $haystack"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_not_contains() {
  local desc="$1" haystack="$2" needle="$3"
  TESTS_RUN=$((TESTS_RUN + 1))
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "  ok - $desc"
  else
    echo "  FAIL - $desc"
    echo "    expected NOT to contain: $needle"
    echo "    actual: $haystack"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

# Prints a summary and returns non-zero if any assertion failed - use as
# the last line of a test file so its own exit code reflects the result.
test_summary() {
  echo
  echo "$((TESTS_RUN - TESTS_FAILED))/$TESTS_RUN passed"
  [[ $TESTS_FAILED -eq 0 ]]
}
