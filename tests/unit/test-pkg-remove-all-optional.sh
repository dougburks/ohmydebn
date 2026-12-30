#!/bin/bash
#
# Unit tests for bin/ohmydebn-pkg-remove-all-optional. Mocks dpkg/dpkg-l/
# sudo so nothing here touches the real system.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/ohmydebn-pkg-remove-all-optional"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== ohmydebn-pkg-remove-all-optional ==="

# Scenario 1 (regression test): a glob pattern matching HUNDREDS of "un"
# lines with the "ii" match early in the output used to falsely report as
# not-installed, because `dpkg -l ... | grep -q '^ii'` raced pipefail's
# SIGPIPE handling when grep exited before dpkg finished writing. This is
# the exact bug that caused "libreoffice*" to silently never get purged
# while "firefox*" (far fewer matching lines) worked fine.
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
if [[ "$1" == "-l" && "$2" == "libreoffice*" ]]; then
  echo "ii  libreoffice-base-core  1.0  amd64  desc"
  for i in $(seq 1 500); do
    echo "un  libreoffice-grammarcheck-lang$i  <none>  <none>  desc"
  done
  exit 0
fi
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
echo "$*" >>"$MOCK_CALLS"
exit 0
EOF
PATH="$(mock_path)" bash "$(with_pkg_stub "$SCRIPT")" --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "large glob match: still detected and purged despite SIGPIPE risk" "$CALLS" "purge libreoffice*"
mock_cleanup

# Scenario 2: multiple installed packages get purged in a single batched call
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
if [[ "$1" == "-l" ]]; then
  case "$2" in
    brasero|"firefox*") echo "ii  $2  1.0  amd64  desc"; exit 0 ;;
    *) exit 1 ;;
  esac
fi
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
echo "$*" >>"$MOCK_CALLS"
exit 0
EOF
PATH="$(mock_path)" bash "$(with_pkg_stub "$SCRIPT")" --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "batching: brasero and firefox* purged in one call" "$CALLS" "purge brasero firefox*"
mock_cleanup

# Scenario 3: default invocation lists what goes, then shows the
# confirmation prompt; --skip-prompt doesn't. The prompt's list comes from
# the script calling itself with --list by its absolute path, so this runs
# a copy pointed at the mock directory, where that copy is too.
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
# Only abiword is installed.
[[ "$1" == "-l" && "$2" == "abiword" ]] && { echo "ii  abiword  3.0  amd64  word processor"; exit 0; }
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
exit 0
EOF
mock_bin apt-get <<'EOF'
#!/bin/bash
exit 0
EOF
sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$SCRIPT" >"$MOCK_BIN/ohmydebn-pkg-remove-all-optional"
chmod +x "$MOCK_BIN/ohmydebn-pkg-remove-all-optional"
DEFAULT_OUTPUT=$(PATH="$(mock_path)" bash "$MOCK_BIN/ohmydebn-pkg-remove-all-optional" </dev/null 2>&1)
SKIP_OUTPUT=$(PATH="$(mock_path)" bash "$MOCK_BIN/ohmydebn-pkg-remove-all-optional" --skip-prompt </dev/null 2>&1)
assert_contains "default: shows confirmation prompt" "$DEFAULT_OUTPUT" "Press Enter to continue"
assert_contains "default: names what it will remove before asking" "$DEFAULT_OUTPUT" "  AbiWord"
assert_not_contains "--skip-prompt: does not show confirmation prompt" "$SKIP_OUTPUT" "Press Enter to continue"
mock_cleanup

# Scenario 4: batch purge fails -> falls back to purging one at a time
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
if [[ "$1" == "-l" ]]; then
  case "$2" in
    brasero|"firefox*") echo "ii  $2  1.0  amd64  desc"; exit 0 ;;
    *) exit 1 ;;
  esac
fi
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
echo "$*" >>"$MOCK_CALLS"
if [[ "$1" == "/usr/bin/apt" && "$3" == "purge" ]]; then
  shift 3
  if [[ "$#" -gt 1 ]]; then
    exit 100
  fi
