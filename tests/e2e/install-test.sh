#!/bin/bash
#
# install-test.sh: a fresh OhMyDebn install on a clone of a distro
# template, the way a user installs it, then a reboot and checks of the
# result. Run it on the controller VM.
#
#  1. Clone the template and boot it (as smoke.sh does).
#  2. Point the machine at the OhMyDebn repo being tested (by default the
#     testing repo, which holds what the next release will ship), and fetch
#     install.sh from the matching branch on GitHub (dev by default).
#  3. Run `install.sh --yes --skip-upgrade` in e2e's Cinnamon session, as if
#     typed in a terminal on that desktop.
#  4. Reboot, then check that Cinnamon comes back, run ohmydebn-doctor in
#     the session, and take a screenshot.
#
# Two things differ from a user's own install, both because the harness
# reaches the VM over SSH:
#  - Before the install, ufw is installed and told to let the controller
#    (only) in on port 22. OhMyDebn turns the firewall on and denies all
#    incoming connections, which would otherwise lock the harness out after
#    the reboot. The firewall itself is still turned on by OhMyDebn.
#  - The installer is started detached from the SSH login, with the
#    session's environment and none of SSH's. ufw refuses to turn on when
#    it finds sshd among its parent processes, so an install run straight
#    from SSH would end without a firewall, unlike any real one; detached,
#    a dropped connection can't kill the install either.
#
# Results go to ~/e2e-results/<time>-install-<template>/: log.txt (this
# script's output), install.log (the installer's), doctor.txt,
# screenshots, OhMyDebn's own logs and the journal.
#
# Usage: tests/e2e/install-test.sh [options] [template VM ID, default 900]
#   --channel testing|stable   OhMyDebn repo to install from (default testing)
#   --ref <branch>             branch whose install.sh is run (default dev;
#                              users get main's, via ohmydebn.org/install.sh)
#   --install-sh <file>        run this install.sh (on the controller)
#                              instead, to try a change before it's pushed
#   --keep                     leave the clone running afterwards
#   --keep-failed              leave it running only if something failed

# KEEP is set here and read by vm.sh, which shellcheck may not follow.
# shellcheck disable=SC2034

set -euo pipefail

E2E_DIR="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=tests/e2e/lib.sh
. "$E2E_DIR/lib.sh"
# shellcheck source=tests/e2e/vm.sh
. "$E2E_DIR/vm.sh"
e2e_load_config

CHANNEL=testing
REF=dev
INSTALL_FILE=""
TEMPLATE_ARG=900
while [ $# -gt 0 ]; do
  case "$1" in
  --channel)
    CHANNEL="${2:-}"
    shift
    ;;
  --ref)
    REF="${2:-}"
    shift
    ;;
  --install-sh)
    INSTALL_FILE="${2:-}"
    shift
    ;;
  --keep) KEEP=always ;;
  --keep-failed) KEEP=failed ;;
  -*) e2e_die "unknown option $1 (see the usage at the top of $0)" ;;
  *) TEMPLATE_ARG="$1" ;;
  esac
  shift
done
case "$CHANNEL" in
testing) REPO_URI=https://packages-testing.ohmydebn.org/ ;;
stable) REPO_URI=https://packages.ohmydebn.org/ ;;
*) e2e_die "--channel must be testing or stable" ;;
esac
[[ "$REF" =~ ^[A-Za-z0-9._/-]+$ ]] || e2e_die "--ref '$REF' isn't a branch name"
INSTALL_URL="${E2E_INSTALL_URL:-https://raw.githubusercontent.com/dougburks/ohmydebn/refs/heads/$REF/install.sh}"
if [ -n "$INSTALL_FILE" ]; then
  [ -s "$INSTALL_FILE" ] || e2e_die "no install.sh at $INSTALL_FILE"
  INSTALL_URL="$INSTALL_FILE (local copy)"
fi
INSTALL_TIMEOUT_MIN=90

e2e_vm_init install "$TEMPLATE_ARG"
say "Repo: $CHANNEL ($REPO_URI); installer: $INSTALL_URL"

e2e_clone_and_boot
e2e_check_desktop
e2e_screenshot before

# --- Prepare --------------------------------------------------------------

CONTROLLER_IP=$(guest 'echo "${SSH_CLIENT%% *}"')
say "Letting the controller ($CONTROLLER_IP) through the firewall on port 22"
# PackageKit refreshes the package lists right after boot and holds apt's
# lock meanwhile, so the update is retried until it gets the lock.
wait_for 600 guest 'sudo apt-get -qq update' || e2e_die "apt-get update kept failing for 10 minutes"
guest "sudo DEBIAN_FRONTEND=noninteractive apt-get -qq -o DPkg::Lock::Timeout=600 install -y ufw >/dev/null &&
  sudo ufw allow from $CONTROLLER_IP to any port 22 proto tcp >/dev/null" ||
  e2e_die "couldn't install ufw and allow SSH from the controller"

if [ -n "$INSTALL_FILE" ]; then
  scp -q "${SSH_OPTS[@]}" "$INSTALL_FILE" "e2e@$IP:install.sh" || e2e_die "couldn't copy $INSTALL_FILE"
else
  guest "curl -fsSL --proto '=https' -o install.sh '$INSTALL_URL'" ||
    e2e_die "couldn't download $INSTALL_URL"
fi
say "install.sh sha256 $(guest 'sha256sum install.sh' | cut -c1-64)"

# install.sh keeps an ohmydebn.sources it finds, so writing one first picks
# the repo. Its signing key has to come with it: on a new install,
# install.sh runs apt update (for curl and gpg) before it fetches the key,
# and apt refuses a repo whose key is missing. The key is checked against
# the fingerprint in the install.sh being tested, as install.sh checks it.
# (A stable install writes neither, so install.sh's own key download is
# what that one tests.)
if [ "$CHANNEL" = testing ]; then
  guest "set -e
