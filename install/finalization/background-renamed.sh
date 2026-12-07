#!/bin/bash

# Omarchy renumbers a theme's backgrounds now and then: 4.6 made Nord's City
# View its first (1-city-view.webp became 0-city-view.webp, and
# 0-black-moon.jpg became 1-black-moon.jpg). Cinnamon is pointed at the
# background file itself, so once the update removed the old name, the
# background in use went blank at the next login; and the one remembered
# for a theme left behind (ohmydebn-theme-set's memory) was forgotten,
# coming back as the theme's first. Both are moved to the same picture
# under its new number: the same name after the number, in the same
# theme's backgrounds, whatever its extension (4.5 moved most to .webp).
# Runs after updates.sh, which upgrades the theme packages: before that the
# new name doesn't exist yet. No marker: once nothing points at a missing
# background, it does nothing.
SHIPPED_THEMES=/usr/share/ohmydebn-themes

# Prints the background that replaced a missing one of the shipped themes',
# if exactly one did.
# Usage: renamed_background <path the link or memory holds>
renamed_background() {
  local old="$1" dir base rest
  local -a matches
  [[ -n "$old" && ! -e "$old" ]] || return 1
  dir=${old%/*}
  base=${old##*/}
  [[ "$dir" == "$SHIPPED_THEMES"/*/backgrounds && "$dir" != *..* ]] || return 1
  [[ "$base" =~ ^[0-9]+-(.+)\.[^.]+$ ]] || return 1
  rest=${BASH_REMATCH[1]}
  mapfile -t matches < <(compgen -G "$dir/[0-9]*-$rest.*")
  [[ ${#matches[@]} -eq 1 && "${matches[0]##*/}" =~ ^[0-9]+-"$rest"\.[^.]+$ ]] || return 1
  echo "${matches[0]}"
}

CURRENT=$(readlink -- "$HOME/.config/ohmydebn/current/background" 2>/dev/null) || true
if NEW=$(renamed_background "$CURRENT"); then
  # Sets the link and Cinnamon's picture-uri. Without a session (no
  # gsettings to reach) the link is still moved.
  /usr/share/ohmydebn/bin/ohmydebn-theme-bg-set "$NEW" >/dev/null 2>&1 || true
fi

for MEMORY in "$HOME"/.local/state/ohmydebn-theme-backgrounds/*; do
  [[ -f "$MEMORY" ]] || continue
  if NEW=$(renamed_background "$(cat "$MEMORY" 2>/dev/null)"); then
    printf '%s\n' "$NEW" >"$MEMORY.tmp" && mv -f "$MEMORY.tmp" "$MEMORY" || true
  fi
done
