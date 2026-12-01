#!/bin/bash
#
# Unit tests for install.sh's DISTRO_OK detection - specifically the
# linuxmint case, which has to recognize two different lineages under the
# same ID=linuxmint: LMDE (Debian-based, DEBIAN_CODENAME=trixie) and regular
# Mint (Ubuntu-based, UBUNTU_CODENAME=noble, no DEBIAN_CODENAME at all). A
# real bug was found here - the check only looked for DEBIAN_CODENAME, so
# every regular-Mint install hit the "untested and unsupported" warning even
# though regular Mint is the actual target platform. These tests pin the fix
# down and guard against regressing either lineage.
#
# Deliberately NOT using --yes here: --yes skips the distro-warning prompt
# outright regardless of DISTRO_OK's value, which would make these tests
# pass identically whether or not the linuxmint case was actually correct -
# exactly the blind spot that let the original bug through unnoticed. Instead
# each scenario runs interactively with enough blank-line stdin to satisfy
# every prompt this path can reach (at most two: the distro warning, then the
# welcome message), and asserts on whether the distro-warning text itself
# showed up - that's what actually depends on DISTRO_OK.
#
# SAFETY: every scenario below keeps OHMYDEBN_TEST_SKIP_CONFIG=1 set - see
# test-install-assume-yes.sh for why.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/install.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install.sh: distro detection ==="

setup_mocks() {
  mock_bin dpkg <<'EOF'
#!/bin/bash
[[ "$1" == "-s" && "$2" == "ohmydebn" ]] && exit 0
exit 1
EOF
  mock_bin sudo <<'EOF'
#!/bin/bash
mock_log "sudo $*"
exit 0
EOF
  mock_bin curl <<'EOF'
#!/bin/bash
mock_log "curl $*"
exit 0
EOF
  mock_bin clear <<'EOF'
#!/bin/bash
exit 0
EOF
  # The OhMyDebn repo key, as if already installed: otherwise install.sh
  # downloads it and installs it into /usr/share/keyrings, and these tests
  # pass only on a machine that already has it.
  echo key >"$MOCK_DIR/keyring.gpg"
}

WARNING_TEXT="untested and unsupported"

# run_scenario <description> <expect distro-ok: yes|no> <os-release lines...>
run_scenario() {
  local desc="$1" expect_ok="$2"
  shift 2
  mock_init
  setup_mocks
  printf '%s\n' "$@" >"$MOCK_DIR/os-release"
  SCRATCH_HOME=$(mktemp -d)
  # Two blank lines cover the two `read -r _` prompts this path can reach
  # (distro warning, welcome message) - any prompts that don't fire just
  # leave stdin partially unread, which is harmless.
  OUTPUT=$(HOME="$SCRATCH_HOME" OHMYDEBN_TEST_OS_RELEASE="$MOCK_DIR/os-release" OHMYDEBN_TEST_KEYRING="$MOCK_DIR/keyring.gpg" \
    OHMYDEBN_TEST_SKIP_CONFIG=1 PATH="$(mock_path)" \
    bash "$SCRIPT" < <(printf '\n\n') 2>&1)
  EXIT_CODE=$?
  assert_eq "$desc: exits cleanly" "0" "$EXIT_CODE"
  assert_contains "$desc: reaches the config-layer skip" "$OUTPUT" \
    "OHMYDEBN_TEST_SKIP_CONFIG set - skipping desktop-config layer"
  if [[ "$expect_ok" == "yes" ]]; then
    assert_not_contains "$desc: distro warning NOT shown" "$OUTPUT" "$WARNING_TEXT"
  else
    assert_contains "$desc: distro warning shown" "$OUTPUT" "$WARNING_TEXT"
  fi
  rm -rf "$SCRATCH_HOME"
  mock_cleanup
}

run_scenario "LMDE (DEBIAN_CODENAME=trixie)" "yes" \
  "ID=linuxmint" "DEBIAN_CODENAME=trixie"

run_scenario "regular Mint 22.3 Zena (UBUNTU_CODENAME=noble, no DEBIAN_CODENAME)" "yes" \
  "ID=linuxmint" "VERSION_CODENAME=zena" "UBUNTU_CODENAME=noble"

# Mint 27 tracks Ubuntu 26.04 "resolute", reported from a machine upgraded
# from Mint 22.
run_scenario "regular Mint 27 Adrien (UBUNTU_CODENAME=resolute)" "yes" \
  "ID=linuxmint" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=adrien" "UBUNTU_CODENAME=resolute"

