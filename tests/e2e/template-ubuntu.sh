#!/bin/bash
#
# template-ubuntu.sh: builds an e2e harness template of an Ubuntu LTS
# release, a fresh Ubuntu Desktop install (GNOME, as users start from), in
# the e2e pool: Ubuntu 24.04 as VM 901 (tpl-ubuntu2404), 26.04 as VM 902
# (tpl-ubuntu2604). Run it as root on the Proxmox host, from a copy of the
# whole tests/e2e folder (it reads ubuntu/ next to it). It needs root for
# the same reasons as template-debian13.sh.
#
# How: it downloads the release's newest Desktop ISO, verified through Ubuntu's
# signed SHA256SUMS (checked with sqv or gpgv against Ubuntu's keys from
# Debian's ubuntu-keyring package), into the ISO storage, where it's kept
# for the next build. It writes the autoinstall answers onto a small
# "cidata" disc for cloud-init, and boots a new VM with both discs straight
# into the ISO's own kernel with "autoinstall" added, which skips the
# installer's confirmation. The install runs unattended, needs DHCP on the
# bridge, and powers the VM off when it's done (QEMU's -no-reboot turns a
# reboot into a stop too, since a reboot would start the installer again).
# The script waits for that, removes the installer boot and the discs, and
# turns the VM into a template. Watch it in the VM's Console in the
# Proxmox web UI.
#
# Usage: template-ubuntu.sh <24.04|26.04> <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell, and stopped
# a build halfway once), and follow its output from any shell:
#   systemd-run --unit=e2e-template-ubuntu2604 --collect bash /root/e2e/template-ubuntu.sh 26.04 /root/harness.pub
#   journalctl -fu e2e-template-ubuntu2604
#
# To rebuild, destroy the old template first, such as: qm destroy 902 --purge

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "Usage: $0 <24.04|26.04> <harness-ssh-public-key-file>" >&2
  exit 1
fi
RELEASE="$1"
PUBKEY_FILE="$2"
case "$RELEASE" in
24.04) DEFAULT_VMID=901 ;;
26.04) DEFAULT_VMID=902 ;;
*)
  echo "Unknown release '$RELEASE': this builds Ubuntu 24.04 or 26.04." >&2
  exit 1
  ;;
esac
SHORT="ubuntu${RELEASE//./}"

VMID="${E2E_TEMPLATE_VMID:-$DEFAULT_VMID}"
NAME=tpl-$SHORT
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

RELEASES=https://releases.ubuntu.com/$RELEASE
KEYRING=/usr/share/keyrings/ubuntu-archive-keyring.gpg
CIDATA_ISO=e2e-$SHORT-cidata.iso

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/ubuntu"
WORK=/root/e2e-images/$SHORT

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm genisoimage openssl curl sha256sum base64 mount; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# Ubuntu signs its ISO checksums with its CD image key, which Debian's
# ubuntu-keyring package carries in ubuntu-archive-keyring.gpg.
[ -s "$KEYRING" ] ||
  { echo "No Ubuntu keyring at $KEYRING. Install it with: apt install ubuntu-keyring" >&2; exit 1; }
if command -v sqv >/dev/null; then
  verify_sums() { sqv --keyring "$KEYRING" --signature-file SHA256SUMS.gpg SHA256SUMS >/dev/null; }
elif command -v gpgv >/dev/null; then
  verify_sums() { gpgv --keyring "$KEYRING" SHA256SUMS.gpg SHA256SUMS; }
else
  echo "Neither sqv nor gpgv is installed, so Ubuntu's signature can't be checked." >&2
  exit 1
fi
for f in autoinstall.yaml late.sh; do
  [ -s "$FILES/$f" ] || { echo "Missing $FILES/$f: copy the whole tests/e2e folder." >&2; exit 1; }
