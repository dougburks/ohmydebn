#!/bin/bash
#
# template-lcos.sh: builds the e2e harness's LCOS template, a fresh
# install of LCOS, the Lunduke Computer Operating System (Xfce, with
# LightDM, as users start from), as Proxmox VM 915 in the e2e pool. Run it
# as root on the Proxmox host, from a copy of the whole tests/e2e folder
# (it reads lcos/, mx25/ and debian13/ next to it). It needs root for the
# same reasons as template-debian13.sh.
#
# How: LCOS installs only with Calamares, which has no unattended mode,
# so lcos/install.py replays Calamares's install steps from the live
# system's own Calamares configuration and modules (see there). This
# downloads the newest LCOS release's ISO from LCOS's GitHub releases,
# checked against the SHA256SUM.txt published with it (LCOS signs
# neither), into the ISO storage, where it's kept for the next build. Its
# initrd gets a boot script (lcos/init-bottom-e2e) that puts the install
# into the live system, to start at the end of its boot. LCOS's live
# system is Debian's live-boot, as LMDE's is, so the script runs from
# initramfs-tools' init-bottom stage, after the live system is mounted.
# The install powers the VM off, writing its log to the VM's second
# serial port, which goes to a file here: the script shows it as the
# install goes, and checks its last line says the install worked. Then it
# removes the installer boot and the disc, and turns the VM into a
# template.
#
# Usage: template-lcos.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-lcos --collect bash /root/e2e/template-lcos.sh /root/harness.pub
#   journalctl -fu e2e-template-lcos
#
# To rebuild, destroy the old template first: qm destroy 915 --purge

set -euo pipefail

