#!/bin/bash
#
# Unit tests for bin/ohmydebn-lightdm-setting - the seat setting LightDM
# uses, read the way LightDM reads its configuration: the drop-in folders
# in order (/usr/share, /etc/xdg, /etc), each folder's *.conf files by
# name, then lightdm.conf, a later setting replacing an earlier one, from
# [Seat:*] or [SeatDefaults] only. Everything is under a scratch root
# (OHMYDEBN_LIGHTDM_ROOT).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/ohmydebn-lightdm-setting"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-lightdm-setting ==="

mock_init
R="$MOCK_DIR/root"
mkdir -p "$R/usr/share/lightdm/lightdm.conf.d" "$R/etc/xdg/lightdm/lightdm.conf.d" "$R/etc/lightdm/lightdm.conf.d"

get() { OHMYDEBN_LIGHTDM_ROOT="$R" "$SCRIPT" "$@" </dev/null; }

assert_eq "no configuration at all: nothing, exit 0" "|0" "$(get autologin-session)|$?"

printf '[Seat:*]\nautologin-session=xfce\nuser-session=xfce\n' >"$R/usr/share/lightdm/lightdm.conf.d/01-debian.conf"
assert_eq "a package's drop-in" "xfce" "$(get autologin-session)"
assert_eq "--file names it" "$R/usr/share/lightdm/lightdm.conf.d/01-debian.conf" "$(get --file autologin-session)"

printf '[SeatDefaults]\nautologin-session = mate \n' >"$R/etc/xdg/lightdm/lightdm.conf.d/10-x.conf"
assert_eq "/etc/xdg after /usr/share, [SeatDefaults] counts, spaces trimmed" "mate" "$(get autologin-session)"

printf '[Seat:*]\nautologin-session=plasma\n' >"$R/etc/lightdm/lightdm.conf.d/50-autologin.conf"
printf '[Seat:*]\nautologin-session=cinnamon\n' >"$R/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
assert_eq "/etc drop-ins in name order, the last wins" "cinnamon" "$(get autologin-session)"

printf '[Seat:*]\n#autologin-session=gnome\n;autologin-session=gnome\n[Seat:seat0]\nautologin-session=gnome\n[LightDM]\nautologin-session=gnome\n' \
  >"$R/etc/lightdm/lightdm.conf"
assert_eq "comments, one seat's section and other sections ignored" "cinnamon" "$(get autologin-session)"

printf 'autologin-session=gnome\n' >"$R/etc/lightdm/lightdm.conf.d/zz-nosection.conf"
assert_eq "a file's lines before any section aren't seat settings" "cinnamon" "$(get autologin-session)"

printf '[Seat:*]\nautologin-session=lxqt\n' >"$R/etc/lightdm/lightdm.conf"
assert_eq "lightdm.conf is read last" "lxqt" "$(get autologin-session)"
assert_eq "--file names lightdm.conf" "$R/etc/lightdm/lightdm.conf" "$(get --file autologin-session)"

printf 'x\n' >"$R/etc/lightdm/lightdm.conf.d/notes.txt"
assert_eq "other keys still found" "xfce" "$(get user-session)"
assert_eq "a key nobody sets: nothing" "" "$(get greeter-session)"

get >/dev/null 2>&1
assert_eq "no key: usage error" "2" "$?"

mock_cleanup
test_summary
