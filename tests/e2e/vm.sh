#!/bin/bash
#
# vm.sh: what every test that runs in a throwaway VM shares. Source it after
# lib.sh, then call e2e_vm_init. It clones a template into the pool, boots
# it, reaches it over SSH with the harness key, checks the desktop, takes
# screenshots, and destroys the clone on exit.
#
# Settings a test may set before e2e_vm_init:
#   KEEP=never|always|failed   what happens to the clone at the end
#                              (default never: it's destroyed)
#   E2E_SSH_KEY                the harness key (default ~/.ssh/id_ed25519)

# e2e_vm_init <test name> <template VM ID>: starts the results directory
# (~/e2e-results/<time>-<test>-<template>/, with everything printed copied
# to log.txt there) and the exit trap.
e2e_vm_init() {
  TEST_NAME="$1"
  TEMPLATE="$2"
  KEEP="${KEEP:-never}"
  SSH_KEY="${E2E_SSH_KEY:-$HOME/.ssh/id_ed25519}"
  [ -s "$SSH_KEY" ] || e2e_die "no harness SSH key at $SSH_KEY"

  RESULTS="$HOME/e2e-results/$(date +%Y%m%d-%H%M%S)-$TEST_NAME-$TEMPLATE"
  mkdir -p "$RESULTS"
  exec > >(tee "$RESULTS/log.txt") 2>&1

  VMID=""
  IP=""
  FAILED=0
  START=$SECONDS

  # Each clone makes new SSH host keys on first boot, so they're trusted on
  # first use, in a known_hosts file for this run only. The keepalives end
  # a session whose VM stopped answering instead of leaving it hanging.
  SSH_DIR=$(mktemp -d)
  SSH_OPTS=(-i "$SSH_KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5
    -o ServerAliveInterval=15 -o ServerAliveCountMax=4
    -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=$SSH_DIR/known_hosts")

  trap e2e_vm_exit EXIT
  TEMPLATE_NAME=$(e2e_api GET "/nodes/$PVE_NODE/qemu/$TEMPLATE/config" |
    python3 -c 'import json, sys; print(json.load(sys.stdin).get("name", ""))') ||
    e2e_die "can't read template $TEMPLATE (is it in pool $PVE_POOL?)"
  say "$TEST_NAME test of $TEMPLATE_NAME ($TEMPLATE) on $PVE_NODE; results in $RESULTS"
}

say() { printf '[%5ds] %s\n' $((SECONDS - START)) "$*"; }
pass() { say "PASS  $*"; }
fail() {
  say "FAIL  $*"
  FAILED=$((FAILED + 1))
}

# e2e_task <method> <path> [curl args...]: runs a Proxmox action that
# returns a task, and waits for the task.
e2e_task() {
  local reply upid
  reply=$(e2e_api "$@") || return 1
  upid=$(grep -o 'UPID:[^"]*' <<<"$reply" || true)
  [ -z "$upid" ] || e2e_wait_task "$upid" 600 >/dev/null
}

# Whether the pool still holds VM $1.
e2e_in_pool() {
  e2e_api GET "/pools?poolid=$PVE_POOL" | python3 -c '
import json, sys
sys.exit(not any(m.get("vmid") == int(sys.argv[1]) for p in json.load(sys.stdin) for m in p.get("members", [])))
' "$1"
}

# Once the VM is gone, the token can no longer read its delete task's
# status (that's checked against the VM's own permissions), so success is
# judged by the VM having left the pool, not by the task.
e2e_destroy_clone() {
  [ -n "$VMID" ] || return 0
  say "Destroying VM $VMID"
  e2e_task POST "/nodes/$PVE_NODE/qemu/$VMID/status/stop" || true
  e2e_task DELETE "/nodes/$PVE_NODE/qemu/$VMID?purge=1&destroy-unreferenced-disks=1" 2>/dev/null || true
  for _ in 1 2 3 4 5 6; do
    e2e_in_pool "$VMID" || return 0
    sleep 5
  done
  say "Couldn't destroy VM $VMID; remove it by hand"
}

e2e_vm_exit() {
  local status=$?
  if [ -n "$VMID" ] && { [ "$KEEP" = always ] || { [ "$KEEP" = failed ] && [ "$status" != 0 ]; }; }; then
    say "Kept VM $VMID${IP:+ at $IP (ssh -i $SSH_KEY e2e@$IP)}"
  else
    e2e_destroy_clone
  fi
  rm -rf "${SSH_DIR:-}"
  e2e_cleanup
  exit "$status"
}

# The first non-loopback IPv4 address the guest agent reports, if any.
# Until the agent starts in the guest, the API refuses the question.
e2e_guest_ipv4() {
  local reply
  reply=$(e2e_api GET "/nodes/$PVE_NODE/qemu/$VMID/agent/network-get-interfaces" 2>/dev/null) ||
    return 0
  python3 -c '
import json, sys
for iface in (json.load(sys.stdin) or {}).get("result", []):
    if iface.get("name") == "lo":
        continue
    for a in iface.get("ip-addresses", []):
        if a.get("ip-address-type") == "ipv4":
            print(a["ip-address"])
            sys.exit()
' <<<"$reply"
}

# guest <command>: runs a command in the VM as e2e, with no stdin.
guest() { ssh "${SSH_OPTS[@]}" "e2e@$IP" "$@" </dev/null; }

# guest_session <command>: runs a command in the VM with the environment
# of e2e's running Cinnamon session (its session bus, DISPLAY or
# WAYLAND_DISPLAY, XDG_* and so on), as if typed in a terminal on that
# desktop. A bare SSH login has none of that, and gsettings, gdbus and the
# doctor's session checks would see a different, empty session.
guest_session() {
  local script
  script='pid=$(pgrep -u e2e -xo cinnamon) || { echo "Cinnamon is not running" >&2; exit 97; }
while IFS= read -r -d "" kv; do export "$kv"; done </proc/$pid/environ
cd ~
'"$1"
  guest "bash -c $(printf %q "$script")"
}

# wait_for <seconds> <command...>: retries the command every 5 seconds.
wait_for() {
  local timeout="$1" t
  shift
  for ((t = 0; t < timeout; t += 5)); do
    "$@" >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

# e2e_wait_ssh: waits for the guest agent's address and an SSH login.
e2e_wait_ssh() {
  local t
  IP=""
  for ((t = 0; t < 300; t += 5)); do
    IP=$(e2e_guest_ipv4)
    [ -n "$IP" ] && break
    sleep 5
  done
  [ -n "$IP" ] || e2e_die "the guest agent reported no IPv4 address within 5 minutes"
  wait_for 120 guest true || e2e_die "no SSH login as e2e@$IP with $SSH_KEY within 2 minutes"
}

# e2e_clone_and_boot: a linked clone of the template, started, reachable.
e2e_clone_and_boot() {
  VMID=$(e2e_next_vmid)
  say "Cloning template $TEMPLATE to VM $VMID (linked clone)"
  e2e_task POST "/nodes/$PVE_NODE/qemu/$TEMPLATE/clone" \
    --data-urlencode "newid=$VMID" --data-urlencode "name=e2e-$TEST_NAME-$TEMPLATE" \
    --data-urlencode "pool=$PVE_POOL" --data-urlencode full=0 ||
    {
      VMID=""
      e2e_die "couldn't clone template $TEMPLATE"
    }
  say "Starting VM $VMID"
  e2e_task POST "/nodes/$PVE_NODE/qemu/$VMID/status/start" || e2e_die "VM $VMID didn't start"
  e2e_wait_ssh
  pass "VM $VMID is up at $IP and takes the harness key over SSH"
}

# e2e_reboot: reboots the VM and waits until it's back on a new boot.
e2e_reboot() {
  local boot now ip t
  boot=$(guest 'cat /proc/sys/kernel/random/boot_id') || e2e_die "lost SSH to VM $VMID before the reboot"
  say "Rebooting VM $VMID"
  guest 'sudo systemctl reboot' 2>/dev/null || true
  for ((t = 0; t < 300; t += 5)); do
    sleep 5
    if now=$(guest 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null); then
      [ "$now" != "$boot" ] && return 0
    else
      # DHCP may hand out a new address after the reboot.
      ip=$(e2e_guest_ipv4)
      [ -z "$ip" ] || IP=$ip
    fi
  done
  e2e_die "VM $VMID didn't come back from a reboot within 5 minutes"
}

# e2e_check_desktop: Cinnamon running for e2e in a graphical session.
# Prints the session type (x11 or wayland) to the log.
e2e_check_desktop() {
  local type
  say "Waiting for Cinnamon (up to 3 minutes)"
  if wait_for 180 guest 'pgrep -u e2e -x cinnamon'; then
    pass "Cinnamon is running for e2e"
  else
    fail "Cinnamon isn't running for e2e"
    guest 'loginctl list-sessions; systemctl status display-manager --no-pager' || true
    return 0
  fi
  type=$(guest 'for s in $(loginctl list-sessions --no-legend | awk "\$3==\"e2e\" {print \$1}"); do
    [ "$(loginctl show-session "$s" -p Class --value)" = user ] &&
      loginctl show-session "$s" -p Type --value && break; done' || true)
  if [ -n "$type" ]; then
    pass "graphical login session for e2e ($type)"
  else
    fail "no graphical login session for e2e"
  fi
}

# e2e_screenshot <name>: the whole screen, as <name>.png in the results.
# Cinnamon's own screenshot service works on X11 and Wayland. Newer
# Cinnamon (Mint 27) serves it as org.cinnamon.Screenshot; older releases
# (6.4 in Debian 13) as org.gnome.Shell.Screenshot, with the same call.
e2e_screenshot() {
  local shot="/home/e2e/e2e-$1.png" service
  service=$(guest_session "rm -f $shot
for name in org.cinnamon.Screenshot org.gnome.Shell.Screenshot; do
  gdbus call --session --dest \$name --object-path /\${name//.//} \\
    --method \$name.Screenshot false false $shot >/dev/null 2>&1 &&
    test -s $shot && echo \$name && break
done" || true)
  if [ -n "$service" ] && scp -q "${SSH_OPTS[@]}" "e2e@$IP:$shot" "$RESULTS/$1.png"; then
    pass "screenshot via $service ($RESULTS/$1.png)"
  else
    fail "screenshot $1 (neither org.cinnamon.Screenshot nor org.gnome.Shell.Screenshot worked)"
  fi
}

# e2e_save_journal <name>: this boot's journal, and its errors alone.
e2e_save_journal() {
  guest 'journalctl -b --no-pager' >"$RESULTS/$1-journal.txt" 2>&1 || true
  guest 'journalctl -b -p err --no-pager -q' >"$RESULTS/$1-errors.txt" 2>&1 || true
  say "Journal: $RESULTS/$1-journal.txt ($(wc -l <"$RESULTS/$1-errors.txt") error lines in $1-errors.txt)"
}

# e2e_vm_finish: the verdict, and the exit status that goes with it.
e2e_vm_finish() {
  echo
  if [ "$FAILED" = 0 ]; then
    say "$TEST_NAME test of $TEMPLATE_NAME ($TEMPLATE) passed"
  else
    say "$TEST_NAME test of $TEMPLATE_NAME ($TEMPLATE): $FAILED check(s) failed"
    exit 1
  fi
}
