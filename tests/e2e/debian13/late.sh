#!/bin/sh
#
# late.sh: the preseed's late_command for the e2e Debian 13, Kali Linux
# and Devuan 6 templates. Runs in the installer's environment (busybox sh,
# so plain POSIX sh) at the end of the install, with the new system
# mounted at /target. Its companion files sit next to it under /e2e in the
# initrd.
#
# It turns the fresh install into a test template:
#   - the harness's SSH key for the test user, and passwordless sudo (the
#     harness runs install.sh --yes unattended, and its sudo calls can't
#     answer a password prompt)
#   - the login manager logs the test user in by itself, so each clone
#     boots straight into a desktop session the harness can check: LightDM
#     on Debian (Cinnamon), Kali and MX (Xfce), SLiM on Devuan (Xfce)
#   - no machine ID and no SSH host keys, so every clone makes its own on
#     first boot instead of sharing the template's
#
# mx25/install.sh runs it too, for MX Linux 25, with the new system
# bind-mounted at /target and an in-target that runs commands there.
#
# Debian and Kali boot with systemd, Devuan with SysV init, and MX with
# either, so the boot steps come in both kinds, picked by the init the new
# system boots: /sbin/init is a link to systemd on Debian and Kali, and on
# MX a link to the one it was installed with (MX has systemd installed
# either way, so systemctl being there says nothing).

set -eu

T=/target
U=e2e
SYSTEMD=""
# (ls -l, in case the installer's busybox has no readlink: it shows a
# link's target after "->", and a file, Devuan's init, without one.)
case "$(ls -l "$T/sbin/init" 2>/dev/null)" in
*'-> '*systemd*) SYSTEMD=yes ;;
esac

echo "$U ALL=(ALL) NOPASSWD:ALL" >"$T/etc/sudoers.d/e2e"
chmod 440 "$T/etc/sudoers.d/e2e"

mkdir -p "$T/home/$U/.ssh"
cp /e2e/authorized_keys "$T/home/$U/.ssh/authorized_keys"
chmod 700 "$T/home/$U/.ssh"
chmod 600 "$T/home/$U/.ssh/authorized_keys"
in-target chown -R "$U:$U" "/home/$U/.ssh"

# Only for the login manager the system has: a LightDM folder on a system
# without LightDM would change what installing OhMyDebn does there.
if [ -d "$T/etc/lightdm" ]; then
  mkdir -p "$T/etc/lightdm/lightdm.conf.d"
  printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$U" \
    >"$T/etc/lightdm/lightdm.conf.d/50-e2e-autologin.conf"
fi
# SLiM reads one file, which ships both settings commented out.
if [ -f "$T/etc/slim.conf" ]; then
  sed -i -E '/^[#[:space:]]*(default_user|auto_login)[[:space:]]/d' "$T/etc/slim.conf"
  printf 'default_user        %s\nauto_login          yes\n' "$U" >>"$T/etc/slim.conf"
fi

if [ -n "$SYSTEMD" ]; then
  # An empty /etc/machine-id makes systemd generate a new one on first
  # boot. /var/lib/dbus/machine-id is normally a link to it; a copy would
  # go stale.
  : >"$T/etc/machine-id"
  [ -L "$T/var/lib/dbus/machine-id" ] || rm -f "$T/var/lib/dbus/machine-id"
else
  # Without systemd, D-Bus's init script makes the machine ID at boot
  # (dbus-uuidgen --ensure), in /var/lib/dbus/machine-id. /etc/machine-id,
  # which elogind and others read, becomes a link to it, so both are the
  # clone's own; a copy of the template's would stay behind.
  rm -f "$T/var/lib/dbus/machine-id"
  if [ ! -L "$T/etc/machine-id" ]; then
    rm -f "$T/etc/machine-id"
    ln -s /var/lib/dbus/machine-id "$T/etc/machine-id"
  fi
fi

rm -f "$T"/etc/ssh/ssh_host_*
if [ -n "$SYSTEMD" ]; then
  cp /e2e/e2e-ssh-host-keys.service "$T/etc/systemd/system/"
  in-target systemctl enable e2e-ssh-host-keys.service
  # Kali installs the SSH server without starting it at boot, as it does
  # every network service; the harness needs it. (Debian's already is.)
  in-target systemctl enable ssh.service
else
  cp /e2e/e2e-ssh-host-keys.init "$T/etc/init.d/e2e-ssh-host-keys"
  chmod 755 "$T/etc/init.d/e2e-ssh-host-keys"
  in-target update-rc.d e2e-ssh-host-keys defaults
fi
