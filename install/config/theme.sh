#!/bin/bash

# Create directory for Cinnamon themes
mkdir -p ~/.themes

# Create directory for user themes for OhMyDebn/Omarchy
mkdir -p ~/.config/ohmydebn/themes

# Make sure default theme is set
if [ ! -f ~/.local/state/ohmydebn ]; then
  /usr/share/ohmydebn/bin/ohmydebn-headline "Setting default theme"
  mkdir -p ~/.config/ohmydebn/current
  /usr/share/ohmydebn/bin/ohmydebn-theme-set --background 3 Ohmydebn
fi

# Symlink ~/.config/omarchy to ~/.config/ohmydebn for Aether theme builder.
# -fn: a link that's there but leads nowhere passes the -e test, and a
# plain ln -s on it failed, stopping the install on every update.
if [ ! -e ~/.config/omarchy ]; then
  mkdir -p ~/.config
  ln -sfn ~/.config/ohmydebn ~/.config/omarchy
fi

# Symlink ~/.local/share/omarchy/themes to /usr/share/ohmydebn-themes for Aether theme builder
OMARCHY_THEME_SYMLINK_STATE=~/.local/state/ohmydebn-config/omarchy-theme-symlink-20260325
if [ ! -f $OMARCHY_THEME_SYMLINK_STATE ]; then
  # Cleared only when it's empty or already OhMyDebn's own layout (just the
  # themes link): anything else there is the user's, such as an Omarchy
  # checkout or themes of their own, and a new install used to delete it.
  OMARCHY_SHARE_CONTENTS=$(ls -A ~/.local/share/omarchy 2>/dev/null || true)
  if [ -z "$OMARCHY_SHARE_CONTENTS" ] ||
    { [ "$OMARCHY_SHARE_CONTENTS" = themes ] && [ -L ~/.local/share/omarchy/themes ]; }; then
    rm -rf ~/.local/share/omarchy
    mkdir -p ~/.local/share/omarchy
    ln -s /usr/share/ohmydebn-themes ~/.local/share/omarchy/themes
  else
    echo "Leaving ~/.local/share/omarchy as it is. Aether lists OhMyDebn's stock themes"
    echo "once ~/.local/share/omarchy/themes links to /usr/share/ohmydebn-themes."
  fi
  touch $OMARCHY_THEME_SYMLINK_STATE
fi

# Create URL handler for Aether theme builder handler
OMARCHY_THEME_URL_HANDLER_STATE=~/.local/state/ohmydebn-config/omarchy-theme-url-handler-20260814
if [ ! -f $OMARCHY_THEME_URL_HANDLER_STATE ]; then

  # Aether reads the active theme name and background from Omarchy's
  # state dir; point it at OhMyDebn's real one.
  # A plain ln -s failed, stopping the install on every update, when the
  # link was already there (a run interrupted before the marker below).
  # A real directory there is left alone rather than linked into.
  mkdir -p ~/.local/state/omarchy
  if [ ! -d ~/.local/state/omarchy/current ] || [ -L ~/.local/state/omarchy/current ]; then
    ln -sfn ~/.config/ohmydebn/current ~/.local/state/omarchy/current
  fi

  touch $OMARCHY_THEME_URL_HANDLER_STATE
fi

# Backfill a themed fastfetch config for installs that already had a theme
# active before ohmydebn-theme-set-fastfetch existed - the "default theme is
# set" block above only runs ohmydebn-theme-set on a truly fresh install, so
# an upgrader's current/theme/ was populated by an older
# ohmydebn-theme-set-templates that never generated config.jsonc. Templating
# directly into the already-active theme dir (rather than re-running the
# full ohmydebn-theme-set) avoids side effects like cycling the background.
# (Marker bumped once from -20260816: the active theme may have no
# colors.toml at all - older static themes ship every app's config directly
# instead of using the {{ }} templating pipeline - in which case
# ohmydebn-theme-set-templates has nothing to generate. That's expected;
# ohmydebn-theme-set-fastfetch itself now falls back to a static default
# config in that case, rather than leaving fastfetch unconfigured.)
FASTFETCH_CONFIG_BACKFILL_STATE=~/.local/state/ohmydebn-config/fastfetch-config-backfill-20260817
if [ ! -f $FASTFETCH_CONFIG_BACKFILL_STATE ]; then
  if [ -d ~/.config/ohmydebn/current/theme ]; then
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-templates ~/.config/ohmydebn/current/theme
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-fastfetch
  fi
  touch $FASTFETCH_CONFIG_BACKFILL_STATE
