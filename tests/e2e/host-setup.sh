#!/bin/bash
#
# host-setup.sh: one-time setup of the Proxmox VE host for the end-to-end
# test harness. Run it as root on the Proxmox host itself (from the web UI's
# Shell, not over a terminal Claude can read: it prints the API token's
# secret once).
#
# What it does:
#   1. Creates the "e2e" resource pool. Every test template and test VM
#      lives in it.
#   2. Creates custom roles with explicit privilege lists (rather than
#      relying on what a built-in PVE* role happens to contain in this
#      Proxmox version - pveum rejects a privilege name it doesn't know, so
#      a wrong name stops the script here instead of failing later).
#   3. Creates the user e2e@pve (no password, so it can't log in) and its
#      privilege-separated API token "harness", and grants the roles to
#      both: a privsep token gets the intersection of the two.
#      Nothing here grants Sys.Console, Sys.Modify or Permissions.Modify,
#      so the token can't reach a host shell or widen its own rights.
#   4. Creates the controller VM (outside the pool, so the harness can't
#      delete or stop the VM it runs on) from Debian 13's cloud image, with
#      a static IP and only the given SSH key.
#
# Usage: host-setup.sh <controller-ip/prefix> <ssh-public-key-file>
#   e.g. host-setup.sh 192.0.2.47/24 /root/workstation.pub
#
# Safe to run again: each step skips what already exists (roles are reset
# to the privileges listed here).
#
# The defaults below are Proxmox's own. A host with other storage or
# bridge names sets them in the environment (E2E_VM_STORAGE=... and so on),
# and then the same values in the controller's config (config.example).

set -euo pipefail

POOL="${E2E_POOL:-e2e}"
USER_ID="${E2E_USER_ID:-e2e@pve}"
TOKEN_ID="${E2E_TOKEN_ID:-harness}"
CONTROLLER_VMID="${E2E_CONTROLLER_VMID:-800}"
CONTROLLER_NAME=e2e-controller
VM_STORAGE="${E2E_VM_STORAGE:-local-lvm}"
ISO_STORAGE="${E2E_ISO_STORAGE:-local}"
BRIDGE="${E2E_BRIDGE:-vmbr0}"
IMAGE_DIR=/root/e2e-images
IMAGE_BASE_URL=https://cloud.debian.org/images/cloud/trixie/latest
IMAGE_FILE=debian-13-genericcloud-amd64.qcow2

