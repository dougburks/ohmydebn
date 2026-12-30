#!/bin/bash
#
# Records in debconf the keyboard and GRUB answers that some installers
# leave out, so updates.sh's full upgrade doesn't stop at a question about
# a setting the machine already has.
#
# live-installer (LMDE 7's) sets the keyboard by writing
# /etc/default/keyboard and installs GRUB itself, without answering
# debconf's questions for either. So the first upgrade of
# keyboard-configuration asks for the keyboard layout, and of grub-pc for
# the disk to install GRUB to. In a terminal that's a puzzling question in
# the middle of an update; in the update window, whose terminal starts
# hidden, the update just looks hung. (Mint 27's newer live-installer
# records GRUB's disk itself, but not the keyboard.)
#
# Why not run the upgrade with DEBIAN_FRONTEND=noninteractive, which
# answers every question with its default? grub-pc's upgrade has no
# default disk: with no answer recorded it stops with "You must correct
# your GRUB install devices" and leaves the upgrade unfinished. And a
# question that really needs the user's answer should still reach them.
# So only a question never asked is answered, and only with what the
# machine already uses; everything else is left to the user.

DEBCONF_KEYBOARD_CONF=/etc/default/keyboard
DEBCONF_GRUB_DIR=/boot/grub
DEBCONF_DISKS_BY_ID=/dev/disk/by-id

# debconf_cmd <command>: one debconf-communicate command; prints the
# value it returns, and fails on an error (such as a question that
# doesn't exist). Its stderr only complains there's no terminal to
# show questions on, which this never does.
debconf_cmd() {
  local reply
  reply=$(echo "$1" | sudo debconf-communicate 2>/dev/null) || return 1
  case "$reply" in
  0) echo ;;
  "0 "*) echo "${reply#0 }" ;;
  *) return 1 ;;
  esac
}

debconf_record_answers() {
  local q told="" kept="" disk device link

  # The keyboard: keyboard-configuration's setup computes each answer from
  # /etc/default/keyboard, then asks anyway while the question is unseen
  # (the layout's variant at critical priority, so always). Marking them
  # seen keeps the computed answers, so the file stays as it is.
  if /usr/share/ohmydebn/bin/ohmydebn-pkg-installed keyboard-configuration &&
    grep -Eq '^XKBLAYOUT="?[a-z]' "$DEBCONF_KEYBOARD_CONF" 2>/dev/null; then
    for q in model layout variant; do
      if [ "$(debconf_cmd "fget keyboard-configuration/$q seen" || true)" = false ]; then
        debconf_cmd "fset keyboard-configuration/$q seen true" >/dev/null && kept=1
      fi
    done
    if [ -n "$kept" ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Recording your keyboard and GRUB setup for updates"
      told=1
      echo "Keyboard: package updates keep the layout in $DEBCONF_KEYBOARD_CONF"
    fi
  fi

  # GRUB on a BIOS machine (grub-pc, with its core.img installed): the
  # disk it's installed to, when none was ever recorded or asked. That's
  # the disk holding /boot/grub, if its boot sector is GRUB's; GRUB
  # anywhere else is left for the user to answer. Named as debconf's own
  # question would name it, by its /dev/disk/by-id link where it has one,
  # since /dev/sdX names can change between boots.
  if /usr/share/ohmydebn/bin/ohmydebn-pkg-installed grub-pc && [ -e "$DEBCONF_GRUB_DIR/i386-pc/core.img" ] &&
    [ "$(debconf_cmd 'get grub-pc/install_devices' || echo unknown)" = "" ] &&
    [ "$(debconf_cmd 'fget grub-pc/install_devices seen' || true)" = false ]; then
    disk=$(sudo grub-probe -t disk "$DEBCONF_GRUB_DIR" 2>/dev/null || true)
    if [ -n "$disk" ] && [ -e "$disk" ] && sudo head -c 512 "$disk" | grep -aq GRUB; then
      device="$disk"
      for link in "$DEBCONF_DISKS_BY_ID"/*; do
        if [ "$(readlink -f "$link")" = "$(readlink -f "$disk")" ]; then
          device="$link"
          break
        fi
      done
      if debconf_cmd "set grub-pc/install_devices $device" >/dev/null &&
        debconf_cmd "fset grub-pc/install_devices seen true" >/dev/null; then
        if [ -z "$told" ]; then
          /usr/share/ohmydebn/bin/ohmydebn-headline "Recording your keyboard and GRUB setup for updates"
        fi
        echo "GRUB: package updates reinstall it to $device, the disk it boots from"
      fi
    fi
  fi
}

debconf_record_answers
