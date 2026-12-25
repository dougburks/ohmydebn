#!/bin/bash
#
# Unit tests for install/finalization/default-session.sh - making Cinnamon
# the default login session on an install whose base image shipped another
# desktop (XFCE on Devuan/LCOS). Two layers are covered: pinning the
# x-session-manager alternative to cinnamon-session (what SLiM's no-choice
# login and LightDM's "Default Xsession" both run - on the
# cinnamon-session/startxfce4 priority tie update-alternatives keeps the
# first-installed one, XFCE), and LightDM's user-session default via a
# lightdm.conf.d drop-in plus fixing an explicit override in lightdm.conf.
# LightDM's automatic login session is switched to Cinnamon once per machine.
# A third layer sets GDM's remembered session for the installing user
# through AccountsService (busctl, mocked) when none is set yet.
#
# update-alternatives/ohmydebn-headline are mocked, sudo is mocked to log
# and then run its command, and the script's hardcoded system paths are
# patched to scratch files - so the file edits really happen (and can be
# asserted on) but only ever under $MOCK_DIR.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/install/finalization/default-session.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/finalization/default-session.sh ==="

SET_CALL="sudo update-alternatives --set x-session-manager"
EXPECTED_DROPIN="[Seat:*]
user-session=cinnamon"

# setup <default-display-manager content|ABSENT> <current alternative Value|CINNAMON> <cinnamon-session present: yes|no> <lightdm dir: yes|no> [lightdm.conf content]
setup() {
  local dm="$1" current="$2" have_cinnamon="$3" have_lightdm="$4" conf="${5:-}"
  mock_init
  mock_bin sudo <<'EOF2'
#!/bin/bash
mock_log "sudo $*"
exec "$@"
EOF2
  mock_bin update-alternatives <<'EOF2'
#!/bin/bash
mock_log "update-alternatives $*"
if [[ "$1" == "--query" ]]; then
  echo "Name: x-session-manager"
  echo "Value: $MOCK_CURRENT_SESSION_MANAGER"
fi
exit 0
EOF2
  mock_bin ohmydebn-headline <<'EOF2'
#!/bin/bash
mock_log "ohmydebn-headline $*"
EOF2
  # AccountsService: the user's remembered session is $MOCK_GDM_SESSION
  # (default empty: none chosen). MOCK_NO_ACCOUNTS makes the lookup fail.
  mock_bin busctl <<'EOF2'
#!/bin/bash
mock_log "busctl $*"
case "$*" in
*FindUserById*)
  [[ -n "${MOCK_NO_ACCOUNTS:-}" ]] && exit 1
  echo 'o "/org/freedesktop/Accounts/User1000"' ;;
*get-property*) echo "s \"${MOCK_GDM_SESSION:-}\"" ;;
*SetSession*) [[ -n "${MOCK_SET_REFUSED:-}" ]] && exit 1 ;;
esac
exit 0
EOF2
  unset MOCK_GDM_SESSION MOCK_NO_ACCOUNTS MOCK_SET_REFUSED
  [[ "$dm" != "ABSENT" ]] && echo "$dm" >"$MOCK_DIR/default-display-manager"
  if [[ "$have_cinnamon" == "yes" ]]; then
    printf '#!/bin/bash\n' >"$MOCK_DIR/cinnamon-session"
    chmod +x "$MOCK_DIR/cinnamon-session"
  fi
  if [[ "$have_lightdm" == "yes" ]]; then
    mkdir -p "$MOCK_DIR/root/etc/lightdm"
    [[ -n "$conf" ]] && printf '%s\n' "$conf" >"$MOCK_DIR/root/etc/lightdm/lightdm.conf"
  fi
  # The real LightDM settings reader, over the scratch root.
  cp "$REPO_ROOT/bin/ohmydebn-lightdm-setting" "$MOCK_BIN/"
  export OHMYDEBN_LIGHTDM_ROOT="$MOCK_DIR/root"
  [[ "$current" == "CINNAMON" ]] && current="$MOCK_DIR/cinnamon-session"
  export MOCK_CURRENT_SESSION_MANAGER="$current"
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g; s#DEFAULT_DM_FILE=/etc/X11/default-display-manager#DEFAULT_DM_FILE=$MOCK_DIR/default-display-manager#; s#CINNAMON_SESSION=/usr/bin/cinnamon-session#CINNAMON_SESSION=$MOCK_DIR/cinnamon-session#; s#LIGHTDM_DIR=/etc/lightdm#LIGHTDM_DIR=$MOCK_DIR/root/etc/lightdm#; s#LIGHTDM_STATE_DIR=/var/lib/ohmydebn#LIGHTDM_STATE_DIR=$MOCK_DIR/state#" \
    "$SCRIPT" >"$MOCK_DIR/patched.sh"
}

