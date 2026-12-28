#!/bin/bash
#
# template-zorin18.sh: builds the e2e harness's Zorin OS 18 template, a
# fresh Zorin OS 18 Core install (Zorin's own desktop, with GDM, as users
# start from), as Proxmox VM 907 in the e2e pool. Run it as root on the
# Proxmox host, from a copy of the whole tests/e2e folder (it reads
# zorin18/, mint22/finish.sh and ubuntu/late.sh next to it). It needs root
# for the same reasons as template-debian13.sh.
#
# How: as template-mint22.sh, since Zorin's installer is Ubuntu's Ubiquity
# too. It downloads the newest Zorin OS 18.x Core ISO into the ISO
# storage, where it's kept for the next build. Zorin doesn't sign its
# checksums, so the ISO's SHA256 must match both the mirror's SHA256SUMS
# and the checksum Zorin publishes on its own help site, two sources
# fetched over HTTPS. It appends the preseed and the setup files to the
# ISO's initrd and boots a new VM straight into the ISO's own kernel with
# automatic-ubiquity added, so Ubiquity installs with the preseed's
# answers and asks nothing. Its last step (zorin18/success.sh) writes
# whether the install worked to the VM's second serial port, a file here:
# the script shows it as the install goes, and checks its last line. Then
# it removes the installer boot and the disc, and turns the VM into a
# template. Watch the install itself in the VM's Console in the web UI.
#
# Usage: template-zorin18.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-zorin18 --collect bash /root/e2e/template-zorin18.sh /root/harness.pub
#   journalctl -fu e2e-template-zorin18
#
# To rebuild, destroy the old template first: qm destroy 907 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-907}"
NAME=tpl-zorin18
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

# Zorin's ISO mirror (the one its download page sends to), and the help
# page where Zorin lists each ISO's correct SHA256 checksum.
MIRROR="${E2E_ZORIN_MIRROR:-https://mirrors.edge.kernel.org/zorinos-isos/18}"
CHECKSUM_PAGE=https://help.zorin.com/docs/getting-started/check-the-integrity-of-your-copy-of-zorin-os/

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/zorin18"
WORK=/root/e2e-images/zorin18
SERIAL_LOG="$WORK/install-serial.log"

if [ $# -ne 1 ]; then
  echo "Usage: $0 <harness-ssh-public-key-file>" >&2
  exit 1
fi
PUBKEY_FILE="$1"

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip openssl curl sha256sum mount; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
for f in "$FILES/preseed.cfg" "$FILES/success.sh" "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh"; do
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

step "Zorin OS 18 Core ISO, checked against the mirror's and Zorin's own checksums"
mkdir -p "$WORK"
cd "$WORK"
rm -f SHA256SUMS.txt checksums.html
curl -fsSL --proto '=https' -O "$MIRROR/SHA256SUMS.txt"
# The newest 18.x Core ISO in it: by release (18, 18.1, ...), then respin
# (-r1, -r2, ...; none sorts first).
ISO=$(awk '{ sub(/^\*/, "", $2); print $2 }' SHA256SUMS.txt |
  grep -E '^Zorin-OS-18(\.[0-9]+)?-Core-64-bit(-r[0-9]+)?\.iso$' |
  awk '{ v = $0; sub(/^Zorin-OS-/, "", v); sub(/-Core.*/, "", v)
         r = 0; if (match($0, /-r[0-9]+\.iso$/)) r = substr($0, RSTART + 2, RLENGTH - 6)
         print v, r, $0 }' |
  sort -k1,1V -k2,2n | tail -1 | awk '{ print $3 }')
[ -n "$ISO" ] || { echo "No Zorin OS 18 Core ISO in $MIRROR/SHA256SUMS.txt." >&2; exit 1; }
ISO_HASH=$(awk -v want="$ISO" '$2 == want || $2 == "*" want { print $1; exit }' SHA256SUMS.txt)
curl -fsSL --proto '=https' -o checksums.html "$CHECKSUM_PAGE"
if ! grep -qi "$ISO_HASH" checksums.html; then
  echo "$ISO's checksum in the mirror's SHA256SUMS.txt ($ISO_HASH) isn't on" >&2
  echo "Zorin's checksum page ($CHECKSUM_PAGE), so it can't be trusted." >&2
  exit 1