run_scenario "Mint 21.3 Virginia (UBUNTU_CODENAME=jammy, too old)" "no" \
  "ID=linuxmint" "VERSION_CODENAME=virginia" "UBUNTU_CODENAME=jammy"

run_scenario "linuxmint with neither codename set" "no" \
  "ID=linuxmint"

run_scenario "Debian trixie" "yes" \
  "ID=debian" "VERSION_CODENAME=trixie"

run_scenario "Kali rolling" "yes" \
  "ID=kali" "VERSION_CODENAME=kali-rolling"

# Parrot 7's os-release, verbatim from its base-files package.
PARROT_7=('PRETTY_NAME="Parrot Security 7.4 (echo)"' 'NAME="Parrot Security"' 'VERSION_ID="7.4"' \
  'VERSION="7.4 (echo)"' "VERSION_CODENAME=echo" "DEBIAN_VERSION_FULL=13.6" "ID=parrot" "ID_LIKE=debian")
run_scenario "Parrot 7 Echo (Debian 13-based, ID=parrot)" "yes" "${PARROT_7[@]}"

run_scenario "Parrot 6 Lory (unsupported release)" "no" \
  'PRETTY_NAME="Parrot Security 6.4"' "ID=parrot" "ID_LIKE=debian" "VERSION_CODENAME=lory"

run_scenario "Devuan 6 Excalibur" "yes" \
  "ID=devuan" "ID_LIKE=debian" "VERSION_CODENAME=excalibur"

run_scenario "Devuan 5 Daedalus (unsupported release)" "no" \
  "ID=devuan" "ID_LIKE=debian" "VERSION_CODENAME=daedalus"

# MX Linux 25's os-release, verbatim from a real install: it keeps Debian
# 13's own file, so it has to keep passing as Debian.
run_scenario "MX Linux 25 (reports itself as Debian 13)" "yes" \
  'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"' 'NAME="Debian GNU/Linux"' 'VERSION_ID="13"' \
  'VERSION="13 (trixie)"' "VERSION_CODENAME=trixie" "DEBIAN_VERSION_FULL=13.7" "ID=debian"

run_scenario "LCOS 0.5 (Devuan excalibur-based, ID=lcos)" "yes" \
  "ID=lcos" 'ID_LIKE="devuan debian"' "VERSION_CODENAME=excalibur"

run_scenario "LCOS on an older Devuan base (unsupported release)" "no" \
  "ID=lcos" 'ID_LIKE="devuan debian"' "VERSION_CODENAME=daedalus"

run_scenario "unrelated distro" "no" \
  "ID=fedora" "VERSION_CODENAME=41"

run_scenario "Ubuntu 24.04 Noble" "yes" \
  "ID=ubuntu" "VERSION_CODENAME=noble"

run_scenario "Ubuntu 26.04 Resolute" "yes" \
  "ID=ubuntu" "VERSION_CODENAME=resolute"

run_scenario "Ubuntu jammy (unsupported release)" "no" \
  "ID=ubuntu" "VERSION_CODENAME=jammy"

# Pop!_OS 24.04's os-release, from a real install.
run_scenario "Pop!_OS 24.04 (Ubuntu noble-based, ID=pop)" "yes" \
  'NAME="Pop!_OS"' 'VERSION="24.04 LTS"' "ID=pop" 'ID_LIKE="ubuntu debian"' 'VERSION_ID="24.04"' \
  "VERSION_CODENAME=noble" "UBUNTU_CODENAME=noble"

# Pop!_OS 26.04's os-release, from a real install.
run_scenario "Pop!_OS 26.04 (Ubuntu resolute-based, ID=pop)" "yes" \
  'NAME="Pop!_OS"' 'VERSION="26.04 LTS"' "ID=pop" 'ID_LIKE="ubuntu debian"' 'PRETTY_NAME="Pop!_OS 26.04 LTS"' \
  'VERSION_ID="26.04"' 'HOME_URL="https://pop.system76.com"' 'SUPPORT_URL="https://support.system76.com"' \
  'BUG_REPORT_URL="https://github.com/pop-os/pop/issues"' 'PRIVACY_POLICY_URL="https://system76.com/privacy"' \
  "VERSION_CODENAME=resolute" "UBUNTU_CODENAME=resolute" "LOGO=distributor-logo-pop-os"

run_scenario "Pop!_OS 22.04 (unsupported release)" "no" \
  'NAME="Pop!_OS"' "ID=pop" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=jammy" "UBUNTU_CODENAME=jammy"

