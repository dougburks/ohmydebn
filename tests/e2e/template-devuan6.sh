#!/bin/bash
#
# template-devuan6.sh: builds the e2e harness's Devuan 6 (Excalibur)
# template, a fresh install from Devuan's desktop installer ISO with the
# installer's defaults (SysV init, Xfce, with SLiM), as Proxmox VM 910 in
# the e2e pool. It was the harness's first template without systemd. Run it as
# root on the Proxmox host, from a copy of the whole tests/e2e folder (it
# reads devuan6/ and debian13/ next to it). It needs root for the same
# reasons as template-debian13.sh.
#
# How: it downloads the newest Devuan 6 desktop ISO, verified through
# Devuan's signed SHA256SUMS.txt (checked with sqv or gpgv, against the
# signing key pinned here), into the ISO storage, where it's kept for the
# next build. Devuan's installer is Debian's, so this works as
# template-debian13.sh does: it appends the preseed and debian13/'s setup
# files to the installer's initrd and boots a new VM straight into it, with
# the ISO as its disc. The ISO's own boot menu loads a small loader
# (preamble.gz) that unpacks the real initrd from the disc; this boots the
# real one directly, so the files appended to it are there. It powers the
# VM off when it's done; the script waits for that, removes the installer
# boot and the disc, and turns the VM into a template. Watch it with
#   qm terminal 910        (leave with Ctrl-O)
#
# Usage: template-devuan6.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-devuan6 --collect bash /root/e2e/template-devuan6.sh /root/harness.pub
#   journalctl -fu e2e-template-devuan6
#
# To rebuild, destroy the old template first: qm destroy 910 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-910}"
NAME=tpl-devuan6
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

# Devuan's file server: the checksums' signature is what's trusted.
MIRROR="${E2E_DEVUAN_MIRROR:-https://files.devuan.org/devuan_excalibur/installer-iso}"
# The key that signs Devuan 6's SHA256SUMS.txt, from Devuan's
# devuan-devs.gpg, the keyring its install guide verifies images with.
# Devuan publishes no fingerprint elsewhere, and the signer has changed
# between releases (Devuan 5's images were signed by another developer's
# key), so a point release signed by another key stops the build: check
# the new signer is in devuan-devs.gpg and pin it here.
DEVUAN_KEY_FPR=185E56E98DA03B6CEADAC81983161D4768BE620B
DEVUAN_KEY_URL=https://files.devuan.org/devuan-devs.gpg

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/devuan6"
WORK=/root/e2e-images/devuan6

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
# must be the pinned one: devuan-devs.gpg holds many developers' keys, and
# a valid signature by any other proves nothing.
if command -v sqv >/dev/null; then
  signer() { sqv --keyring devuan-devs.gpg --signature-file SHA256SUMS.txt.asc SHA256SUMS.txt; }
elif command -v gpgv >/dev/null; then
  signer() {
    gpgv --status-fd 1 --keyring ./devuan-devs.gpg SHA256SUMS.txt.asc SHA256SUMS.txt 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so Devuan's signature can't be checked." >&2
  exit 1
fi
for f in "$FILES/preseed.cfg" "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.init"; do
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

step "Devuan 6 desktop ISO, verified against Devuan's signed checksums"
mkdir -p "$WORK"
cd "$WORK"
rm -f SHA256SUMS.txt SHA256SUMS.txt.asc devuan-devs.gpg
curl -fsSL --proto '=https' -O "$MIRROR/SHA256SUMS.txt" -O "$MIRROR/SHA256SUMS.txt.asc"
curl -fsSL --proto '=https' -o devuan-devs.gpg "$DEVUAN_KEY_URL"
SIGNER=$(signer || true)
if [ "$SIGNER" != "$DEVUAN_KEY_FPR" ]; then
  echo "Devuan's SHA256SUMS.txt isn't signed by the pinned key ($DEVUAN_KEY_FPR)," >&2
  echo "but by ${SIGNER:-no key in devuan-devs.gpg}. See DEVUAN_KEY_FPR in $0." >&2
  exit 1
fi
echo "SHA256SUMS.txt signature OK (key $DEVUAN_KEY_FPR)"

# The desktop ISO, which installs a desktop without the network.
ISO=$(awk '$2 ~ /^devuan_excalibur_6\.[0-9.]+_amd64_desktop\.iso$/ { print $2 }' SHA256SUMS.txt | sort -V | tail -1)
[ -n "$ISO" ] || { echo "No Devuan 6 desktop ISO for amd64 in $MIRROR/SHA256SUMS.txt." >&2; exit 1; }
RELEASE=$(echo "$ISO" | sed 's/^devuan_excalibur_\(.*\)_amd64_desktop\.iso$/\1/')
ISO_HASH=$(awk -v want="$ISO" '$2 == want { print $1; exit }' SHA256SUMS.txt)
ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 4.6 GB)"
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
for f in boot/isolinux/linux boot/isolinux/initrd.gz; do
  [ -s "$MNT/$f" ] || { echo "$ISO has no $f: its layout has changed." >&2; exit 1; }
done
cp "$MNT/boot/isolinux/linux" "$WORK/linux"
cp "$MNT/boot/isolinux/initrd.gz" "$WORK/initrd.gz"
umount "$MNT"

# A random password for the test user that nobody ever sees; the preseed
# only takes its hash. The SSH key without its comment, which could hold
# anything. The hash has no | in it ([./0-9A-Za-z$]), so | is a safe sed
# delimiter.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
sed "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" "$FILES/preseed.cfg" >"$EXTRA/preseed.cfg"
mkdir "$EXTRA/e2e"
cp "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.init" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the installer's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.gz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Devuan $RELEASE with Xfce and SysV init ($ISO), built by tests/e2e/template-devuan6.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/linux -initrd $WORK/initrd-e2e -append 'auto=true priority=critical console=ttyS0,115200n8 ---'"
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
