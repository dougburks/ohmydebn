#!/bin/sh
#
# late.sh: the preseed's late_command for the e2e Debian 13 and Kali Linux
# templates. Runs in the installer's environment (busybox sh, so plain
# POSIX sh) at the end of the install, with the new system mounted at
# /target. Its companion files sit next to it under /e2e in the initrd.
#
# It turns the fresh install into a test template:
#   - the harness's SSH key for the test user, and passwordless sudo (the
#     harness runs install.sh --yes unattended, and its sudo calls can't
#     answer a password prompt)
#   - LightDM logs the test user in by itself, so each clone boots straight
#     into a desktop session the harness can check (Cinnamon on Debian,
#     Xfce on Kali)
#   - no machine ID and no SSH host keys, so every clone makes its own on
#     first boot instead of sharing the template's

set -eu

T=/target
U=e2e

echo "$U ALL=(ALL) NOPASSWD:ALL" >"$T/etc/sudoers.d/e2e"
chmod 440 "$T/etc/sudoers.d/e2e"

mkdir -p "$T/home/$U/.ssh"
cp /e2e/authorized_keys "$T/home/$U/.ssh/authorized_keys"
chmod 700 "$T/home/$U/.ssh"
chmod 600 "$T/home/$U/.ssh/authorized_keys"
in-target chown -R "$U:$U" "/home/$U/.ssh"

mkdir -p "$T/etc/lightdm/lightdm.conf.d"
printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$U" \
  >"$T/etc/lightdm/lightdm.conf.d/50-e2e-autologin.conf"

# An empty /etc/machine-id makes systemd generate a new one on first boot.
# /var/lib/dbus/machine-id is normally a link to it; a copy would go stale.
: >"$T/etc/machine-id"
[ -L "$T/var/lib/dbus/machine-id" ] || rm -f "$T/var/lib/dbus/machine-id"

rm -f "$T"/etc/ssh/ssh_host_*
cp /e2e/e2e-ssh-host-keys.service "$T/etc/systemd/system/"
in-target systemctl enable e2e-ssh-host-keys.service
# Kali installs the SSH server without starting it at boot, as it does
# every network service; the harness needs it. (Debian's already is.)
in-target systemctl enable ssh.service
