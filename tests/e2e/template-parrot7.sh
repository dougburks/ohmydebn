#!/bin/bash
#
# template-parrot7.sh: builds the e2e harness's Parrot OS 7 template from
# Parrot's own prebuilt VM image of its Security edition (KDE Plasma, with
# LightDM), as Proxmox VM 909 in the e2e pool. Run it as root on the Proxmox
# host, from a copy of the whole tests/e2e folder (it reads
# mint22/finish.sh and ubuntu/late.sh next to it). It needs root for the
# same reasons as template-debian13.sh, and to mount the image's disk.
#
# Why the image: Parrot installs only with Calamares, which has no
# unattended mode, so it can't install by itself the way the other
# templates' installers do. Parrot also publishes the Security edition as a
# QEMU/KVM disk image, one of the ways it offers Parrot to users, and that
# is what this template starts from. It isn't a Calamares install, though,
# so it can differ from what an ISO install leaves.
#
# How: it downloads the newest Parrot 7.x Security qcow2 image, verified
# through Parrot's signed signed-hashes.txt (checked with sqv or gpgv,
# against Parrot's signing key, whose fingerprint is pinned here), and
# keeps it compressed for the next build. It unpacks a copy, attaches it
# here with qemu-nbd, and mounts its root filesystem (btrfs subvolumes and
# all, as the image's own fstab lays them out). There it adds the test
# user, then runs mint22/finish.sh, as the Mint templates do from their
# installers: the SSH server and the QEMU guest agent, the harness's key,
# and ubuntu/late.sh's passwordless sudo, autologin, and per-clone machine
# ID and SSH host keys. It also turns off suspend, which Plasma does on
# its own after 15 idle minutes. Then it imports the disk into a new UEFI
# VM (the image boots only by UEFI) and turns the VM into a template.
#
# Usage: template-parrot7.sh <harness-ssh-public-key-file>
#   The key is the controller's harness key (its ~/.ssh/id_ed25519.pub),
#   which the harness uses to log into every test VM.
#
# Start it as a service, so it keeps going when the shell it was started
# from closes (leaving the web UI's Shell page ends that shell), and
# follow its output from any shell:
#   systemd-run --unit=e2e-template-parrot7 --collect bash /root/e2e/template-parrot7.sh /root/harness.pub
#   journalctl -fu e2e-template-parrot7
#
# It needs about 40 GB free under /root/e2e-images for the image, packed
# and unpacked. To rebuild, destroy the old template first:
# qm destroy 909 --purge

set -euo pipefail

VMID="${E2E_TEMPLATE_VMID:-909}"
NAME=tpl-parrot7
POOL="${E2E_POOL:-e2e}"
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
MEMORY_MB=8192
CORES=4

# Parrot's download server; the hashes' signature is what's trusted.
MIRROR="${E2E_PARROT_MIRROR:-https://deb.parrot.sh/parrot/iso}"
# Parrot's signing key, "Parrot Project (2024-2026)", as Parrot's "Hash and
# key verification" docs give it, and where they say to get it.
PARROT_KEY_FPR=B711822346552E4D92DA02DF7A8286AF0E81EE4A
PARROT_KEY_URL=https://deb.parrot.sh/parrot/misc/parrotsec.gpg

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK=/root/e2e-images/parrot7

