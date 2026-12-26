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
# (~/e2e-results/<time>-<test>-<template>/, or <test>-<template>/ inside
# E2E_RUN_DIR when run.sh runs it, with everything printed copied to
# log.txt there) and the exit trap.
e2e_vm_init() {
  TEST_NAME="$1"
  TEMPLATE="$2"
  KEEP="${KEEP:-never}"
  SSH_KEY="${E2E_SSH_KEY:-$HOME/.ssh/id_ed25519}"
  [ -s "$SSH_KEY" ] || e2e_die "no harness SSH key at $SSH_KEY"

  if [ -n "${E2E_RUN_DIR:-}" ]; then
    RESULTS="$E2E_RUN_DIR/$TEST_NAME-$TEMPLATE"
  else
    RESULTS="$HOME/e2e-results/$(date +%Y%m%d-%H%M%S)-$TEST_NAME-$TEMPLATE"
  fi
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
# With E2E_KNOWN_FAILS set, a failed check is noted and not counted:
# update-test.sh sets it while checking the stable install it starts
# from, whose bugs are already released. The update is what's tested.
fail() {
  if [ -n "${E2E_KNOWN_FAILS:-}" ]; then
    say "Note: stable already fails this: $*"
    return
  fi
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

# The shell function that gives a command in the VM the environment of
# e2e's running desktop session (its session bus, DISPLAY or
# WAYLAND_DISPLAY, XDG_* and so on), as if typed in a terminal on that
# desktop. A bare SSH login has none of that, and gsettings, gdbus and the
# doctor's session checks would see a different, empty session. The
# environment is borrowed from the desktop's main process: Cinnamon's
# once OhMyDebn is installed, before that whatever desktop the template
# ships (GNOME on Ubuntu). It fails if no desktop is running.
E2E_SESSION_ENV='e2e_session_env() {
  local p pid=""
  for p in cinnamon gnome-shell cosmic-session xfce4-session plasmashell; do
    pid=$(pgrep -u e2e -xo "$p") && break
  done
  [ -n "$pid" ] || { echo "No desktop session is running for e2e" >&2; return 97; }
  while IFS= read -r -d "" kv; do export "$kv"; done </proc/$pid/environ
  # gnome-shell is the Wayland compositor itself, so its own environment
  # has no WAYLAND_DISPLAY, which a terminal on that desktop would have.
  if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/wayland-0" ]; then
    export WAYLAND_DISPLAY=wayland-0
  fi
  cd ~
}'

# guest_session <command>: runs a command in the VM in e2e's desktop
# session's environment (see E2E_SESSION_ENV).
guest_session() {
  local script
  script="$E2E_SESSION_ENV
e2e_session_env || exit 97
$1"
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
# Tests running at the same time (run.sh runs several) would otherwise
# pick the same free VM ID: the ID is taken only once the clone exists. So
# picking it and cloning happen under a lock on the controller.
e2e_clone_and_boot() {
  local lock_dir="$HOME/.cache/ohmydebn-e2e" lock
  mkdir -p "$lock_dir"
  exec {lock}>"$lock_dir/vmid.lock"
  flock "$lock"
  VMID=$(e2e_next_vmid)
  say "Cloning template $TEMPLATE to VM $VMID (linked clone)"
  e2e_task POST "/nodes/$PVE_NODE/qemu/$TEMPLATE/clone" \
    --data-urlencode "newid=$VMID" --data-urlencode "name=e2e-$TEST_NAME-$TEMPLATE" \
    --data-urlencode "pool=$PVE_POOL" --data-urlencode full=0 ||
    {
      VMID=""
      e2e_die "couldn't clone template $TEMPLATE"
    }
  exec {lock}>&-
  e2e_fixed_mac
  say "Starting VM $VMID"
  e2e_task POST "/nodes/$PVE_NODE/qemu/$VMID/status/start" || e2e_die "VM $VMID didn't start"
  e2e_wait_ssh
  pass "VM $VMID is up at $IP and takes the harness key over SSH"
}

# e2e_fixed_mac: gives the clone a MAC address of its VM ID's own. A clone
# gets a new random one, so every test VM took a new DHCP lease, and after
# a day of test runs the router's pool ran out (no address within 5
# minutes, on every template). With one MAC per VM ID, a test VM gets the
# lease its ID had last time. 02: marks the address as locally assigned,
# so it can't be any real card's.
e2e_fixed_mac() {
  local net0 mac
  mac=$(printf '02:E2:E0:00:%02X:%02X' $((VMID >> 8 & 255)) $((VMID & 255)))
  net0=$(e2e_api GET "/nodes/$PVE_NODE/qemu/$VMID/config" | python3 -c '
import json, re, sys
net0 = (json.load(sys.stdin) or {}).get("net0", "")
# "virtio=BC:24:11:..,bridge=vmbr0": the model, then its MAC.
print(re.sub(r"^([a-z0-9]+)=[0-9A-Fa-f:]{17}", r"\1=" + sys.argv[1], net0))
' "$mac")
  [[ "$net0" == *"=$mac,"* ]] || e2e_die "VM $VMID has no network card to give a MAC address (net0: ${net0:-none})"
  e2e_api PUT "/nodes/$PVE_NODE/qemu/$VMID/config" --data-urlencode "net0=$net0" >/dev/null ||
    e2e_die "couldn't set VM $VMID's MAC address"
}

# e2e_reboot: reboots the VM and waits until it's back on a new boot.
e2e_reboot() {
  local boot now ip t
  boot=$(guest 'cat /proc/sys/kernel/random/boot_id') || e2e_die "lost SSH to VM $VMID before the reboot"
  say "Rebooting VM $VMID"
  # reboot, not systemctl reboot: Devuan has no systemd, and with systemd
  # reboot is systemctl's.
  guest 'sudo reboot' 2>/dev/null || true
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

# e2e_check_desktop [cinnamon]: a desktop running for e2e in a graphical
# session: with "cinnamon" (after OhMyDebn is installed) it must be
# Cinnamon, otherwise whatever desktop the template ships. Prints the
# session type (x11 or wayland) to the log.
e2e_check_desktop() {
  local want="${1:-}" desktops="cinnamon gnome-shell cosmic-session xfce4-session plasmashell" desktop type
  [ "$want" = cinnamon ] && desktops=cinnamon
  say "Waiting for ${want:+Cinnamon, }the desktop (up to 3 minutes)"
  if wait_for 180 guest "for p in $desktops; do pgrep -u e2e -x \$p && exit; done; exit 1"; then
    desktop=$(guest "for p in $desktops; do pgrep -u e2e -x \$p >/dev/null && echo \$p && exit; done")
    pass "the desktop is running for e2e ($desktop)"
  else
    if [ "$want" = cinnamon ]; then fail "Cinnamon isn't running for e2e"; else fail "no desktop is running for e2e"; fi
    guest 'loginctl list-sessions; systemctl status display-manager --no-pager 2>/dev/null ||
      ps -eo pid,args | grep -E "slim|lightdm|gdm|sddm" | grep -v grep' || true
    return 0
  fi
  # The harness's own SSH login is a user session too (type tty), and
  # loginctl may list it first (it did on Mint), so only an X11 or Wayland
  # session counts. SLiM (Devuan) marks its own login screen's session as a
  # greeter, and the desktop it starts after logging in carries on in that
  # same session, so a greeter-class session of e2e's is its desktop.
  # On MX started with SysV init, elogind keeps the sessions but loginctl
  # is systemd's, which refuses to run without systemd, so then the
  # sessions are read from the state files logind and elogind both keep
  # in /run/systemd/sessions (USER=, CLASS=, TYPE=, one file a session).
  type=$(guest 'if loginctl list-sessions >/dev/null 2>&1; then
    for s in $(loginctl list-sessions --no-legend | awk "\$3==\"e2e\" {print \$1}"); do
      case "$(loginctl show-session "$s" -p Class --value)" in user | greeter) ;; *) continue ;; esac
      t=$(loginctl show-session "$s" -p Type --value)
      case "$t" in x11 | wayland) echo "$t" && break ;; esac; done
  else
    for f in /run/systemd/sessions/*; do
      case "$f" in *.ref) continue ;; esac
      grep -qx USER=e2e "$f" || continue
      grep -qxE "CLASS=(user|greeter)" "$f" || continue
      t=$(sed -n "s/^TYPE=//p" "$f")
      case "$t" in x11 | wayland) echo "$t" && break ;; esac; done
  fi' || true)
  if [ -n "$type" ]; then
    pass "graphical login session for e2e ($type)"
    # A template that came with Cinnamon keeps the session type it had:
    # OhMyDebn once moved Mint 27 from Wayland to X11, and everything
    # still passed. (One that came with another desktop may change.)
    if [ -z "$want" ]; then
      if [ "$desktop" = cinnamon ]; then E2E_CINNAMON_TYPE=$type; fi
    elif [ -n "${E2E_CINNAMON_TYPE:-}" ] && [ "$type" != "$E2E_CINNAMON_TYPE" ]; then
      fail "Cinnamon ran on $E2E_CINNAMON_TYPE before OhMyDebn was installed, and now on $type"
    fi
  else
    fail "no graphical login session for e2e"
  fi
}

# e2e_screenshot <name>: the whole screen, as <name>.png in the results.
# Cinnamon's own screenshot service works on X11 and Wayland. Newer
# Cinnamon serves it as org.cinnamon.Screenshot; older releases (6.4 in
# Debian 13) as org.gnome.Shell.Screenshot. Its Screenshot call took
# (include_cursor, flash, filename) until Cinnamon 6.8 (Mint 27), which
# made it (include_cursor, filename, copy_to_clipboard): both are tried.
# GNOME's own copy of that service refuses callers it doesn't know, so
# before OhMyDebn installs Cinnamon a missing screenshot is only noted.
e2e_screenshot() {
  local shot="/home/e2e/e2e-$1.png" service
  service=$(guest_session "rm -f $shot
for name in org.cinnamon.Screenshot org.gnome.Shell.Screenshot; do
  for args in 'false false $shot' 'false $shot false'; do
    gdbus call --session --dest \$name --object-path /\${name//.//} \\
      --method \$name.Screenshot \$args >/dev/null 2>&1 &&
      test -s $shot && echo \$name && break 2
  done
done" || true)
  if [ -n "$service" ] && scp -q "${SSH_OPTS[@]}" "e2e@$IP:$shot" "$RESULTS/$1.png"; then
    pass "screenshot via $service ($RESULTS/$1.png)"
  elif ! guest 'pgrep -u e2e -x cinnamon' >/dev/null; then
    say "No screenshot $1: this desktop isn't Cinnamon, whose screenshot service the harness uses"
  else
    fail "screenshot $1 (neither org.cinnamon.Screenshot nor org.gnome.Shell.Screenshot worked)"
  fi
}

# e2e_save_journal <name>: this boot's journal, and its errors alone.
# Without systemd (Devuan) there's no journal: the system log stands in
# for it, all of it rather than this boot's, and its lines that report an
# error or a failure for the errors.
e2e_save_journal() {
  guest 'if command -v journalctl >/dev/null; then journalctl -b --no-pager
    else sudo cat /var/log/syslog; fi' >"$RESULTS/$1-journal.txt" 2>&1 || true
  guest 'if command -v journalctl >/dev/null; then journalctl -b -p err --no-pager -q
    else sudo grep -iE "error|fail" /var/log/syslog; fi' >"$RESULTS/$1-errors.txt" 2>&1 || true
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

# --- OhMyDebn installs and updates --------------------------------------
#
# Two things differ from a user's own install or update, both because the
# harness reaches the VM over SSH:
#  - Before the install, ufw is installed and told to let the controller
#    (only) in on port 22 (e2e_allow_controller_ssh). OhMyDebn turns the
#    firewall on and denies all incoming connections, which would otherwise
#    lock the harness out after a reboot. OhMyDebn still turns it on.
#  - Installs and updates are started detached from the SSH login, with the
#    desktop session's environment and none of SSH's (e2e_run_in_session).
#    ufw refuses to turn on when it finds sshd among its parent processes,
#    so an install run straight from SSH would end without a firewall,
#    unlike any real one; detached, a dropped connection can't kill it
#    either.

# e2e_repo_uri <testing|stable>: that OhMyDebn apt repo's address.
e2e_repo_uri() {
  case "$1" in
  testing) echo https://packages-testing.ohmydebn.org/ ;;
  stable) echo https://packages.ohmydebn.org/ ;;
  *) e2e_die "the channel must be testing or stable, not '$1'" ;;
  esac
}

e2e_allow_controller_ssh() {
  local controller
  controller=$(guest 'echo "${SSH_CLIENT%% *}"')
  say "Letting the controller ($controller) through the firewall on port 22"
  # PackageKit refreshes the package lists right after boot and holds apt's
  # lock meanwhile, so the update is retried until it gets the lock.
  wait_for 600 guest 'sudo apt-get -qq update' || e2e_die "apt-get update kept failing for 10 minutes"
  guest "sudo DEBIAN_FRONTEND=noninteractive apt-get -qq -o DPkg::Lock::Timeout=600 install -y ufw >/dev/null &&
    sudo ufw allow from $controller to any port 22 proto tcp >/dev/null" ||
    e2e_die "couldn't install ufw and allow SSH from the controller"
}

# The shell function a command in the VM downloads with: fetch <file>
# <https URL>. curl where the distro has it, else wget.
E2E_FETCH='fetch() {
  if command -v curl >/dev/null; then
    curl -fsSL --proto "=https" -o "$1" "$2"
  else
    wget -q --https-only -O "$1" "$2"
  fi
}'

# e2e_install_sh_url <branch>: that branch's install.sh on GitHub. Users
# get main's, through https://ohmydebn.org/install.sh.
e2e_install_sh_url() {
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] || e2e_die "'$1' isn't a branch name"
  echo "${E2E_INSTALL_URL:-https://raw.githubusercontent.com/dougburks/ohmydebn/refs/heads/$1/install.sh}"
}

# e2e_fetch_install_sh <url> [local file]: puts install.sh in e2e's home,
# from the local file on the controller if one is given, else the URL.
e2e_fetch_install_sh() {
  if [ -n "${2:-}" ]; then
    [ -s "$2" ] || e2e_die "no install.sh at $2"
    scp -q "${SSH_OPTS[@]}" "$2" "e2e@$IP:install.sh" || e2e_die "couldn't copy $2"
  else
    # The docs say to download it with curl, which some distros don't ship
    # (Ubuntu 24.04 Desktop has only wget): noted, then fetched with wget,
    # so the install still gets tested. install.sh installs curl itself.
    if ! guest 'command -v curl' >/dev/null; then
      say "Note: no curl here, so the docs' \"curl -LO https://ohmydebn.org/install.sh\" fails on this distro; using wget"
    fi
    guest "$E2E_FETCH
fetch install.sh '$1'" || e2e_die "couldn't download $1"
  fi
  say "install.sh sha256 $(guest 'sha256sum install.sh' | cut -c1-64)"
}

# e2e_preseed_repo <testing|stable>: points a new install at that repo.
# install.sh keeps an ohmydebn.sources it finds, so writing one first picks
# the repo. Its signing key has to come with it: on a new install,
# install.sh runs apt update (for curl and gpg) before it fetches the key,
# and apt refuses a repo whose key is missing. The key is checked against
# the fingerprint in the install.sh being tested, as install.sh checks it.
# Stable needs neither: that's install.sh's own default, and its own key
# download is then what gets tested.
e2e_preseed_repo() {
  local uri
  [ "$1" = stable ] && return 0
  uri=$(e2e_repo_uri "$1")
  guest "set -e
fpr=\$(sed -n 's/^OHMYDEBN_KEY_FINGERPRINT=\\([0-9A-F]\\{40\\}\\)\$/\\1/p' install.sh)
[ -n \"\$fpr\" ]
command -v gpg >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get -qq install -y gpg >/dev/null
d=\$(mktemp -d)
$E2E_FETCH
fetch \$d/key.asc https://packages.ohmydebn.org/repo-key.asc
got=\$(gpg --homedir \$d --show-keys --with-colons \$d/key.asc 2>/dev/null |
  awk -F: '\$1 == \"pub\" { want = 1; next } want && \$1 == \"fpr\" { print \$10; want = 0 }')
[ \"\$got\" = \"\$fpr\" ]
gpg --homedir \$d --dearmor -o \$d/keyring.gpg \$d/key.asc
sudo install -m 644 \$d/keyring.gpg /usr/share/keyrings/ohmydebn-keyring.gpg
rm -rf \$d
sudo tee /etc/apt/sources.list.d/ohmydebn.sources >/dev/null <<EOF
Types: deb
URIs: $uri
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/ohmydebn-keyring.gpg
EOF" || e2e_die "couldn't set up the $1 repo and its checked key"
  pass "$1 repo set up, with OhMyDebn's key checked against install.sh's fingerprint"
}

# e2e_run_in_session <name> <timeout minutes> <command> [answer]: runs the
# command (in e2e's home) detached from SSH, in the desktop session's
# environment, printing the installer's stages as they start. Its output
# goes to <name>.log in the results. Sets RUN_STATUS to its exit status
# (124: timed out) and records a pass or a fail.
#
# With "answer", a question the command stops at gets its default answer,
# as a user pressing Enter would. ohmydebn-update runs under script, in a
# terminal, and a package may ask there (ucf, about a config file the
# system came with modified, on Parrot's image); the update window shows
# its user that terminal to answer in. The command's input is then a FIFO
# the harness can write to, held open so the command never sees it end.
# When the log hasn't grown for 4 minutes and ends in a question, Enter
# goes in, once per question, logged as "Answered with the default", which
# run.sh lists under its table. Without "answer" the input stays
# /dev/null: install.sh reads it directly, and a FIFO would make a read
# that now ends at once wait for good.
ANSWER_STALL=240
e2e_run_in_session() {
  local name="$1" timeout="$2" command="$3" answer="${4:-}" t now last="" input="</dev/null"
  local size last_size="" still=0 question answered=""
  [ "$answer" = answer ] && input="<&3"
  guest "cat >e2e-run-$name.sh <<'EOF'
#!/bin/bash
unset SSH_CLIENT SSH_CONNECTION SSH_TTY SSH_AUTH_SOCK
$E2E_SESSION_ENV
e2e_session_env || { echo 98 >e2e-$name.status; exit; }
[ ! -p e2e-$name.in ] || exec 3<>e2e-$name.in
timeout ${timeout}m $command >e2e-$name.log 2>&1 $input
echo \$? >e2e-$name.status.new && mv e2e-$name.status.new e2e-$name.status
EOF
rm -f e2e-$name.status e2e-$name.log e2e-$name.in
[ '$answer' != answer ] || mkfifo e2e-$name.in"
  say "Running $command (up to $timeout minutes)"
  say "Follow it with: ssh -i $SSH_KEY e2e@$IP tail -f e2e-$name.log"
  guest "setsid -f bash e2e-run-$name.sh >/dev/null 2>&1" || e2e_die "couldn't start $command"

  RUN_STATUS=""
  for ((t = 0; t < (timeout + 5) * 60; t += 30)); do
    sleep 30
    RUN_STATUS=$(guest "cat e2e-$name.status 2>/dev/null" || true)
    [ -n "$RUN_STATUS" ] && break
    # The newest stage from the installer's own timeline, when it changes.
    now=$(guest 'tail -1 .local/state/ohmydebn-logs/stages-latest.log 2>/dev/null' || true)
    if [ -n "$now" ] && [ "$now" != "$last" ]; then
      say "  $now"
      last="$now"
    fi
    [ "$answer" = answer ] || continue
    size=$(guest "stat -c %s e2e-$name.log 2>/dev/null" || true)
    if [ "$size" != "$last_size" ]; then
      last_size=$size
      still=0
      continue
    fi
    still=$((still + 30))
    [ "$still" -ge "$ANSWER_STALL" ] || continue
    # The log's last line, without the terminal's colors and carriage
    # returns: a question ends in "?" (dpkg's "[default=N] ?"), or in "?"
    # and the default answer, which debconf's text mode puts after it to
    # edit ("...php.ini? 2"), or in a choice in brackets ("[Y/n]").
    question=$(guest "tail -c 2000 e2e-$name.log | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\r/\n/g' |
      grep -v '^[[:space:]]*\$' | tail -1" || true)
    printf '%s\n' "$question" | grep -qE '\?[[:space:]]*[^[:space:]]{0,20}[[:space:]]*$|\[[^]]*/[^]]*\][[:space:]]*:?[[:space:]]*$' || continue
    if [ "$question" = "$answered" ]; then
      # Enter didn't move it on: say so once, and leave it to the timeout.
      [ "$still" -eq $((ANSWER_STALL * 2)) ] &&
        fail "still stopped at a question after answering it with the default: $question"
      continue
    fi
    guest "printf '\\n' >e2e-$name.in" || continue
    say "Answered with the default (Enter): $question"
    answered=$question
    still=0
  done
  scp -q "${SSH_OPTS[@]}" "e2e@$IP:e2e-$name.log" "$RESULTS/$name.log" || true

  case "$RUN_STATUS" in
  0) pass "$command finished (exit 0)" ;;
  "") e2e_die "$command didn't finish within $((timeout + 5)) minutes" ;;
  124) fail "$command timed out after $timeout minutes" ;;
  *) fail "$command failed (exit $RUN_STATUS)" ;;
  esac
  if [ "$RUN_STATUS" != 0 ]; then
    say "Last lines of $RESULTS/$name.log:"
    tail -25 "$RESULTS/$name.log" | sed 's/^/    /'
  fi
}