if [ $# -ne 1 ]; then
  echo "Usage: $0 <harness-ssh-public-key-file>" >&2
  exit 1
fi
PUBKEY_FILE="$1"

VMID="${E2E_TEMPLATE_VMID:-915}"
NAME=tpl-lcos
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
DISK_GB=40
MEMORY_MB=8192
CORES=4
INSTALL_TIMEOUT_MIN=120

RELEASES=https://api.github.com/repos/BryanLunduke/LCOS/releases

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/lcos"
WORK=/root/e2e-images/$NAME
SERIAL_LOG=$WORK/install-serial.log

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm pvesm cpio gzip unmkinitramfs curl sha256sum mount python3; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
for f in "$FILES/init-bottom-e2e" "$FILES/install.sh" "$FILES/install.py" "$HERE/mx25/e2e-install" \
  "$HERE/mx25/in-target" "$HERE/debian13/late.sh" "$HERE/debian13/e2e-ssh-host-keys.init"; do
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

step "LCOS ISO, checked against its release's SHA256SUM.txt"
mkdir -p "$WORK"
cd "$WORK"
# The newest release that isn't a draft or a pre-release (LCOS publishes
# betas as pre-releases), and its ISO's and checksum file's download
# addresses, which must be GitHub's.
curl -fsSL --proto '=https' -H 'Accept: application/vnd.github+json' -o releases.json "$RELEASES"
read -r TAG ISO ISO_URL SUMS_URL < <(python3 -I -c '
import json, sys
for r in json.load(open("releases.json")):
    if r["draft"] or r["prerelease"]:
        continue
    assets = {a["name"]: a["browser_download_url"] for a in r["assets"]}
    isos = [n for n in assets if n.endswith(".iso")]
    if len(isos) == 1 and "SHA256SUM.txt" in assets:
        print(r["tag_name"], isos[0], assets[isos[0]], assets["SHA256SUM.txt"])
        break
') || true
if [ -z "${SUMS_URL:-}" ]; then
  echo "No LCOS release with one ISO and a SHA256SUM.txt at $RELEASES." >&2
  exit 1
fi
for url in "$ISO_URL" "$SUMS_URL"; do
  case "$url" in
  https://github.com/BryanLunduke/LCOS/releases/download/*) ;;
  *) echo "Unexpected download address: $url" >&2; exit 1 ;;
  esac
done
case "$ISO" in
*/* | .*) echo "Unexpected ISO name: $ISO" >&2; exit 1 ;;
esac
echo "Newest release: $TAG ($ISO)"
curl -fsSL --proto '=https' -o SHA256SUM.txt "$SUMS_URL"
ISO_HASH=$(awk -v want="$ISO" '$2 == want || $2 == "*" want { print $1; exit }' SHA256SUM.txt)
[ -n "$ISO_HASH" ] || { echo "No $ISO in the release's SHA256SUM.txt." >&2; exit 1; }
ISO_PATH=$(pvesm path "$ISO_STORAGE:iso/$ISO")
if [ -f "$ISO_PATH" ] && echo "$ISO_HASH  $ISO_PATH" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$ISO: already in $ISO_STORAGE, checksum OK"
else
  echo "Downloading $ISO (about 1.6 GB)"
  curl -fL --proto '=https' --proto-redir '=https' --retry 3 -o "$ISO_PATH.part" "$ISO_URL"
  echo "$ISO_HASH  $ISO_PATH.part" | sha256sum -c -
  mv "$ISO_PATH.part" "$ISO_PATH"
fi

# --- The live system's kernel, with the install in its initrd ----------------

step "Live system kernel, and its initrd with the install"
MNT=$(mktemp -d)
EXTRA=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rm -rf "$MNT" "$EXTRA"' EXIT
mount -o loop,ro "$ISO_PATH" "$MNT"
cp "$MNT/live/vmlinuz" "$WORK/vmlinuz"
cp "$MNT/live/initrd.img" "$WORK/initrd.img"
# The kernel arguments of the ISO's own first boot entry, so this boot
# starts the live system the way the ISO's menu would, less the ones that
# are GRUB variables (findiso=${iso_path}, for booting it from a file, and
# ${lcos_quirks}, set by the menu for some hardware).
BOOT_ARGS=$(awk '$1 == "linux" && $2 ~ /\/live\/vmlinuz$/ { $1 = ""; $2 = ""; print; exit }' "$MNT/boot/grub/grub.cfg" |
  tr ' \t' '\n\n' | grep -v -e '\$' -e '^$' | xargs)
umount "$MNT"
echo "ISO boot arguments: ${BOOT_ARGS:-none}"

# initramfs-tools runs each stage's boot scripts in the order its ORDER
# file lists: init-bottom's own list, with the e2e script added last. The
# rest of the initrd is left as it is.
rm -rf "$WORK/initrd-x"
unmkinitramfs "$WORK/initrd.img" "$WORK/initrd-x"
ORDER=$(find "$WORK/initrd-x" -path '*/scripts/init-bottom/ORDER' | head -1)
[ -n "$ORDER" ] || { echo "No init-bottom boot scripts (scripts/init-bottom/ORDER) in the ISO's initrd." >&2; exit 1; }
mkdir -p "$EXTRA/scripts/init-bottom"
cp "$ORDER" "$EXTRA/scripts/init-bottom/ORDER"
printf '/scripts/init-bottom/99e2e "$@"\n[ -e /conf/param.conf ] && . /conf/param.conf\n' \
  >>"$EXTRA/scripts/init-bottom/ORDER"
install -m 755 "$FILES/init-bottom-e2e" "$EXTRA/scripts/init-bottom/99e2e"
rm -rf "$WORK/initrd-x"
# The SSH key without its comment, which could hold anything. (install.sh
# makes the test user's password itself.)
mkdir -p "$EXTRA/e2e/bin"
cp "$FILES/install.sh" "$FILES/install.py" "$HERE/mx25/e2e-install" "$HERE/debian13/late.sh" \
  "$HERE/debian13/e2e-ssh-host-keys.init" "$EXTRA/e2e/"
cp "$HERE/mx25/in-target" "$EXTRA/e2e/bin/"
chmod 755 "$EXTRA/e2e/bin/in-target"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$EXTRA/e2e/authorized_keys"
echo lcos >"$EXTRA/e2e/hostname"
# The kernel unpacks concatenated cpio archives in order, so appending one
# with the extra files adds them to the live system's initrd unchanged.
(cd "$EXTRA" && find . | cpio --quiet -H newc -R 0:0 -o | gzip -9) >"$WORK/extra.gz"
cat "$WORK/initrd.img" "$WORK/extra.gz" >"$WORK/initrd-e2e"

# --- Install into a new VM ---------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: LCOS $TAG ($ISO), built by tests/e2e/template-lcos.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:$DISK_GB,discard=on,ssd=1" \
  --ide2 "$ISO_STORAGE:iso/$ISO,media=cdrom" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0 \
  --args "-no-reboot -kernel $WORK/vmlinuz -initrd $WORK/initrd-e2e -append 'noprompt noeject $BOOT_ARGS' -chardev file,id=e2elog,path=$SERIAL_LOG -device isa-serial,chardev=e2elog"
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
