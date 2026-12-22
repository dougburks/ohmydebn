#!/bin/bash
#
# check-access.sh: checks that the harness's API token can do what the
# harness needs and nothing it shouldn't. Run it on the controller VM after
# host-setup.sh, and again after any Proxmox upgrade (privilege names and
# role contents have changed between Proxmox versions).
#
# It creates one small VM in the pool and deletes it again. The refusal
# checks only ask for things a correctly scoped token can't do; if one is
# allowed after all, it says so and what to clean up.
#
# Usage: tests/e2e/check-access.sh

set -euo pipefail

# shellcheck source=tests/e2e/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
e2e_load_config

FAILED=0

# expect <allowed|denied> <description> <method> <path> [curl args...]
expect() {
  local want="$1" desc="$2" reply code
  shift 2
  reply=$(e2e_call "$@")
  code=${reply%% *}
  if { [ "$want" = allowed ] && [[ "$code" == 2* ]]; } ||
    { [ "$want" = denied ] && [ "$code" = 403 ]; }; then
    printf 'PASS  %-7s %s\n' "$want" "$desc"
  else
    printf 'FAIL  %-7s %s: got %s %s\n' "$want" "$desc" "$code" "${reply#* }" | cut -c1-200
    FAILED=$((FAILED + 1))
  fi
  LAST_REPLY="$reply"
}

upid_of() { grep -o 'UPID:[^"]*' <<<"$1" || true; }

echo "Proxmox API at $E2E_API (node $PVE_NODE, pool $PVE_POOL)"
echo

expect allowed "API version (TLS verified against $PVE_CA_FILE)" GET /version
expect allowed "host status" GET "/nodes/$PVE_NODE/status"
expect allowed "host system log" GET "/nodes/$PVE_NODE/syslog?limit=1"
expect allowed "pool $PVE_POOL" GET "/pools?poolid=$PVE_POOL"
expect allowed "$PVE_VM_STORAGE usage" GET "/nodes/$PVE_NODE/storage/$PVE_VM_STORAGE/status"
expect allowed "$PVE_ISO_STORAGE contents" GET "/nodes/$PVE_NODE/storage/$PVE_ISO_STORAGE/content"

VMID=$(e2e_next_vmid)
expect allowed "create VM $VMID in the pool, on $PVE_BRIDGE, with a 1 GB disk" \
  POST "/nodes/$PVE_NODE/qemu" \
  --data-urlencode "vmid=$VMID" --data-urlencode "pool=$PVE_POOL" \
  --data-urlencode name=e2e-access-check --data-urlencode memory=512 \
  --data-urlencode "net0=virtio,bridge=$PVE_BRIDGE" \
  --data-urlencode "scsi0=$PVE_VM_STORAGE:1"
UPID=$(upid_of "$LAST_REPLY")
if [ -n "$UPID" ] && e2e_wait_task "$UPID" >/dev/null; then
  expect allowed "delete VM $VMID and its disk" \
    DELETE "/nodes/$PVE_NODE/qemu/$VMID?purge=1&destroy-unreferenced-disks=1"
  UPID=$(upid_of "$LAST_REPLY")
  if [ -z "$UPID" ] || ! e2e_wait_task "$UPID" >/dev/null; then
    echo "FAIL  VM $VMID wasn't deleted: remove it in the Proxmox web UI"
    FAILED=$((FAILED + 1))
  fi
elif [ -n "$UPID" ]; then
  echo "FAIL  creating VM $VMID failed: see its task log in the Proxmox web UI"
  FAILED=$((FAILED + 1))
fi

expect denied "a VM outside the pool (the controller, 800)" GET "/nodes/$PVE_NODE/qemu/800/status/current"
expect denied "a host shell" POST "/nodes/$PVE_NODE/termproxy"
expect denied "creating a VM outside the pool" POST "/nodes/$PVE_NODE/qemu" \
  --data-urlencode "vmid=$((VMID + 1))" --data-urlencode memory=512
if [[ "$LAST_REPLY" == 2* ]]; then
  echo "      ^ a VM $((VMID + 1)) may now exist outside the pool: delete it as root"
fi
expect denied "changing host networking" POST "/nodes/$PVE_NODE/network" \
  --data-urlencode iface=vmbr99 --data-urlencode type=bridge
expect denied "storage configuration" GET "/storage/$PVE_VM_STORAGE"
# Not checked by trying: granting itself a role. If that were allowed, the
# attempt would succeed and widen the token. No role host-setup.sh grants
# includes Permissions.Modify; `pveum user token permissions` shows that.

echo
if [ "$FAILED" -eq 0 ]; then
  echo "All checks passed."
else
  echo "$FAILED check(s) failed."
  exit 1
fi
