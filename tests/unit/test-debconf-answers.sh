#!/bin/bash
#
# Unit tests for install/finalization/debconf-answers.sh - recording the
# keyboard and GRUB answers live-installer (LMDE 7, Mint 27) leaves out of
# debconf, so the full upgrade doesn't stop to ask about them. Only a
# question never asked is answered, and only with what the machine
# already uses.
#
# sudo is mocked to log and then run its command. debconf-communicate is
# a small fake database (a value file and a seen file per question, in
# $MOCK_DIR/db), dpkg -s answers from a list of installed packages,
# grub-probe names a scratch "disk" file, and /etc/default/keyboard,
# /boot/grub and /dev/disk/by-id are patched to scratch paths.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/install/finalization/debconf-answers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== install/finalization/debconf-answers.sh ==="

setup() {
  mock_init
  mock_bin sudo <<'EOF2'
#!/bin/bash
mock_log "sudo $*"
exec "$@"
EOF2
  mock_bin ohmydebn-headline <<'EOF2'
#!/bin/bash
mock_log "ohmydebn-headline $*"
EOF2
  mock_bin dpkg <<EOF2
#!/bin/bash
[ "\$1" = -s ] && grep -qx "\$2" "$MOCK_DIR/installed"
EOF2
  mock_bin grub-probe <<EOF2
#!/bin/bash
cat "$MOCK_DIR/grub-disk"
EOF2
  # The fake debconf: one command per run, as the script sends them.
  mock_bin debconf-communicate <<EOF2
#!/bin/bash
read -r cmd q rest
db="$MOCK_DIR/db"
mock_log "debconf \$cmd \$q \$rest"
[ -e "\$db/\$q.seen" ] || { echo "10 \$q doesn't exist"; exit 10; }
case "\$cmd" in
get) echo "0 \$(cat "\$db/\$q.value")" ;;
set) echo "\$rest" >"\$db/\$q.value"; echo "0 value set" ;;
fget) echo "0 \$(cat "\$db/\$q.seen")" ;;
fset) echo "\${rest#seen }" >"\$db/\$q.seen"; echo "0 true" ;;
esac
EOF2
  mkdir -p "$MOCK_DIR/db" "$MOCK_DIR/grub/i386-pc" "$MOCK_DIR/by-id"
  : >"$MOCK_DIR/installed"
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g
s#^DEBCONF_KEYBOARD_CONF=.*#DEBCONF_KEYBOARD_CONF=$MOCK_DIR/keyboard#
s#^DEBCONF_GRUB_DIR=.*#DEBCONF_GRUB_DIR=$MOCK_DIR/grub#
s#^DEBCONF_DISKS_BY_ID=.*#DEBCONF_DISKS_BY_ID=$MOCK_DIR/by-id#" "$SCRIPT" >"$MOCK_DIR/patched.sh"
}
run_script() { PATH="$(mock_path)" bash -e "$MOCK_DIR/patched.sh" </dev/null >"$MOCK_DIR/output" 2>&1; echo $?; }

# question <name> <value> <seen>: a question in the fake debconf.
question() {
  mkdir -p "$(dirname "$MOCK_DIR/db/$1")"
  printf '%s\n' "$2" >"$MOCK_DIR/db/$1.value"
  echo "$3" >"$MOCK_DIR/db/$1.seen"
}
value() { cat "$MOCK_DIR/db/$1.value"; }
seen() { cat "$MOCK_DIR/db/$1.seen"; }

# lmde: the machine as live-installer leaves it - keyboard set in
# /etc/default/keyboard, GRUB in the disk's boot sector, and debconf's
# questions for both never asked or answered.
lmde() {
  printf 'keyboard-configuration\ngrub-pc\n' >"$MOCK_DIR/installed"
  printf 'XKBMODEL="pc105"\nXKBLAYOUT="us"\nXKBVARIANT=""\n' >"$MOCK_DIR/keyboard"
  for q in model layout variant; do question "keyboard-configuration/$q" "" false; done
  question grub-pc/install_devices "" false
  touch "$MOCK_DIR/grub/i386-pc/core.img"
  printf 'boot code GRUB more boot code' >"$MOCK_DIR/sda"
  echo "$MOCK_DIR/sda" >"$MOCK_DIR/grub-disk"
  ln -s "$MOCK_DIR/sda" "$MOCK_DIR/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0"
  printf 'a partition' >"$MOCK_DIR/sda1"
  ln -s "$MOCK_DIR/sda1" "$MOCK_DIR/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0-part1"
}

# --- LMDE as installed: every unasked answer recorded ---
setup
lmde
assert_eq "lmde: exits 0" "0" "$(run_script)"
for q in model layout variant; do
  assert_eq "lmde: keyboard $q now counts as asked" "true" "$(seen "keyboard-configuration/$q")"
  assert_eq "lmde: keyboard $q's answer left to the package" "" "$(value "keyboard-configuration/$q")"
