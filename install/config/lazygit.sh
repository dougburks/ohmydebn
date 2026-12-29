#!/bin/bash

# lazygit is updated through apt (ohmydebn-update), but it looks for new
# versions itself and says "Update available" in the corner, with a menu
# that can't install one over the package's copy. It has no switch outside
# the user's own config, so this turns the check off there, once per user.
# The setting is `update.days: 0`: since 0.68, `update.method: never` only
# stops the reminder, and still checks and shows the note. The marker keeps
# the check on for a user who turns it back on later (or deletes the lines).
LAZYGIT_STATE=~/.local/state/ohmydebn-config/lazygit-update-check-off
if [ ! -f $LAZYGIT_STATE ] && /usr/share/ohmydebn/bin/ohmydebn-pkg-installed "lazygit"; then
  # lazygit still reads the config in its old folder first, if there is one.
  LAZYGIT_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/jesseduffield/lazygit/config.yml"
  if [ ! -f "$LAZYGIT_CONFIG" ]; then
    LAZYGIT_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/lazygit/config.yml"
  fi
  LAZYGIT_COMMENT="# Set by OhMyDebn: lazygit is updated through apt (ohmydebn-update)."

  if [ -L "$LAZYGIT_CONFIG" ] && [ ! -e "$LAZYGIT_CONFIG" ] || [ -e "$LAZYGIT_CONFIG" ] && [ ! -w "$LAZYGIT_CONFIG" ]; then
    # A config that can't be written (managed elsewhere, or a broken link)
    # is the user's to change; a failed write here would end the update.
    :
  elif ! grep -qE '^[[:space:]]*[^#[:space:]]' "$LAZYGIT_CONFIG" 2>/dev/null; then
    # No config, or nothing in it but comments (lazygit creates it empty).
    # A folder that can't be written is the user's to change, as above.
    if mkdir -p "$(dirname "$LAZYGIT_CONFIG")" 2>/dev/null && [ -w "$(dirname "$LAZYGIT_CONFIG")" ]; then
      printf '%s\nupdate:\n  days: 0\n' "$LAZYGIT_COMMENT" >>"$LAZYGIT_CONFIG"
    fi
  elif ! grep -qE '^[^#[:space:]]' "$LAZYGIT_CONFIG"; then
    # Every key is indented, which is valid, but a block of ours at the
    # start of the line would make the file unreadable.
    :
  elif ! grep -qE "^[\"']?update[\"']?[[:space:]]*:" "$LAZYGIT_CONFIG"; then
    # A block of its own at the end, unless the file isn't plain top-level
    # `key: value` blocks (JSON-style braces, or a document marker), where
    # one more could stop lazygit from reading it.
    if ! grep -qE '^([{}[]|---|\.\.\.|%)' "$LAZYGIT_CONFIG"; then
      # A last line without its newline would otherwise run into ours.
      if [ -n "$(tail -c 1 "$LAZYGIT_CONFIG")" ]; then
        echo >>"$LAZYGIT_CONFIG"
      fi
      printf '\n%s\nupdate:\n  days: 0\n' "$LAZYGIT_COMMENT" >>"$LAZYGIT_CONFIG"
    fi
  fi
  # Any other `update:` is the user's own choice, and stays - except
  # `method: never` alone, which asked for no checks and, before 0.68, got
  # it: that gets the days setting that now means the same.
  LAZYGIT_UPDATE=$(sed -nE '/^update[[:space:]]*:[[:space:]]*(#.*)?$/,/^[^#[:space:]]/{/^[[:space:]]+[^#[:space:]]/p}' "$LAZYGIT_CONFIG" 2>/dev/null || true)
  if [ -w "$LAZYGIT_CONFIG" ] && [[ "$LAZYGIT_UPDATE" =~ ^([[:space:]]+)method:[[:space:]]*[\"\']?never[\"\']?[[:space:]]*(#.*)?$ ]]; then
    # Written in place, so a config linked from a dotfiles repo stays a link.
    LAZYGIT_NEW=$(LAZYGIT_LINES="${BASH_REMATCH[1]}$LAZYGIT_COMMENT"$'\n'"${BASH_REMATCH[1]}days: 0" \
      awk '{ print } /^update[[:space:]]*:/ { print ENVIRON["LAZYGIT_LINES"] }' "$LAZYGIT_CONFIG")
    printf '%s\n' "$LAZYGIT_NEW" >"$LAZYGIT_CONFIG"
  fi

  mkdir -p ~/.local/state/ohmydebn-config
  touch $LAZYGIT_STATE
fi