fi
echo "$ISO: the mirror's checksum matches Zorin's ($ISO_HASH)"
RELEASE=$(echo "$ISO" | sed 's/^Zorin-OS-\([0-9.]*\)-.*/\1/')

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
cp "$MNT/casper/vmlinuz" "$WORK/vmlinuz"
# Zorin's initrd is initrd.zstd (Mint's initrd.lz).
INITRD=$(cd "$MNT/casper" && ls initrd* | head -1)
cp "$MNT/casper/$INITRD" "$WORK/initrd.iso"
# The kernel arguments of the ISO's own first boot entry, so this boot
# starts the live system the way the ISO's menu would, less the one that
# names the ISO through a GRUB variable (for booting it from a file), and
# maybe-ubiquity, which offers "Try or Install" first: automatic-ubiquity
# takes its place.
BOOT_ARGS=$(awk '$1 == "linux" && $2 ~ /\/casper\/vmlinuz$/ { $1 = ""; $2 = ""; print; exit }' "$MNT/boot/grub/grub.cfg" |
  tr ' ' '\n' | grep -v -e '^iso-scan/filename=' -e '^maybe-ubiquity$' -e '^$' | xargs)
umount "$MNT"
echo "ISO boot arguments: ${BOOT_ARGS:-none}"

# A random password for the test user that nobody ever sees; the preseed
# only takes its hash. The SSH key without its comment, which could hold
# anything. The hash has no | in it ([./0-9A-Za-z$]), so | is a safe sed
# delimiter.
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
sed "s|@USER_PASSWORD_HASH@|$PASSWORD_HASH|" "$FILES/preseed.cfg" >"$EXTRA/preseed.cfg"
mkdir "$EXTRA/e2e"
cp "$FILES/success.sh" "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.iso" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Zorin OS $RELEASE Core ($ISO), built by tests/e2e/template-zorin18.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append 'automatic-ubiquity noprompt $BOOT_ARGS' -chardev file,id=e2elog,path=$SERIAL_LOG -device isa-serial,chardev=e2elog"
: >"$SERIAL_LOG"
qm start "$VMID"

step "Installing (up to $INSTALL_TIMEOUT_MIN minutes; its progress follows, and VM $VMID's Console in the web UI shows the installer)"
START=$SECONDS
SHOWN=0
show_log() {
  local lines
  lines=$(wc -l <"$SERIAL_LOG")
  if [ "$lines" -gt "$SHOWN" ]; then
    tail -n +"$((SHOWN + 1))" "$SERIAL_LOG" | head -n "$((lines - SHOWN))"
    SHOWN=$lines
  fi
}
while [ "$(qm status "$VMID" | awk '{print $2}')" = running ]; do
  show_log
  if ((SECONDS - START > INSTALL_TIMEOUT_MIN * 60)); then
    echo "Still installing after $INSTALL_TIMEOUT_MIN minutes: look at VM $VMID's Console" >&2
    echo "in the web UI. The VM is left as it is; destroy it with: qm destroy $VMID --purge" >&2
    exit 1
  fi
  sleep 15
done
show_log
MINUTES=$(((SECONDS - START) / 60))
if [ "$(tail -n 1 "$SERIAL_LOG" | tr -d '\r')" != E2E-INSTALL-OK ]; then
  echo "The install didn't finish (its log, above, is also in $SERIAL_LOG). Start the" >&2
  echo "VM from the web UI with its Console open to see why, or destroy it: qm destroy $VMID --purge" >&2
  exit 1
fi
echo "Installed in $MINUTES minutes."

# --- Make it a template ------------------------------------------------------

step "Template"
# Boot from the disk from now on, without the ISO or the extra serial port.
# The initrd with the preseed holds the test user's password hash: it goes
# too.
qm set "$VMID" --delete args,ide2
rm -f "$WORK/initrd-e2e" "$WORK/extra.gz"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
