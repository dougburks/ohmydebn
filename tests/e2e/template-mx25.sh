#!/bin/bash
#
# template-mx25.sh: builds an e2e harness MX Linux 25 template, a fresh
# install of MX's Xfce edition with MX's own installer, as Proxmox VM 911
# (tpl-mx25), started with SysV init, the first entry in the ISO's boot
# menu, or as VM 912 (tpl-mx25-systemd), started with systemd, in the e2e
# pool. MX's ISO carries both and installs the one it was started with;
# OhMyDebn supports both. Run it as root on the Proxmox host, from a copy
# of the whole tests/e2e folder (it reads mx25/ and debian13/ next to it).
# It needs root for the same reasons as template-debian13.sh.
#
# How: it downloads the newest MX Linux 25 Xfce ISO, verified with MX's
# signature over it (checked with sqv or gpgv, against the signing key
# pinned here), into the ISO storage, where it's kept for the next build.
# MX starts its live system with antiX's own initrd, not Debian's, which
# copies a folder of extra files (/live/xtra) into the live system when
# its initrd has one. So the build appends that folder to the initrd: the
# install's files in /e2e, and mx25/e2e-install in /etc/boot.d, which MX's
# rc.local runs at the end of the boot with either init. It starts
# mx25/install.sh, which installs with MX's installer, unattended, readies
# the new system for the harness, and powers the VM off, writing its log
# to the VM's second serial port, which goes to a file here: the script
# shows it as the install goes, and checks its last line says the install
# worked. Then it removes the live boot and the disc, and turns the VM into
# a template.
#
# Usage: template-mx25.sh <sysvinit|systemd> <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-mx25 --collect bash /root/e2e/template-mx25.sh sysvinit /root/harness.pub
#   journalctl -fu e2e-template-mx25
#
# To rebuild, destroy the old template first: qm destroy 911 --purge
# (912 for systemd's)

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "Usage: $0 <sysvinit|systemd> <harness-ssh-public-key-file>" >&2
  exit 1
fi
INIT="$1"
PUBKEY_FILE="$2"
# The kernel arguments of the ISO's own boot entry for each init, less
# splasht (its boot splash).
case "$INIT" in
sysvinit)
  DEFAULT_VMID=911
  NAME=tpl-mx25
  BOOT_ARGS="quiet nosplash init=/lib/sysvinit/init"
  ;;
systemd)
  DEFAULT_VMID=912
  NAME=tpl-mx25-systemd
  BOOT_ARGS="quiet nosplash init=/lib/systemd/systemd"
  ;;
*)
  echo "Unknown init '$INIT': MX starts with sysvinit or systemd." >&2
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

# Any MX ISO mirror with a plain file listing: the signature is what's
# trusted.
MIRROR="${E2E_MX_MIRROR:-https://ftp.fau.de/mxlinux-cd/MX/Final/Xfce}"
# The key that signs MX's ISOs (Dolphin Oracle's), from MX's own keyring
# in its mx-gpg-keys repository (github.com/MX-Linux/mx-gpg-keys). It's
# fetched from a keyserver, so a valid signature by any other key proves
# nothing. A release signed by another MX developer's key stops the
# build: check the new signer is in that keyring and pin it here.
MX_KEY_FPR=F62EDEAA3AE70A9C99DAC4189B68A1E8B9B6375C
KEYSERVER=https://keyserver.ubuntu.com

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/mx25"
WORK=/root/e2e-images/$NAME
SERIAL_LOG=$WORK/install-serial.log

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip curl mount; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# signer <file>: prints the fingerprint of the key that made a good
# signature over the file (its signature is $ISO.sig, here), which must
# be MX's.
if command -v sqv >/dev/null; then
  signer() { sqv --keyring mx-key.asc --signature-file "$ISO.sig" "$1"; }
