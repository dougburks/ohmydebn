#!/bin/sh
#
# install.sh: installs the e2e Linux Mint 27 template, run at boot in the
# live system by e2e-install.service, which casper-bottom-e2e enables. install.py installs Mint with
# live-installer's own engine; mint22/finish.sh (finish.sh here) then
# readies the new system for the harness as for Mint 22, and the test
# user's desktop session is chosen (X11 or Wayland, from the session file
# template-mint27.sh wrote). Then the VM powers off.
#
# Everything is logged to /var/log/e2e-install.log, copied into the new
# system, and to the VM's second serial port, which template-mint27.sh
# writes to a file on the host and shows as the build goes. Its last line
# is E2E-INSTALL-OK or E2E-INSTALL-FAILED, which the builder checks.

LOG=/var/log/e2e-install.log
SERIAL=/dev/ttyS1
T=/target

install() {
  set -eu
  echo "e2e: installing Linux Mint with live-installer's engine"
  python3 -u -OO /e2e/install.py
  ROOT=$(cat /run/e2e-root)
  echo "e2e: readying the new system on $ROOT"
  mkdir -p "$T"
  mount "$ROOT" "$T"
  sh /e2e/finish.sh
  # An X11 session is the default; the Wayland template logs the test user
  # into Cinnamon on Wayland instead.
  if [ "$(cat /e2e/session)" = wayland ]; then
    printf '[Seat:*]\nautologin-session=cinnamon-wayland\n' \
      >"$T/etc/lightdm/lightdm.conf.d/51-e2e-session.conf"
  fi
  cp "$LOG" "$T/var/log/"
  umount "$T"
  echo "e2e: done"
}

# A pipeline's status is tee's, which would hide the install's, so the
# install says it finished with its last line (set -e stops it before
# that on any failure).
(install) 2>&1 | tee -a "$LOG" >"$SERIAL"
if [ "$(tail -n 1 "$LOG")" = "e2e: done" ]; then
  RESULT=E2E-INSTALL-OK
else
  RESULT=E2E-INSTALL-FAILED
fi
echo "$RESULT" | tee -a "$LOG" >"$SERIAL"
sync
systemctl poweroff
