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
#  3. Run `install.sh --yes --skip-upgrade` in e2e's Cinnamon session, as if
#     typed in a terminal on that desktop.
#  4. Reboot, then check that Cinnamon comes back and the firewall is on,
#     run ohmydebn-doctor in the session, and take a screenshot.
#
# How this differs from a user's own install, and why, is explained above
# e2e_repo_uri in vm.sh.
#
# Results go to ~/e2e-results/<time>-install-<template>/: log.txt (this
# script's output), install.log (the installer's), doctor-after.txt,
# screenshots, OhMyDebn's own logs and the journal.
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

e2e_clone_and_boot
e2e_check_desktop
e2e_screenshot before

e2e_allow_controller_ssh
e2e_fetch_install_sh "$INSTALL_URL" "$INSTALL_FILE"
e2e_preseed_repo "$CHANNEL"

e2e_run_in_session install 90 'bash install.sh --yes --skip-upgrade'
e2e_check_package "$CHANNEL"

e2e_check_after_reboot after
e2e_vm_finish