if [ $# -ne 1 ]; then
  echo "Usage: $0 <harness-ssh-public-key-file>" >&2
  exit 1
fi
PUBKEY_FILE="$1"

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
for cmd in qm curl sha256sum xz qemu-nbd blkid mount modprobe openssl udevadm; do
  command -v "$cmd" >/dev/null || { echo "$cmd not found." >&2; exit 1; }
done
# Each prints the fingerprint of the key that made a good signature, which
# must be Parrot's: the key file comes from the same server as the images,
# so a valid signature by any other key it might carry proves nothing.
# Both write the signed text, checked, to hashes.txt.
if command -v sqv >/dev/null; then
  signer() { sqv --keyring parrot-key.gpg --cleartext --output hashes.txt signed-hashes.txt; }
elif command -v gpgv >/dev/null; then
  signer() {
    gpgv --status-fd 1 --keyring ./parrot-key.gpg --output hashes.txt signed-hashes.txt 2>/dev/null |
      awk '$2 == "VALIDSIG" { print $12 }'
  }
else
  echo "Neither sqv nor gpgv is installed, so Parrot's signature can't be checked." >&2
  exit 1
fi
for f in "$HERE/mint22/finish.sh" "$HERE/ubuntu/late.sh"; do
  [ -s "$f" ] || { echo "Missing $f: copy the whole tests/e2e folder." >&2; exit 1; }
done
[ -s "$PUBKEY_FILE" ] && grep -q '^ssh-' "$PUBKEY_FILE" ||
  { echo "$PUBKEY_FILE isn't an SSH public key." >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then
  echo "VM $VMID already exists. To rebuild it: qm destroy $VMID --purge" >&2
  exit 1
fi

step() { echo; echo "==> $*"; }

# --- Download and verify the image -------------------------------------------

step "Parrot OS 7 Security VM image, verified against Parrot's signed hashes"
mkdir -p "$WORK"
cd "$WORK"
# The newest 7.x release folder ("7.1/", "7.2/", ...).
RELEASE=$(curl -fsSL --proto '=https' "$MIRROR/" | grep -o 'href="7\(\.[0-9]*\)\?/"' |
  sed 's/href="\(.*\)\/"/\1/' | sort -uV | tail -1)
[ -n "$RELEASE" ] || { echo "No Parrot 7 release found at $MIRROR." >&2; exit 1; }
IMAGE=Parrot-security-${RELEASE}_amd64.qcow2.xz
rm -f signed-hashes.txt hashes.txt parrot-key.gpg
curl -fsSL --proto '=https' -O "$MIRROR/$RELEASE/signed-hashes.txt"
curl -fsSL --proto '=https' -o parrot-key.gpg "$PARROT_KEY_URL"
SIGNER=$(signer || true)
if [ "$SIGNER" != "$PARROT_KEY_FPR" ]; then
  echo "Parrot $RELEASE's signed-hashes.txt isn't signed by Parrot's key ($PARROT_KEY_FPR)." >&2
  exit 1
fi
echo "Parrot $RELEASE: signed-hashes.txt signature OK (key $PARROT_KEY_FPR)"
# The list has MD5, SHA-256 and SHA-512 sections, each "<hash>  <file>":
# the SHA-256 is the 64-character one.
IMAGE_HASH=$(awk -v want="$IMAGE" '$2 == want && length($1) == 64 { print $1; exit }' hashes.txt)
[ -n "$IMAGE_HASH" ] || { echo "No SHA-256 for $IMAGE in Parrot's signed hashes." >&2; exit 1; }
if [ -f "$IMAGE" ] && echo "$IMAGE_HASH  $IMAGE" | sha256sum -c --quiet - 2>/dev/null; then
  echo "$IMAGE: already here, checksum OK"
else
  rm -f Parrot-security-*_amd64.qcow2.xz
  echo "Downloading $IMAGE (about 10 GB)"
  curl -fL --proto '=https' --retry 3 -o "$IMAGE.part" "$MIRROR/$RELEASE/$IMAGE"
  echo "$IMAGE_HASH  $IMAGE.part" | sha256sum -c -
  mv "$IMAGE.part" "$IMAGE"
fi

step "Unpacking a copy of the image"
rm -f disk.qcow2
xz -dc "$IMAGE" >disk.qcow2

# --- Ready the image for the harness -----------------------------------------

step "Readying the image: the test user, SSH, the guest agent, autologin"
MNT=$(mktemp -d)
ROOT="$MNT/root"
STAGE="$MNT/files"
NBD=""
cleanup() {
  if [ -n "$NBD" ]; then
    umount -R "$ROOT" 2>/dev/null || true
    umount "$MNT/top" 2>/dev/null || true
    qemu-nbd --disconnect "$NBD" >/dev/null 2>&1 || true
  fi
  rm -rf "$MNT"
}
trap cleanup EXIT
mkdir -p "$ROOT" "$MNT/top" "$STAGE"

# A free network block device: one with no size has no image attached.
modprobe nbd max_part=16
for dev in /dev/nbd{0..15}; do
  if [ "$(cat "/sys/block/${dev#/dev/}/size" 2>/dev/null || echo 1)" = 0 ]; then
    NBD=$dev
    break
  fi
done
[ -n "$NBD" ] || { echo "No free /dev/nbd device." >&2; exit 1; }
qemu-nbd --connect="$NBD" disk.qcow2
udevadm settle
sleep 2

# The root filesystem: the partition (or, on btrfs, the subvolume) with
# an /etc/os-release. Parrot's image lays btrfs subvolumes out as
# Calamares does (@ for /, @home for /home), but the top level and @rootfs
# are tried too.
ROOT_DEV=""
ROOT_OPTS=""
for part in "$NBD"p*; do
  type=$(blkid -o value -s TYPE "$part" 2>/dev/null || true)
  case "$type" in
  btrfs)
    mount -o ro,subvolid=5 "$part" "$MNT/top"
    for sub in @ @rootfs ""; do
      if [ -e "$MNT/top/$sub/etc/os-release" ]; then
        ROOT_DEV=$part
        ROOT_OPTS="subvol=/$sub"
        break
      fi
    done
    umount "$MNT/top"
    ;;
  ext4)
    mount -o ro "$part" "$MNT/top"
    if [ -e "$MNT/top/etc/os-release" ]; then
      ROOT_DEV=$part
      ROOT_OPTS="defaults"
    fi
    umount "$MNT/top"
    ;;
  esac
  [ -z "$ROOT_DEV" ] || break
done
[ -n "$ROOT_DEV" ] || { echo "No root filesystem found in the image's partitions." >&2; exit 1; }
mount -o "$ROOT_OPTS" "$ROOT_DEV" "$ROOT"
echo "Root filesystem: $ROOT_DEV ($ROOT_OPTS)"

# The image's other filesystems the test user's files land in, as its own
# fstab mounts them: /home (a btrfs subvolume of the root partition, or
# its own partition).
while read -r spec dir _ opts _; do
  case "$spec" in '' | '#'*) continue ;; esac
  [ "$dir" = /home ] || continue
  case "$spec" in
  UUID=*) dev=$(blkid -U "${spec#UUID=}" 2>/dev/null || true) ;;
  *) dev=$spec ;;
  esac
  [ -b "$dev" ] || { echo "The image's /home ($spec) isn't one of its partitions." >&2; exit 1; }
  mount -o "$opts" "$dev" "$ROOT/home"
  echo "/home: $dev ($opts)"
