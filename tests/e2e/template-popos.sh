#!/bin/bash
#
# template-popos.sh: builds an e2e harness template of Pop!_OS, a fresh
# install of Pop's generic (non-NVIDIA) ISO with its COSMIC desktop and
# COSMIC's login screen, as users start from, in the e2e pool: Pop!_OS
# 24.04 as VM 913 (tpl-popos2404), or 26.04 as VM 914 (tpl-popos2604).
# Run it as root on the Proxmox host, from a copy of the whole tests/e2e
# folder (it reads popos/, mint27/, mint22/finish.sh and ubuntu/late.sh
# next to it). It needs root for the same reasons as template-debian13.sh.
#
# How: it asks System76's download service for the newest generic ISO of
# the release, as Pop's download page does, and downloads it into the ISO
# storage, where it's kept for the next build. The ISO must match both the
# checksum the download service gives and the SHA256SUMS published next to
# it, whose signature (checked with sqv or gpgv) must be by Pop's ISO
# signing key, pinned here. Pop installs with its own installer, a window
# over distinst, which also has a command line (distinst), so the build
# adds a service to the live system that installs with that at boot
# (popos/install.sh). Its files go into the ISO's initrd, with a boot
# script that puts the service in place: 24.04's live system boots with
# casper, so it's mint27/casper-bottom-e2e, as for Mint 27, and 26.04's
# with dracut, so it's popos/dracut-e2e.sh, a dracut hook. Then it boots a
# new VM straight into the ISO's own kernel. The install powers the VM off
# when it's done (QEMU's -no-reboot turns a reboot into a stop too), and
# writes its log to the VM's second serial port, which goes to a file
# here: the script shows it as the install goes, and checks its last line
# says the install worked. Then it removes the installer boot and the
# disc, and turns the VM into a template.
#
# Usage: template-popos.sh <24.04|26.04> <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-popos --collect bash /root/e2e/template-popos.sh 24.04 /root/harness.pub
#   journalctl -fu e2e-template-popos
#
# To rebuild, destroy the old template first: qm destroy 913 --purge
# (914 for 26.04's)

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "Usage: $0 <24.04|26.04> <harness-ssh-public-key-file>" >&2
  exit 1
fi
RELEASE="$1"
PUBKEY_FILE="$2"
case "$RELEASE" in
24.04) DEFAULT_VMID=913 ;;
26.04) DEFAULT_VMID=914 ;;
*)
  echo "Unknown release '$RELEASE': OhMyDebn supports Pop!_OS 24.04 and 26.04." >&2
  exit 1
  ;;
esac
SHORT=popos${RELEASE/./}
NAME=tpl-$SHORT

VMID="${E2E_TEMPLATE_VMID:-$DEFAULT_VMID}"
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

# System76's download service: it names the newest ISO of a release and
# channel ("generic" is the one without NVIDIA's driver), with its size and
# checksum, as JSON.
BUILDS_API=https://api.pop-os.org/builds
# "Pop OS (ISO Signing Key) <info@system76.com>", the key that has signed
# every Pop ISO's SHA256SUMS since 2017. System76's docs don't publish its
# fingerprint (they check downloads against the download page's
# checksum), so the build checks both: the download service's checksum,
# over HTTPS, and this key's signature over SHA256SUMS. A build that fails
# here because Pop changed keys needs the new one checked and pinned here.
POP_KEY_FPR=63C46DF0140D738961429F4E204DD8AEC33A7AFF
KEYSERVER=https://keyserver.ubuntu.com

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/popos"
WORK=/root/e2e-images/$NAME
SERIAL_LOG=$WORK/install-serial.log

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip unmkinitramfs curl sha256sum mount; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# Prints the fingerprint of the key that made a good signature over
# SHA256SUMS, which must be Pop's: the key itself comes from a keyserver,
# so a valid signature by any other key it might carry proves nothing.
# Pop's key binds itself with SHA-1, which sqv's policy has refused since
# February 2023, so sqv is asked for the policy of just before then. That
# only accepts the key's 2017 self-signature: the signatures over
# SHA256SUMS are SHA-512.
if command -v sqv >/dev/null; then
  signer() {
    sqv --policy-as-of 2023-01-31 --keyring pop-key.asc --signature-file SHA256SUMS.gpg SHA256SUMS
  }
