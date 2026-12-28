#!/bin/sh
#
# install.sh: installs an e2e Pop!_OS 24.04 or 26.04 template, run at boot
# in the live system by e2e-install.service (mint27's), which the live
# system's boot script enables (mint27/casper-bottom-e2e on 24.04,
# dracut-e2e.sh on 26.04). Pop's installer is a window over distinst,
# which has a command line too: this gives it the choices of "Clean
# Install" on the whole disk, less the encryption and the swap partition.
# mint22/finish.sh (finish.sh here) then readies the new system for the
# harness as for Mint, which includes ubuntu/late.sh's automatic login
# through COSMIC's login screen. Then the VM powers off.
#
# Everything is logged to /var/log/e2e-install.log, copied into the new
# system, and to the VM's second serial port, which template-popos.sh
# writes to a file on the host and shows as the build goes. Its last line
# is E2E-INSTALL-OK or E2E-INSTALL-FAILED, which the builder checks.

LOG=/var/log/e2e-install.log
PROGRESS=/var/log/e2e-distinst-progress.log
SERIAL=/dev/ttyS1
DISK=/dev/sda
T=/target

install() {
  set -eu
  # The disc is at /cdrom: casper mounts it there, and on 26.04 Pop's own
  # dracut hook links it there. Its live system is in a folder named after
  # the build.
  LIVE=$(ls -d /cdrom/casper_* | head -n 1)
  [ -f "$LIVE/filesystem.squashfs" ] || { echo "e2e: no live system image in /cdrom"; exit 1; }
  echo "e2e: installing $LIVE/filesystem.squashfs onto $DISK with distinst"
  # A random password nobody ever sees: the harness logs in by SSH key and
  # the desktop logs in by itself. distinst reads it from its standard
  # input when that isn't a terminal. The VM boots with BIOS, so the disk
  # gets an MBR partition table and GRUB, as Pop's installer gives a BIOS
  # machine. distinst's progress bars go to their own log, its messages
  # and errors here. (It drops the line's last character, taking it for
  # the newline, so the password ends with one.) It won't create a user
  # without a picture for the login screen, which it copies from the live
  # system: Pop's own robot face. (A picture it can't copy is skipped.)
  (umask 077 && { tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 32; echo; } >/run/e2e-password)
  if ! distinst \
    --squashfs "$LIVE/filesystem.squashfs" \
    --remove "$LIVE/filesystem.manifest-remove" \
    --hostname "$(cat /e2e/hostname)" \
    --keyboard us \
    --lang en_US.UTF-8 \
    --username e2e \
    --realname "OhMyDebn Tester" \
    --profile_icon /usr/share/pixmaps/faces/pop-robot.png \
    --force-bios \
    --block "$DISK" \
    --new-table "$DISK:msdos" \
    --new "$DISK:primary:start:end:ext4:mount=/:flags=boot" \
    </run/e2e-password >"$PROGRESS"; then
    rm -f /run/e2e-password
    echo "e2e: distinst failed; its last progress:"
    tr '\r' '\n' <"$PROGRESS" | grep . | tail -n 5
    exit 1
  fi
  rm -f /run/e2e-password
  tr '\r' '\n' <"$PROGRESS" | grep . | tail -n 1
  echo "e2e: readying the new system on ${DISK}1"
  mkdir -p "$T"
  mount "${DISK}1" "$T"
  [ -f "$T/etc/os-release" ] || { echo "e2e: ${DISK}1 holds no installed system"; exit 1; }
  sh /e2e/finish.sh
  cp "$LOG" "$PROGRESS" "$T/var/log/"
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
