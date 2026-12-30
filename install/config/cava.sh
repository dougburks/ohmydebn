#!/bin/bash

if ! /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "cava"; then
  return 0
fi

if [ ! -d ~/.config/cava ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring cava"
  mkdir -p ~/.config
  cp -av /usr/share/ohmydebn/config/cava ~/.config/
  echo
fi
