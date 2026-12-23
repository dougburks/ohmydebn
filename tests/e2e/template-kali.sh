#!/bin/bash
#
# template-kali.sh: builds the e2e harness's Kali Linux template, a fresh
# Kali install from its installer ISO with the installer's defaults (Xfce,
# with LightDM, and Kali's default tools, as users start from), as Proxmox
# VM 908 in the e2e pool. Run it as root on the Proxmox host, from a copy
# of the whole tests/e2e folder (it reads kali/ and debian13/ next to it).
# It needs root for the same reasons as template-debian13.sh.
#
# How: it downloads the current Kali installer ISO, verified through
# Kali's signed SHA256SUMS (checked with sqv or gpgv, against Kali's
# archive signing key, whose fingerprint is pinned here), into the ISO
# storage, where it's kept for the next build. Kali's installer is
# Debian's, so this works as template-debian13.sh does: it appends the
# preseed and debian13/'s setup files to the installer's initrd and boots
# a new VM straight into it, with the ISO as its disc, from which the
# install takes every package, as the ISO's own Install entry does. It
# powers the VM off when it's done; the script waits for that, removes the
# installer boot and the disc, and turns the VM into a template. Watch it
# with
#   qm terminal 908        (leave with Ctrl-O)
#
# Usage: template-kali.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-kali --collect bash /root/e2e/template-kali.sh /root/harness.pub
#   journalctl -fu e2e-template-kali
#
# To rebuild, destroy the old template first: qm destroy 908 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-908}"
NAME=tpl-kali
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

# Kali's image server, whose current/ folder is the newest release: the
# checksums' signature is what's trusted.
MIRROR="${E2E_KALI_MIRROR:-https://cdimage.kali.org/current}"
# Kali's archive signing key, which signs the images' SHA256SUMS, as Kali's
# "Downloading Kali Linux" page gives it, and where that page says to get
# it.
KALI_KEY_FPR=827C8569F2518CC677FECA1AED65462EC8D5E4C5
KALI_KEY_URL=https://archive.kali.org/archive-key.asc

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/kali"
WORK=/root/e2e-images/kali

