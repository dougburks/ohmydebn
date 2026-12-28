#!/bin/bash
#
# smoke.sh: checks that a template boots into a working test VM, before
# any OhMyDebn install is tested on it. Run it on the controller VM.
#
# It makes a linked clone of the template, starts it, finds its address
# through the QEMU guest agent, logs in over SSH with the harness key, and
# checks that the clone got its own identity (machine ID, SSH host keys),
# that the e2e user was logged in to the template's desktop automatically,
# and that Cinnamon's screenshot service works where the desktop is
# Cinnamon. Then it destroys the clone.
#
# Results (log, screenshot, journal) go to
# ~/e2e-results/<time>-smoke-<template>/.
#
# Usage: tests/e2e/smoke.sh [--keep | --keep-failed] [template VM ID, default 900]
#   --keep          leave the clone running afterwards, to look at it
#   --keep-failed   leave it running only if a check failed (run.sh passes it)

# KEEP is set here and read by vm.sh, which shellcheck may not follow.
# shellcheck disable=SC2034

set -euo pipefail

E2E_DIR="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=tests/e2e/lib.sh
. "$E2E_DIR/lib.sh"
# shellcheck source=tests/e2e/vm.sh
. "$E2E_DIR/vm.sh"
e2e_load_config

case "${1:-}" in
--keep)
  KEEP=always
  shift
  ;;
--keep-failed)
  KEEP=failed
  shift
  ;;
-*) e2e_die "unknown option $1" ;;
esac
e2e_vm_init smoke "${1:-900}"

e2e_clone_and_boot

guest 'sudo -n true' && pass "passwordless sudo" || fail "passwordless sudo"

MACHINE_ID=$(guest 'cat /etc/machine-id')
if [[ "$MACHINE_ID" =~ ^[0-9a-f]{32}$ ]]; then
  pass "machine ID made on first boot ($MACHINE_ID)"
else
  fail "machine ID is '$MACHINE_ID'"
fi
guest 'test -s /etc/ssh/ssh_host_ed25519_key.pub' &&
  pass "SSH host keys made on first boot" || fail "no SSH host keys"

e2e_check_desktop
e2e_screenshot desktop
e2e_save_journal boot
e2e_vm_finish
