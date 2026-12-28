#!/bin/sh
#
# install.sh: installs an e2e MX Linux 25 template from MX's live system,
# started at boot by e2e-install (see there). template-mx25.sh put it in
# /e2e with the rest of the install's files.
#
# MX's own installer, minstall, does the install, unattended (--auto),
# with the answers in minstall.conf, in its text interface (see below). It
# installs with the init the live system booted (live-to-installed, which it
# runs, points /sbin/init at it), so template-mx25.sh picks SysV init or systemd on the live boot's
# kernel command line. Then the new system gets what MX doesn't install,
# the SSH server and the QEMU guest agent, from MX's and Debian's archives,
# and debian13/late.sh (late.sh here) readies it for the harness as for
# Debian and Devuan. Then the VM powers off.
#
# Everything is logged to /var/log/e2e-install.log, copied into the new
# system, and to the VM's second serial port, which template-mx25.sh
# writes to a file on the host and shows as the build goes. Its last line
# is E2E-INSTALL-OK or E2E-INSTALL-FAILED, which the builder checks.

LOG=/var/log/e2e-install.log
SERIAL=/dev/ttyS1
M=/mnt/antiX
T=/target

install() {
  set -eu
  echo "e2e: live system booted with $(cat /proc/1/comm) as init"

  # The test user's password is random and kept nowhere: the harness logs
  # in with its SSH key, and sudo needs none. It stays out of this log.
  PASS=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)
  CONF=/run/e2e-minstall.conf
  (umask 077 && sed "s/@USER_PASSWORD@/$PASS/" /e2e/minstall.conf >"$CONF")

  # minstall's window can't run unattended in this version (26.11): its
  # page stack starts on page 7 as saved in its UI file, and the first page
  # switch, back to page 0, turns automatic mode off (gotoPage in
  # minstall.cpp), so it waits on the first page. Its text interface keeps
  # its own page number, which starts at 0, and goes through every page by
  # itself up to the one that installs. It runs on a virtual console
  # (tty8, which the VM's Console shows while it installs), with
  # minstall's session leader made a new session so tty8 is its terminal.
  #
  # The text interface doesn't exit when it's done: it waits for Enter on
  # its last page. With --poweroff, though, it first runs persist-config
  # --shutdown, looking for it in /usr/local/bin first, where MX has none.
  # The one put there marks the install done instead of shutting down, and
  # minstall is stopped then. --mount-keep leaves the new system mounted at
  # /mnt/antiX for what follows, and --no-media-check skips checking the
  # ISO (the build already checked its signature). The install copies the
  # live system, about 10 minutes; a page with an answer minstall rejects
  # would wait for a user forever, so the wait has a limit.
  DONE=/run/e2e-minstall-done
  rm -f "$DONE"
  printf '#!/bin/sh\necho "$*" >%s\n' "$DONE" >/usr/local/bin/persist-config
  chmod 755 /usr/local/bin/persist-config

  echo "e2e: installing with MX's installer (minstall --auto, its text interface on tty8)"
  # Its progress, from its log: status lines are "++ ... ++", failures
  # "-- ... --" (the log also lists every file it copies).
  touch /var/log/minstall.log
  tail -n 0 -F /var/log/minstall.log 2>/dev/null |
    grep --line-buffered -E '(\+\+|--) .* (\+\+|--)$' | sed -u 's/^/minstall: /' &
  chvt 8 || true
  TERM=linux setsid sh -c 'exec minstall --tui --auto --no-media-check --mount-keep --poweroff "$1" <>/dev/tty8 >&0 2>&0' \
    sh "$CONF" &
  PID=$!
  WAITED=0
  while kill -0 "$PID" 2>/dev/null && [ ! -e "$DONE" ]; do
    if grep -q -e '-- FAILED' /var/log/minstall.log || [ "$WAITED" -ge 3600 ]; then
      break
    fi
    sleep 5
    WAITED=$((WAITED + 5))
  done
  kill "$PID" 2>/dev/null || true
  pkill -x minstall || true
  sleep 2
  pkill -f 'tail -n 0 -F /var/log/minstall.lo[g]' || true
  rm -f "$CONF"
  if [ ! -e "$DONE" ] || ! mountpoint -q "$M"; then
    if [ "$WAITED" -ge 3600 ]; then
      echo "e2e: minstall didn't finish in an hour; the end of its log:"
    else
      echo "e2e: minstall failed; the end of its log:"
    fi
    tail -n 80 /var/log/minstall.log || true
    exit 1
  fi
  echo "e2e: minstall finished"

  echo "e2e: readying the new system"
  # late.sh works on /target, as in Debian's installer, with in-target
  # (from /e2e/bin) running commands there. The new system borrows the
  # live system's devices, /run, and its resolv.conf while it installs;
  # its own goes back afterwards, link or file.
  mkdir -p "$T"
  mount --bind "$M" "$T"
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

  # The live system's network may still be coming up.
  tries=0
  until chroot "$T" apt-get update; do
    tries=$((tries + 1))
    [ "$tries" -lt 20 ] || { echo "e2e: apt-get update kept failing"; exit 1; }
    sleep 15
  done
  chroot "$T" env DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server qemu-guest-agent

  PATH=/e2e/bin:$PATH sh /e2e/late.sh

  # MX turns its firewall (ufw) on, denying incoming connections, so the
  # harness couldn't reach the SSH server. The template lets SSH in, as
  # the other distros' templates do by having no firewall; the harness
  # then adds its own rule for the controller before installing OhMyDebn,
  # which keeps both. With ufw marked off for the moment, `ufw allow` only
  # writes the rule to the new system's files, rather than also loading
  # it into the live system's firewall.
  if [ -x "$T/usr/sbin/ufw" ] && [ -f "$T/etc/ufw/ufw.conf" ]; then
    cp -p "$T/etc/ufw/ufw.conf" /run/e2e-ufw.conf
    sed -i 's/^ENABLED=.*/ENABLED=no/' "$T/etc/ufw/ufw.conf"
    chroot "$T" ufw allow 22/tcp
    cp -p /run/e2e-ufw.conf "$T/etc/ufw/ufw.conf"
    grep '^ENABLED=' "$T/etc/ufw/ufw.conf" | sed 's/^/e2e: ufw /'
  fi

  rm -f "$T/usr/sbin/policy-rc.d" "$T/etc/resolv.conf"
  if [ -e "$T/etc/resolv.conf.e2e" ] || [ -L "$T/etc/resolv.conf.e2e" ]; then
    mv "$T/etc/resolv.conf.e2e" "$T/etc/resolv.conf"
  fi
  cp "$LOG" "$T/var/log/"
  for d in run sys proc dev/pts dev; do umount -l "$T/$d"; done
  umount "$T"
  sync
  umount -R "$M"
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
