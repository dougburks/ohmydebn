#!/bin/bash
#
# template-mint22.sh: builds the e2e harness's Linux Mint 22 template, a
# fresh Linux Mint 22 Cinnamon install (Mint's own Cinnamon, with LightDM,
# as users start from), as Proxmox VM 903 in the e2e pool. Run it as root
# on the Proxmox host, from a copy of the whole tests/e2e folder (it reads
# mint22/ and ubuntu/late.sh next to it). It needs root for the same
# reasons as template-debian13.sh.
#
# How: it downloads the newest Mint 22.x Cinnamon ISO, verified through
# Mint's signed sha256sum.txt (checked with sqv or gpgv, against Mint's ISO
# signing key, whose fingerprint is pinned here), into the ISO storage,
# where it's kept for the next build. It appends the preseed and the setup
# files to the ISO's initrd, as template-debian13.sh does, and boots a new
# VM straight into the ISO's own kernel with automatic-ubiquity added:
# Mint 22's installer is Ubuntu's Ubiquity, which then installs with the
# preseed's answers and asks nothing. It powers the VM off when it's done
# (QEMU's -no-reboot turns a reboot into a stop too). The script waits for
# that, removes the installer boot and the disc, and turns the VM into a
# template. Watch it in the VM's Console in the Proxmox web UI.
#
# Usage: template-mint22.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-mint22 --collect bash /root/e2e/template-mint22.sh /root/harness.pub
#   journalctl -fu e2e-template-mint22
#
# To rebuild, destroy the old template first: qm destroy 903 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-903}"
NAME=tpl-mint22
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

# Any Linux Mint mirror: the checksums' signature is what's trusted.
MIRROR="${E2E_MINT_MIRROR:-https://mirrors.kernel.org/linuxmint/stable}"
# Linux Mint ISO Signing Key, as Mint's installation guide gives it
# (linuxmint-installation-guide.readthedocs.io, "Verify your ISO image").
MINT_KEY_FPR=27DEB15644C6B3CF3BD7D291300F846BA25BAE09
KEYSERVER=https://keyserver.ubuntu.com

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/mint22"
WORK=/root/e2e-images/mint22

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
# must be Mint's: the key itself comes from a keyserver, so a valid
# signature by any other key it might carry proves nothing.
if command -v sqv >/dev/null; then
  signer() { sqv --keyring mint-key.asc --signature-file sha256sum.txt.gpg sha256sum.txt; }
elif command -v gpgv >/dev/null; then
  signer() {
    gpg --dearmor <mint-key.asc >mint-key.gpg &&
      gpgv --status-fd 1 --keyring ./mint-key.gpg sha256sum.txt.gpg sha256sum.txt 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so Mint's signature can't be checked." >&2
  exit 1
fi
for f in "$FILES/preseed.cfg" "$FILES/finish.sh" "$HERE/ubuntu/late.sh"; do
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

step "Linux Mint 22 Cinnamon ISO, verified against Mint's signed checksums"
mkdir -p "$WORK"
cd "$WORK"
# The newest 22.x release folder on the mirror ("22/", "22.1/", ...).
RELEASE=$(curl -fsSL --proto '=https' "$MIRROR/" | grep -o 'href="22\(\.[0-9]*\)\?/"' |
  sed 's/href="\(.*\)\/"/\1/' | sort -uV | tail -1)
[ -n "$RELEASE" ] || { echo "No Mint 22 release found at $MIRROR." >&2; exit 1; }
ISO=linuxmint-$RELEASE-cinnamon-64bit.iso
rm -f sha256sum.txt sha256sum.txt.gpg mint-key.asc mint-key.gpg
curl -fsSL --proto '=https' -O "$MIRROR/$RELEASE/sha256sum.txt" -O "$MIRROR/$RELEASE/sha256sum.txt.gpg"
curl -fsSL --proto '=https' -o mint-key.asc "$KEYSERVER/pks/lookup?op=get&search=0x$MINT_KEY_FPR"
SIGNER=$(signer || true)
if [ "$SIGNER" != "$MINT_KEY_FPR" ]; then
  echo "Mint $RELEASE's sha256sum.txt isn't signed by Mint's ISO key ($MINT_KEY_FPR)." >&2
  exit 1
fi
echo "Mint $RELEASE: sha256sum.txt signature OK (key $MINT_KEY_FPR)"

ISO_HASH=$(awk -v want="*$ISO" '$2 == want { print $1; exit }' sha256sum.txt)
[ -n "$ISO_HASH" ] || { echo "No $ISO in Mint's sha256sum.txt." >&2; exit 1; }
ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 3 GB)"
  curl -fL --proto '=https' --retry 3 -o "$ISO_PATH.part" "$MIRROR/$RELEASE/$ISO"
  echo "$ISO_HASH  $ISO_PATH.part" | sha256sum -c -
  mv "$ISO_PATH.part" "$ISO_PATH"
fi

# --- The installer's kernel, with the preseed in its initrd -------------------

step "Installer kernel, and its initrd with the preseed"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
cp "$MNT/casper/vmlinuz" "$WORK/vmlinuz"
cp "$MNT/casper/initrd.lz" "$WORK/initrd.lz"
# The kernel arguments of the ISO's own first boot entry, so this boot
# starts the live system the way the ISO's menu would, less the one that
# names the ISO through a GRUB variable (for booting it from a file).
BOOT_ARGS=$(awk '$1 == "linux" && $2 ~ /\/casper\/vmlinuz$/ { $1 = ""; $2 = ""; print; exit }' "$MNT/boot/grub/grub.cfg" |
  tr ' ' '\n' | grep -v -e '^iso-scan/filename=' -e '^$' | xargs)
umount "$MNT"
echo "ISO boot arguments: ${BOOT_ARGS:-none}"

# A random password for the test user that nobody ever sees; the preseed
# only takes its hash. The SSH key without its comment, which could hold
# anything. The hash has no | in it ([./0-9A-Za-z$]), so | is a safe sed
# delimiter.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
sed "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" "$FILES/preseed.cfg" >"$EXTRA/preseed.cfg"
mkdir "$EXTRA/e2e"
cp "$FILES/finish.sh" "$HERE/ubuntu/late.sh" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.lz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Linux Mint $RELEASE Cinnamon ($ISO), built by tests/e2e/template-mint22.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append 'automatic-ubiquity noprompt $BOOT_ARGS'"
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
# Boot from the disk from now on, without the ISO. The initrd with the
# preseed holds the test user's password hash: it goes too.
qm set "$VMID" --delete args,ide2
rm -f "$WORK/initrd-e2e" "$WORK/extra.gz"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