run_script() {
  PATH="$(mock_path)" bash -e "$MOCK_DIR/patched.sh" >"$MOCK_DIR/output" 2>&1
  echo $?
}

DROPIN="root/etc/lightdm/lightdm.conf.d/50-ohmydebn-session.conf"

# Scenario 1: SLiM, XFCE default, no LightDM -> alternative pinned, F1 hint, no LightDM files
setup "/usr/bin/slim" "/usr/bin/startxfce4" yes no
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "SLiM+XFCE: exits 0" "0" "$EXIT_CODE"
assert_contains "SLiM+XFCE: pins x-session-manager to cinnamon-session" "$CALLS" "$SET_CALL $MOCK_DIR/cinnamon-session"
assert_contains "SLiM+XFCE: headline" "$CALLS" "ohmydebn-headline Setting Cinnamon as the default login session"
assert_contains "SLiM+XFCE: F1 hint shown" "$(cat "$MOCK_DIR/output")" "press F1"
assert_eq "SLiM+XFCE: no LightDM drop-in created" "" "$(ls "$MOCK_DIR/root/etc/lightdm" 2>/dev/null)"
mock_cleanup

# Scenario 2: LightDM, XFCE default, lightdm.conf with user-session commented out (Debian default)
setup "/usr/sbin/lightdm" "/usr/bin/startxfce4" yes yes "[Seat:*]
#user-session=default
greeter-hide-users=true"
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "LightDM+XFCE: exits 0" "0" "$EXIT_CODE"
assert_contains "LightDM+XFCE: pins x-session-manager too (Default Xsession runs it)" "$CALLS" "$SET_CALL $MOCK_DIR/cinnamon-session"
assert_not_contains "LightDM+XFCE: no F1 hint (LightDM has a menu)" "$(cat "$MOCK_DIR/output")" "press F1"
assert_eq "LightDM+XFCE: drop-in written with the right content" "$EXPECTED_DROPIN" "$(cat "$MOCK_DIR/$DROPIN" 2>/dev/null)"
assert_contains "LightDM+XFCE: drop-in written via sudo" "$CALLS" "sudo tee $MOCK_DIR/$DROPIN"
assert_eq "LightDM+XFCE: commented user-session left alone (no backup made)" "no" \
  "$([[ -f "$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN" ]] && echo yes || echo no)"
mock_cleanup

# Scenario 3: LightDM with an explicit user-session=xfce in lightdm.conf (would override the drop-in)
setup "/usr/sbin/lightdm" "/usr/bin/startxfce4" yes yes "[Seat:*]
user-session=xfce
greeter-session=lightdm-gtk-greeter"
EXIT_CODE=$(run_script)
assert_eq "LightDM+explicit xfce: exits 0" "0" "$EXIT_CODE"
assert_eq "LightDM+explicit xfce: user-session switched to cinnamon" "user-session=cinnamon" \
  "$(grep '^user-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
assert_eq "LightDM+explicit xfce: other lines untouched" "greeter-session=lightdm-gtk-greeter" \
  "$(grep '^greeter-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
assert_eq "LightDM+explicit xfce: backup of original kept" "user-session=xfce" \
  "$(grep '^user-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN" 2>/dev/null)"
mock_cleanup

