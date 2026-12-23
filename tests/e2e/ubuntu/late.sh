#!/bin/sh
#
# late.sh: the last step of the e2e Ubuntu templates' install, run
# inside the new system (autoinstall's late-commands, through curtin
# in-target). template-ubuntu.sh carries it in autoinstall.yaml. The Linux
# Mint, LMDE, Zorin OS and Parrot templates run it too, from
# mint22/finish.sh.
#
# It turns the fresh install into a test template, as debian13/late.sh
# does for Debian:
#   - passwordless sudo for the test user (the harness runs install.sh
#     --yes unattended, and its sudo calls can't answer a password prompt);
#     its SSH key comes from autoinstall's ssh section
#   - the test user is logged in automatically, so each clone boots
#     straight into a desktop session the harness can check: by GDM, which
#     Ubuntu Desktop uses, by LightDM, which Mint uses, and which
#     installing OhMyDebn (whose Cinnamon comes with LightDM) could make
#     Ubuntu's login manager (Parrot's image uses it too), and by SDDM,
#     which Parrot also ships
#   - no machine ID and no SSH host keys, so every clone makes its own on
#     first boot instead of sharing the template's

set -eu

U=e2e

echo "$U ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/e2e
chmod 440 /etc/sudoers.d/e2e

# GDM reads automatic login from the [daemon] section of custom.conf,
# where Ubuntu ships the two settings commented out.
GDM_CONF=/etc/gdm3/custom.conf
if [ -f "$GDM_CONF" ]; then
  sed -i '/^[#[:space:]]*AutomaticLogin/d' "$GDM_CONF"
  sed -i "/^\[daemon\]/a AutomaticLoginEnable=true\nAutomaticLogin=$U" "$GDM_CONF"
fi
mkdir -p /etc/lightdm/lightdm.conf.d
printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$U" \
  >/etc/lightdm/lightdm.conf.d/50-e2e-autologin.conf
# SDDM logs into a session it's told, for a user without a last session:
# Plasma's own default, Wayland where it has it. /etc/sddm.conf overrides
# sddm.conf.d, so an autologin user set there is commented out.
if [ -x /usr/bin/sddm ]; then
  session=""
  for s in /usr/share/wayland-sessions/plasma.desktop /usr/share/xsessions/plasmax11.desktop \
    /usr/share/xsessions/plasma.desktop; do
    [ -e "$s" ] && { session=$(basename "$s" .desktop); break; }
  done
  mkdir -p /etc/sddm.conf.d
  printf '[Autologin]\nUser=%s\nSession=%s\n' "$U" "$session" \
    >/etc/sddm.conf.d/50-e2e-autologin.conf
  [ ! -f /etc/sddm.conf ] || sed -i 's/^\(User\|Session\)=/#&/' /etc/sddm.conf
fi

# An empty /etc/machine-id makes systemd generate a new one on first boot.
# /var/lib/dbus/machine-id is normally a link to it; a copy would go stale.
: >/etc/machine-id
[ -L /var/lib/dbus/machine-id ] || rm -f /var/lib/dbus/machine-id

# New host keys on each clone's first boot. Ubuntu starts sshd from
# ssh.socket, so the keys must exist before either. A service normally
# waits for basic.target, which waits for every socket, ssh.socket
# included: ordering it before ssh.socket as well made a loop, which
# systemd broke by dropping sockets.target. So it runs early in boot
# instead, with only the root filesystem mounted.
rm -f /etc/ssh/ssh_host_*
cat >/etc/systemd/system/e2e-ssh-host-keys.service <<'UNIT'
[Unit]
Description=Generate SSH host keys for this e2e test VM
DefaultDependencies=no
After=local-fs.target
Before=sockets.target ssh.socket ssh.service shutdown.target
Conflicts=shutdown.target
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key

[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A

[Install]
WantedBy=multi-user.target
UNIT
systemctl enable e2e-ssh-host-keys.service