fi
exit 0
EOF
PATH="$(mock_path)" bash "$(with_pkg_stub "$SCRIPT")" --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "purge batch failure: attempted as one batch first" "$CALLS" "purge brasero firefox*"
assert_contains "purge batch failure: falls back to brasero alone" "$CALLS" "purge brasero
"
mock_cleanup

# Scenario 5: the dedicated-remove-script dispatch (both the shared
# PACKAGE loop and Pi's own special case right after it - Pi can't join
# that loop because its dpkg package name, ohmydebn-pi-coding-agent,
# isn't the same string as its remove script's ohmydebn-pi-remove, unlike
# every other entry there). Patches /usr/share/ohmydebn/bin -> $MOCK_BIN
# (same technique test-power-user-flow.sh uses) so the mocked remove
# scripts are what actually get invoked.
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
# -l (the batch-glob-purge list) reports nothing installed, so that part
# of the script contributes nothing to $MOCK_CALLS and this scenario
# stays isolated to the dedicated-remove-script dispatch below it.
[[ "$1" == "-l" ]] && exit 1
if [[ "$1" == "-s" ]]; then
  case "$2" in
  claude-code | claude-desktop | brave-browser | brave-origin | ohmydebn-pi-coding-agent | ohmydebn-codex-cli | ohmydebn-t3code | herdr | herdr-app | ohmydebn-grok-build | ohmydebn-oh-my-pi | crush | opencode) exit 0 ;;
  *) exit 1 ;;
  esac
fi
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
echo "sudo $*" >>"$MOCK_CALLS"
exit 0
EOF
mock_bin ohmydebn-claude-code-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-claude-code-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-pi-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-pi-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-claude-desktop-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-claude-desktop-remove $*" >>"$MOCK_CALLS"
EOF
for name in ohmydebn-brave-browser-remove ohmydebn-brave-origin-remove; do
  mock_bin "$name" <<EOF
#!/bin/bash
echo "$name \$*" >>"\$MOCK_CALLS"
EOF
done
mock_bin ohmydebn-codex-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-codex-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-t3code-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-t3code-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-herdr-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-herdr-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-herdr-app-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-herdr-app-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-grok-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-grok-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-omp-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-omp-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-crush-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-crush-remove $*" >>"$MOCK_CALLS"
EOF
mock_bin ohmydebn-opencode-desktop-remove <<'EOF'
#!/bin/bash
echo "ohmydebn-opencode-desktop-remove $*" >>"$MOCK_CALLS"
EOF
sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$SCRIPT" >"$MOCK_DIR/pkg-remove-all-optional-patched.sh"
PATH="$(mock_path)" bash "$MOCK_DIR/pkg-remove-all-optional-patched.sh" --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "dedicated-remove loop: installed claude-code gets removed" "$CALLS" "ohmydebn-claude-code-remove --skip-prompt"
assert_contains "dedicated-remove loop: installed Claude Desktop gets removed" "$CALLS" "ohmydebn-claude-desktop-remove --skip-prompt"
assert_contains "Pi special case: installed Pi gets removed" "$CALLS" "ohmydebn-pi-remove --skip-prompt"
assert_contains "Codex special case: installed Codex gets removed" "$CALLS" "ohmydebn-codex-remove --skip-prompt"
assert_contains "T3 Code special case: installed T3 Code gets removed" "$CALLS" "ohmydebn-t3code-remove --skip-prompt"
assert_contains "dedicated-remove loop: installed herdr gets removed" "$CALLS" "ohmydebn-herdr-remove --skip-prompt"
assert_contains "dedicated-remove loop: installed Herdr gets removed" "$CALLS" "ohmydebn-herdr-app-remove --skip-prompt"
assert_contains "Grok Build special case: installed Grok Build gets removed" "$CALLS" "ohmydebn-grok-remove --skip-prompt"
assert_contains "Oh My Pi special case: installed Oh My Pi gets removed" "$CALLS" "ohmydebn-omp-remove --skip-prompt"
assert_contains "dedicated-remove loop: installed Crush gets removed" "$CALLS" "ohmydebn-crush-remove --skip-prompt"
assert_contains "dedicated-remove loop: installed OpenCode Desktop gets removed" "$CALLS" "ohmydebn-opencode-desktop-remove --skip-prompt"
assert_not_contains "dedicated-remove loop: not-installed chatgpt is left alone" "$CALLS" "ohmydebn-chatgpt-remove"
assert_contains "dedicated-remove loop: installed brave-browser (optional) gets removed" "$CALLS" "ohmydebn-brave-browser-remove --skip-prompt"
# Brave Origin is the default browser, not an optional app - the power-user
# flow runs this script and then ohmydebn-brave-origin-install, so removing
# it here would only purge it to reinstall it a moment later.
assert_not_contains "dedicated-remove loop: installed brave-origin (the default browser) is left alone" "$CALLS" "ohmydebn-brave-origin-remove"
mock_cleanup

