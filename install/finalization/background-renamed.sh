#!/bin/bash

# Omarchy renumbers a theme's backgrounds now and then: 4.6 made Nord's City
# View its first (1-city-view.webp became 0-city-view.webp, and
# 0-black-moon.jpg became 1-black-moon.jpg). ohmydebn-theme-set copies a
# stock theme's backgrounds into ~/.config/ohmydebn/current/theme, so the
# picture in use stays on screen, but under its old name, which costs two
# things until the theme is applied again: ohmydebn-theme-intro finds a
# stock background's clip by that name in the package's intros folder, so
# the clips of the renamed backgrounds no longer play; and the background
# ohmydebn-theme-set remembers for a theme when it's left (a path to one of
# those copies) no longer matches the fresh copies made when it's applied
# again, so it comes back on its first. So the current theme's renamed
# copies are replaced by the package's files under their new names, with
# the background in use moved to its own, and every theme's remembered one
# is moved to the new name too. A renamed background is one whose name is
# no longer in the package, where one file has the same name after the
# number, whatever its extension (4.5 moved most to .webp). Runs after
# updates.sh, which upgrades the theme packages: before that the new names
# don't exist yet. No marker: once no copy or memory has an old name, it
# does nothing.
SHIPPED_THEMES=/usr/share/ohmydebn-themes
COPIES="$HOME/.config/ohmydebn/current/theme/backgrounds"

# True for a theme ohmydebn-theme-set applies from the package: one of the
# shipped themes, not overridden by a theme of the user's own of that name.
# Usage: stock_theme <theme name>
stock_theme() {
  [[ -n "$1" && "$1" != .* && "$1" != */* && -d "$SHIPPED_THEMES/$1/backgrounds" &&
    ! -e "$HOME/.config/ohmydebn/themes/$1" ]]
}

# Prints the file name that replaced one of a stock theme's backgrounds in
# its package, if exactly one did.
# Usage: renamed_background <theme name> <background file name>
renamed_background() {
  local dir="$SHIPPED_THEMES/$1/backgrounds" base="$2" rest
  local -a matches
  [[ -n "$base" && "$base" != */* && ! -e "$dir/$base" ]] || return 1
  [[ "$base" =~ ^[0-9]+-(.+)\.[^.]+$ ]] || return 1
  rest=${BASH_REMATCH[1]}
  mapfile -t matches < <(compgen -G "$dir/[0-9]*-$rest.*")
  [[ ${#matches[@]} -eq 1 && "${matches[0]##*/}" =~ ^[0-9]+-"$rest"\.[^.]+$ ]] || return 1
  echo "${matches[0]##*/}"
}

THEME_NAME=$(cat "$HOME/.config/ohmydebn/current/theme.name" 2>/dev/null) || true
if stock_theme "$THEME_NAME" && [[ -d "$COPIES" ]]; then
  CURRENT=$(readlink -- "$HOME/.config/ohmydebn/current/background" 2>/dev/null) || true
  for COPY in "$COPIES"/*; do
    [[ -f "$COPY" ]] || continue
    if NEW=$(renamed_background "$THEME_NAME" "${COPY##*/}"); then
      cp "$SHIPPED_THEMES/$THEME_NAME/backgrounds/$NEW" "$COPIES/.$NEW.tmp" &&
        mv -f "$COPIES/.$NEW.tmp" "$COPIES/$NEW" || continue
      if [[ "$CURRENT" == "$COPY" ]]; then
        # Sets the link and Cinnamon's picture-uri. Without a session (no
        # gsettings to reach) the link is still moved.
        /usr/share/ohmydebn/bin/ohmydebn-theme-bg-set "$COPIES/$NEW" >/dev/null 2>&1 || true
      fi
      # The old copy goes only once Cinnamon is known not to show it:
      # ohmydebn-theme-bg-set moves the link before picture-uri, which
      # can't be set (or read) without a session, and then it stays.
      # Cinnamon 6.8 (Mint 27) shows what's in picture-uri-list, one entry
      # per monitor, and empties picture-uri once it has moved what was set
      # there to the list. An empty one reads as '', which says nothing
      # about what's shown, so the list is checked too. Older releases
      # don't have it, and reading it fails.
      SHOWN=$(gsettings get org.cinnamon.desktop.background picture-uri 2>/dev/null) || SHOWN=""
      if [[ -n "$SHOWN" ]]; then
        SHOWN+=$(gsettings get org.cinnamon.desktop.background picture-uri-list 2>/dev/null) || true
      fi
      # The URI as ohmydebn-theme-bg-set builds it (percent-encoded), and
      # the plain form releases before 4.20.0 set.
      COPY_URI=$(python3 -c 'import pathlib, sys; print(pathlib.Path(sys.argv[1]).as_uri())' "$COPY")
      if [[ -n "$SHOWN" && "$SHOWN" != *"$COPY_URI'"* && "$SHOWN" != *"file://$COPY'"* ]]; then
        rm -f "$COPY"
      fi
    fi
  done
fi

# ohmydebn-theme-set remembers a path to the copy in use, which is where
# the theme's fresh copies will be when it's applied again.
for MEMORY in "$HOME"/.local/state/ohmydebn-theme-backgrounds/*; do
  [[ -f "$MEMORY" ]] || continue
  THEME=${MEMORY##*/}
  REMEMBERED=$(cat "$MEMORY" 2>/dev/null) || continue
  [[ "$REMEMBERED" == "$COPIES/"* ]] && stock_theme "$THEME" || continue
  if NEW=$(renamed_background "$THEME" "${REMEMBERED##*/}"); then
    printf '%s\n' "$COPIES/$NEW" >"$MEMORY.tmp" && mv -f "$MEMORY.tmp" "$MEMORY" || true
  fi
done
