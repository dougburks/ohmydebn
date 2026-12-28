#!/bin/bash
#
# template-mint27.sh: builds an e2e harness template of Linux Mint 27, a
# fresh Linux Mint 27 Cinnamon install (Mint's own Cinnamon, with LightDM,
# as users start from), in the e2e pool: logged into Cinnamon on X11 as VM
# 904 (tpl-mint27), or on Wayland as VM 905 (tpl-mint27-wayland). Run it
# as root on the Proxmox host, from a copy of the whole tests/e2e folder
# (it reads mint27/, mint22/finish.sh and ubuntu/late.sh next to it). It
# needs root for the same reasons as template-debian13.sh.
#
# How: it downloads the newest Mint 27.x Cinnamon ISO, verified through
# Mint's signed sha256sum.txt (checked with sqv or gpgv, against Mint's ISO
# signing key, whose fingerprint is pinned here), into the ISO storage,
# where it's kept for the next build. Mint 27 installs with live-installer,
# which has no unattended mode (Mint 22's Ubiquity had one), so the build
# adds a service to the live system that installs with live-installer's
# own engine at boot (mint27/install.py): the setup files go into the ISO's
# initrd, as template-debian13.sh does, with a casper boot script that puts
# the service in place (mint27/casper-bottom-e2e). Then it boots a new VM
# straight into the ISO's own kernel. The install powers the VM off when
# it's done (QEMU's -no-reboot turns a reboot into a stop too), and writes
# its log to the VM's second serial port, which goes to a file here: the
# script shows it as the install goes, and checks its last line says the
# install worked. Then it removes the installer boot and the disc, and
# turns the VM into a template.
#
# Usage: template-mint27.sh <x11|wayland> <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-mint27 --collect bash /root/e2e/template-mint27.sh x11 /root/harness.pub
#   journalctl -fu e2e-template-mint27
#
# To rebuild, destroy the old template first, such as: qm destroy 904 --purge

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "Usage: $0 <x11|wayland> <harness-ssh-public-key-file>" >&2
  exit 1
fi
SESSION="$1"
PUBKEY_FILE="$2"
case "$SESSION" in
x11)
  DEFAULT_VMID=904
  NAME=tpl-mint27
  ;;
wayland)
  DEFAULT_VMID=905
  NAME=tpl-mint27-wayland
  ;;
*)
  echo "Unknown session '$SESSION': the templates log into Cinnamon on x11 or wayland." >&2
  exit 1
  ;;
esac

VMID="${E2E_TEMPLATE_VMID:-$DEFAULT_VMID}"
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
FILES="$HERE/mint27"
WORK=/root/e2e-images/$NAME
SERIAL_LOG=$WORK/install-serial.log

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip unmkinitramfs curl sha256sum mount; do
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
for f in "$FILES/casper-bottom-e2e" "$FILES/e2e-install.service" "$FILES/install.sh" "$FILES/install.py" \
  "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh"; do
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

step "Linux Mint 27 Cinnamon ISO, verified against Mint's signed checksums"
mkdir -p "$WORK"
cd "$WORK"
# The newest 27.x release folder on the mirror ("27/", "27.1/", ...).
RELEASE=$(curl -fsSL --proto '=https' "$MIRROR/" | grep -o 'href="27\(\.[0-9]*\)\?/"' |
  sed 's/href="\(.*\)\/"/\1/' | sort -uV | tail -1)
[ -n "$RELEASE" ] || { echo "No Mint 27 release found at $MIRROR." >&2; exit 1; }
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

# --- The live system's kernel, with the install service in its initrd ----------

step "Live system kernel, and its initrd with the installing service"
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

# casper's boot scripts run in the order their folder's ORDER file lists:
# the ISO's own list, with the e2e script added last. The rest of the
# initrd is left as it is.
rm -rf "$WORK/initrd-x"
unmkinitramfs "$WORK/initrd.lz" "$WORK/initrd-x"
ORDER=$(find "$WORK/initrd-x" -path '*/scripts/casper-bottom/ORDER' | head -1)
[ -n "$ORDER" ] || { echo "No casper boot scripts (scripts/casper-bottom/ORDER) in the ISO's initrd." >&2; exit 1; }
mkdir -p "$EXTRA/scripts/casper-bottom"
cp "$ORDER" "$EXTRA/scripts/casper-bottom/ORDER"
printf '/scripts/casper-bottom/99e2e "$@"\n[ -e /conf/param.conf ] && . /conf/param.conf\n' \
  >>"$EXTRA/scripts/casper-bottom/ORDER"
install -m 755 "$FILES/casper-bottom-e2e" "$EXTRA/scripts/casper-bottom/99e2e"
rm -rf "$WORK/initrd-x"
# The SSH key without its comment, which could hold anything. (install.py
# makes the test user's password itself.)
mkdir "$EXTRA/e2e"
cp "$FILES/e2e-install.service" "$FILES/install.sh" "$FILES/install.py" \
  "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
echo "$SESSION" >"$EXTRA/e2e/session"
echo mint27 >"$EXTRA/e2e/hostname"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.lz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Linux Mint $RELEASE Cinnamon on $SESSION ($ISO), built by tests/e2e/template-mint27.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append 'noprompt $BOOT_ARGS' -chardev file,id=e2elog,path=$SERIAL_LOG -device isa-serial,chardev=e2elog"
: >"$SERIAL_LOG"
qm start "$VMID"

step "Installing (up to $INSTALL_TIMEOUT_MIN minutes; its log follows, and VM $VMID's Console in the web UI shows the live desktop)"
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
  echo "The install didn't finish (its log, above, is also in $SERIAL_LOG)." >&2
  echo "The VM is left as it is; destroy it with: qm destroy $VMID --purge" >&2
  exit 1
fi
echo "Installed in $MINUTES minutes."

# --- Make it a template ------------------------------------------------------

step "Template"
# Boot from the disk from now on, without the ISO or the extra serial port.
qm set "$VMID" --delete args,ide2
rm -f "$WORK/initrd-e2e" "$WORK/extra.gz"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
