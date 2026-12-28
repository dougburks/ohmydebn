#!/bin/bash
#
# install-test.sh: a fresh OhMyDebn install on a clone of a distro
# template, the way a user installs it, then a reboot and checks of the
# result. Run it on the controller VM.
#
#  1. Clone the template and boot it (as smoke.sh does).
#  2. Point the machine at the OhMyDebn repo being tested (by default the
#     testing repo, which holds what the next release will ship), and fetch
#     install.sh from the matching branch on GitHub (dev by default).
#  3. Run `install.sh --yes --skip-upgrade` in e2e's desktop session, as if
#     typed in a terminal on that desktop.
#  4. Reboot, then check that Cinnamon comes back and the firewall is on,
#     run ohmydebn-doctor in the session, and take a screenshot.
#  5. Apply a theme of the user's own, check the desktop changed to it,
#     then remove it, which must put the default theme back. Last, so the
#     checks before it see an untouched install.
#
# How this differs from a user's own install, and why, is explained above
# e2e_repo_uri in vm.sh.
#
# Results go to ~/e2e-results/<time>-install-<template>/: log.txt (this
# script's output), install.log (the installer's), doctor-after.txt and
# doctor-theme.txt, theme.log, screenshots, OhMyDebn's own logs and the journal.
#
# Usage: tests/e2e/install-test.sh [options] [template VM ID, default 900]
#   --channel testing|stable   OhMyDebn repo to install from (default testing)
#   --ref <branch>             branch whose install.sh is run (default dev;
#                              users get main's, via ohmydebn.org/install.sh)
#   --install-sh <file>        run this install.sh (on the controller)
#                              instead, to try a change before it's pushed
#   --keep                     leave the clone running afterwards
#   --keep-failed              leave it running only if something failed

# KEEP is set here and read by vm.sh, which shellcheck may not follow.
# shellcheck disable=SC2034

set -euo pipefail

E2E_DIR="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=tests/e2e/lib.sh
. "$E2E_DIR/lib.sh"
# shellcheck source=tests/e2e/vm.sh
. "$E2E_DIR/vm.sh"
e2e_load_config

CHANNEL=testing
REF=dev
INSTALL_FILE=""
TEMPLATE_ARG=900
while [ $# -gt 0 ]; do
  case "$1" in
  --channel)
    CHANNEL="${2:-}"
    shift
    ;;
  --ref)
    REF="${2:-}"
    shift
    ;;
  --install-sh)
    INSTALL_FILE="${2:-}"
    shift
    ;;
  --keep) KEEP=always ;;
  --keep-failed) KEEP=failed ;;
  -*) e2e_die "unknown option $1 (see the usage at the top of $0)" ;;
  *) TEMPLATE_ARG="$1" ;;
  esac
  shift
done
REPO_URI=$(e2e_repo_uri "$CHANNEL")
INSTALL_URL=$(e2e_install_sh_url "$REF")

e2e_vm_init install "$TEMPLATE_ARG"
if [ -n "$INSTALL_FILE" ]; then
  say "Repo: $CHANNEL ($REPO_URI); installer: $INSTALL_FILE (local copy)"
else
  say "Repo: $CHANNEL ($REPO_URI); installer: $INSTALL_URL"
fi

# theme_state: what a theme switch changes on the desktop, one setting a
# line, with the background as its image's checksum: every theme's
# backgrounds are copied to the same folder, so the path alone doesn't say
# whose image it is. Cinnamon 6.8 (Mint 27) moves what's set in picture-uri
# to picture-uri-list, which older releases don't have, and empties it.
theme_state() {
  guest_session 'echo "theme=$(cat ~/.config/ohmydebn/current/theme.name)"
echo "cinnamon=$(gsettings get org.cinnamon.theme name)"
echo "gtk=$(gsettings get org.cinnamon.desktop.interface gtk-theme)"
echo "icons=$(gsettings get org.cinnamon.desktop.interface icon-theme)"
echo "mode=$(gsettings get org.x.apps.portal color-scheme)"
uri=$({ gsettings get org.cinnamon.desktop.background picture-uri
  gsettings get org.cinnamon.desktop.background picture-uri-list 2>/dev/null; } |
  grep -o "file://[^>]*" | head -1 | tr -d "\047")
image=$(python3 -c "import sys, urllib.parse; print(urllib.parse.unquote(sys.argv[1][7:]))" "$uri")
echo "background=$(sha256sum <"$image" | cut -c1-64)"'
}

