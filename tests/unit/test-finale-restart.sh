#!/bin/bash
#
# Unit tests for install/finalization/finale.sh's consolidated Cinnamon
# restart. A finalization step that needs one (today only
# finalization/gtile-restart-flag.sh; install/keybinding/keybinding.sh used
# to as well) sets OHMYDEBN_CINNAMON_RESTART_NEEDED instead of restarting
# Cinnamon directly, so two independent backgrounded `cinnamon --replace &`
# calls in the same run can't race each other - finale.sh (the last finalization
# step) does the one actual restart here if anything asked for it, and
# only if there's actually a live Cinnamon session to restart
# (pgrep -x cinnamon), checked fresh here rather than trusting whatever
# was true when the flag was set.
#
# setsid/cinnamon are mocked (and the script patched to point at the mock)
# so this test can never risk touching a real, live Cinnamon session.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/install/finalization/finale.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/finalization/finale.sh (consolidated restart) ==="

setup_mocks() {
  mock_bin ohmydebn-headline <<'EOF'
#!/bin/bash
mock_log "ohmydebn-headline $*"
EOF
  mock_bin ohmydebn-version <<'EOF'
#!/bin/bash
echo "9.9.9-99999999"
EOF
  mock_bin cinnamon <<'EOF'
#!/bin/bash
mock_log "cinnamon $*"
exit 0
EOF
  mock_bin pgrep <<'EOF'
#!/bin/bash
mock_log "pgrep $*"
if [[ "${MOCK_CINNAMON_RUNNING:-true}" == "true" ]]; then
  echo "12345"
  exit 0
fi
exit 1
EOF
  mock_bin gdbus <<'GDBUS'
#!/bin/bash
mock_log "gdbus $*"
exit "${MOCK_GDBUS_EXIT:-0}"
GDBUS
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g; s#/usr/bin/cinnamon#$MOCK_BIN/cinnamon#g; s#/etc/lightdm/lightdm.conf#$MOCK_DIR/lightdm.conf#g" "$SCRIPT" >"$MOCK_DIR/finale-patched.sh"
  # The real LightDM settings reader, over a scratch root whose
  # lightdm.conf is the one the scenarios write, plus any drop-ins they add.
  cp "$REPO_ROOT/bin/ohmydebn-lightdm-setting" "$MOCK_BIN/"
  mkdir -p "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d"
  ln -s "$MOCK_DIR/lightdm.conf" "$MOCK_DIR/root/etc/lightdm/lightdm.conf"
  export OHMYDEBN_LIGHTDM_ROOT="$MOCK_DIR/root"
}

run_script() {
  # An X11 session unless MOCK_SESSION_TYPE says otherwise, whatever
  # session the tests themselves run in.
  OUT=$(HOME="$SCRATCH_HOME" PATH="$(mock_path)" XDG_CURRENT_DESKTOP="X-Cinnamon" \
    WAYLAND_DISPLAY='' XDG_SESSION_TYPE="${MOCK_SESSION_TYPE:-x11}" \
    OHMYDEBN_CINNAMON_RESTART_NEEDED="${RESTART_NEEDED:-}" OHMYDEBN_GTILE_RELOAD_NEEDED="${RELOAD_NEEDED:-}" \
    bash -e "$MOCK_DIR/finale-patched.sh" 2>&1)
}

# setsid ... & backgrounds the restart - poll briefly for the mock to have
# actually run and logged its call, rather than racing it.
wait_for_cinnamon_call() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    grep -q "cinnamon --replace" "$MOCK_CALLS" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

# Scenario 1: flag set, Cinnamon running -> restarts.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"  # "update complete" path, not first-install
RESTART_NEEDED=1 MOCK_CINNAMON_RUNNING=true run_script
wait_for_cinnamon_call
CALLS=$(cat "$MOCK_CALLS")
assert_contains "flag set, Cinnamon running: restarted" "$CALLS" "cinnamon --replace"
assert_contains "flag set, Cinnamon running: headline shown" "$CALLS" "Restarting Cinnamon to apply changes"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 1b: run by ohmydebn-reset-config (OHMYDEBN_RESET): a requested
# restart still happens, but no "update complete" - the reset prints its own
# once it has reapplied the theme.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
HOME="$SCRATCH_HOME" PATH="$(mock_path)" XDG_CURRENT_DESKTOP="X-Cinnamon" OHMYDEBN_RESET=1 \
  OHMYDEBN_CINNAMON_RESTART_NEEDED=1 MOCK_CINNAMON_RUNNING=true bash -e "$MOCK_DIR/finale-patched.sh" >/dev/null 2>&1