# Scenario 5b: --distro-apps-only (the power-user profile on an existing
# install) and --list. A machine with the distro's LibreOffice and
# Thunderbird, plus apps installed from the OhMyDebn menu: Claude Code,
# Pi, LocalSend, Distrobox and Docker. Only the distro's apps may go; the
# full removal used to purge all of them. Podman, rclone and Virtual
# Machine Manager are never purged: the power-user profile installs them
# right after.
setup_mixed() {
  mock_init
  mock_bin dpkg <<'STUB'
#!/bin/bash
if [[ "$1" == "-l" ]]; then
  case "$2" in
  "libreoffice*" | thunderbird | localsend | distrobox | docker-cli | docker.io | podman | rclone | virt-manager)
    echo "ii  $2  1.0  amd64  desc"; exit 0 ;;
  esac
  exit 1
fi
if [[ "$1" == "-s" ]]; then
  case "$2" in claude-code | ohmydebn-pi-coding-agent) exit 0 ;; esac
fi
exit 1
STUB
  mock_bin sudo <<'STUB'
#!/bin/bash
echo "sudo $*" >>"$MOCK_CALLS"
STUB
  for name in ohmydebn-claude-code-remove ohmydebn-pi-remove; do
    mock_bin "$name" <<STUB
#!/bin/bash
echo "$name \$*" >>"\$MOCK_CALLS"
STUB
  done
  # The simulated autoremove behind --list.
  mock_bin apt-get <<'STUB'
#!/bin/bash
[ "$*" = "-s autoremove" ] || { echo "apt-get $*" >>"$MOCK_CALLS"; exit 1; }
echo "Reading package lists..."
for package in ${MOCK_UNNEEDED:-}; do echo "Remv $package [1.0]"; done
STUB
  printf 'ID=debian\n' >"$MOCK_DIR/os-release"
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$SCRIPT" >"$MOCK_DIR/patched.sh"
}
run_mixed() {
  OUTPUT=$(OHMYDEBN_TEST_OS_RELEASE="$MOCK_DIR/os-release" PATH="$(mock_path)" bash "$MOCK_DIR/patched.sh" "$@" </dev/null 2>&1)
}

setup_mixed
run_mixed --skip-prompt --distro-apps-only
CALLS=$(cat "$MOCK_CALLS")
assert_contains "distro apps only: the distro's LibreOffice and Thunderbird are purged" "$CALLS" "purge libreoffice* thunderbird"
for app in localsend distrobox docker-cli docker.io; do
  assert_not_contains "distro apps only: $app (from the OhMyDebn menu) is kept" "$CALLS" "$app"
done
assert_not_contains "distro apps only: Claude Code (from the OhMyDebn menu) is kept" "$CALLS" "ohmydebn-claude-code-remove"
assert_not_contains "distro apps only: Pi (from the OhMyDebn menu) is kept" "$CALLS" "ohmydebn-pi-remove"
mock_cleanup

setup_mixed
run_mixed --skip-prompt
CALLS=$(cat "$MOCK_CALLS")
assert_contains "full removal (fresh install): OhMyDebn apps go too" "$CALLS" "purge libreoffice* thunderbird distrobox docker-cli docker.io localsend"
assert_contains "full removal: Claude Code's own remove script runs" "$CALLS" "ohmydebn-claude-code-remove --skip-prompt"
for app in podman rclone virt-manager; do
  assert_not_contains "never purged, the power-user profile reinstalls it: $app" "$CALLS" "$app"
