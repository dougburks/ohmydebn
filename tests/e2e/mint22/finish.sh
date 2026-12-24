#!/bin/sh
#
# finish.sh: the last install step of the e2e Linux Mint, LMDE, Zorin OS
# and Pop!_OS templates, run in the live system once the new system is
# installed at /target: for Mint 22 by Ubiquity (ubiquity/success_command
# in preseed.cfg), for Zorin OS 18 by zorin18/success.sh, which Ubiquity
# runs, for Mint 27 and LMDE 7 by mint27/install.sh, and for Pop!_OS by
# popos/install.sh. The template builders put it in the initrd, with
# ubuntu/late.sh and the harness's SSH key, under /e2e. template-parrot7.sh runs it on the Proxmox host instead, on
# Parrot's VM image mounted there, naming the new system and the files'
# folder in E2E_TARGET and E2E_FILES.
#
# These ISOs have neither the SSH server nor the QEMU guest agent, so it
# installs both in the new system from Mint's and Ubuntu's archives, gives
# the test user the harness's key, and then runs ubuntu/late.sh there,
# which does the rest as for Ubuntu (passwordless sudo, autologin,
# a new machine ID and SSH host keys for each clone). Its output goes to
# /var/log/e2e-finish.log in the new system.

set -eu

T="${E2E_TARGET:-/target}"
E="${E2E_FILES:-/e2e}"
U=e2e
exec >>"$T/var/log/e2e-finish.log" 2>&1
set -x

# The new system needs the live one's devices, and its /run. For name
# resolution it borrows the live system's resolv.conf while it installs:
# the new system's own may point at a resolver that isn't running in the
# chroot, or be empty (LMDE has no systemd-resolved). Its own goes back
# afterwards, link or file.
for d in dev dev/pts proc sys run; do
  mkdir -p "$T/$d"
  mount --bind "/$d" "$T/$d"
done
if [ -e "$T/etc/resolv.conf" ] || [ -L "$T/etc/resolv.conf" ]; then
  mv "$T/etc/resolv.conf" "$T/etc/resolv.conf.e2e"
fi
cp -L /etc/resolv.conf "$T/etc/resolv.conf"
cleanup() {
  rm -f "$T/usr/sbin/policy-rc.d" "$T/root/e2e-late.sh" "$T/etc/resolv.conf"
  if [ -e "$T/etc/resolv.conf.e2e" ] || [ -L "$T/etc/resolv.conf.e2e" ]; then
    mv "$T/etc/resolv.conf.e2e" "$T/etc/resolv.conf"
  fi
  for d in run sys proc dev/pts dev; do umount -l "$T/$d" 2>/dev/null || true; done
}
trap cleanup EXIT

# Installing in a chroot must not start the services.
printf '#!/bin/sh\nexit 101\n' >"$T/usr/sbin/policy-rc.d"
chmod 755 "$T/usr/sbin/policy-rc.d"
chroot "$T" apt-get update
chroot "$T" env DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server qemu-guest-agent

install -d -m 700 "$T/home/$U/.ssh"
install -m 600 "$E/authorized_keys" "$T/home/$U/.ssh/authorized_keys"
chroot "$T" chown -R "$U:$U" "/home/$U/.ssh"

cp "$E/late.sh" "$T/root/e2e-late.sh"
chroot "$T" sh /root/e2e-late.sh