# Scenario 3b: user-session drifted again after an earlier edit -> the
# original backup is kept, not replaced by the already-edited file
setup "/usr/sbin/lightdm" CINNAMON yes yes "[Seat:*]
user-session=xfce"
printf '[Seat:*]\nuser-session=original\n' >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN"
EXIT_CODE=$(run_script)
assert_eq "drifted again: exits 0" "0" "$EXIT_CODE"
assert_eq "drifted again: user-session switched back to cinnamon" "user-session=cinnamon" \
  "$(grep '^user-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
assert_eq "drifted again: the original backup is kept" "user-session=original" \
  "$(grep '^user-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN")"
mock_cleanup

# Scenario 3c: user-session names Cinnamon's Wayland session -> kept
setup "/usr/sbin/lightdm" CINNAMON yes yes "[Seat:*]
user-session=cinnamon-wayland"
EXIT_CODE=$(run_script)
assert_eq "Cinnamon on Wayland: exits 0" "0" "$EXIT_CODE"
assert_eq "Cinnamon on Wayland: user-session kept" "user-session=cinnamon-wayland" \
  "$(grep '^user-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
mock_cleanup

# Scenario 4: re-run with everything already in place (update path) -> no sudo at all
setup "/usr/sbin/lightdm" CINNAMON yes yes "[Seat:*]
user-session=cinnamon"
mkdir -p "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d" "$MOCK_DIR/state"
printf '%s\n' "$EXPECTED_DROPIN" >"$MOCK_DIR/$DROPIN"
touch "$MOCK_DIR/state/lightdm-autologin-session"
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "already configured: exits 0" "0" "$EXIT_CODE"
assert_contains "already configured: still queries the alternative" "$CALLS" "update-alternatives --query x-session-manager"
assert_not_contains "already configured: no sudo calls" "$CALLS" "sudo "
assert_not_contains "already configured: no headline" "$CALLS" "ohmydebn-headline"
assert_eq "already configured: lightdm.conf not backed up" "no" \
  "$([[ -f "$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN" ]] && echo yes || echo no)"
mock_cleanup

# Scenario 5: LightDM installed but no lightdm.conf at all -> drop-in still written, no sed attempted
setup "/usr/sbin/lightdm" CINNAMON yes yes
EXIT_CODE=$(run_script)
assert_eq "LightDM, no lightdm.conf: exits 0" "0" "$EXIT_CODE"
assert_eq "LightDM, no lightdm.conf: drop-in written" "$EXPECTED_DROPIN" "$(cat "$MOCK_DIR/$DROPIN" 2>/dev/null)"
mock_cleanup

# Scenario 6: no display manager file, no LightDM dir -> only the alternative is pinned
setup ABSENT "/usr/bin/startxfce4" yes no
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "no DM: exits 0" "0" "$EXIT_CODE"
assert_contains "no DM: alternative still pinned" "$CALLS" "$SET_CALL"
assert_eq "no DM: nothing else touched" "" "$(ls "$MOCK_DIR/root/etc/lightdm" 2>/dev/null)"
mock_cleanup

# Scenario 7: cinnamon-session missing -> do nothing at all
setup "/usr/bin/slim" "/usr/bin/startxfce4" no yes
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "no cinnamon-session: exits 0" "0" "$EXIT_CODE"
assert_eq "no cinnamon-session: nothing called" "" "$CALLS"
assert_eq "no cinnamon-session: no drop-in" "no" "$([[ -f "$MOCK_DIR/$DROPIN" ]] && echo yes || echo no)"
mock_cleanup

AUTOLOGIN_DROPIN="root/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
AUTOLOGIN_MARKER="state/lightdm-autologin-session"