# e2e_check_package <testing|stable>: the ohmydebn package is installed,
# from that repo. Sets PKG_VERSION.
e2e_check_package() {
  local uri from host
  uri=$(e2e_repo_uri "$1")
  PKG_VERSION=$(guest "dpkg-query -W -f '\${Version}' ohmydebn 2>/dev/null" || true)
  if [ -z "$PKG_VERSION" ]; then
    fail "the ohmydebn package isn't installed"
    return 0
  fi
  pass "ohmydebn $PKG_VERSION is installed"
  from=$(guest "apt-cache policy ohmydebn 2>/dev/null | grep -A1 -F '*** $PKG_VERSION' | tail -1" || true)
  host=${uri#https://}
  if [[ "$from" == *" https://${host%/} "* ]]; then
    pass "it came from the $1 repo"
  else
    fail "it didn't come from the $1 repo ($uri): ${from:-no source}"
  fi
}

# A known crash that isn't OhMyDebn's: Cinnamon segfaults in Mesa's
# software renderer (llvmpipe) a few seconds after it starts, on some logins
# in a VM without 3D acceleration. At login csd-background sets the root
# background twice, freeing the first pixmap; Cinnamon can start drawing it
# just before that, and Mesa 25's drisw then gets no size for the freed
# pixmap and uses uninitialized memory as one, allocating a 3 GB image
# whose 32-bit offsets overflow. Fixed upstream in Mesa 26.2 (commit
# ced5ef2c); Debian 13 and Devuan 6 have 25.0.7. Seen on Devuan 6 on about
# one login in seven, and once on Zorin OS 18.
E2E_KNOWN_CRASH="Cinnamon crashed in Mesa's software renderer (llvmpipe), a Mesa bug fixed in 26.2"
# How long after Cinnamon starts the crash is looked for: it came 5 seconds
# in, every time it was seen.
E2E_CRASH_SETTLE=15

# e2e_known_crash: true if this boot has the known crash: a segfault in an
# llvmpipe thread in the kernel log (which is per boot), and no Cinnamon
# running for e2e.
e2e_known_crash() {
  guest 'sudo dmesg | grep -qE "llvmpipe-[0-9]+\[[0-9]+\]: segfault" && ! pgrep -u e2e -x cinnamon >/dev/null'
}

# e2e_settle_desktop: waits for Cinnamon to start and run past the point the
# known crash comes at. If it hit this boot, reboots once more and logs
# "Retried after a known crash", which run.sh's summary lists; a second
# crash is logged too, and left to fail the checks that follow. A Cinnamon
# that never starts is left to e2e_check_desktop.
e2e_settle_desktop() {
  wait_for 180 guest 'pgrep -u e2e -x cinnamon' >/dev/null || return 0
  sleep "$E2E_CRASH_SETTLE"
  e2e_known_crash || return 0
  say "Retried after a known crash: $E2E_KNOWN_CRASH. Rebooting once more"
  guest 'sudo dmesg | grep -E "llvmpipe-[0-9]+\[[0-9]+\]: segfault"' >"$RESULTS/known-crash-$1.txt" 2>&1 || true
  e2e_reboot
  wait_for 180 guest 'pgrep -u e2e -x cinnamon' >/dev/null || return 0
  sleep "$E2E_CRASH_SETTLE"
  if e2e_known_crash; then
    say "The known crash happened again after the second reboot: $E2E_KNOWN_CRASH"
  fi
}

# e2e_check_after_reboot <label>: reboots, then checks the desktop, the
# firewall and ohmydebn-doctor (doctor-<label>.txt), takes a screenshot
# (<label>.png), and saves the journal and OhMyDebn's own logs. A boot that
# hits the known Mesa crash is retried once (e2e_settle_desktop).
e2e_check_after_reboot() {
  local label="$1"
  e2e_reboot
  pass "VM $VMID rebooted and still takes SSH from the controller"
  e2e_settle_desktop "$label"
  e2e_check_desktop cinnamon
  guest 'sudo ufw status | head -1' | grep -q 'Status: active' &&
    pass "firewall is on" || fail "firewall is off"
  # The doctor checks that the clock is synchronized, and right after boot
  # it isn't yet: chrony needs a few seconds for its first answers. Give it
  # up to 2 minutes, as a user would by the time they ran the doctor; a
  # clock that never syncs still fails the doctor.
  wait_for 120 guest 'chronyc tracking 2>/dev/null | grep -qE "^Leap status *: *Normal" ||
    [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ]' ||
    say "The clock still isn't synchronized after 2 minutes"
  say "Running ohmydebn-doctor in the session"
  if guest_session '/usr/share/ohmydebn/bin/ohmydebn-doctor' >"$RESULTS/doctor-$label.txt" 2>&1; then
    pass "ohmydebn-doctor ($(grep -c '^  ok - ' "$RESULTS/doctor-$label.txt" || true) ok)"
  else
    fail "ohmydebn-doctor (exit $?):"
    grep '^  FAIL - ' "$RESULTS/doctor-$label.txt" || tail -20 "$RESULTS/doctor-$label.txt"
  fi
  e2e_screenshot "$label"
  guest 'tar -C ~/.local/state -czf - ohmydebn-logs 2>/dev/null' >"$RESULTS/ohmydebn-logs-$label.tar.gz" || true
  e2e_save_journal "$label"
}
