#!/bin/bash
#
# Unit tests for install/config/zsh.sh, focused on the newest state-gated
# blocks: PI_ALIAS_STATE, CODEX_ALIAS_STATE, GROK_ALIAS_STATE, CRUSH_ALIAS_STATE, OMP_ALIAS_STATE, HERDR_ALIAS_STATE and AI_CLI_ALIAS_STATE (append the `pi`, `codex`, `grok`, `omp`, `herdr` and `a`
# aliases, same shape as the pre-existing GRC_STATE/COLOR_MAN_STATE blocks -
# deliberately NOT baked into config/.zshrc itself, so they don't double up
# on a fresh install where ZSHRC_STATE also copies the template) and
# OPENCODE_CLI_ALIAS_STATE (a one-time sed migration of the pre-existing
# `c` alias on installs provisioned before ohmydebn-opencode-cli existed)
# and PROMPT_SPEED_STATE (the faster-prompt settings, appended after
# `starship init`).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/install/config/zsh.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/config/zsh.sh ==="

setup_mocks() {
  mock_bin dpkg <<'EOF'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "zsh" ]] && exit 0
exit 1
EOF
  mock_bin ohmydebn-headline <<'EOF'
#!/bin/bash
echo "ohmydebn-headline $*" >>"$MOCK_CALLS"
EOF
  sed -e "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" \
    -e "s#/usr/share/ohmydebn/config/.zshrc#$REPO_ROOT/config/.zshrc#g" \
    "$SCRIPT" >"$MOCK_DIR/zsh-patched.sh"
}

