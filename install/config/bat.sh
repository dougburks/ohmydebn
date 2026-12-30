#!/bin/bash

if ! /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "bat"; then
  return 0
fi

BAT_BIN=/usr/local/bin/bat
if [ ! -e $BAT_BIN ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Creating symbolic link for bat"
  # -fn replaces a link that leads nowhere, which passes the -e test; a
  # plain ln -s failed on it, stopping the install on every update.
  sudo ln -sfn /usr/bin/batcat /usr/local/bin/bat
fi

BAT_STATE=~/.local/state/ohmydebn-config/bat-20251110
if [ ! -f $BAT_STATE ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring bat"
  BAT_CONFIG=~/.config/bat
  if [ -d $BAT_CONFIG ]; then
    mv "$BAT_CONFIG" "$BAT_CONFIG-backup-$(date +%Y%m%d-%H%M%S)"
  fi
  mkdir -p ~/.config
  cp -av /usr/share/ohmydebn/config/bat ~/.config/
  mkdir -p ~/.local/state/ohmydebn-config
  touch $BAT_STATE
fi

BAT_CACHE_METADATA=~/.cache/bat/metadata.yaml
if [ ! -f $BAT_CACHE_METADATA ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Building cache for bat"
  bat cache --build
fi