done
[ -s "$PUBKEY_FILE" ] && grep -q '^ssh-' "$PUBKEY_FILE" ||
  { echo "$PUBKEY_FILE isn't an SSH public key." >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then
  echo "VM $VMID already exists. To rebuild it: qm destroy $VMID --purge" >&2
  exit 1
fi

step() { echo; echo "==> $*"; }

# --- Download and verify the ISO ---------------------------------------------

step "Ubuntu $RELEASE Desktop ISO, verified against Ubuntu's signed checksums"
mkdir -p "$WORK"
cd "$WORK"
rm -f SHA256SUMS SHA256SUMS.gpg
curl -fsSL --proto '=https' -O "$RELEASES/SHA256SUMS" -O "$RELEASES/SHA256SUMS.gpg"
verify_sums || { echo "Ubuntu's SHA256SUMS signature didn't verify against $KEYRING." >&2; exit 1; }
echo "SHA256SUMS signature OK"

# The newest point release's desktop ISO; lines read "<hash> *<file>".
ISO=$(sed -n "s/^[0-9a-f]\{64\} \*\(ubuntu-${RELEASE//./\\.}[.0-9]*-desktop-amd64\.iso\)\$/\1/p" SHA256SUMS | sort -V | tail -1)
[ -n "$ISO" ] || { echo "No $RELEASE desktop ISO in SHA256SUMS." >&2; exit 1; }
ISO_HASH=$(awk -v want="*$ISO" '$2 == want { print $1; exit }' SHA256SUMS)
ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 6 GB)"
  curl -fL --proto '=https' --retry 3 -o "$ISO_PATH.part" "$RELEASES/$ISO"
  echo "$ISO_HASH  $ISO_PATH.part" | sha256sum -c -
  mv "$ISO_PATH.part" "$ISO_PATH"
fi

# --- The installer's kernel, and the autoinstall disc ------------------------

step "Installer kernel and the autoinstall answers"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
cp "$MNT/casper/vmlinuz" "$MNT/casper/initrd" "$WORK/"
# The kernel arguments of the ISO's own first boot entry, so this boot
# starts the live system the way the ISO's menu would.
BOOT_ARGS=$(awk '$1 == "linux" && $2 ~ /\/casper\/vmlinuz$/ { $1 = ""; $2 = ""; print; exit }' "$MNT/boot/grub/grub.cfg" | xargs)
umount "$MNT"
echo "ISO boot arguments: ${BOOT_ARGS:-none}"

# A random password for the test user that nobody ever sees; autoinstall
# only takes its hash. The SSH key without its comment, which could hold
# anything. The hostname says which release a clone is.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
AUTHORIZED_KEY=$(awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE")
LATE_SH_BASE64=$(base64 -w0 "$FILES/late.sh")
# None of them has a | in it (hash: [./0-9A-Za-z$]; key and base64:
# [+/=0-9A-Za-z -]; hostname: [0-9a-z]), so | is a safe sed delimiter.
sed -e "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" -e "s|@AUTHORIZED_KEY@|$AUTHORIZED_KEY|" \
  -e "s|@LATE_SH_BASE64@|$LATE_SH_BASE64|" -e "s|@HOSTNAME@|$SHORT|" \
  "$FILES/autoinstall.yaml" >"$EXTRA/user-data"
printf 'instance-id: e2e-%s\nlocal-hostname: %s\n' "$VMID" "$SHORT" >"$EXTRA/meta-data"
CIDATA_PATH=$(pvesm path "$ISO_STORAGE:iso/$CIDATA_ISO")
genisoimage -quiet -output "$CIDATA_PATH" -volid cidata -joliet -rock "$EXTRA/user-data" "$EXTRA/meta-data"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Ubuntu $RELEASE Desktop ($ISO), built by tests/e2e/template-ubuntu.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --ide3 "$ISO_STORAGE:iso/$CIDATA_ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd -append 'autoinstall $BOOT_ARGS'"
qm start "$VMID"

step "Installing (up to $INSTALL_TIMEOUT_MIN minutes; watch it in VM $VMID's Console in the web UI)"
START=$SECONDS
while [ "$(qm status "$VMID" | awk '{print $2}')" = running ]; do
  if ((SECONDS - START > INSTALL_TIMEOUT_MIN * 60)); then
    echo "Still installing after $INSTALL_TIMEOUT_MIN minutes: look at VM $VMID's Console" >&2
    echo "in the web UI. The VM is left as it is; destroy it with: qm destroy $VMID --purge" >&2
    exit 1
  fi
  sleep 15
done
MINUTES=$(((SECONDS - START) / 60))
# A stop within a few minutes is a failed install, not a finished one.
if [ "$MINUTES" -lt 5 ]; then
  echo "The VM stopped after $MINUTES minutes, too soon for an install. Start it from the" >&2
  echo "web UI with its Console open to see why, or destroy it: qm destroy $VMID --purge" >&2
  exit 1
fi
echo "Installed in $MINUTES minutes."

# --- Make it a template ------------------------------------------------------

step "Template"
# Boot from the disk from now on, with neither disc: the answers disc
# holds the test user's password hash.
qm set "$VMID" --delete args,ide2,ide3
rm -f "$CIDATA_PATH"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
