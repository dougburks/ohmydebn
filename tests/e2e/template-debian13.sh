#!/bin/bash
#
# template-debian13.sh: builds the e2e harness's Debian 13 template, a
# fresh Debian 13 install with the Cinnamon desktop, as Proxmox VM 900 in
# the e2e pool. Run it as root on the Proxmox host, from a copy of the
# whole tests/e2e folder (it reads debian13/ next to it). It needs root:
# booting the installer takes custom QEMU arguments, which only root may
# set, and the API token can only clone templates, not install them.
#
# How: it downloads the Debian installer's netboot kernel and initrd,
# verified through Debian's signed Release file (checked against the
# debian-archive-keyring every Debian-based host has, with sqv - what apt
# uses since Debian 13, so Proxmox 9 has it - or gpgv), appends the preseed
# and the template's setup files to the initrd, and boots a new VM straight
# into the installer with them. The install runs unattended from
# deb.debian.org, needs DHCP on the bridge, and powers the VM off when it's
# done; the script waits for that, removes the installer boot, and turns
# the VM into a template. Expect 15-30 minutes. Watch it with
#   qm terminal 900        (leave with Ctrl-O)
#
# Usage: template-debian13.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell, and stopped
# a build halfway once), and follow its output from any shell:
#   systemd-run --unit=e2e-template-debian13 --collect bash /root/e2e/template-debian13.sh /root/harness.pub
#   journalctl -fu e2e-template-debian13
#
# To rebuild, destroy the old template first: qm destroy 900 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-900}"
NAME=tpl-debian13
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=180  # first build took 65 min on a direct mirror

MIRROR=https://deb.debian.org/debian
SUITE=trixie
IMAGES_PATH=main/installer-amd64/current/images
NETBOOT_PATH=netboot/debian-installer/amd64

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/debian13"
WORK=/root/e2e-images/debian13-netboot

if [ $# -ne 1 ]; then
  echo "Usage: $0 <harness-ssh-public-key-file>" >&2
  exit 1
fi
PUBKEY_FILE="$1"

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm cpio gzip openssl curl sha256sum; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# Debian 13's keyring package ships .pgp; older ones .gpg.
KEYRING=""
for k in /usr/share/keyrings/debian-archive-keyring.pgp /usr/share/keyrings/debian-archive-keyring.gpg; do
  [ -s "$k" ] && { KEYRING="$k"; break; }
done
[ -n "$KEYRING" ] || { echo "No Debian archive keyring in /usr/share/keyrings." >&2; exit 1; }
# verify_release: checks the signed InRelease and writes its verified
# content to Release.
if command -v sqv >/dev/null; then
  verify_release() { sqv --keyring "$KEYRING" --cleartext --output Release InRelease >/dev/null; }
elif command -v gpgv >/dev/null; then
  verify_release() { gpgv --keyring "$KEYRING" --output Release InRelease; }
else
  echo "Neither sqv nor gpgv is installed, so Debian's signature can't be checked." >&2
  exit 1
fi
for f in preseed.cfg late.sh e2e-ssh-host-keys.service; do
  [ -s "$FILES/$f" ] || { echo "Missing $FILES/$f: copy the whole tests/e2e folder." >&2; exit 1; }
done
[ -s "$PUBKEY_FILE" ] && grep -q '^ssh-' "$PUBKEY_FILE" ||
  { echo "$PUBKEY_FILE isn't an SSH public key." >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then
  echo "VM $VMID already exists. To rebuild it: qm destroy $VMID --purge" >&2
  exit 1
fi

step() { echo; echo "==> $*"; }

# --- Download and verify the installer ---------------------------------------

step "Debian installer ($SUITE netboot), verified against Debian's signed release"
mkdir -p "$WORK"
cd "$WORK"
rm -f InRelease Release SHA256SUMS linux initrd.gz

curl -fsSL --proto '=https' -o InRelease "$MIRROR/dists/$SUITE/InRelease"
verify_release || { echo "Debian's InRelease signature didn't verify against $KEYRING." >&2; exit 1; }
echo "Release signature OK ($KEYRING)"

# The installer images' checksum list, by its hash in the signed Release's
# SHA256 section.
SUMS_HASH=$(awk -v want="$IMAGES_PATH/SHA256SUMS" '
  /^SHA256:/ { in_sha = 1; next }
  /^[^ ]/ { in_sha = 0 }
  in_sha && $3 == want { print $1; exit }' Release)
[ -n "$SUMS_HASH" ] || { echo "$IMAGES_PATH/SHA256SUMS isn't listed in the signed Release." >&2; exit 1; }
curl -fsSL --proto '=https' -o SHA256SUMS "$MIRROR/dists/$SUITE/$IMAGES_PATH/SHA256SUMS"
echo "$SUMS_HASH  SHA256SUMS" | sha256sum -c --quiet -

# fetch_verified <file under images/>: downloads it and checks it against
# the verified SHA256SUMS, whose lines read "<hash>  ./<path>".
fetch_verified() {
  local path="$1" hash
  hash=$(awk -v want="./$path" '$2 == want { print $1; exit }' SHA256SUMS)
  [ -n "$hash" ] || { echo "$path isn't in SHA256SUMS." >&2; exit 1; }
  curl -fsSL --proto '=https' -o "$(basename "$path")" "$MIRROR/dists/$SUITE/$IMAGES_PATH/$path"
  echo "$hash  $(basename "$path")" | sha256sum -c -
}
fetch_verified "$NETBOOT_PATH/linux"
fetch_verified "$NETBOOT_PATH/initrd.gz"

# --- Add the preseed and setup files to the initrd ---------------------------

step "Installer initrd with the preseed"
# A random password for the test user that nobody ever sees: the user logs
# in by SSH key, and LightDM logs the desktop in by itself. The preseed
# only takes its hash.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")

EXTRA=$(mktemp -d)
trap 'rm -rf "$EXTRA"' EXIT
mkdir -p "$EXTRA/e2e"
# The hash only has [./0-9A-Za-z$] in it, so | is a safe sed delimiter.
sed "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" "$FILES/preseed.cfg" >"$EXTRA/preseed.cfg"
cp "$FILES/late.sh" "$FILES/e2e-ssh-host-keys.service" "$EXTRA/e2e/"
cp "$PUBKEY_FILE" "$EXTRA/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the installer's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >extra.gz
cat initrd.gz extra.gz >initrd-e2e.gz
rm -f extra.gz

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Debian 13 with Cinnamon, built by tests/e2e/template-debian13.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-kernel $WORK/linux -initrd $WORK/initrd-e2e.gz -append 'auto=true priority=critical console=ttyS0,115200n8 ---'"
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
echo "Installed in $(((SECONDS - START) / 60)) minutes."

# --- Make it a template ------------------------------------------------------

step "Template"
# Boot from the disk from now on, not into the installer again.
qm set "$VMID" --delete args
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