if [ $# -ne 1 ]; then
  echo "Usage: $0 <harness-ssh-public-key-file>" >&2
  exit 1
fi
PUBKEY_FILE="$1"

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip openssl curl sha256sum mount; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# Each prints the fingerprint of the key that made a good signature, which
# must be Kali's: the key file comes from the same web server as the
# images, so a valid signature by any other key it might carry proves
# nothing.
if command -v sqv >/dev/null; then
  signer() { sqv --keyring kali-key.asc --signature-file SHA256SUMS.gpg SHA256SUMS; }
elif command -v gpgv >/dev/null; then
  signer() {
    gpg --dearmor <kali-key.asc >kali-key.gpg &&
      gpgv --status-fd 1 --keyring ./kali-key.gpg SHA256SUMS.gpg SHA256SUMS 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so Kali's signature can't be checked." >&2
  exit 1
fi
for f in "$FILES/preseed.cfg" "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.service"; do
  [ -s "$f" ] || { echo "Missing $f: copy the whole tests/e2e folder." >&2; exit 1; }
done
[ -s "$PUBKEY_FILE" ] && grep -q '^ssh-' "$PUBKEY_FILE" ||
  { echo "$PUBKEY_FILE isn't an SSH public key." >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then
  echo "VM $VMID already exists. To rebuild it: qm destroy $VMID --purge" >&2
  exit 1
fi

step() { echo; echo "==> $*"; }

# --- Download and verify the ISO ---------------------------------------------

step "Kali Linux installer ISO, verified against Kali's signed checksums"
mkdir -p "$WORK"
cd "$WORK"
rm -f SHA256SUMS SHA256SUMS.gpg kali-key.asc kali-key.gpg
curl -fsSL --proto '=https' -O "$MIRROR/SHA256SUMS" -O "$MIRROR/SHA256SUMS.gpg"
curl -fsSL --proto '=https' -o kali-key.asc "$KALI_KEY_URL"
SIGNER=$(signer || true)
if [ "$SIGNER" != "$KALI_KEY_FPR" ]; then
  echo "Kali's SHA256SUMS isn't signed by Kali's archive key ($KALI_KEY_FPR)." >&2
  exit 1
fi
echo "SHA256SUMS signature OK (key $KALI_KEY_FPR)"

# The full installer for amd64 (not netinst, purple or everything).
ISO=$(awk '$2 ~ /^kali-linux-[0-9]+\.[0-9]+[a-z]?-installer-amd64\.iso$/ { print $2 }' SHA256SUMS | sort -V | tail -1)
[ -n "$ISO" ] || { echo "No Kali installer ISO for amd64 in $MIRROR/SHA256SUMS." >&2; exit 1; }
RELEASE=$(echo "$ISO" | sed 's/^kali-linux-\(.*\)-installer-amd64\.iso$/\1/')
ISO_HASH=$(awk -v want="$ISO" '$2 == want { print $1; exit }' SHA256SUMS)
ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 4 GB)"
  curl -fL --proto '=https' --retry 3 -o "$ISO_PATH.part" "$MIRROR/$ISO"
  echo "$ISO_HASH  $ISO_PATH.part" | sha256sum -c -
  mv "$ISO_PATH.part" "$ISO_PATH"
fi

# --- The installer's kernel, with the preseed in its initrd -------------------

step "Installer kernel, and its initrd with the preseed"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
# The text installer (install.amd/initrd.gz), not the graphical one
# (install.amd/gtk/), so its screens show on the serial console.
cp "$MNT/install.amd/vmlinuz" "$WORK/vmlinuz"
cp "$MNT/install.amd/initrd.gz" "$WORK/initrd.gz"
# The kernel arguments of the ISO's own Install entry, which load Kali's
# answers from the disc and pick Xfce, less the screen mode, which a
# serial console has no use for. What follows --- goes to the installed
# system's boot.
BOOT_ARGS=$(awk '$1 == "menuentry" { install = ($0 ~ /'"'"'Install'"'"'/) }
  install && $1 == "linux" { $1 = ""; $2 = ""; print; exit }' "$MNT/boot/grub/grub.cfg" |
  tr ' ' '\n' | grep -v -e '^vga=' -e '^$' | xargs)
case "$BOOT_ARGS" in
*simple-cdd/profiles=*" --- "* | *simple-cdd/profiles=*" ---") ;;
*) echo "The ISO's Install entry has unexpected arguments: $BOOT_ARGS" >&2; exit 1 ;;
esac
# The installer's own arguments go before ---.
INSTALLER_ARGS="${BOOT_ARGS%% ---*}"
TARGET_ARGS="${BOOT_ARGS#* ---}"
umount "$MNT"
echo "ISO boot arguments: $BOOT_ARGS"

# A random password for the test user that nobody ever sees; the preseed
# only takes its hash. The SSH key without its comment, which could hold
# anything. The hash has no | in it ([./0-9A-Za-z$]), so | is a safe sed
# delimiter.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
sed "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" "$FILES/preseed.cfg" >"$EXTRA/preseed.cfg"
mkdir "$EXTRA/e2e"
cp "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.service" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.gz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Kali Linux $RELEASE with Xfce ($ISO), built by tests/e2e/template-kali.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append 'auto=true priority=critical $INSTALLER_ARGS console=ttyS0,115200n8 ---$TARGET_ARGS'"
qm start "$VMID"

step "Installing (up to $INSTALL_TIMEOUT_MIN minutes; watch with: qm terminal $VMID, leave with Ctrl-O)"
START=$SECONDS
while [ "$(qm status "$VMID" | awk '{print $2}')" = running ]; do
  if ((SECONDS - START > INSTALL_TIMEOUT_MIN * 60)); then
    echo "Still installing after $INSTALL_TIMEOUT_MIN minutes: the installer is probably" >&2
    echo "waiting on a question. Look with: qm terminal $VMID" >&2
    echo "The VM is left as it is; destroy it with: qm destroy $VMID --purge" >&2
    exit 1
  fi
  sleep 15
done
MINUTES=$(((SECONDS - START) / 60))
# A stop within a few minutes is a failed install, not a finished one.
if [ "$MINUTES" -lt 5 ]; then
  echo "The VM stopped after $MINUTES minutes, too soon for an install. Start it and" >&2
  echo "look with qm terminal $VMID, or destroy it: qm destroy $VMID --purge" >&2
  exit 1
fi
echo "Installed in $MINUTES minutes."

# --- Make it a template ------------------------------------------------------

step "Template"
# Boot from the disk from now on, without the ISO. The initrd with the
# preseed holds the test user's password hash: it goes too.
qm set "$VMID" --delete args,ide2
rm -f "$WORK/initrd-e2e" "$WORK/extra.gz"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