# Scenario 7b: Parrot's VM image: a drop-in logs its user straight into
# Plasma -> OhMyDebn's own later drop-in makes it Cinnamon, and the other
# drop-in is left as it was (it may be a package's)
setup "/usr/sbin/lightdm" CINNAMON yes yes "[Seat:*]
greeter-hide-users=false"
mkdir -p "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d"
PARROT_DROPIN='[Seat:*]
autologin-user=user
autologin-user-timeout=0
autologin-session=plasma'
printf '%s\n' "$PARROT_DROPIN" >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/50-autologin.conf"
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "autologin into Plasma: exits 0" "0" "$EXIT_CODE"
assert_contains "autologin into Plasma: headline" "$CALLS" "ohmydebn-headline Setting Cinnamon as LightDM's automatic login session"
assert_eq "autologin into Plasma: OhMyDebn's drop-in sets Cinnamon" "[Seat:*]
autologin-session=cinnamon" "$(cat "$MOCK_DIR/$AUTOLOGIN_DROPIN" 2>/dev/null)"
assert_eq "autologin into Plasma: LightDM now starts Cinnamon" "cinnamon" \
  "$(OHMYDEBN_LIGHTDM_ROOT="$MOCK_DIR/root" "$REPO_ROOT/bin/ohmydebn-lightdm-setting" autologin-session)"
assert_eq "autologin into Plasma: the image's drop-in untouched" "$PARROT_DROPIN" \
  "$(cat "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/50-autologin.conf")"
assert_contains "autologin into Plasma: says what it was and where" "$(cat "$MOCK_DIR/output")" \
  "started plasma (set in $MOCK_DIR/root/etc/lightdm/lightdm.conf.d/50-autologin.conf)"
assert_contains "autologin into Plasma: says it starts Cinnamon from the next boot" "$(cat "$MOCK_DIR/output")" "from the next boot"
assert_eq "autologin into Plasma: once-per-machine marker written" "yes" \
  "$([[ -f "$MOCK_DIR/$AUTOLOGIN_MARKER" ]] && echo yes || echo no)"
mock_cleanup

# Scenario 7c: lightdm.conf itself names another desktop (it's read last)
# -> that line is edited, with a backup, and no drop-in is written
setup "/usr/sbin/lightdm" CINNAMON yes yes "[Seat:*]
autologin-user=doug
autologin-session=xfce
user-session=cinnamon"
EXIT_CODE=$(run_script)
assert_eq "autologin in lightdm.conf: exits 0" "0" "$EXIT_CODE"
assert_eq "autologin in lightdm.conf: switched to cinnamon" "autologin-session=cinnamon" \
  "$(grep '^autologin-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
assert_eq "autologin in lightdm.conf: backup of the original" "autologin-session=xfce" \
  "$(grep '^autologin-session=' "$MOCK_DIR/root/etc/lightdm/lightdm.conf.BEFORE.OHMYDEBN" 2>/dev/null)"
assert_eq "autologin in lightdm.conf: no drop-in" "no" "$([[ -f "$MOCK_DIR/$AUTOLOGIN_DROPIN" ]] && echo yes || echo no)"
mock_cleanup

# Scenario 7d: already done once on this machine, and the user has since
# set automatic login into Plasma -> left alone
setup "/usr/sbin/lightdm" CINNAMON yes yes
mkdir -p "$MOCK_DIR/root/etc/lightdm/lightdm.conf.d" "$MOCK_DIR/state"
printf '%s\n' "$PARROT_DROPIN" >"$MOCK_DIR/root/etc/lightdm/lightdm.conf.d/50-autologin.conf"
touch "$MOCK_DIR/$AUTOLOGIN_MARKER"
EXIT_CODE=$(run_script)
assert_eq "autologin, marker set: exits 0" "0" "$EXIT_CODE"
assert_not_contains "autologin, marker set: no headline" "$(cat "$MOCK_CALLS")" "automatic login session"
assert_eq "autologin, marker set: no drop-in" "no" "$([[ -f "$MOCK_DIR/$AUTOLOGIN_DROPIN" ]] && echo yes || echo no)"
mock_cleanup

