#!/bin/bash
#
# update-test.sh: an existing OhMyDebn machine updating to what the next
# release will ship. Run it on the controller VM.
#
#  1. Clone the template and install OhMyDebn as users have it now: the
#     stable repo and main's install.sh (what https://ohmydebn.org/install.sh
#     serves), with `install.sh --yes --skip-upgrade`. Reboot and check it.
#  2. Switch it to the testing repo with ohmydebn-channel, answering its
#     question as a user would.
#  3. Run `ohmydebn-update --yes` in e2e's desktop session, the command
#     behind Update > OhMyDebn: it updates the packages and reruns the new
#     install.sh.
#  4. Check that ohmydebn now comes from testing, then reboot, check that
#     Cinnamon comes back and the firewall is on, run ohmydebn-doctor in
#     the session, and take a screenshot.
#
# How this differs from a user's own install and update, and why, is
# explained above e2e_repo_uri in vm.sh.
#
# Results go to ~/e2e-results/<time>-update-<template>/: log.txt (this
# script's output), install.log and update.log, a doctor report and a
# screenshot after each step, OhMyDebn's own logs and the journal.
#
# Usage: tests/e2e/update-test.sh [options] [template VM ID, default 900]
#   --ref <branch>     branch whose install.sh makes the starting install
#                      (default main, which is what users install from)
#   --keep             leave the clone running afterwards
#   --keep-failed      leave it running only if something failed

# KEEP is set here and read by vm.sh, which shellcheck may not follow.
# shellcheck disable=SC2034

set -euo pipefail

E2E_DIR="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=tests/e2e/lib.sh
. "$E2E_DIR/lib.sh"
# shellcheck source=tests/e2e/vm.sh
. "$E2E_DIR/vm.sh"
e2e_load_config

REF=main
TEMPLATE_ARG=900
while [ $# -gt 0 ]; do
  case "$1" in
  --ref)
    REF="${2:-}"
    shift
    ;;
  --keep) KEEP=always ;;
  --keep-failed) KEEP=failed ;;
  -*) e2e_die "unknown option $1 (see the usage at the top of $0)" ;;
  *) TEMPLATE_ARG="$1" ;;
  esac
  shift
done
INSTALL_URL=$(e2e_install_sh_url "$REF")

e2e_vm_init update "$TEMPLATE_ARG"
say "Start: stable repo, installer $INSTALL_URL; then the testing repo and ohmydebn-update"

e2e_clone_and_boot
e2e_check_desktop

# --- The starting point: stable, as users have it ------------------------

e2e_allow_controller_ssh
e2e_fetch_install_sh "$INSTALL_URL"
e2e_run_in_session install 90 'bash install.sh --yes --skip-upgrade'
[ "$RUN_STATUS" = 0 ] || e2e_die "the starting install failed, so there's nothing to update"
e2e_check_package stable
STABLE_VERSION=$PKG_VERSION
# A check stable fails is a bug users already have, and the install test
# catches it if testing still has it. So it's noted here, not failed, and
# the update goes ahead: whether updating fixes it is part of what this
# tests. (Ubuntu's stable 4.20.0 started GNOME rather than Cinnamon.)
E2E_KNOWN_FAILS=1
e2e_check_after_reboot stable
unset E2E_KNOWN_FAILS

# --- Switch to testing and update -----------------------------------------

# ohmydebn-channel asks the user to type "testing" to confirm.
say "Switching to the testing repo with ohmydebn-channel"
guest 'echo testing | /usr/share/ohmydebn/bin/ohmydebn-channel testing' >"$RESULTS/channel.log" 2>&1 ||
  fail "ohmydebn-channel testing failed (see channel.log)"
CURRENT=$(guest '/usr/share/ohmydebn/bin/ohmydebn-channel --current' || true)
[ "$CURRENT" = testing ] && pass "the machine follows the testing repo" ||
  fail "ohmydebn-channel --current says '$CURRENT', not testing"

e2e_run_in_session update 90 '/usr/share/ohmydebn/bin/ohmydebn-update --yes' answer
e2e_check_package testing
if [ -n "$PKG_VERSION" ] && [ -n "$STABLE_VERSION" ]; then
  if [ "$PKG_VERSION" = "$STABLE_VERSION" ]; then
    say "Note: testing has the same ohmydebn as stable ($PKG_VERSION), so this was an update with no new ohmydebn"
  elif guest "dpkg --compare-versions '$PKG_VERSION' gt '$STABLE_VERSION'"; then
    pass "ohmydebn went from $STABLE_VERSION to $PKG_VERSION"
  else
    fail "ohmydebn went from $STABLE_VERSION down to $PKG_VERSION"
  fi
fi

e2e_check_after_reboot updated
e2e_vm_finish
