#!/bin/bash

if [ -f /usr/bin/pveversion ] && ! /usr/share/ohmydebn/bin/ohmydebn-pkg-installed dbus-x11; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Installing dbus-x11"
  sudo /usr/bin/env NEEDRESTART_SUSPEND=1 /usr/bin/apt -y install dbus-x11
  eval "$(dbus-launch --sh-syntax)"
fi