# Scenario 7e: no automatic login session set, or Cinnamon already -> nothing
# changed, but the marker is written (from then on it's the user's)
# (Mint 27's Wayland session is Cinnamon too: it used to be moved to X11)
for CONF in "[Seat:*]
#autologin-session=" "[Seat:*]
autologin-session=cinnamon" "[Seat:*]
autologin-session=cinnamon-wayland"; do
  setup "/usr/sbin/lightdm" CINNAMON yes yes "$CONF"
  EXIT_CODE=$(run_script)
  assert_eq "autologin already fine: exits 0" "0" "$EXIT_CODE"
  assert_not_contains "autologin already fine: no headline" "$(cat "$MOCK_CALLS")" "automatic login session"
  assert_eq "autologin already fine: no drop-in" "no" "$([[ -f "$MOCK_DIR/$AUTOLOGIN_DROPIN" ]] && echo yes || echo no)"
  assert_eq "autologin already fine: marker written" "yes" "$([[ -f "$MOCK_DIR/$AUTOLOGIN_MARKER" ]] && echo yes || echo no)"
  assert_eq "autologin already fine: lightdm.conf unchanged" "$CONF" "$(cat "$MOCK_DIR/root/etc/lightdm/lightdm.conf")"
  mock_cleanup
done

SET_SESSION="sudo busctl --system call org.freedesktop.Accounts /org/freedesktop/Accounts/User1000 org.freedesktop.Accounts.User SetSession s cinnamon"

# Scenario 8: GDM (Ubuntu), no session remembered yet -> the user's session
# set to Cinnamon through AccountsService (without it, Ubuntu's GDM kept
# starting GNOME after the install)
setup "/usr/sbin/gdm3" CINNAMON yes no
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "GDM, no session yet: exits 0" "0" "$EXIT_CODE"
assert_contains "GDM, no session yet: looks the user up by uid" "$CALLS" "FindUserById x $(id -u)"
assert_contains "GDM, no session yet: sets Cinnamon via sudo" "$CALLS" "$SET_SESSION"
assert_contains "GDM, no session yet: headline" "$CALLS" "ohmydebn-headline Setting Cinnamon as your login session"
mock_cleanup

# Scenario 9: GDM, the user already chose a session (GNOME, or Cinnamon on
# an update) -> left alone
for chosen in ubuntu cinnamon; do
  setup "/usr/sbin/gdm3" CINNAMON yes no
  export MOCK_GDM_SESSION=$chosen
  EXIT_CODE=$(run_script)
  CALLS=$(cat "$MOCK_CALLS")
  assert_eq "GDM, $chosen chosen: exits 0" "0" "$EXIT_CODE"
  assert_not_contains "GDM, $chosen chosen: session not changed" "$CALLS" "SetSession"
  assert_not_contains "GDM, $chosen chosen: no sudo" "$CALLS" "sudo "
  mock_cleanup
done

# Scenario 10: GDM, AccountsService can't be asked -> nothing set, no failure
setup "/usr/sbin/gdm3" CINNAMON yes no
export MOCK_NO_ACCOUNTS=1
EXIT_CODE=$(run_script)
CALLS=$(cat "$MOCK_CALLS")
assert_eq "GDM, no AccountsService: exits 0" "0" "$EXIT_CODE"
assert_not_contains "GDM, no AccountsService: session not changed" "$CALLS" "SetSession"
mock_cleanup

# Scenario 10b: AccountsService refuses the change -> the install goes on,
# and says what to do
setup "/usr/sbin/gdm3" CINNAMON yes no
export MOCK_SET_REFUSED=1
EXIT_CODE=$(run_script)
assert_eq "GDM, change refused: exits 0" "0" "$EXIT_CODE"
assert_contains "GDM, change refused: says to choose Cinnamon" "$(cat "$MOCK_DIR/output")" "choose Cinnamon from the login screen"
mock_cleanup

# Scenario 11: LightDM -> AccountsService isn't touched (LightDM has its drop-in)
setup "/usr/sbin/lightdm" CINNAMON yes yes
EXIT_CODE=$(run_script)
assert_not_contains "LightDM: AccountsService not asked" "$(cat "$MOCK_CALLS")" "busctl"
mock_cleanup

test_summary