# theme_command <command>: runs it in the session, its output added to
# theme.log. It goes through a file in the VM: an intro outlives the command
# that started it, and would hold the SSH connection open.
theme_command() {
  local status=0
  guest_session "echo \"\$ $1\" >>e2e-theme.log; timeout 120 $1 >>e2e-theme.log 2>&1" || status=$?
  scp -q "${SSH_OPTS[@]}" "e2e@$IP:e2e-theme.log" "$RESULTS/theme.log" || true
  # Until the intro is over, it covers the desktop a screenshot is after.
  # The brackets keep pgrep from finding its own command line.
  wait_for 60 guest '! pgrep -u e2e -f "[o]hmydebn-theme-intro-play"' ||
    fail "a theme intro is still playing after a minute"
  return "$status"
}

# check_themes: applies a theme of the user's own (a copy of a light one
# that comes with OhMyDebn, so nothing is downloaded and light mode changes
# from the default's dark), then removes it while it's in use, which must
# bring back exactly the desktop there was before.
check_themes() {
  local bin=/usr/share/ohmydebn/bin source=/usr/share/ohmydebn-themes/catppuccin-latte
  local name=e2e-light before applied removed pid key background
  before=$(theme_state) || true
  if ! grep -qx theme=ohmydebn <<<"$before"; then
    fail "a new install isn't on the default theme: ${before:-no theme settings}"
    return 0
  fi
  pid=$(guest 'pgrep -u e2e -xo cinnamon' || true)
  guest "cp -r $source ~/.config/ohmydebn/themes/$name" || {
    fail "couldn't copy $source"
    return 0
  }

  if theme_command "$bin/ohmydebn-theme-set $name"; then
    pass "ohmydebn-theme-set applied a theme of the user's own"
  else
    fail "ohmydebn-theme-set $name failed:"
    guest 'tail -20 e2e-theme.log' || true
  fi
  applied=$(theme_state) || true
  for key in "theme=$name" "cinnamon='ohmydebn-$name'" "gtk='ohmydebn-$name'" "mode='prefer-light'"; do
    grep -qxF "$key" <<<"$applied" || fail "after applying $name, the desktop doesn't have $key"
  done
  background=$(sed -n 's/^background=//p' <<<"$applied")
  if [ -n "$background" ] && guest "find $source/backgrounds -maxdepth 1 -type f -exec sha256sum {} +" | grep -qF "$background"; then
    pass "the desktop shows the theme's background"
  else
    fail "the desktop's background isn't one of $name's"
  fi
  e2e_screenshot theme-applied

  if theme_command "$bin/ohmydebn-theme-remove $name"; then
    pass "ohmydebn-theme-remove removed the theme in use"
  else
    fail "ohmydebn-theme-remove $name failed:"
    guest 'tail -20 e2e-theme.log' || true
  fi
  guest "test ! -e ~/.config/ohmydebn/themes/$name" || fail "$name's folder is still there"
  removed=$(theme_state) || true
  if [ "$removed" = "$before" ]; then
    pass "the desktop is back on the default theme, as it was"
  else
    fail "removing the theme in use didn't bring back the default (< before, > now):"
    diff <(echo "$before") <(echo "$removed") || true
  fi
  e2e_screenshot theme-removed

  if [ -n "$pid" ] && [ "$(guest 'pgrep -u e2e -xo cinnamon' || true)" = "$pid" ]; then
    pass "Cinnamon kept running through both switches"
  else
    fail "Cinnamon stopped or restarted during the theme switches"
  fi
  if guest_session "$bin/ohmydebn-doctor" >"$RESULTS/doctor-theme.txt" 2>&1; then
    pass "ohmydebn-doctor after the theme switches"
  else
    fail "ohmydebn-doctor after the theme switches (exit $?):"
    grep '^  FAIL - ' "$RESULTS/doctor-theme.txt" || tail -20 "$RESULTS/doctor-theme.txt"
  fi
  e2e_save_journal theme
}

e2e_clone_and_boot
e2e_check_desktop
e2e_screenshot before

e2e_allow_controller_ssh
e2e_fetch_install_sh "$INSTALL_URL" "$INSTALL_FILE"
e2e_preseed_repo "$CHANNEL"

e2e_run_in_session install 90 'bash install.sh --yes --skip-upgrade'
e2e_check_package "$CHANNEL"

e2e_check_after_reboot after
check_themes
e2e_vm_finish