# Zorin OS 18.1's os-release, from a real install.
run_scenario "Zorin OS 18 (Ubuntu noble-based, ID=zorin)" "yes" \
  'PRETTY_NAME="Zorin OS 18.1"' 'NAME="Zorin OS"' 'VERSION_ID="18"' 'VERSION="18.1"' "VERSION_CODENAME=noble" \
  "ID=zorin" 'ID_LIKE="ubuntu debian"' "UBUNTU_CODENAME=noble" "LOGO=zorin-logo"

run_scenario "Zorin OS 17 (unsupported release)" "no" \
  'NAME="Zorin OS"' "ID=zorin" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=jammy" "UBUNTU_CODENAME=jammy"

# Pop!_OS and Zorin OS share a case in install.sh, but only Pop!_OS has a
# resolute-based release that OhMyDebn supports.
run_scenario "Zorin OS on resolute (no such release supported)" "no" \
  'NAME="Zorin OS"' "ID=zorin" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=resolute" "UBUNTU_CODENAME=resolute"

# --- apt sources: only Debian's are ever repaired; every other distro's are kept ---
# OHMYDEBN_TEST_APT_DIR points install.sh's sources check at a scratch
# directory with no debian.sources or Proxmox file and a sources.list with
# no debian.org line - the case where install.sh renames sources.list and
# writes Debian's repos. That's right for a Debian install left without
# sources, but it used to happen on any distro that wasn't named in the
# check, putting Debian packages on an Ubuntu derivative, or on an
# unsupported distro like Raspbian once the user went past the
# warning. sudo is mocked, so nothing is moved.
# run_sources_scenario <description> <expect: kept|found|repaired> <os-release lines...>
run_sources_scenario() {
  local desc="$1" expect="$2"
  shift 2
  mock_init
  setup_mocks
  printf '%s\n' "$@" >"$MOCK_DIR/os-release"
  mkdir -p "$MOCK_DIR/apt/sources.list.d"
  echo "# managed elsewhere" >"$MOCK_DIR/apt/sources.list"
  if [[ "$expect" == "found" ]]; then
    echo "Types: deb" >"$MOCK_DIR/apt/sources.list.d/debian.sources"
  fi
  SCRATCH_HOME=$(mktemp -d)
  OUTPUT=$(HOME="$SCRATCH_HOME" OHMYDEBN_TEST_OS_RELEASE="$MOCK_DIR/os-release" OHMYDEBN_TEST_KEYRING="$MOCK_DIR/keyring.gpg" \
    OHMYDEBN_TEST_APT_DIR="$MOCK_DIR/apt" OHMYDEBN_TEST_SKIP_CONFIG=1 PATH="$(mock_path)" \
    bash "$SCRIPT" < <(printf '\n\n') 2>&1)
  if [[ "$expect" == "kept" || "$expect" == "found" ]]; then
    if [[ "$expect" == "kept" ]]; then
      assert_contains "$desc: keeps its own package sources" "$OUTPUT" "own APT sources"
    else
      assert_contains "$desc: finds its Debian sources" "$OUTPUT" "Found an APT sources file"
    fi
    assert_not_contains "$desc: adds no Debian repos" "$(cat "$MOCK_CALLS")" "debian.sources"
    assert_not_contains "$desc: doesn't move sources.list aside" "$(cat "$MOCK_CALLS")" "sources.list.orig"
  else
    assert_contains "$desc: repairs the missing Debian sources" "$OUTPUT" "Creating $MOCK_DIR/apt/sources.list.d/debian.sources"
  fi
  rm -rf "$SCRATCH_HOME"
  mock_cleanup
}

run_sources_scenario "Pop!_OS 24.04 (ID=pop, ID_LIKE=ubuntu)" "kept" \
  'NAME="Pop!_OS"' "ID=pop" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=noble" "UBUNTU_CODENAME=noble"

run_sources_scenario "Pop!_OS 26.04 (ID=pop, ID_LIKE=ubuntu)" "kept" \
  'NAME="Pop!_OS"' "ID=pop" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=resolute" "UBUNTU_CODENAME=resolute"

run_sources_scenario "Zorin OS 18 (ID=zorin, ID_LIKE=ubuntu)" "kept" \
  'NAME="Zorin OS"' "ID=zorin" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=noble" "UBUNTU_CODENAME=noble"

run_sources_scenario "Debian 13 with no Debian sources configured" "repaired" \
  "ID=debian" "VERSION_CODENAME=trixie"

run_sources_scenario "MX Linux 25 (reports Debian 13, has debian.sources)" "found" \
  'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"' "ID=debian" "VERSION_CODENAME=trixie"

# Supported distros the check used to name one by one.
run_sources_scenario "Kali (sources.list only)" "kept" \
  "ID=kali" "ID_LIKE=debian" "VERSION_CODENAME=kali-rolling"

