#!/bin/bash
#
# Unit tests for bin/ohmydebn-ai-cli (the `a` shell alias's target).
# Mirrors tests/unit/test-ohmydebn-ai.sh's mocking approach for the
# default-lookup/fallback logic, plus coverage specific to ai-cli: the
# seven CLI-native tools (opencode/claude-code/codex/grok/crush/omp/pi) launch with no args,
# while the two GUI apps (chatgpt/vscode) are launched
# with $PWD so they open on the caller's current directory instead of
# running inside the terminal itself.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
AI_CLI_SCRIPT="$REPO_ROOT/bin/ohmydebn-ai-cli"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-ai-cli ==="

setup_mocks() {
  for cmd in ohmydebn-opencode-cli ohmydebn-claude-code-cli ohmydebn-codex-cli ohmydebn-grok-cli ohmydebn-crush-cli ohmydebn-omp-cli ohmydebn-pi-cli ohmydebn-herdr-cli ohmydebn-chatgpt ohmydebn-t3code ohmydebn-herdr-app ohmydebn-claude-desktop ohmydebn-opencode-desktop ohmydebn-code; do
    mock_bin "$cmd" <<EOF
#!/bin/bash
echo "$cmd \$*" >>"\$MOCK_CALLS"
EOF
  done
  # MOCK_OPENCODE_INSTALLED=1: dpkg reports OpenCode installed.
  mock_bin dpkg <<'EOF'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "ohmydebn-opencode-cli" && "${MOCK_OPENCODE_INSTALLED:-0}" == 1 ]]
EOF
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$AI_CLI_SCRIPT" >"$MOCK_DIR/ohmydebn-ai-cli-patched"
  chmod +x "$MOCK_DIR/ohmydebn-ai-cli-patched"
}

run_ai_cli() {
  : >"$MOCK_CALLS"
  HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/ohmydebn-ai-cli-patched" >"$MOCK_DIR/out" 2>&1
}

fresh_scratch_home() {
  [[ -n "${SCRATCH_HOME:-}" ]] && rm -rf "$SCRATCH_HOME"
  SCRATCH_HOME=$(mktemp -d)
}

mock_init
setup_mocks

# --- No default-ai file, OpenCode installed: falls back to it, no args ---
fresh_scratch_home
MOCK_OPENCODE_INSTALLED=1 run_ai_cli
assert_contains "no config file, OpenCode installed: launches opencode-cli" "$(cat "$MOCK_CALLS")" "ohmydebn-opencode-cli"

# --- No default-ai file, OpenCode not installed: says how to choose, as
# Super + A offers the list, rather than starting OpenCode's installer ---
fresh_scratch_home
run_ai_cli
STATUS=$?
assert_eq "nothing chosen, nothing installed: runs no assistant or installer" "" "$(cat "$MOCK_CALLS")"
assert_contains "nothing chosen, nothing installed: says how to choose" "$(cat "$MOCK_DIR/out")" "You haven't chosen a default AI assistant yet"
assert_eq "nothing chosen, nothing installed: exits 1" "1" "$STATUS"

# --- CLI-native tools launch their -cli companion with no extra args ---
declare -A CLI_EXPECTED=(
  [opencode]="ohmydebn-opencode-cli"
  [claude-code]="ohmydebn-claude-code-cli"
  [codex]="ohmydebn-codex-cli"
  [grok]="ohmydebn-grok-cli"
  [crush]="ohmydebn-crush-cli"
  [omp]="ohmydebn-omp-cli"
  [pi]="ohmydebn-pi-cli"
  [herdr]="ohmydebn-herdr-cli"
  # T3 Code, Herdr, Claude Desktop and OpenCode Desktop are GUIs, but they have no
  # "open this directory" argument.
  [t3code]="ohmydebn-t3code"
  [herdr-app]="ohmydebn-herdr-app"
  [claude-desktop]="ohmydebn-claude-desktop"
  [opencode-desktop]="ohmydebn-opencode-desktop"
)
for stored in "${!CLI_EXPECTED[@]}"; do
  fresh_scratch_home
  mkdir -p "$SCRATCH_HOME/.config/ohmydebn/current"
  echo "$stored" >"$SCRATCH_HOME/.config/ohmydebn/current/default-ai"
  run_ai_cli
  CALLS=$(cat "$MOCK_CALLS")
  assert_eq "stored '$stored' launches ${CLI_EXPECTED[$stored]} with no args" "${CLI_EXPECTED[$stored]} " "$CALLS"
done

# --- GUI editors launch on $PWD instead of running in the terminal ---
declare -A GUI_EXPECTED=(
  [chatgpt]="ohmydebn-chatgpt"
  [vscode]="ohmydebn-code"
)
for stored in "${!GUI_EXPECTED[@]}"; do
  fresh_scratch_home
  mkdir -p "$SCRATCH_HOME/.config/ohmydebn/current"
  echo "$stored" >"$SCRATCH_HOME/.config/ohmydebn/current/default-ai"
  run_ai_cli
  assert_eq "stored '$stored' opens ${GUI_EXPECTED[$stored]} on \$PWD" "${GUI_EXPECTED[$stored]} $PWD" "$(cat "$MOCK_CALLS")"
done

# --- A corrupted/unknown stored value falls back to opencode-cli rather than erroring ---
fresh_scratch_home
mkdir -p "$SCRATCH_HOME/.config/ohmydebn/current"
echo "some-garbage-value" >"$SCRATCH_HOME/.config/ohmydebn/current/default-ai"
MOCK_OPENCODE_INSTALLED=1 run_ai_cli
assert_contains "unknown stored value, OpenCode installed: falls back to opencode-cli" "$(cat "$MOCK_CALLS")" "ohmydebn-opencode-cli"
run_ai_cli
assert_eq "unknown stored value, OpenCode not installed: no installer" "" "$(cat "$MOCK_CALLS")"

rm -rf "$SCRATCH_HOME"
mock_cleanup

echo
echo "--- GUI wrapper scripts forward args (needed for ai-cli's \$PWD passthrough) ---"
# Each of these calls its real editor by an absolute /usr/... path rather
# than looking it up on PATH, so (unlike the ohmydebn-* scripts above) a
# plain PATH mock won't intercept it - the script itself has to be
# sed-patched to point at the mock instead, same trick ai-cli's own test
# above uses for /usr/share/ohmydebn/bin.

check_forwards_arg() {
  local script="$1" real_bin_path="$2" mock_name="$3"
  mock_init
  mock_bin dpkg <<'EOF'
#!/bin/bash
exit 0
EOF
  mock_bin "$mock_name" <<EOF
#!/bin/bash
echo "$mock_name \$*" >>"\$MOCK_CALLS"
EOF
  sed "s#$real_bin_path#$MOCK_BIN/$mock_name#g; s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$script" >"$MOCK_DIR/patched"
  chmod +x "$MOCK_DIR/patched"
  : >"$MOCK_CALLS"
  PATH="$(mock_path)" bash "$MOCK_DIR/patched" /some/dir >/dev/null 2>&1
  assert_eq "$(basename "$script") forwards its arg to $real_bin_path" "$mock_name /some/dir" "$(cat "$MOCK_CALLS")"
  mock_cleanup
}

check_forwards_arg "$REPO_ROOT/bin/ohmydebn-chatgpt" "/usr/bin/chatgpt" chatgpt
check_forwards_arg "$REPO_ROOT/bin/ohmydebn-code" "/usr/bin/code" code

test_summary