if [ $# -ne 2 ]; then
  echo "Usage: $0 <controller-ip/prefix> <ssh-public-key-file>" >&2
  exit 1
fi
CONTROLLER_IP="$1"
PUBKEY_FILE="$2"

[ "$(id -u)" -eq 0 ] || { echo "Run this as root on the Proxmox host." >&2; exit 1; }
command -v pveum >/dev/null || { echo "pveum not found: is this a Proxmox VE host?" >&2; exit 1; }
[[ "$CONTROLLER_IP" == */* ]] || { echo "Give the controller IP with its prefix, e.g. 192.0.2.47/24." >&2; exit 1; }
[ -s "$PUBKEY_FILE" ] || { echo "No SSH public key at $PUBKEY_FILE." >&2; exit 1; }
grep -q '^ssh-' "$PUBKEY_FILE" || { echo "$PUBKEY_FILE doesn't look like an SSH public key." >&2; exit 1; }

NODE=$(hostname)
GATEWAY=$(ip route show default | awk '/default/ {print $3; exit}')
[ -n "$GATEWAY" ] || { echo "No default route on this host, so no gateway for the controller." >&2; exit 1; }

step() { echo; echo "==> $*"; }

# --- 1. Pool -----------------------------------------------------------------

step "Pool $POOL"
if pveum pool list --output-format json | grep -q "\"poolid\":\"$POOL\""; then
  echo "exists"
else
  # VMs only: storages get their own ACLs below. A storage in the pool
  # would also inherit the pool's VM privileges on its /storage path,
  # which mean nothing there and only muddle `pveum ... permissions`.
  pveum pool add "$POOL" --comment "OhMyDebn end-to-end test templates and VMs"
fi

# --- 2. Roles ----------------------------------------------------------------

# role <name> <privileges...>
role() {
  local name="$1"
  shift
  if pvesh get "/access/roles/$name" >/dev/null 2>&1; then
    pveum role modify "$name" --privs "$*"
  else
    pveum role add "$name" --privs "$*"
  fi
  echo "$name: $*"
}

step "Roles"
# Create, clone, configure, start/stop, snapshot and delete VMs in the pool.
# VM.GuestAgent.Audit reads a guest's IP addresses; nothing runs commands
# through the agent (the harness uses SSH into the guests).
role E2EVM \
  VM.Allocate VM.Audit VM.Clone \
  VM.Config.CDROM VM.Config.CPU VM.Config.Cloudinit VM.Config.Disk \
  VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options \
  VM.PowerMgmt VM.Snapshot VM.Snapshot.Rollback VM.GuestAgent.Audit \
  Pool.Audit
# Disk space for VM disks, and reading ISOs.
role E2EStorage Datastore.AllocateSpace Datastore.Audit
# Attaching VM network cards to the bridge.
role E2ENet SDN.Use
# Read-only host status and logs, for diagnosing failures. Deliberately no
# Sys.Console (a host shell) and no Sys.Modify.
role E2EHostRead Sys.Audit Sys.Syslog

# --- 3. User, token, permissions --------------------------------------------

step "User $USER_ID"
if pvesh get "/access/users/$USER_ID" >/dev/null 2>&1; then
  echo "exists"
else
  pveum user add "$USER_ID" --comment "OhMyDebn e2e harness (API token only, no login)"
fi

step "API token $USER_ID!$TOKEN_ID"
if pvesh get "/access/users/$USER_ID/token/$TOKEN_ID" >/dev/null 2>&1; then
  echo "exists (its secret was shown when it was created; to get a new one, delete it with"
  echo "  pveum user token remove $USER_ID $TOKEN_ID"
  echo "and run this script again)"
else
  echo "COPY THE \"value\" BELOW NOW - Proxmox shows it only once."
  pveum user token add "$USER_ID" "$TOKEN_ID" --privsep 1 --comment "OhMyDebn e2e harness"
fi

# grant <path> <role>: to the user and to its token (a privsep token gets
# the intersection of the two).
grant() {
  pveum acl modify "$1" --users "$USER_ID" --roles "$2"
  pveum acl modify "$1" --tokens "$USER_ID!$TOKEN_ID" --roles "$2"
  echo "$1: $2"
}

step "Permissions"
grant "/pool/$POOL" E2EVM
grant "/storage/$VM_STORAGE" E2EStorage
grant "/storage/$ISO_STORAGE" E2EStorage
grant "/sdn/zones/localnetwork/$BRIDGE" E2ENet
grant "/nodes/$NODE" E2EHostRead

# --- 4. Controller VM --------------------------------------------------------

step "Controller VM $CONTROLLER_VMID ($CONTROLLER_NAME)"
if qm status "$CONTROLLER_VMID" >/dev/null 2>&1; then
  echo "exists"
else
  mkdir -p "$IMAGE_DIR"
  cd "$IMAGE_DIR"
  echo "Downloading $IMAGE_FILE and its checksums from $IMAGE_BASE_URL"
  curl -fL --proto '=https' -o "$IMAGE_FILE" "$IMAGE_BASE_URL/$IMAGE_FILE"
  curl -fL --proto '=https' -o SHA512SUMS "$IMAGE_BASE_URL/SHA512SUMS"
  grep " $IMAGE_FILE\$" SHA512SUMS | sha512sum -c -

  qm create "$CONTROLLER_VMID" \
    --name "$CONTROLLER_NAME" \
    --description "Runs the OhMyDebn e2e harness. Outside the $POOL pool on purpose." \
    --ostype l26 --cpu host --cores 2 --memory 4096 \
    --scsihw virtio-scsi-single \
    --scsi0 "$VM_STORAGE:0,import-from=$IMAGE_DIR/$IMAGE_FILE,discard=on,ssd=1" \
    --ide2 "$VM_STORAGE:cloudinit" \
    --boot order=scsi0 \
    --serial0 socket --vga serial0 \
    --net0 "virtio,bridge=$BRIDGE" \
    --onboot 1
  qm disk resize "$CONTROLLER_VMID" scsi0 32G
  qm set "$CONTROLLER_VMID" \
    --ciuser e2e \
    --sshkeys "$PUBKEY_FILE" \
    --ipconfig0 "ip=$CONTROLLER_IP,gw=$GATEWAY"
  qm start "$CONTROLLER_VMID"
fi

# --- Summary -----------------------------------------------------------------

step "What the token can do"
pveum user token permissions "$USER_ID" "$TOKEN_ID"

cat <<EOF

Done. Next:
  1. Wait a minute for the controller to boot, then from your workstation:
       ssh e2e@${CONTROLLER_IP%/*}
  2. On the controller, save the token as one line, readable only by you:
       mkdir -p ~/.config/ohmydebn-e2e
       install -m 600 /dev/null ~/.config/ohmydebn-e2e/token
       nano ~/.config/ohmydebn-e2e/token
     The line is: $USER_ID!$TOKEN_ID=<the value shown above>
  3. Copy this host's CA certificate (it's public) to the same folder:
       /etc/pve/pve-root-ca.pem
  4. Copy tests/e2e/config.example there as "config" and set
     PVE_HOST to this host's address and PVE_NODE=$NODE.
  5. Run tests/e2e/check-access.sh on the controller.
EOF