done
mock_cleanup

setup_mixed
run_mixed --distro-apps-only --list
assert_eq "--list: the installed apps it would remove, by name, and what goes with them" "  LibreOffice
  Thunderbird

Packages that depend on them, or that only they needed, go too." "$OUTPUT"
assert_eq "--list: changes nothing" "" "$(cat "$MOCK_CALLS")"
# Raspberry Pi OS's old kernel headers went without a word.
export MOCK_UNNEEDED="linux-headers-6.12.1-rpi linux-kbuild-6.12.1"
run_mixed --distro-apps-only --list
unset MOCK_UNNEEDED
assert_contains "--list: packages nothing needed already are named, since autoremove takes them too" "$OUTPUT" \
  "which nothing on your system needs any more:
  linux-headers-6.12.1-rpi linux-kbuild-6.12.1"
run_mixed --list
assert_eq "--list: apps with their own remove script by name too, and Docker's two packages once" "  LibreOffice
  Thunderbird
  Distrobox
  Docker
  LocalSend
  Claude Code
  Pi" "$(sed '/^$/,$d' <<<"$OUTPUT")"
mock_cleanup

# Nothing to remove: nothing listed, nothing asked, and no autoremove either
# (it used to run after being told nothing would be removed).
setup_mixed
mock_bin dpkg <<'STUB'
#!/bin/bash
exit 1
STUB
cp "$MOCK_DIR/patched.sh" "$MOCK_BIN/ohmydebn-pkg-remove-all-optional"
chmod +x "$MOCK_BIN/ohmydebn-pkg-remove-all-optional"
export MOCK_UNNEEDED="linux-headers-6.12.1-rpi"
run_mixed --list
assert_eq "none installed: --list prints nothing" "" "$OUTPUT"
run_mixed
assert_contains "none installed: says so" "$OUTPUT" "nothing to remove"
assert_not_contains "none installed: doesn't ask" "$OUTPUT" "Press Enter"
run_mixed --skip-prompt --distro-apps-only
assert_eq "none installed: no purge, no autoremove" "" "$(cat "$MOCK_CALLS")"
unset MOCK_UNNEEDED
mock_cleanup

# The AI tools go by the same names here as in ohmydebn-ai-set-default.
AI_NAMES=$(
  eval "$(sed -n '/^display_name() {/,/^}/p; /^package_of() {/,/^}/p' "$REPO_ROOT/bin/ohmydebn-ai-set-default")"
  for tool in opencode opencode-desktop claude-code claude-desktop chatgpt codex grok crush omp pi t3code herdr herdr-app vscode; do
    echo "$(package_of "$tool")|$(display_name "$tool")"
  done
)
WRONG=$(while IFS='|' read -r package name; do
  grep -qE "^  \"$package\|([a-z0-9-]+\|)?$name\"$" "$SCRIPT" || echo "$package ($name)"
done <<<"$AI_NAMES")
assert_eq "every AI tool is on the lists, under its usual name" "" "$WRONG"

# Scenario 6: on Kali, Firefox is Kali's default and only preinstalled
# browser (unlike the Debian Cinnamon ISO, which also ships other apps
# this script removes), so it must be left alone even though it's
# installed and would otherwise match the "firefox*" glob.
mock_init
mock_bin dpkg <<'EOF'
#!/bin/bash
if [[ "$1" == "-l" ]]; then
  case "$2" in
    brasero|"firefox*") echo "ii  $2  1.0  amd64  desc"; exit 0 ;;
    *) exit 1 ;;
  esac
fi
exit 1
EOF
mock_bin sudo <<'EOF'
#!/bin/bash
echo "$*" >>"$MOCK_CALLS"
exit 0
EOF
echo "ID=kali" >"$MOCK_DIR/os-release"
OHMYDEBN_TEST_OS_RELEASE="$MOCK_DIR/os-release" PATH="$(mock_path)" bash "$(with_pkg_stub "$SCRIPT")" --skip-prompt </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "Kali: brasero still purged" "$CALLS" "purge brasero"
assert_not_contains "Kali: firefox* left alone" "$CALLS" "firefox*"
mock_cleanup

test_summary