done
assert_eq "lmde: GRUB's disk recorded by its by-id link" \
  "$MOCK_DIR/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0" "$(value grub-pc/install_devices)"
assert_eq "lmde: GRUB's disk counts as asked" "true" "$(seen grub-pc/install_devices)"
assert_eq "lmde: one headline" "1" "$(grep -c 'ohmydebn-headline' "$MOCK_CALLS")"
assert_contains "lmde: says what it kept for GRUB" "$(cat "$MOCK_DIR/output")" "GRUB: package updates reinstall it to $MOCK_DIR/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0"
assert_eq "lmde: says the keyboard is kept, once" "1" "$(grep -c 'Keyboard: package updates keep the layout' "$MOCK_DIR/output")"

# --- the next update: nothing left to do, nothing said ---
: >"$MOCK_CALLS"
assert_eq "again: exits 0" "0" "$(run_script)"
assert_eq "again: says nothing" "" "$(cat "$MOCK_DIR/output")"
assert_eq "again: changes nothing" "" "$(grep -E 'debconf (set|fset)' "$MOCK_CALLS")"
mock_cleanup

# --- Debian's installer answered everything: nothing changed ---
setup
lmde
for q in model layout variant; do question "keyboard-configuration/$q" "English (US)" true; done
question grub-pc/install_devices /dev/disk/by-id/ata-OTHER true
assert_eq "answered: exits 0" "0" "$(run_script)"
assert_eq "answered: says nothing" "" "$(cat "$MOCK_DIR/output")"
assert_eq "answered: changes nothing" "" "$(grep -E 'debconf (set|fset)' "$MOCK_CALLS")"
assert_eq "answered: GRUB's disk kept" "/dev/disk/by-id/ata-OTHER" "$(value grub-pc/install_devices)"
mock_cleanup

# --- the user chose no disk for GRUB (asked, answered blank): kept ---
setup
lmde
question grub-pc/install_devices "" true
assert_eq "chose none: exits 0" "0" "$(run_script)"
assert_eq "chose none: GRUB's answer stays blank" "" "$(value grub-pc/install_devices)"
assert_eq "chose none: no grub-pc change" "" "$(grep 'debconf .*grub-pc' "$MOCK_CALLS" | grep -E 'set|fset')"
assert_eq "chose none: the keyboard still recorded" "true" "$(seen keyboard-configuration/variant)"
mock_cleanup

# --- GRUB isn't in /boot/grub's disk's boot sector: left for the user ---
setup
lmde
printf 'some other boot loader' >"$MOCK_DIR/sda"
assert_eq "not GRUB's sector: exits 0" "0" "$(run_script)"
assert_eq "not GRUB's sector: no disk recorded" "" "$(value grub-pc/install_devices)"
assert_eq "not GRUB's sector: still unasked" "false" "$(seen grub-pc/install_devices)"
mock_cleanup

# --- a disk with no by-id link: recorded by its device name ---
setup
lmde
rm "$MOCK_DIR/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0"
assert_eq "no by-id: exits 0" "0" "$(run_script)"
assert_eq "no by-id: the device name" "$MOCK_DIR/sda" "$(value grub-pc/install_devices)"
mock_cleanup

# --- an EFI machine (grub-efi, no grub-pc): GRUB left alone ---
setup
lmde
echo keyboard-configuration >"$MOCK_DIR/installed"
assert_eq "efi: exits 0" "0" "$(run_script)"
assert_eq "efi: no grub-pc question touched" "" "$(grep 'grub-pc' "$MOCK_CALLS")"
assert_eq "efi: the keyboard still recorded" "true" "$(seen keyboard-configuration/variant)"
mock_cleanup

# --- grub-pc installed but GRUB never installed to a disk: left alone ---
setup
lmde
rm "$MOCK_DIR/grub/i386-pc/core.img"
assert_eq "no core.img: exits 0" "0" "$(run_script)"
assert_eq "no core.img: no disk recorded" "" "$(value grub-pc/install_devices)"
mock_cleanup

# --- no keyboard layout in /etc/default/keyboard: the question stays ---
setup
lmde
printf 'XKBMODEL="pc105"\nXKBLAYOUT=""\n' >"$MOCK_DIR/keyboard"
assert_eq "no layout: exits 0" "0" "$(run_script)"
assert_eq "no layout: the layout question stays unasked" "false" "$(seen keyboard-configuration/variant)"
mock_cleanup

# --- debconf doesn't know the questions: no failure, nothing done ---
setup
lmde
rm -rf "${MOCK_DIR:?}"/db/*
assert_eq "unknown questions: exits 0" "0" "$(run_script)"
assert_eq "unknown questions: says nothing" "" "$(cat "$MOCK_DIR/output")"
mock_cleanup

test_summary