wait_for_cinnamon_call
CALLS=$(cat "$MOCK_CALLS")
assert_contains "reset: a requested restart still happens" "$CALLS" "cinnamon --replace"
assert_not_contains "reset: no \"update complete\"" "$CALLS" "update complete"
assert_not_contains "reset: no first-install welcome" "$CALLS" "Installation complete"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 1c: an ordinary update still says "update complete".
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
RESTART_NEEDED="" MOCK_CINNAMON_RUNNING=false run_script
assert_contains "update: \"update complete\" shown" "$(cat "$MOCK_CALLS")" "OhMyDebn update complete - version: 9.9.9-99999999"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 2: flag set, but no live Cinnamon session -> no restart
# (nothing to restart, and don't accidentally launch a fresh one).
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
RESTART_NEEDED=1 MOCK_CINNAMON_RUNNING=false run_script
CALLS=$(cat "$MOCK_CALLS")
assert_not_contains "flag set, Cinnamon not running: no restart" "$CALLS" "cinnamon --replace"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 3: no flag set, Cinnamon running -> no restart (nothing asked
# for one).
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
RESTART_NEEDED="" MOCK_CINNAMON_RUNNING=true run_script
CALLS=$(cat "$MOCK_CALLS")
assert_not_contains "no flag: no restart" "$CALLS" "cinnamon --replace"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 4: an update run over ssh or from a TTY has no
# XDG_CURRENT_DESKTOP at all. finale.sh must still finish under set -u
# (which install.sh's steps must never leave on, but a step once did), and
# must not tell the user to switch to Cinnamon: with no desktop in this
# session there's nothing to judge, and they're most likely on Cinnamon.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
env -u XDG_CURRENT_DESKTOP HOME="$SCRATCH_HOME" PATH="$(mock_path)" MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
assert_eq "no XDG_CURRENT_DESKTOP under set -u: finishes" "0" "$?"
assert_not_contains "no XDG_CURRENT_DESKTOP: no log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 5: run from inside another desktop (e.g. Pop's COSMIC): tell the
# user to log out and pick Cinnamon, naming what they're running now.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
OUT=$(HOME="$SCRATCH_HOME" PATH="$(mock_path)" XDG_CURRENT_DESKTOP=COSMIC MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null 2>&1)
assert_contains "another desktop: log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
assert_contains "another desktop: names it" "$OUT" "You're currently running COSMIC."
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 6: run from Cinnamon: no advice.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
RESTART_NEEDED="" MOCK_CINNAMON_RUNNING=false run_script
assert_not_contains "Cinnamon: no log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 7: LightDM logs this user straight into Cinnamon (autologin
# without pi-greeter): there's no login screen to pick a session from, so
# the advice is to reboot.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
printf '[Seat:*]\nautologin-user=pi\nautologin-session=cinnamon\nuser-session=cinnamon\n' >"$MOCK_DIR/lightdm.conf"
OUT=$(HOME="$SCRATCH_HOME" USER=pi PATH="$(mock_path)" XDG_CURRENT_DESKTOP=labwc:wlroots MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null 2>&1)
assert_contains "autologin into Cinnamon: reboot advice" "$(cat "$MOCK_CALLS")" "Reboot to start Cinnamon"
assert_not_contains "autologin into Cinnamon: no log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
assert_contains "autologin into Cinnamon: names the current desktop" "$OUT" "You're currently running labwc:wlroots."
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 7a: Parrot's VM image: a drop-in logs this user into Plasma, and
# OhMyDebn's later drop-in switches the session to Cinnamon -> reboot.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
printf '[Seat:*]\ngreeter-hide-users=false\n' >"$MOCK_DIR/lightdm.conf"
printf '[Seat:*]\nautologin-user=user\nautologin-session=plasma\n' >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/50-autologin.conf"
printf '[Seat:*]\nautologin-session=cinnamon\n' >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
HOME="$SCRATCH_HOME" USER=user PATH="$(mock_path)" XDG_CURRENT_DESKTOP=KDE MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
assert_contains "autologin set in drop-ins: reboot advice" "$(cat "$MOCK_CALLS")" "Reboot to start Cinnamon"
# Cinnamon's Wayland session is Cinnamon as well.
: >"$MOCK_CALLS"
printf '[Seat:*]\nautologin-session=cinnamon-wayland\n' >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
HOME="$SCRATCH_HOME" USER=user PATH="$(mock_path)" XDG_CURRENT_DESKTOP=KDE MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
assert_contains "autologin into Cinnamon on Wayland: reboot advice" "$(cat "$MOCK_CALLS")" "Reboot to start Cinnamon"
# Without OhMyDebn's drop-in, autologin still starts Plasma: log out and pick.
: >"$MOCK_CALLS"
rm "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
HOME="$SCRATCH_HOME" USER=user PATH="$(mock_path)" XDG_CURRENT_DESKTOP=KDE MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
assert_contains "autologin into Plasma: log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 7b: Raspberry Pi OS with autologin off (seen on Raspberry Pi OS
# for x86 in a VM): pi-greeter, autologin-user commented out, and the
# autologin-session/user-session lines finalization/lightdm.sh switched from
# rpd-labwc. LightDM only rereads lightdm.conf at boot, so still reboot.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
printf '[Seat:*]\ngreeter-session=pi-greeter-labwc\nuser-session=cinnamon\n#autologin-user=\nautologin-session=cinnamon\n' >"$MOCK_DIR/lightdm.conf"
HOME="$SCRATCH_HOME" USER=doug PATH="$(mock_path)" XDG_CURRENT_DESKTOP=labwc:wlroots MOCK_CINNAMON_RUNNING=false \
  bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
assert_contains "pi-greeter, no autologin: reboot advice" "$(cat "$MOCK_CALLS")" "Reboot to start Cinnamon"
assert_not_contains "pi-greeter, no autologin: no log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# Scenario 8: autologin is set up for someone else (or commented out) and
# the greeter isn't pi-greeter: this user still logs in at a greeter with a
# session menu, so the advice stays log out and pick.
for CONF in '[Seat:*]\nautologin-user=someone\nautologin-session=cinnamon\n' \
  '[Seat:*]\n#autologin-user=pi\n#autologin-session=cinnamon\n'; do
  mock_init
  setup_mocks
  SCRATCH_HOME=$(mktemp -d)
  mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
  printf "$CONF" >"$MOCK_DIR/lightdm.conf"
  HOME="$SCRATCH_HOME" USER=pi PATH="$(mock_path)" XDG_CURRENT_DESKTOP=XFCE MOCK_CINNAMON_RUNNING=false \
    bash -eu "$MOCK_DIR/finale-patched.sh" </dev/null >/dev/null 2>&1
  assert_contains "no autologin for this user: log-out advice" "$(cat "$MOCK_CALLS")" "Log out and select Cinnamon"
  assert_not_contains "no autologin for this user: no reboot advice" "$(cat "$MOCK_CALLS")" "Reboot to start Cinnamon"
  rm -rf "$SCRATCH_HOME"
  mock_cleanup
done

# Cinnamon's Wayland session: Cinnamon is the display server there, and
# cinnamon --replace can't restart it.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
MOCK_SESSION_TYPE=wayland RESTART_NEEDED=1 MOCK_CINNAMON_RUNNING=true run_script
sleep 0.3
CALLS=$(cat "$MOCK_CALLS")
assert_not_contains "Wayland, restart asked for: Cinnamon isn't replaced" "$CALLS" "cinnamon --replace"
assert_contains "Wayland, restart asked for: says to log out and back in" "$CALLS" "Log out and back in to apply changes"
rm -rf "$SCRATCH_HOME"
mock_cleanup

# A new gTile on Wayland: Cinnamon reloads just the extension.
mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
MOCK_SESSION_TYPE=wayland RELOAD_NEEDED=1 MOCK_CINNAMON_RUNNING=true run_script
CALLS=$(cat "$MOCK_CALLS")
assert_contains "gTile reload: asks Cinnamon to reload the extension" "$CALLS" \
  "gdbus call --session --dest org.Cinnamon --object-path /org/Cinnamon --method org.Cinnamon.ReloadXlet gTile@OhMyDebn EXTENSION"
assert_contains "gTile reload: says so" "$CALLS" "Reloading gTile"
assert_not_contains "gTile reload: no Cinnamon restart" "$CALLS" "cinnamon --replace"
assert_not_contains "gTile reload: no log-out note when it worked" "$OUT" "log out and back in"
rm -rf "$SCRATCH_HOME"
mock_cleanup

mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
MOCK_GDBUS_EXIT=1 MOCK_SESSION_TYPE=wayland RELOAD_NEEDED=1 MOCK_CINNAMON_RUNNING=true run_script
assert_contains "gTile reload refused: says to log out and back in" "$OUT" "log out and back in to use the updated gTile"
rm -rf "$SCRATCH_HOME"
mock_cleanup

mock_init
setup_mocks
SCRATCH_HOME=$(mktemp -d)
mkdir -p "$SCRATCH_HOME/.local/state" && touch "$SCRATCH_HOME/.local/state/ohmydebn"
MOCK_SESSION_TYPE=wayland RELOAD_NEEDED=1 MOCK_CINNAMON_RUNNING=false run_script
assert_not_contains "gTile reload, no Cinnamon running: nothing asked of it" "$(cat "$MOCK_CALLS")" "ReloadXlet"
rm -rf "$SCRATCH_HOME"
mock_cleanup

test_summary