fi

# Backfill a generated neovim.lua for an already-active theme that ships
# none (seven of Omarchy's, and any installed from a git repository, which
# may not ship one): Neovim fell back to LazyVim's default colors for those.
# ohmydebn-theme-set now generates one on every theme switch; this covers
# the theme that's active now. It does nothing when the theme has its own.
NVIM_THEME_BACKFILL_STATE=~/.local/state/ohmydebn-config/nvim-theme-backfill-20260926
if [ ! -f $NVIM_THEME_BACKFILL_STATE ]; then
  if [ -d ~/.config/ohmydebn/current/theme ]; then
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-neovim ~/.config/ohmydebn/current/theme || true
  fi
  touch $NVIM_THEME_BACKFILL_STATE
fi

# Backfill the GTK pickers' color file for installs that already had a theme
# active before ohmydebn-theme-set-picker existed - same reasoning as the
# fastfetch backfill above: the "default theme is set" block only runs
# ohmydebn-theme-set on a truly fresh install, so an upgrader's
# current/picker-colors was simply never written. ohmydebn-menu-picker falls
# back to a generic default palette when that file is missing, so upgraders
# saw the wrong colors until they next ran ohmydebn-theme-set themselves.
# Resolve colors from the already-active current/theme (not the original
# theme source) and only touch the picker's own color file - not the full
# ohmydebn-theme-set - to avoid side effects like cycling the background.
PICKER_COLORS_BACKFILL_STATE=~/.local/state/ohmydebn-config/picker-colors-backfill-20260825
if [ ! -f $PICKER_COLORS_BACKFILL_STATE ]; then
  if [ -d ~/.config/ohmydebn/current/theme ]; then
    COLORS_SOURCE=$(/usr/share/ohmydebn/bin/ohmydebn-theme-set-colors ~/.config/ohmydebn/current/theme)
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-picker "$COLORS_SOURCE"
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-colors-delete "$COLORS_SOURCE"
  fi
  touch $PICKER_COLORS_BACKFILL_STATE
fi

# fastfetch shows OhMyDebn's grin instead of the distro logo (4.12.0), set
# by a "logo" block in its config. The active theme's config.jsonc was
# templated before that block existed and templates never overwrite, so
# regenerate it, once, when it's one of ours (it has the OhMyDebn Website
# line) and has no logo of its own. A config a theme ships itself is left
# alone.
FASTFETCH_LOGO_BACKFILL_STATE=~/.local/state/ohmydebn-config/fastfetch-logo-backfill-20261015
if [ ! -f $FASTFETCH_LOGO_BACKFILL_STATE ]; then
  FASTFETCH_THEME_CONFIG=~/.config/ohmydebn/current/theme/config.jsonc
  if [ -f "$FASTFETCH_THEME_CONFIG" ] && grep -q '"OhMyDebn Website"' "$FASTFETCH_THEME_CONFIG" &&
    ! grep -q '"logo"' "$FASTFETCH_THEME_CONFIG"; then
    rm -f "$FASTFETCH_THEME_CONFIG"
    /usr/share/ohmydebn/bin/ohmydebn-theme-set-templates ~/.config/ohmydebn/current/theme
  fi
  touch $FASTFETCH_LOGO_BACKFILL_STATE
fi

# The colored logo itself, on every run: it's only rewritten when it
# changes, so this just keeps it matching the current logo and theme.
/usr/share/ohmydebn/bin/ohmydebn-theme-set-fastfetch || true

# The Starship config's one-time changes, on every run: ohmydebn-theme-set
# only runs on a new install or a theme change, so an update never reached
# them (4.12.0's OhMyDebn logo, which replaced the slow os module, was
# missed that way). Its own markers keep each change to once.
/usr/share/ohmydebn/bin/ohmydebn-theme-set-starship || true