elif command -v gpgv >/dev/null; then
  signer() {
    gpg --dearmor <mx-key.asc >mx-key.gpg &&
      gpgv --status-fd 1 --keyring ./mx-key.gpg "$ISO.sig" "$1" 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so MX's signature can't be checked." >&2
  exit 1
fi
for f in "$FILES/install.sh" "$FILES/minstall.conf" "$FILES/e2e-install" "$FILES/in-target" \
  "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.service" "$HERE/debian13/e2e-ssh-host-keys.init"; do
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

step "MX Linux 25 ISO, verified against MX's signature"
mkdir -p "$WORK"
cd "$WORK"
# The newest MX 25 Xfce ISO in the mirror's listing: MX-25_Xfce_x64.iso,
# then point releases such as MX-25.4_Xfce_x64.iso. (The _ahs_ ISOs are
# the same with a newer kernel and graphics stack, for new hardware.)
# Sorted by the version alone: sorting the names would put MX-25_ after
# MX-25.10_.
ISO=$(curl -fsSL --proto '=https' "$MIRROR/" | grep -oE 'MX-25(\.[0-9]+)*_Xfce_x64\.iso' | sort -u |
  awk -F_ '{ v = $1; sub(/^MX-/, "", v); print v, $0 }' | sort -V -k1,1 | tail -n 1 | cut -d' ' -f2)
[ -n "$ISO" ] || { echo "No MX 25 Xfce ISO listed at $MIRROR/." >&2; exit 1; }
rm -f "$ISO.sig" mx-key.asc mx-key.gpg
curl -fsSL --proto '=https' -O "$MIRROR/$ISO.sig"
curl -fsSL --proto '=https' -o mx-key.asc "$KEYSERVER/pks/lookup?op=get&search=0x$MX_KEY_FPR"

ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && [ "$(signer "$ISO_PATH" || true)" = "$MX_KEY_FPR" ]; then
  echo "$ISO: already in $ISO_STORAGE, signature OK"
else
  echo "Downloading $ISO (about 3 GB)"
  curl -fL --proto '=https' --retry 3 -o "$ISO_PATH.part" "$MIRROR/$ISO"
  if [ "$(signer "$ISO_PATH.part" || true)" != "$MX_KEY_FPR" ]; then
    rm -f "$ISO_PATH.part"
    echo "$ISO isn't signed by MX's ISO key ($MX_KEY_FPR)." >&2
    exit 1
  fi
  mv "$ISO_PATH.part" "$ISO_PATH"
  echo "$ISO signature OK (key $MX_KEY_FPR)"
fi

# --- The live system's kernel, and its initrd with the install's files -------

step "Live system kernel, and its initrd with the install's files"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
cp "$MNT/antiX/vmlinuz" "$WORK/vmlinuz"
cp "$MNT/antiX/initrd.gz" "$WORK/initrd.gz"
umount "$MNT"

# antiX's initrd copies /live/xtra into the live system (copy_xtra in its
# init), so /live/xtra/e2e becomes the live system's /e2e, and so on.
# The SSH key goes without its comment, which could hold anything.
X="$EXTRA/live/xtra"
install -d -m 755 "$EXTRA/live" "$X" "$X/e2e" "$X/e2e/bin" "$X/etc" "$X/etc/boot.d"
install -m 755 "$FILES/install.sh" "$HERE/debian13/late.sh" "$X/e2e/"
install -m 644 "$FILES/minstall.conf" "$HERE/debian13/e2e-ssh-host-keys.service" "$X/e2e/"
install -m 755 "$HERE/debian13/e2e-ssh-host-keys.init" "$X/e2e/"
install -m 755 "$FILES/in-target" "$X/e2e/bin/"
install -m 755 "$FILES/e2e-install" "$X/etc/boot.d/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$X/e2e/authorized_keys"
chmod 644 "$X/e2e/authorized_keys"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -R 0:0 -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.gz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: MX Linux 25 Xfce with $INIT ($ISO), built by tests/e2e/template-mx25.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append '$BOOT_ARGS' -chardev file,id=e2elog,path=$SERIAL_LOG -device isa-serial,chardev=e2elog"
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
