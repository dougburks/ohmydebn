#!/bin/bash

# Sourced by install/config/all.sh, so no `exit`: that would end the whole
# install. ohmydebn-neovim-plugins is OhMyDebn's tested LazyVim setup: its
# config, and every plugin, parser and Mason tool it needs, built against
# ohmydebn-neovim - so Neovim downloads nothing on its own, and plugins
# change only when OhMyDebn ships a new tested set.
NVIM_SEED=/usr/lib/ohmydebn-neovim-plugins
if /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "ohmydebn-neovim-plugins"; then

  NVIM_CONFIG_DIR=~/.config/nvim
  NVIM_STATE_DIR=~/.local/state/ohmydebn-config
  mkdir -p $NVIM_STATE_DIR

  if [ ! -d $NVIM_CONFIG_DIR ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring neovim with lazyvim"
    mkdir -p ~/.config
    cp -a $NVIM_SEED/config $NVIM_CONFIG_DIR
  fi

  NVIM_PLUGINS=$NVIM_CONFIG_DIR/lua/plugins
  mkdir -p $NVIM_PLUGINS
  # Only while there's no core.lua.disabled yet: a core.lua made since is
  # the user's own, and moving it too replaced the copy already set aside.
  if [ ! -e $NVIM_PLUGINS/core.lua.disabled ] &&
    grep -q "colorscheme = \"catppuccin\"" $NVIM_PLUGINS/core.lua >/dev/null 2>&1; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Disabling old static neovim theme config"
    mv $NVIM_PLUGINS/core.lua $NVIM_PLUGINS/core.lua.disabled
  fi

  # The link that follows the desktop theme is made only where there's
  # nothing at all: a theme.lua of the user's own (one Neovim theme whatever
  # the desktop's) used to be replaced by the link on every update. No
  # release has written theme.lua as anything but this link.
  NVIM_THEME=$NVIM_PLUGINS/theme.lua
  if [ ! -e $NVIM_THEME ] && [ ! -L $NVIM_THEME ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Configuring neovim theme"
    ln -snf ~/.config/ohmydebn/current/theme/neovim.lua $NVIM_THEME
  fi

  # OhMyDebn's own Neovim settings below are each added once, under a
  # marker, so deleting one turns it off for good (deleting
  # snacks-animated-scrolling-off.lua brings animated scrolling back, say).
  # They used to be copied whenever missing, so a deleted one came back
  # with the next update. A config that already has the file just gets the
  # marker; a setting added in a later release reaches existing configs
  # through a marker of its own.
  LAZYVIM=$NVIM_CONFIG_DIR/lazyvim.json
  LAZYVIM_STATE=$NVIM_STATE_DIR/nvim-lazyvim-json-20261027
  if [ ! -f $LAZYVIM_STATE ]; then
    if [ ! -f $LAZYVIM ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $LAZYVIM"
      cp -av /usr/share/ohmydebn/config/nvim/lazyvim.json $LAZYVIM
    fi
    touch $LAZYVIM_STATE
  fi

  SCROLLING=$NVIM_PLUGINS/snacks-animated-scrolling-off.lua
  SCROLLING_STATE=$NVIM_STATE_DIR/nvim-scrolling-off-20261027
  if [ ! -f $SCROLLING_STATE ]; then
    if [ ! -f $SCROLLING ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $SCROLLING"
      cp -av /usr/share/ohmydebn/config/nvim/lua/plugins/snacks-animated-scrolling-off.lua $SCROLLING
    fi
    touch $SCROLLING_STATE
  fi

  DASHBOARD_STATUSLINE=$NVIM_PLUGINS/snacks-dashboard-statusline.lua
  DASHBOARD_STATUSLINE_STATE=$NVIM_STATE_DIR/nvim-dashboard-statusline-20261027
  if [ ! -f $DASHBOARD_STATUSLINE_STATE ]; then
    if [ ! -f $DASHBOARD_STATUSLINE ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $DASHBOARD_STATUSLINE"
      cp -av /usr/share/ohmydebn/config/nvim/lua/plugins/snacks-dashboard-statusline.lua $DASHBOARD_STATUSLINE
    fi
    touch $DASHBOARD_STATUSLINE_STATE
  fi

  TRANSPARENCY=$NVIM_CONFIG_DIR/plugin/after/transparency.lua
  TRANSPARENCY_STATE=$NVIM_STATE_DIR/nvim-transparency-20260308
  if [ ! -f $TRANSPARENCY_STATE ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Updating $TRANSPARENCY"
    mkdir -p $NVIM_CONFIG_DIR/plugin/after
    cp -av /usr/share/ohmydebn/config/nvim/plugin/after/transparency.lua $TRANSPARENCY
    touch $TRANSPARENCY_STATE
  fi

  # Plain line numbers instead of LazyVim's relative ones, once: the
  # package's options.lua already has this, so it's only for configs made
  # before it did. Checked on every run, it put the line back each time a
  # user changed it, and its append stopped the install when a config of the
  # user's own had no lua/config directory. Any relativenumber line of the
  # user's means they chose, and is left alone.
  NVIM_OPTIONS=$NVIM_CONFIG_DIR/lua/config/options.lua
  NVIM_RELATIVENUMBER_STATE=$NVIM_STATE_DIR/nvim-relativenumber-20260929
  if [ ! -f $NVIM_RELATIVENUMBER_STATE ]; then
    if ! grep -q "relativenumber" $NVIM_OPTIONS >/dev/null 2>&1; then
      mkdir -p $NVIM_CONFIG_DIR/lua/config
      echo "vim.opt.relativenumber = false" >>$NVIM_OPTIONS
    fi
    touch $NVIM_RELATIVENUMBER_STATE
  fi

  # Added once, like the settings above.
  ALL_THEMES=$NVIM_PLUGINS/all-themes.lua
  ALL_THEMES_STATE=$NVIM_STATE_DIR/nvim-all-themes-20261027
  if [ ! -f $ALL_THEMES_STATE ]; then
    if [ ! -f $ALL_THEMES ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $ALL_THEMES"
      cp -av /usr/share/ohmydebn/config/nvim/lua/plugins/all-themes.lua $ALL_THEMES
    fi
    touch $ALL_THEMES_STATE
  fi

  HOTRELOAD=$NVIM_PLUGINS/omarchy-theme-hotreload.lua
  HOTRELOAD_STATE=$NVIM_STATE_DIR/nvim-theme-hotreload-20261027
  if [ ! -f $HOTRELOAD_STATE ]; then
    if [ ! -f $HOTRELOAD ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $HOTRELOAD"
      cp -av /usr/share/ohmydebn/config/nvim/lua/plugins/omarchy-theme-hotreload.lua $HOTRELOAD
    fi
    touch $HOTRELOAD_STATE
  fi

  # The default theme's colorscheme left selections black on dark gray.
  PIXEL_SELECTION=$NVIM_PLUGINS/pixel-selection.lua
  PIXEL_SELECTION_STATE=$NVIM_STATE_DIR/nvim-pixel-selection-20261229
  if [ ! -f $PIXEL_SELECTION_STATE ]; then
    if [ ! -f $PIXEL_SELECTION ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Creating $PIXEL_SELECTION"
      cp -av /usr/share/ohmydebn/config/nvim/lua/plugins/pixel-selection.lua $PIXEL_SELECTION
    fi
    touch $PIXEL_SELECTION_STATE
  fi

  # 20260926 Neovim now comes from ohmydebn-neovim (current upstream) instead
  # of the distro's, and plugins from ohmydebn-neovim-plugins. Earlier releases
  # pinned LazyVim to v14 and nvim-treesitter/gitsigns.nvim to old commits for
  # Debian 13's Neovim 0.10; the tested plugin set replaces those pins, so
  # they're set aside (renamed, not deleted), lazy.nvim stops checking for
  # plugin updates on its own, and OhMyDebn's offline settings go in (Mason
  # doesn't refresh its registry at startup, no LazyVim "What's new?" window).
  NVIM_MIGRATION_STATE=$NVIM_STATE_DIR/nvim-plugins-20260926
  if [ ! -f $NVIM_MIGRATION_STATE ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Moving neovim to OhMyDebn's tested plugin set"
    NVIM_TIMESTAMP=$(date +%Y%m%d-%H%M%S)
    for NVIM_PIN in core treesitter gitsigns; do
      if [ -f $NVIM_PLUGINS/$NVIM_PIN.lua ]; then
        mv -v $NVIM_PLUGINS/$NVIM_PIN.lua $NVIM_PLUGINS/$NVIM_PIN.lua.disabled-$NVIM_TIMESTAMP
      fi
    done
    NVIM_LAZY=$NVIM_CONFIG_DIR/lua/config/lazy.lua
    if [ -f $NVIM_LAZY ]; then
      sed -i 's/^\(\s*\)enabled = true, -- check for plugin updates periodically$/\1enabled = false, -- OhMyDebn ships tested plugin versions/' $NVIM_LAZY
    fi
    cp -av $NVIM_SEED/config/lua/plugins/ohmydebn-offline.lua $NVIM_PLUGINS/
    touch $NVIM_MIGRATION_STATE
  fi

  # The plugins themselves are installed by finalization/nvim-plugins.sh,
  # after the package upgrade.
fi
