#!/bin/sh
#
# success.sh: Ubiquity's last step in the e2e Zorin OS 18 template's
# install (ubiquity/success_command in preseed.cfg), run in the live system
# once Zorin is installed at /target. It runs mint22/finish.sh, which
# readies the new system for the harness, then tells template-zorin18.sh
# how it went on the VM's second serial port (ttyS1), a file on the
# Proxmox host: E2E-INSTALL-OK as the last line, or the end of finish.sh's
# log. Ubiquity powers the VM off either way, and ignores how this exits.

echo "e2e: Zorin OS is installed; readying it for the harness" >/dev/ttyS1
if sh /e2e/finish.sh; then
  echo "e2e: done" >/dev/ttyS1
  echo E2E-INSTALL-OK >/dev/ttyS1
else
  {
    echo "e2e: finish.sh failed; the end of its log (/var/log/e2e-finish.log):"
    tail -n 40 /target/var/log/e2e-finish.log
  } >/dev/ttyS1
fi
sync
