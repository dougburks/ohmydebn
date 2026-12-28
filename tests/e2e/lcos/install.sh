#!/bin/sh
#
# install.sh: installs an e2e LCOS template from LCOS's live system,
# started at boot by e2e-install (from /etc/boot.d, which LCOS's
# /etc/rc.local runs at the end of the boot). template-lcos.sh put it in
# /e2e with the rest of the install's files.
#
# install.py does what LCOS's installer, Calamares, does (see there). It
# reads Calamares's configuration, which is YAML, so the live system gets
# Python's YAML module first, from Devuan's archive (LCOS's live system
# doesn't have it; Calamares reads YAML in its C++ part). Then the new
# system gets what LCOS doesn't install, the SSH server and the QEMU guest
# agent (and Perl's GNU readline module, see below), and debian13/late.sh
# (late.sh here) readies it for the harness as for Devuan, which LCOS is
# built on. Then the VM powers off.
#
# Everything is logged to /var/log/e2e-install.log, copied into the new
# system, and to the VM's second serial port, which template-lcos.sh
# writes to a file on the host and shows as the build goes. Its last line
# is E2E-INSTALL-OK or E2E-INSTALL-FAILED, which the builder checks.

LOG=/var/log/e2e-install.log
SERIAL=/dev/ttyS1
T=/target

install() {
  set -eu
  echo "e2e: live system booted, $(. /etc/os-release && echo "$PRETTY_NAME")"

  # The test user's password is random and kept nowhere: the harness logs
  # in with its SSH key, and sudo needs none. It stays out of this log.
  (umask 077 && { tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 24; echo; } >/run/e2e-password)

  # The live system's network may still be coming up.
  tries=0
  until apt-get update; do
    tries=$((tries + 1))
    [ "$tries" -lt 20 ] || { echo "e2e: apt-get update kept failing"; exit 1; }
    sleep 15
  done
  DEBIAN_FRONTEND=noninteractive apt-get install -y python3-yaml

  echo "e2e: installing as Calamares would"
  python3 -u /e2e/install.py "$(cat /e2e/hostname)" </run/e2e-password
  rm -f /run/e2e-password
  R=$(cat /run/e2e-root)
  echo "e2e: Calamares's steps done, the new system is at $R"

  echo "e2e: readying the new system"
  # late.sh works on /target, as in Debian's installer, with in-target
  # (from /e2e/bin) running commands there. The new system borrows the
  # live system's devices, /run, and its resolv.conf while it installs;
  # its own goes back afterwards, link or file.
  mkdir -p "$T"
  mount --bind "$R" "$T"
  for d in dev dev/pts proc sys run; do
    mkdir -p "$T/$d"
    mount --bind "/$d" "$T/$d"
  done
  if [ -e "$T/etc/resolv.conf" ] || [ -L "$T/etc/resolv.conf" ]; then
    mv "$T/etc/resolv.conf" "$T/etc/resolv.conf.e2e"
  fi
  cp -L /etc/resolv.conf "$T/etc/resolv.conf"
  # Installing in a chroot must not start the services.
  printf '#!/bin/sh\nexit 101\n' >"$T/usr/sbin/policy-rc.d"
  chmod 755 "$T/usr/sbin/policy-rc.d"

  # Perl's GNU readline module too, for the harness. LCOS's own
  # /etc/default/grub differs from the one ucf recorded (Calamares edits
  # it after the ISO was built), so grub-pc's first upgrade asks what to
  # do with it. Users answer in debconf's dialog, where Enter takes the
  # default (keep it). The harness runs updates without a terminal type,
  # so debconf asks in its text mode, which without this module shows no
  # default and asks again on an empty answer, so the harness's Enter
  # never moves it on.
  chroot "$T" apt-get update
  chroot "$T" env DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server qemu-guest-agent \
    libterm-readline-gnu-perl

  PATH=/e2e/bin:$PATH sh /e2e/late.sh

  rm -f "$T/usr/sbin/policy-rc.d" "$T/etc/resolv.conf"
  if [ -e "$T/etc/resolv.conf.e2e" ] || [ -L "$T/etc/resolv.conf.e2e" ]; then
    mv "$T/etc/resolv.conf.e2e" "$T/etc/resolv.conf"
  fi
  cp "$LOG" "$T/var/log/"
  for d in run sys proc dev/pts dev; do umount -l "$T/$d"; done
  umount "$T"
  # Calamares's last step, umount: everything under the new system's
  # mount point, the system itself last.
  sync
  umount -R "$R"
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
poweroff