# Scenario 1: brand-new install (no ~/.zshrc, no state dir at all) - the
# template copy (ZSHRC_STATE) and the pi-alias append (PI_ALIAS_STATE) both
# fire in the same run. The `pi` alias must end up in ~/.zshrc exactly once,
# not twice, since it's deliberately absent from config/.zshrc itself.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/zsh-patched.sh" >/dev/null 2>&1
ZSHRC_CONTENT=$(cat "$SCRATCH_HOME/.zshrc")
PI_COUNT=$(grep -Fc "alias pi='$MOCK_BIN/ohmydebn-pi-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: pi alias appears exactly once" "1" "$PI_COUNT"
assert_contains "fresh install: c alias already correct from template" "$ZSHRC_CONTENT" \
  "alias c='/usr/share/ohmydebn/bin/ohmydebn-opencode-cli'"
assert_eq "fresh install: pi-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/pi-alias" ] && echo yes || echo no)"
CODEX_COUNT=$(grep -Fc "alias codex='$MOCK_BIN/ohmydebn-codex-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: codex alias appears exactly once" "1" "$CODEX_COUNT"
assert_eq "fresh install: codex-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/codex-alias" ] && echo yes || echo no)"
GROK_COUNT=$(grep -Fc "alias grok='$MOCK_BIN/ohmydebn-grok-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: grok alias appears exactly once" "1" "$GROK_COUNT"
assert_eq "fresh install: grok-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/grok-alias" ] && echo yes || echo no)"
CRUSH_COUNT=$(grep -Fc "alias crush='$MOCK_BIN/ohmydebn-crush-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: crush alias appears exactly once" "1" "$CRUSH_COUNT"
assert_eq "fresh install: crush-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/crush-alias" ] && echo yes || echo no)"
OMP_COUNT=$(grep -Fc "alias omp='$MOCK_BIN/ohmydebn-omp-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: omp alias appears exactly once" "1" "$OMP_COUNT"
HERDR_COUNT=$(grep -Fc "alias herdr='$MOCK_BIN/ohmydebn-herdr-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: herdr alias appears exactly once" "1" "$HERDR_COUNT"
assert_eq "fresh install: herdr-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/herdr-alias" ] && echo yes || echo no)"
assert_eq "fresh install: opencode-cli-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/opencode-cli-alias" ] && echo yes || echo no)"
AI_CLI_COUNT=$(grep -Fc "alias a='$MOCK_BIN/ohmydebn-ai-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: a alias appears exactly once" "1" "$AI_CLI_COUNT"
assert_eq "fresh install: ai-cli-alias state marker written" "yes" \
  "$([ -f "$SCRATCH_HOME/.local/state/ohmydebn-config/ai-cli-alias" ] && echo yes || echo no)"
# The prompt-speed block comes after `starship init`, which sets the RPROMPT
# it clears.
assert_eq "fresh install: prompt-speed block appears exactly once" "1" \
  "$(grep -c '^ZSH_AUTOSUGGEST_MANUAL_REBIND=1$' "$SCRATCH_HOME/.zshrc")"
assert_eq "fresh install: prompt-speed block comes after starship init" "yes" \
  "$([ "$(grep -n 'starship init zsh' "$SCRATCH_HOME/.zshrc" | cut -d: -f1)" -lt \
    "$(grep -n '^ZSH_AUTOSUGGEST_MANUAL_REBIND=1$' "$SCRATCH_HOME/.zshrc" | cut -d: -f1)" ] && echo yes || echo no)"
assert_eq "fresh install: prompt-speed block is valid zsh" "yes" \
  "$(zsh -n "$SCRATCH_HOME/.zshrc" 2>/dev/null && echo yes || echo no)"
# Regression: config/.zshrc's `c` alias already contains the literal string
# "/usr/share/ohmydebn/bin" (via the ohmydebn-opencode-cli path), which used
# to false-positive the PATH-update guard and skip appending the actual
# `export PATH=...` block on every fresh install.
PATH_EXPORT_COUNT=$(grep -Fc "export PATH=\"$MOCK_BIN:\$PATH\"" "$SCRATCH_HOME/.zshrc")
assert_eq "fresh install: PATH export block appears exactly once" "1" "$PATH_EXPORT_COUNT"
assert_eq "fresh install: .xsessionrc is POSIX-sh syntax" "yes" \
  "$(sh -n "$SCRATCH_HOME/.xsessionrc" >/dev/null 2>&1 && echo yes || echo no)"
assert_not_contains "fresh install: .xsessionrc avoids Bash-only [[" "$(cat "$SCRATCH_HOME/.xsessionrc")" "[["
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 2: a pre-existing install from before this feature - ZSHRC_STATE
# already fired long ago (marker present, real ~/.zshrc already exists with
# the old opencode-cli alias and no pi alias at all). The migration should
# rewrite the old c alias in place, append pi once, and must NOT re-run the
# template copy (no "Configuring Zsh" headline).
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state/ohmydebn-config"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/zshrc-20260116"
cat >"$SCRATCH_HOME/.zshrc" <<'EOF'
# Aliases
alias c='/usr/bin/opencode-cli'
alias ls='/usr/bin/eza -lh --group-directories-first --icons=auto'
EOF
HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/zsh-patched.sh" >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
ZSHRC_CONTENT=$(cat "$SCRATCH_HOME/.zshrc")
assert_not_contains "pre-existing install: template copy not re-run" "$CALLS" "Configuring Zsh"
assert_contains "pre-existing install: c alias migrated to wrapper" "$ZSHRC_CONTENT" \
  "alias c='$MOCK_BIN/ohmydebn-opencode-cli'"
assert_not_contains "pre-existing install: old c alias value gone" "$ZSHRC_CONTENT" \
  "alias c='/usr/bin/opencode-cli'"
PI_COUNT=$(grep -Fc "alias pi='$MOCK_BIN/ohmydebn-pi-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: pi alias appended exactly once" "1" "$PI_COUNT"
CODEX_COUNT=$(grep -Fc "alias codex='$MOCK_BIN/ohmydebn-codex-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: codex alias appended exactly once" "1" "$CODEX_COUNT"
GROK_COUNT=$(grep -Fc "alias grok='$MOCK_BIN/ohmydebn-grok-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: grok alias appended exactly once" "1" "$GROK_COUNT"
CRUSH_COUNT=$(grep -Fc "alias crush='$MOCK_BIN/ohmydebn-crush-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: crush alias appended exactly once" "1" "$CRUSH_COUNT"
OMP_COUNT=$(grep -Fc "alias omp='$MOCK_BIN/ohmydebn-omp-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: omp alias appended exactly once" "1" "$OMP_COUNT"
HERDR_COUNT=$(grep -Fc "alias herdr='$MOCK_BIN/ohmydebn-herdr-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: herdr alias appended exactly once" "1" "$HERDR_COUNT"
AI_CLI_COUNT=$(grep -Fc "alias a='$MOCK_BIN/ohmydebn-ai-cli'" "$SCRATCH_HOME/.zshrc")
assert_eq "pre-existing install: a alias appended exactly once" "1" "$AI_CLI_COUNT"
assert_eq "pre-existing install: prompt-speed block appended exactly once" "1" \
  "$(grep -c '^ZSH_AUTOSUGGEST_MANUAL_REBIND=1$' "$SCRATCH_HOME/.zshrc")"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 2b: a pre-existing ~/.xsessionrc from an older OhMyDebn install
# contains a Bash-only [[ ... ]] PATH block. zsh.sh must migrate it to a
# POSIX-sh block so /etc/X11/Xsession can source it successfully under XRDP.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state/ohmydebn-config"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/zshrc-20260116"
cat >"$SCRATCH_HOME/.zshrc" <<'EOF'
# Aliases
EOF
cat >"$SCRATCH_HOME/.xsessionrc" <<EOF
# Update PATH to include OhMyDebn binaries
if ! [[ "\$PATH" =~ "$MOCK_BIN:" ]]; then
  export PATH="$MOCK_BIN:\$PATH"
fi
EOF
HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/zsh-patched.sh" >/dev/null 2>&1
XSESSIONRC_CONTENT=$(cat "$SCRATCH_HOME/.xsessionrc")
assert_not_contains "old xsessionrc migration: Bash-only [[ removed" "$XSESSIONRC_CONTENT" "[["
assert_contains "old xsessionrc migration: POSIX case guard added" "$XSESSIONRC_CONTENT" 'case ":$PATH:" in'
assert_eq "old xsessionrc migration: migrated file is POSIX-sh syntax" "yes" \
  "$(sh -n "$SCRATCH_HOME/.xsessionrc" >/dev/null 2>&1 && echo yes || echo no)"
assert_eq "old xsessionrc migration: converted in place, not appended twice" "1" \
  "$(grep -c '# Update PATH to include OhMyDebn binaries' "$SCRATCH_HOME/.xsessionrc")"
# A second run finds nothing to convert and nothing to append: the file is
# not rewritten (its mtime is the tell - a rewrite would touch it).
touch -d '2020-01-01' "$SCRATCH_HOME/.xsessionrc"
HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/zsh-patched.sh" >/dev/null 2>&1
assert_eq "old xsessionrc migration: already-migrated file left untouched on the next run" "2020-01-01" \
  "$(date -r "$SCRATCH_HOME/.xsessionrc" +%F)"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 3: idempotency - running again on an already-migrated ~/.zshrc
# must not append or rewrite anything a second time.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state/ohmydebn-config"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/zshrc-20260116"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/pi-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/codex-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/grok-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/crush-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/omp-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/opencode-cli-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/ai-cli-alias"
touch "$SCRATCH_HOME/.local/state/ohmydebn-config/prompt-speed-20261018"
cat >"$SCRATCH_HOME/.zshrc" <<'EOF'
# Aliases
alias c='/usr/share/ohmydebn/bin/ohmydebn-opencode-cli'
alias pi='/usr/share/ohmydebn/bin/ohmydebn-pi-cli'
alias codex='/usr/share/ohmydebn/bin/ohmydebn-codex-cli'
alias grok='/usr/share/ohmydebn/bin/ohmydebn-grok-cli'
alias crush='/usr/share/ohmydebn/bin/ohmydebn-crush-cli'
alias omp='/usr/share/ohmydebn/bin/ohmydebn-omp-cli'
alias a='/usr/share/ohmydebn/bin/ohmydebn-ai-cli'
EOF
HOME="$SCRATCH_HOME" PATH="$(mock_path)" bash "$MOCK_DIR/zsh-patched.sh" >/dev/null 2>&1
PI_COUNT=$(grep -c "^alias pi='/usr/share/ohmydebn/bin/ohmydebn-pi-cli'\$" "$SCRATCH_HOME/.zshrc")
C_COUNT=$(grep -c "^alias c='/usr/share/ohmydebn/bin/ohmydebn-opencode-cli'\$" "$SCRATCH_HOME/.zshrc")
AI_CLI_COUNT=$(grep -c "^alias a='/usr/share/ohmydebn/bin/ohmydebn-ai-cli'\$" "$SCRATCH_HOME/.zshrc")
assert_eq "already migrated: pi alias still appears exactly once" "1" "$PI_COUNT"
CODEX_COUNT=$(grep -c "^alias codex='/usr/share/ohmydebn/bin/ohmydebn-codex-cli'\$" "$SCRATCH_HOME/.zshrc")
assert_eq "already migrated: codex alias still appears exactly once" "1" "$CODEX_COUNT"
GROK_COUNT=$(grep -c "^alias grok='/usr/share/ohmydebn/bin/ohmydebn-grok-cli'\$" "$SCRATCH_HOME/.zshrc")
assert_eq "already migrated: grok alias still appears exactly once" "1" "$GROK_COUNT"
CRUSH_COUNT=$(grep -c "^alias crush='/usr/share/ohmydebn/bin/ohmydebn-crush-cli'\$" "$SCRATCH_HOME/.zshrc")
assert_eq "already migrated: crush alias still appears exactly once" "1" "$CRUSH_COUNT"
OMP_COUNT=$(grep -c "^alias omp='/usr/share/ohmydebn/bin/ohmydebn-omp-cli'\$" "$SCRATCH_HOME/.zshrc")
assert_eq "already migrated: omp alias still appears exactly once" "1" "$OMP_COUNT"
assert_eq "already migrated: c alias still appears exactly once" "1" "$C_COUNT"
assert_eq "already migrated: a alias still appears exactly once" "1" "$AI_CLI_COUNT"
assert_eq "already migrated: prompt-speed block not appended again" "0" \
  "$(grep -c '^ZSH_AUTOSUGGEST_MANUAL_REBIND=1$' "$SCRATCH_HOME/.zshrc")"
rm -rf "$SCRATCH_HOME"
mock_cleanup

test_summary