run_sources_scenario "Devuan 6 (sources.list at deb.devuan.org)" "kept" \
  "ID=devuan" "ID_LIKE=debian" "VERSION_CODENAME=excalibur"

run_sources_scenario "Parrot 7 (sources at deb.parrot.sh)" "kept" "${PARROT_7[@]}"

run_sources_scenario "Linux Mint 27 (ID=linuxmint, ID_LIKE=ubuntu)" "kept" \
  'NAME="Linux Mint"' "ID=linuxmint" 'ID_LIKE="ubuntu debian"' "VERSION_CODENAME=adrien" "UBUNTU_CODENAME=resolute"

run_sources_scenario "LMDE 7 without Mint's own list file" "kept" \
  "ID=linuxmint" "ID_LIKE=debian" "VERSION_CODENAME=gigi" "DEBIAN_CODENAME=trixie"

# Unsupported distros that report ID_LIKE=debian: the user can go past
# the warning (Enter here), and their own repos must survive it.
run_sources_scenario "old Raspbian (ID=raspbian, unsupported)" "kept" \
  "ID=raspbian" "ID_LIKE=debian" "VERSION_CODENAME=bookworm"

run_sources_scenario "PureOS (ID=pureos, unsupported)" "kept" \
  "ID=pureos" "ID_LIKE=debian" "VERSION_CODENAME=crimson"

# --- The unsupported-distro warning asks once per release ---
# Every ohmydebn-update reruns install.sh; on an unsupported release the
# warning used to stop each one for Enter (and open the update GUI's
# terminal for it). Once accepted, later runs on the same release only
# print a note; a different unsupported release asks again.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
ACCEPTED="$SCRATCH_HOME/.local/state/ohmydebn-config/unsupported-distro-accepted"
# run_install <stdin> <os-release lines...>
run_install() {
  local input="$1"
  shift
  printf '%s\n' "$@" >"$MOCK_DIR/os-release"
  OUTPUT=$(HOME="$SCRATCH_HOME" OHMYDEBN_TEST_OS_RELEASE="$MOCK_DIR/os-release" OHMYDEBN_TEST_KEYRING="$MOCK_DIR/keyring.gpg" \
    OHMYDEBN_TEST_SKIP_CONFIG=1 PATH="$(mock_path)" bash "$SCRIPT" < <(printf '%b' "$input") 2>&1)
}
UBUNTU_2610=('PRETTY_NAME="Ubuntu 26.10"' "ID=ubuntu" "ID_LIKE=debian" 'VERSION_ID="26.10"' "VERSION_CODENAME=stonking")

run_install '\n\n' "${UBUNTU_2610[@]}"
assert_contains "first run on 26.10: warning shown" "$OUTPUT" "$WARNING_TEXT"
assert_eq "first run on 26.10: the accepted release is recorded" "ubuntu 26.10" "$(cat "$ACCEPTED" 2>/dev/null)"

# An update: the install has finished (its marker exists), and there's no
# input at all - a run that still stopped to ask would read end-of-file and
# fail under set -e instead of finishing.
mkdir -p "$SCRATCH_HOME/.local/state"
touch "$SCRATCH_HOME/.local/state/ohmydebn"
run_install '' "${UBUNTU_2610[@]}"
assert_not_contains "next run on 26.10: no warning" "$OUTPUT" "$WARNING_TEXT"
assert_not_contains "next run on 26.10: nothing for the update GUI to stop on" "$OUTPUT" "Ctrl-c to cancel"
assert_contains "next run on 26.10: a one-line note instead" "$OUTPUT" "Note: Ubuntu 26.10 isn't one OhMyDebn supports"
assert_contains "next run on 26.10: finishes" "$OUTPUT" "OHMYDEBN_TEST_SKIP_CONFIG set - skipping desktop-config layer"

run_install '\n\n' 'PRETTY_NAME="Ubuntu 27.04"' "ID=ubuntu" "ID_LIKE=debian" 'VERSION_ID="27.04"' "VERSION_CODENAME=tbd"
assert_contains "a different unsupported release: asks again" "$OUTPUT" "$WARNING_TEXT"
assert_eq "a different unsupported release: recorded" "ubuntu 27.04" "$(cat "$ACCEPTED" 2>/dev/null)"

run_install '' "ID=ubuntu" "VERSION_CODENAME=resolute" 'VERSION_ID="26.04"'
assert_not_contains "supported release: no note" "$OUTPUT" "isn't one OhMyDebn supports"
rm -rf "$SCRATCH_HOME"
mock_cleanup

test_summary