elif command -v gpgv >/dev/null; then
  signer() {
    gpg --dearmor <pop-key.asc >pop-key.gpg &&
      gpgv --status-fd 1 --keyring ./pop-key.gpg SHA256SUMS.gpg SHA256SUMS 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so Pop's signature can't be checked." >&2
  exit 1
fi
for f in "$FILES/install.sh" "$FILES/dracut-e2e.sh" "$HERE/mint27/casper-bottom-e2e" \
  "$HERE/mint27/e2e-install.service" "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh"; do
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

step "Pop!_OS $RELEASE ISO, verified against Pop's checksums"
mkdir -p "$WORK"
cd "$WORK"
BUILD_JSON=$(curl -fsSL --proto '=https' "$BUILDS_API/$RELEASE/generic?arch=amd64")
json_field() { sed -n "s/.*\"$1\":\"\\([^\"]*\\)\".*/\\1/p" <<<"$BUILD_JSON"; }
URL=$(json_field url)
API_HASH=$(json_field sha_sum)
ISO=${URL##*/}
case "$URL" in
https://iso.pop-os.org/*/pop-os_"$RELEASE"_amd64_generic_*.iso) ;;
*) echo "System76's download service gave no generic $RELEASE ISO: $BUILD_JSON" >&2; exit 1 ;;
esac
[[ "$API_HASH" =~ ^[0-9a-f]{64}$ ]] || { echo "No checksum for $ISO from System76's download service." >&2; exit 1; }
rm -f SHA256SUMS SHA256SUMS.gpg pop-key.asc pop-key.gpg
curl -fsSL --proto '=https' -O "${URL%/*}/SHA256SUMS" -O "${URL%/*}/SHA256SUMS.gpg"
curl -fsSL --proto '=https' -o pop-key.asc "$KEYSERVER/pks/lookup?op=get&search=0x$POP_KEY_FPR"
SIGNER=$(signer || true)
if [ "$SIGNER" != "$POP_KEY_FPR" ]; then
  echo "$ISO's SHA256SUMS isn't signed by Pop's ISO key ($POP_KEY_FPR)." >&2
  exit 1
fi
ISO_HASH=$(awk -v want="*$ISO" '$2 == want || $2 == substr(want, 2) { print $1; exit }' SHA256SUMS)
if [ "$ISO_HASH" != "$API_HASH" ]; then
  echo "$ISO: the signed SHA256SUMS (${ISO_HASH:-no entry}) and System76's download service ($API_HASH) disagree." >&2
  exit 1
fi
echo "$ISO: SHA256SUMS signature OK (key $POP_KEY_FPR), and its checksum matches the download service's"

ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 3 GB)"
  curl -fL --proto '=https' --retry 3 -o "$ISO_PATH.part" "$URL"
  echo "$ISO_HASH  $ISO_PATH.part" | sha256sum -c -
  mv "$ISO_PATH.part" "$ISO_PATH"
fi

# --- The live system's kernel, with the install service in its initrd ----------

step "Live system kernel, and its initrd with the installing service"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
# The ISO's own first boot entry: its kernel and initrd, which live in a
# folder named after the build (casper_pop-os_..._debug_N), and its
# arguments, less any GRUB variable (26.04's $extra_kernel_parameters,
# empty when booted from the menu).
LINUX_LINE=$(awk '$1 == "linux" && $2 ~ /^\/casper_[^\/]*\/vmlinuz/ { print; exit }' "$MNT/boot/grub/grub.cfg")
LIVE_DIR=$(awk '{ print $2 }' <<<"$LINUX_LINE")
LIVE_DIR=${LIVE_DIR%/*}
[ -n "$LIVE_DIR" ] && [ -f "$MNT$LIVE_DIR/initrd.gz" ] ||
  { echo "No live kernel and initrd (/casper_*/vmlinuz.efi and initrd.gz) in $ISO's boot menu." >&2; exit 1; }
cp "$MNT$LIVE_DIR/vmlinuz.efi" "$WORK/vmlinuz"
cp "$MNT$LIVE_DIR/initrd.gz" "$WORK/initrd.gz"
BOOT_ARGS=$(awk '{ $1 = ""; $2 = ""; print }' <<<"$LINUX_LINE" | tr ' ' '\n' | grep -v -e '\$' -e '^$' | xargs)
umount "$MNT"
echo "ISO boot arguments: ${BOOT_ARGS:-none}"

# The kernel gives a folder already in the initrd the mode its last copy
# has, so the added folders (var/lib/dracut/hooks/...) get the usual 755.
umask 022
chmod 755 "$EXTRA"
case " $BOOT_ARGS " in
*" boot=casper "*)
  # casper's boot scripts run in the order their folder's ORDER file
  # lists: the ISO's own list, with the e2e script added last.
  rm -rf "$WORK/initrd-x"
  unmkinitramfs "$WORK/initrd.gz" "$WORK/initrd-x"
  ORDER=$(find "$WORK/initrd-x" -path '*/scripts/casper-bottom/ORDER' | head -1)
  [ -n "$ORDER" ] || { echo "No casper boot scripts (scripts/casper-bottom/ORDER) in the ISO's initrd." >&2; exit 1; }
  mkdir -p "$EXTRA/scripts/casper-bottom"
  cp "$ORDER" "$EXTRA/scripts/casper-bottom/ORDER"
  printf '/scripts/casper-bottom/99e2e "$@"\n[ -e /conf/param.conf ] && . /conf/param.conf\n' \
    >>"$EXTRA/scripts/casper-bottom/ORDER"
  install -m 755 "$HERE/mint27/casper-bottom-e2e" "$EXTRA/scripts/casper-bottom/99e2e"
  rm -rf "$WORK/initrd-x"
  ;;
*" rd.live.image "*)
  # dracut runs every hook in its pre-pivot folder, by name, once the
  # live system's root is mounted: Pop's own (90-pop-installer.sh) sets
  # up the live user, and this one comes after it.
  mkdir -p "$EXTRA/var/lib/dracut/hooks/pre-pivot"
  install -m 755 "$FILES/dracut-e2e.sh" "$EXTRA/var/lib/dracut/hooks/pre-pivot/95-e2e.sh"
  ;;
*)
  echo "$ISO's live system boots with neither casper nor dracut: $BOOT_ARGS" >&2
  exit 1
  ;;
esac
# The SSH key without its comment, which could hold anything. (install.sh
# makes the test user's password itself.)
mkdir -m 755 "$EXTRA/e2e"
cp "$FILES/install.sh" "$HERE/mint27/e2e-install.service" "$HERE/mint22/finish.sh" \
  "$HERE/ubuntu/late.sh" "$EXTRA/e2e/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
echo "$SHORT" >"$EXTRA/e2e/hostname"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -R 0:0 -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.gz" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Pop!_OS $RELEASE ($ISO), built by tests/e2e/template-popos.sh" \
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