done <"$ROOT/etc/fstab"

# What the image is, for the build's log.
echo "System: $(. "$ROOT/etc/os-release" && echo "$PRETTY_NAME")"
echo "Login manager: $(cat "$ROOT/etc/X11/default-display-manager" 2>/dev/null || echo unknown)"
echo "Its users: $(awk -F: '$3 >= 1000 && $3 < 60000 { printf "%s ", $1 }' "$ROOT/etc/passwd")"
[ ! -e "$ROOT/usr/bin/cloud-init" ] || echo "Note: the image has cloud-init."

# The test user, in sudo and the groups of the image's own first user,
# with a random password nobody ever sees: the harness logs in by SSH key,
# and the desktop logs in by itself.
FIRST_USER=$(awk -F: '$3 == 1000 { print $1 }' "$ROOT/etc/passwd")
GROUPS_OF_FIRST=sudo
if [ -n "$FIRST_USER" ]; then
  GROUPS_OF_FIRST=$({ echo sudo; chroot "$ROOT" id -nG "$FIRST_USER" | tr ' ' '\n'; } |
    grep -vx "$FIRST_USER" | sort -u | paste -sd, -)
fi
chroot "$ROOT" useradd -m -s /bin/bash -c "OhMyDebn Tester" -G "$GROUPS_OF_FIRST" e2e
PASSWORD_HASH=$(openssl passwd -6 "$(head -c 32 /dev/urandom | base64)")
echo "e2e:$PASSWORD_HASH" | chroot "$ROOT" chpasswd -e
echo "Test user e2e, in groups $GROUPS_OF_FIRST"

# The rest as for the Mint templates. The SSH key without its comment,
# which could hold anything.
cp "$HERE/ubuntu/late.sh" "$STAGE/"
awk 'NR == 1 { print $1, $2 }' "$PUBKEY_FILE" >"$STAGE/authorized_keys"
if ! E2E_TARGET="$ROOT" E2E_FILES="$STAGE" sh "$HERE/mint22/finish.sh"; then
  echo "Readying the image failed; the end of its log ($ROOT/var/log/e2e-finish.log):" >&2
  tail -n 40 "$ROOT/var/log/e2e-finish.log" >&2
  exit 1
fi
# The SSH server starts at boot, which an image that already had it
# installed may not do (Kali doesn't).
chroot "$ROOT" systemctl is-enabled ssh.service >/dev/null 2>&1 ||
  chroot "$ROOT" systemctl enable ssh.service
# No sleeping: Plasma suspends the machine after 15 idle minutes, and a
# test VM that sleeps mid-test stops answering (the first Parrot update
# test did). Masking systemd's sleep targets refuses every suspend,
# whichever desktop asks.
chroot "$ROOT" systemctl mask sleep.target suspend.target hibernate.target \
  hybrid-sleep.target suspend-then-hibernate.target
echo "Ready: $(chroot "$ROOT" dpkg-query -W -f '${Package} ${Version}, ' openssh-server qemu-guest-agent)"

sync
umount -R "$ROOT"
qemu-nbd --disconnect "$NBD" >/dev/null
NBD=""

# --- Import into a new VM ----------------------------------------------------

step "VM $VMID ($NAME) in pool $POOL"
# UEFI without Secure Boot's keys: the image boots by UEFI only, through
# its EFI partition's fallback loader (\EFI\BOOT\BOOTX64.EFI), with no
# shim.
qm create "$VMID" \
  --name "$NAME" --pool "$POOL" \
  --description "OhMyDebn e2e template: Parrot OS $RELEASE Security ($IMAGE), built by tests/e2e/template-parrot7.sh" \
  --ostype l26 --cpu host --cores "$CORES" --memory "$MEMORY_MB" \
  --machine q35 --bios ovmf \
  --efidisk0 "$VM_STORAGE:1,efitype=4m,pre-enrolled-keys=0" \
  --scsihw virtio-scsi-single \
  --scsi0 "$VM_STORAGE:0,import-from=$WORK/disk.qcow2,discard=on,ssd=1" \
  --net0 "virtio,bridge=$BRIDGE" \
  --vga virtio --serial0 socket \
  --agent enabled=1 \
  --boot order=scsi0
rm -f "$WORK/disk.qcow2"

# --- Make it a template ------------------------------------------------------

step "Template"
qm template "$VMID"

echo
echo "Done: $NAME (VM $VMID) is a template in pool $POOL."
echo "Check it from the controller: bash ~/ohmydebn-e2e-scripts/smoke.sh $VMID"
