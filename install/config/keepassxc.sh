#!/bin/bash

if ! /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "keepassxc"; then
  return 0
fi

if [ ! -d ~/.config/keepassxc ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring keepassxc"
  mkdir -p ~/.config
  cp -av /usr/share/ohmydebn/config/keepassxc ~/.config/
  echo
fi