fpr=\$(sed -n 's/^OHMYDEBN_KEY_FINGERPRINT=\\([0-9A-F]\\{40\\}\\)\$/\\1/p' install.sh)
[ -n \"\$fpr\" ]
command -v gpg >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get -qq install -y gpg >/dev/null
d=\$(mktemp -d)
curl -fsSL --proto '=https' -o \$d/key.asc https://packages.ohmydebn.org/repo-key.asc
got=\$(gpg --homedir \$d --show-keys --with-colons \$d/key.asc 2>/dev/null |
  awk -F: '\$1 == \"pub\" { want = 1; next } want && \$1 == \"fpr\" { print \$10; want = 0 }')
[ \"\$got\" = \"\$fpr\" ]
gpg --homedir \$d --dearmor -o \$d/keyring.gpg \$d/key.asc
sudo install -m 644 \$d/keyring.gpg /usr/share/keyrings/ohmydebn-keyring.gpg
rm -rf \$d
sudo tee /etc/apt/sources.list.d/ohmydebn.sources >/dev/null <<EOF
Types: deb
URIs: $REPO_URI
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/ohmydebn-keyring.gpg
EOF" || e2e_die "couldn't set up the $CHANNEL repo and its checked key"
  pass "$CHANNEL repo set up, with OhMyDebn's key checked against install.sh's fingerprint"
fi

# The runner the install is started through: the Cinnamon session's
# environment, SSH's removed, and the exit status written when it ends.
guest "cat >e2e-run-install.sh <<'EOF'
#!/bin/bash
unset SSH_CLIENT SSH_CONNECTION SSH_TTY SSH_AUTH_SOCK
pid=\$(pgrep -u e2e -xo cinnamon) || { echo 98 >e2e-install.status; exit; }
while IFS= read -r -d '' kv; do export \"\$kv\"; done </proc/\$pid/environ
cd ~
timeout ${INSTALL_TIMEOUT_MIN}m bash install.sh --yes --skip-upgrade >e2e-install.log 2>&1 </dev/null
echo \$? >e2e-install.status.new && mv e2e-install.status.new e2e-install.status
EOF
rm -f e2e-install.status e2e-install.log"

# --- Install --------------------------------------------------------------

say "Running install.sh --yes --skip-upgrade (up to $INSTALL_TIMEOUT_MIN minutes)"
say "Follow it with: ssh -i $SSH_KEY e2e@$IP tail -f e2e-install.log"
guest 'setsid -f bash e2e-run-install.sh >/dev/null 2>&1' || e2e_die "couldn't start the installer"

STATUS=""
LAST=""
for ((t = 0; t < (INSTALL_TIMEOUT_MIN + 5) * 60; t += 30)); do
  sleep 30
  STATUS=$(guest 'cat e2e-install.status 2>/dev/null' || true)
  [ -n "$STATUS" ] && break
  # The newest stage from the installer's own timeline, when it changes.
  NOW=$(guest 'tail -1 .local/state/ohmydebn-logs/stages-latest.log 2>/dev/null' || true)
  if [ -n "$NOW" ] && [ "$NOW" != "$LAST" ]; then
    say "  $NOW"
    LAST="$NOW"
  fi
done
scp -q "${SSH_OPTS[@]}" "e2e@$IP:e2e-install.log" "$RESULTS/install.log" || true

case "$STATUS" in
0) pass "install.sh finished (exit 0)" ;;
"") e2e_die "install.sh didn't finish within $((INSTALL_TIMEOUT_MIN + 5)) minutes" ;;
124) fail "install.sh timed out after $INSTALL_TIMEOUT_MIN minutes" ;;
*) fail "install.sh failed (exit $STATUS)" ;;
esac
if [ "$STATUS" != 0 ]; then
  say "Last lines of $RESULTS/install.log:"
  tail -25 "$RESULTS/install.log" | sed 's/^/    /'
fi

VERSION=$(guest "dpkg-query -W -f '\${Version}' ohmydebn 2>/dev/null" || true)
if [ -n "$VERSION" ]; then
  pass "ohmydebn $VERSION is installed"
else
  fail "the ohmydebn package isn't installed"
fi
FROM=$(guest "apt-cache policy ohmydebn 2>/dev/null | grep -A1 -F '*** $VERSION' | tail -1" || true)
REPO_HOST=${REPO_URI#https://}
if [[ "$FROM" == *" https://${REPO_HOST%/} "* ]]; then
  pass "it came from the $CHANNEL repo"
else
  fail "it didn't come from the $CHANNEL repo ($REPO_URI): ${FROM:-no source}"
fi

# --- After a reboot -------------------------------------------------------

e2e_reboot
pass "VM $VMID rebooted and still takes SSH from the controller"
e2e_check_desktop

guest 'sudo ufw status | head -1' | grep -q 'Status: active' &&
  pass "firewall is on" || fail "firewall is off"

say "Running ohmydebn-doctor in the session"
if guest_session '/usr/share/ohmydebn/bin/ohmydebn-doctor' >"$RESULTS/doctor.txt" 2>&1; then
  pass "ohmydebn-doctor ($(grep -c '^  ok - ' "$RESULTS/doctor.txt" || true) ok)"
else
  fail "ohmydebn-doctor (exit $?):"
  grep '^  FAIL - ' "$RESULTS/doctor.txt" || tail -20 "$RESULTS/doctor.txt"
fi

e2e_screenshot after
guest 'tar -C ~/.local/state -czf - ohmydebn-logs 2>/dev/null' >"$RESULTS/ohmydebn-logs.tar.gz" || true
e2e_save_journal after-reboot
e2e_vm_finish
