#!/bin/bash

# Install the package's plugins, parsers and Mason tools into the user's
# own directories, where lazy.nvim, nvim-treesitter and Mason manage them as
# usual - once per tested set (the stamp is its lockfile's checksum), so a
# user's own :Lazy update stands until the next OhMyDebn plugin release.
# Only OhMyDebn's plugins and tools are touched: anything the user added
# stays, and what gets replaced is kept in one backup directory, which the
# next refresh deletes.
#
# Runs after updates.sh, which is what upgrades ohmydebn-neovim-plugins: as
# part of config/nvim.sh, which runs before it, an update that brought a new
# Neovim and a new tested set left the user with the new Neovim and the old
# plugins until the update after that.
#
# Sourced by finalization/all.sh, so no `exit`: that would end the install.
NVIM_SEED=/usr/lib/ohmydebn-neovim-plugins
if /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "ohmydebn-neovim-plugins"; then
  NVIM_CONFIG_DIR=~/.config/nvim
  NVIM_DATA_DIR=~/.local/share/nvim
  NVIM_STATE_DIR=~/.local/state/ohmydebn-config
  mkdir -p $NVIM_CONFIG_DIR $NVIM_STATE_DIR

  NVIM_SEED_STAMP=$NVIM_STATE_DIR/nvim-plugins-seeded
  NVIM_SEED_SUM=$(sha256sum $NVIM_SEED/config/lazy-lock.json | cut -d' ' -f1)
  if [ "$(cat $NVIM_SEED_STAMP 2>/dev/null)" != "$NVIM_SEED_SUM" ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Installing OhMyDebn's tested neovim plugins"
    # The stamp is written only if every step worked, so anything that fails
    # is retried on the next update rather than left half-done for good.
    NVIM_SEED_OK=true
    NVIM_SEED_PLUGINS=$(jq -r 'to_entries[] | "\(.key) \(.value.commit)"' $NVIM_SEED/config/lazy-lock.json) || NVIM_SEED_PLUGINS=""
    if [ -z "$NVIM_SEED_PLUGINS" ]; then
      echo "Could not read $NVIM_SEED/config/lazy-lock.json, so neovim's plugins were not updated."
      NVIM_SEED_OK=false
    else
      rm -rf $NVIM_DATA_DIR/ohmydebn-backup-*
      NVIM_BACKUP=$NVIM_DATA_DIR/ohmydebn-backup-$(date +%Y%m%d-%H%M%S)
      mkdir -p $NVIM_DATA_DIR/lazy
      # Plugins and tools are copied here first and then moved into place. A
      # copy that stopped halfway (a full disk, an update that was killed)
      # could otherwise have the tested commit but not all its files, and
      # the next update would take it for done.
      NVIM_NEW=$NVIM_DATA_DIR/ohmydebn-new
      rm -rf $NVIM_NEW
      mkdir -p $NVIM_NEW

      # Plugins: each one the package ships, unless the user's copy is
      # already at the tested commit.
      while read -r NVIM_NAME NVIM_COMMIT; do
        if [ -d $NVIM_DATA_DIR/lazy/$NVIM_NAME ]; then
          if [ "$(git -C $NVIM_DATA_DIR/lazy/$NVIM_NAME rev-parse HEAD 2>/dev/null)" = "$NVIM_COMMIT" ]; then
            continue
          fi
        fi
        cp -a $NVIM_SEED/data/lazy/$NVIM_NAME $NVIM_NEW/$NVIM_NAME || {
          NVIM_SEED_OK=false
          continue
        }
        if [ -d $NVIM_DATA_DIR/lazy/$NVIM_NAME ]; then
          mkdir -p $NVIM_BACKUP/lazy
          mv $NVIM_DATA_DIR/lazy/$NVIM_NAME $NVIM_BACKUP/lazy/ || {
            NVIM_SEED_OK=false
            continue
          }
        fi
        mv $NVIM_NEW/$NVIM_NAME $NVIM_DATA_DIR/lazy/$NVIM_NAME || NVIM_SEED_OK=false
      done <<<"$NVIM_SEED_PLUGINS"

      # Lockfile: the package's entries win; the user's own plugins keep
      # theirs.
      NVIM_LOCK=$NVIM_CONFIG_DIR/lazy-lock.json
      if [ -f $NVIM_LOCK ] && jq -e . $NVIM_LOCK >/dev/null 2>&1; then
        jq -S -s '.[0] * .[1]' $NVIM_LOCK $NVIM_SEED/config/lazy-lock.json >$NVIM_LOCK.tmp &&
          mv $NVIM_LOCK.tmp $NVIM_LOCK || NVIM_SEED_OK=false
      else
        cp $NVIM_SEED/config/lazy-lock.json $NVIM_LOCK || NVIM_SEED_OK=false
      fi

      # Parsers and their queries: OhMyDebn's are added or replaced, any the
      # user installed stay.
      mkdir -p $NVIM_DATA_DIR/site
      cp -a $NVIM_SEED/data/site/. $NVIM_DATA_DIR/site/ || NVIM_SEED_OK=false

      # Mason: OhMyDebn's tools (each unless already at the same version) and
      # its registry snapshot; tools the user installed stay.
      mkdir -p $NVIM_DATA_DIR/mason/packages
      for NVIM_PKG in $NVIM_SEED/data/mason/packages/*/; do
        NVIM_PKG=$(basename $NVIM_PKG)
        if [ -d $NVIM_DATA_DIR/mason/packages/$NVIM_PKG ]; then
          if cmp -s $NVIM_SEED/data/mason/packages/$NVIM_PKG/mason-receipt.json $NVIM_DATA_DIR/mason/packages/$NVIM_PKG/mason-receipt.json; then
            continue
          fi
        fi
        cp -a $NVIM_SEED/data/mason/packages/$NVIM_PKG $NVIM_NEW/$NVIM_PKG || {
          NVIM_SEED_OK=false
          continue
        }
        if [ -d $NVIM_DATA_DIR/mason/packages/$NVIM_PKG ]; then
          mkdir -p $NVIM_BACKUP/mason
          mv $NVIM_DATA_DIR/mason/packages/$NVIM_PKG $NVIM_BACKUP/mason/ || {
            NVIM_SEED_OK=false
            continue
          }
        fi
        mv $NVIM_NEW/$NVIM_PKG $NVIM_DATA_DIR/mason/packages/$NVIM_PKG || NVIM_SEED_OK=false
      done
      for NVIM_DIR in bin share; do
        mkdir -p $NVIM_DATA_DIR/mason/$NVIM_DIR
        cp -a $NVIM_SEED/data/mason/$NVIM_DIR/. $NVIM_DATA_DIR/mason/$NVIM_DIR/ || NVIM_SEED_OK=false
      done
      rm -rf $NVIM_DATA_DIR/mason/registries
      cp -a $NVIM_SEED/data/mason/registries $NVIM_DATA_DIR/mason/registries || NVIM_SEED_OK=false

      rm -rf $NVIM_NEW
      if [ -d $NVIM_BACKUP ]; then
        echo "Replaced neovim plugins and tools were moved to $NVIM_BACKUP"
      fi
    fi
    if [ $NVIM_SEED_OK = true ]; then
      echo "$NVIM_SEED_SUM" >$NVIM_SEED_STAMP
    else
      echo "Some of neovim's plugins could not be installed. The next OhMyDebn update will try again."
    fi
  fi
fi
