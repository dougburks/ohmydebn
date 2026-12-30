---
name: ohmydebn
description: >
  REQUIRED for ANY changes to Linux desktop, window manager, or system config.
  Use when editing ~/.config/cinnamon/, ~/.config/nemo/, ~/.config/gtk-3.0/,
  ~/.config/gtk-4.0/, ~/.config/alacritty/, ~/.config/terminator/,
  ~/.config/xfce4/terminal/, or ~/.config/ohmydebn/. Triggers: Cinnamon desktop, applets, desklets, extensions,
  panels, keybindings, themes, wallpapers, fonts, window management, terminal config,
  startup applications, notifications, power management, screensaver, app launcher,
  or any ohmydebn-* commands.
---

# OhMyDebn Skill

Manage OhMyDebn Linux systems - a debonair Linux platform that combines the stability of a Debian-based distro (Debian, Ubuntu, Mint and others), the ease of use of the Cinnamon desktop, and the beauty of Omarchy.

## When This Skill MUST Be Used

**ALWAYS invoke this skill when the user's request involves ANY of these:**

- Editing ANY file in `~/.config/cinnamon/` (desklets, applets, extensions, panels, etc.)
- Editing ANY file in `~/.config/nemo/`, `~/.config/gtk-3.0/`, `~/.config/gtk-4.0/`
- Editing terminal configs (alacritty, terminator, gnome-terminal, mate-terminal, xfce4-terminal)
- Editing ANY file in `~/.config/ohmydebn/`
- Editing shell configuration files (`~/.zshrc`, `~/.config/zsh/`, etc.)
- Window management, workspace behavior, panel configuration
- Desktop effects, animations, themes, wallpapers, fonts, appearance changes
- Any `ohmydebn-*` command (theme, pkg, reset-config, update, version)
- Screenshots, screen recording, power management, screensaver, startup applications
- App launcher / window switcher / theme picker configuration and theming

**If you're about to edit a config file in ~/.config/ on this system, STOP and use this skill first.**

## Critical Safety Rules

**NEVER modify anything in `/usr/share/ohmydebn/`** - but READING is safe and encouraged.

This directory contains OhMyDebn's source files managed by the ohmydebn deb package. Any changes will be lost on the next `ohmydebn-update` or package upgrade, conflict with upstream, and break the system's package management.

```
/usr/share/ohmydebn/          # READ-ONLY - NEVER EDIT (reading is OK)
├── bin/                      # Source scripts (added to PATH)
├── config/                   # Default config templates
└── install/                  # Installation scripts
```

**Reading these directories is SAFE and useful** - do it freely to:
- Understand how ohmydebn commands work: `cat $(which ohmydebn-theme-set)`
- See default Cinnamon settings before customizing: `cat /usr/share/ohmydebn/install/config/cinnamon.sh` (Cinnamon settings are applied via `gsettings`, not a flat config file)
- Check stock theme files (the OhMyDebn theme and the original Omarchy themes) to copy for customization: `ls /usr/share/ohmydebn-themes/`

**Always use these safe locations instead:**
- `~/.config/` - User configuration (safe to edit)
- `~/.config/ohmydebn/themes/<custom-name>/` - Custom themes (a directory, or a link to one kept elsewhere)

**OhMyDebn Features:**
- **Desktop Effects**: Enabled by default, disable via System Settings → Effects
- **AI assistants**: optional installs from Apps > AI (OpenCode and OpenCode Desktop, Claude Code, Codex, Grok Build, Crush, Pi, Oh My Pi, T3 Code, Herdr TUI, Herdr App and more). `Super + A` opens the default one, chosen in Setup > Defaults > Agent (OpenCode until changed; with none chosen and OpenCode not installed, it opens Apps > AI to pick one). `Super` + the key left of `1` (`ohmydebn-console`) toggles a drop-down console running the default terminal assistant (or a shell), which keeps running while hidden. Installed ones are kept current via `ohmydebn-update`
- **Apps Menu**: GTK app launcher (`ohmydebn-menu-picker --apps`), `Super + R` or OhMyDebn Menu → Apps → Other Apps

## System Architecture

OhMyDebn is built on:

| Component | Purpose | Config Location |
|-----------|---------|-----------------|
| **Debian 13 or a supported derivative** | Base OS | `/etc/`, `~/.config/` |
| **Cinnamon** | Desktop environment | `~/.config/cinnamon/` |
| **Nemo** | File manager | `gsettings` (`org.nemo`) |
| **Cinnamon Panel** | Taskbar/applets | `gsettings` (`org.cinnamon`), applet/desklet instance configs under `~/.config/cinnamon/spices/` |
| **GTK3/GTK4** | Widget toolkit | `~/.config/gtk-3.0/`, `~/.config/gtk-4.0/` |
| **ohmydebn-menu-picker** | App launcher / menu search (GTK, not rofi) | `~/.config/ohmydebn/current/picker-colors` (theming only) |
| **Alacritty** | Default terminal | `~/.config/alacritty/` |
| **gTile** | Advanced window tiling | System Settings → Extensions |
| **Cinnamon Screensaver or XScreenSaver** | Lock screen | Cinnamon's by default; XScreenSaver if chosen in OhMyDebn Menu → Appearance → Lock Screen (`ohmydebn-lock-screen-set cinnamon\|xscreensaver`, `--current` shows which). Lock and idle settings are `gsettings` (`org.cinnamon.desktop.screensaver`) either way; trigger with `cinnamon-screensaver-command -l`, which locks with whichever is chosen. With XScreenSaver, `~/.xscreensaver` keeps OhMyDebn's settings (no locking or fade of its own, and DPMS kept on with 12-hour timeouts so Cinnamon's Power Management decides when the screen turns off; with DPMS off, XScreenSaver turns the X server's off while locked and the screen never sleeps). Known issue: while locked, the screen may still not stay off, and on battery dims and undims every couple of minutes. csd-power's 120s watchdog sets the X server's allow-exposures back on, and each time xscreensaver-gfx (running while locked) clears it again, it also resets the X idle timer, which csd-power reads as activity. Suspending or closing the lid is the workaround. Its look comes from the theme (`~/.config/ohmydebn/current/xscreensaver.Xresources`) |
| **Cinnamon Notification Daemon** | Notifications | System settings |

## Command Discovery

OhMyDebn provides commands following `ohmydebn-<category>-<action>` pattern.

```bash
# List all ohmydebn commands
ls /usr/share/ohmydebn/bin/ | grep ohmydebn-

# Find commands by category
ls /usr/share/ohmydebn/bin/ | grep ohmydebn-theme
ls /usr/share/ohmydebn/bin/ | grep ohmydebn-pkg

# Read a command's source to understand it
cat $(which ohmydebn-theme-set)
```

### Command Categories

| Prefix | Purpose | Example |
|--------|---------|---------|
| `ohmydebn-reset-config` | Reset OhMyDebn's app configs to defaults (backs them up first) | `ohmydebn-reset-config` |
| `ohmydebn-theme-*` | Theme management | `ohmydebn-theme-set <name>` |
| `ohmydebn-pkg-*` | Package management | `ohmydebn-pkg-install` (interactive picker; to install a known package, use `sudo /usr/bin/apt install <pkg>`) |
| `ohmydebn-update*` | System updates | `ohmydebn-update` |

## Configuration Locations

### Cinnamon Desktop Environment

```
~/.config/cinnamon/
└── spices/                # Per-instance configs for applets, desklets and extensions (e.g. spices/gTile@OhMyDebn/)
```

Core Cinnamon settings (panel layout, which applets are enabled, effects,
keybindings, window management, etc.) are **not** stored in a flat file — they live in the dconf database under the
`org.cinnamon` schemas. Read/write them with `gsettings get|set org.cinnamon ...`
or browse everything with `dconf-editor` / `dconf dump /org/cinnamon/`.

**Key behaviors:**
- Cinnamon auto-reloads most settings changes (no restart needed)
- Use `Ctrl + Alt + Escape` to restart Cinnamon desktop. In a Wayland session (`$XDG_SESSION_TYPE` is `wayland`), Cinnamon can't restart without ending the session: log out and back in instead
- Use `ohmydebn-reset-config` to reset OhMyDebn's app config files (terminal, shell, editor and the like) to defaults; desktop settings are left alone

### Nemo File Manager

- Preferences: dconf, under `org.nemo` (e.g. `gsettings get org.nemo.preferences default-folder-viewer`)
- Bookmarks: `~/.config/gtk-3.0/bookmarks`
- Custom context menu actions: `~/.local/share/nemo/actions/`

**Nemo picks up `gsettings` changes immediately.**

### GTK Theme Configuration

```
~/.config/gtk-3.0/
├── settings.ini          # GTK3 settings
└── bookmarks             # GTK bookmarks

~/.config/gtk-4.0/
└── settings.ini          # GTK4 settings
```

**GTK applications reload themes automatically.**

### Alacritty (Default Terminal)

```
~/.config/alacritty/alacritty.toml    # Main configuration
```

The default terminal is Alacritty with:
- Caskaydia Nerd Fonts
- Zsh shell with Oh My Zsh
- Starship shell prompt
- Zoxide for smart cd command
- eza for beautiful directory listings
- bat for cat with syntax highlighting

Restart terminal applications by closing and reopening the window or using the application's restart functionality.

### Other Terminals

```
~/.config/terminator/config
~/.config/xfce4/terminal/
└── terminalrc            # Configuration
```

gnome-terminal and mate-terminal keep their settings in dconf, not in files:
`dconf dump /org/gnome/terminal/` and `dconf dump /org/mate/terminal/`.

### Other Configs

| App | Location |
|-----|----------|
| btop | `~/.config/btop/btop.conf` |
| fastfetch | `~/.config/fastfetch/config.jsonc` (a link to the current theme's copy, remade on a theme change); the logo is `~/.config/fastfetch/ohmydebn-logo.txt`, recolored on a theme change |
| lazygit | `~/.config/lazygit/config.yml` |
| starship | `~/.config/starship.toml` |
| git | `~/.gitconfig` (written by `git config --global`) |
| zsh | `~/.zshrc`, `~/.config/zsh/` |
| oh my zsh | `/usr/share/oh-my-zsh/` (the `ohmydebn-ohmyzsh` package, pinned to a tested commit and updated with OhMyDebn, so `omz update` doesn't apply); the user's own plugins and themes go in `~/.oh-my-zsh/custom/` (`ZSH_CUSTOM`) |
| zoxide | No config folder; started by `eval "$(zoxide init zsh)"` in `~/.zshrc` |
| eza | Configured via shell aliases |
| bat | `~/.config/bat/config` |
| cava | `~/.config/cava/config` |
| opencode | `~/.config/opencode/` |
| wallpapers | `~/.config/ohmydebn/current/theme/backgrounds/` (current theme), `~/.config/ohmydebn/backgrounds/<theme>/` (user overrides) |

## Safe Customization Patterns

### Pattern 1: Edit User Config Directly

For simple changes, edit files in `~/.config/`:

```bash
# 1. Read current config
cat ~/.config/alacritty/alacritty.toml

# 2. Backup before changes
cp ~/.config/alacritty/alacritty.toml ~/.config/alacritty/alacritty.toml.bak.$(date +%s)

# 3. Make changes with Edit tool

# 4. Apply changes
# - Cinnamon: settings live in dconf (org.cinnamon schemas) — use `gsettings set`, auto-reloads, no flat file to edit
# - Terminals: restart by closing and reopening window
```

### Pattern 2: Make a new theme

1. Create a directory under ~/.config/ohmydebn/themes.
2. See how existing themes are done via:
   - `/usr/share/ohmydebn-themes/ohmydebn/` for the native OhMyDebn theme
   - `/usr/share/ohmydebn-themes/tokyo-night/` for original Omarchy themes (interpreted for Cinnamon)
3. Add a `colors.toml` (or `alacritty.toml`) to the theme directory. It is required: `ohmydebn-theme-set` refuses a theme without one.
4. Download a matching background (or several) from the internet and put them in ~/.config/ohmydebn/themes/[name-of-new-theme]/backgrounds/
5. When done with the theme, run ohmydebn-theme-set "Name of new theme"

### Pattern 3: Make an app

For "make me an app" requests, including the AI button's Make an app.

1. Ask what the app should do, and whether it belongs in a window or a terminal. Keep it small: a Bash or Python 3 script. For a window, use GTK 3 through PyGObject (`python3-gi`, which OhMyDebn installs); for a terminal app, plain text or `gum`.
2. Put the program in `~/.local/bin/<name>` (create the folder if needed) and make it executable. Python scripts start with `#!/usr/bin/python3`.
3. If it needs a package that isn't installed, ask the user first, then install it with `sudo apt install <package>` from the distro's own repositories. Never use `curl | bash`, `pip install --user` or a downloaded binary.
4. Add a launcher at `~/.local/share/applications/<name>.desktop` so it appears in the Cinnamon menu straight away:
   ```ini
   [Desktop Entry]
   Type=Application
   Name=<Name>
   Comment=<What it does>
   Exec=/home/<user>/.local/bin/<name>
   Icon=<an icon theme name, such as accessories-text-editor>
   Terminal=false
   Categories=Utility;
   ```
   Use the full path in `Exec` (no `~`). A terminal app gets `Terminal=true`.
5. To match the current theme's colors, read them from `~/.config/ohmydebn/current/theme/colors.toml` when the app starts.
6. Run it once to check it works, then tell the user its name in the Cinnamon menu.

### Pattern 4: Fix a problem

For "something isn't working" requests, including the AI button's Fix my desktop.

1. Run `ohmydebn-doctor` (it only reads, and needs no sudo). It prints one line per check, `ok`, `FAIL` or `skip`, and most `FAIL` lines end with the command that fixes them. Indented lines without one of those words are notes, such as a reboot that's needed or an app that gets no updates. Don't pass `--exercise-tiling` unless the user asks for it: that opens terminal windows and changes the tiling mode while it runs.
2. Explain each `FAIL`, and any note that matters, in plain language, then ask what the user is seeing. Their problem may be something the doctor doesn't check, and a `FAIL` may be unrelated to it.
3. Fix the smallest thing that explains the problem, and say what you'll change before you change it. Ask before running anything with `sudo`, and back up a config file before editing it (Pattern 1).
4. Run `ohmydebn-doctor` again, and check with the user that the problem is gone.
5. Don't reach for `ohmydebn-reset-config` (Pattern 5) or a reinstall unless the targeted fixes failed, and only once the user agrees.

### Pattern 5: Reset to Defaults -- ALWAYS SEEK USER CONFIRMATION BEFORE RUNNING

When customizations go wrong:

```bash
# Reset all configured apps to defaults (creates backup automatically)
ohmydebn-reset-config

# The reset-config command:
# 1. Renames ~/.config/{alacritty,bat,btop,cava,nvim,starship.toml},
#    ~/.oh-my-zsh (your own Oh My Zsh plugins and themes) and ~/.zshrc to
#    *-backup-<timestamp>
# 2. Clears only the state markers of the steps that write those files
# 3. Re-runs OhMyDebn's configuration (ohmydebn.sh, without the system upgrade), which writes fresh defaults
# 4. Reapplies the current theme (keeping the background)
# Desktop settings, panel, extensions, keybindings, theme, firewall and
# default apps are not changed.
```

## Common Tasks

### Themes

```bash
ohmydebn-theme-list              # Show available themes
ohmydebn-theme-current           # Show current theme
ohmydebn-theme-set <name>        # Apply theme ("Tokyo Night" and "tokyo-night" both work)
ohmydebn-theme-next              # Cycle to next theme
ohmydebn-theme-bg-next           # Cycle wallpaper
ohmydebn-theme-install <url>     # Install from git repo
```

**Theme Management:**
- GUI: OhMyDebn Menu → Appearance → Theme or hotkey `Ctrl + Super + T`
- Background switching: OhMyDebn Menu → Appearance → Background or `Ctrl + Super + B` opens the theme carousel (Up/Down picks a background), or run `ohmydebn-theme-bg-next`. Each theme remembers its last background
- Build custom themes: `Ctrl + Shift + A` (Aether theme builder)
- Browse more themes: press B in the theme carousel (`Ctrl + Super + T`)
- Theme intros: switching themes and logging in play a short intro on the desktop, behind the open windows, that fades into the background: the background itself at twilight with the light arriving and a shimmer, drawn live, or for some Omarchy backgrounds Omarchy's own clip. Turn them off or on with `ohmydebn-theme-intro-toggle` (Appearance > Theme Intros). A user's own background in `~/.config/ohmydebn/backgrounds/<theme>/` can have its own clip at `intros/<same name>.webm` (WebM/VP9; an .mp4 may not play, and a clip that can't play falls back to the drawn intro)

### Keybindings

Terminology: a *hotkey* is the key combination you press (`Super + K`, or
`ohmydebn-hotkeys`, lists the ones that work right now, read live from
Cinnamon and gTile; the docs page at ohmydebn.org/hotkeys has the stock ones
and the shortcuts inside apps); a *keybinding* is the configuration that ties
a key to an action. Menus, commands and files say keybinding.

**Preferred: the user's own keybindings file.** `~/.config/ohmydebn/keybindings.txt`
is applied on top of the stock keybindings by every `ohmydebn-update`, when the
editor opened by `ohmydebn-keybindings-edit` closes, and by
`ohmydebn-keybindings-apply`. It survives updates and can be
copied to another OhMyDebn machine. Stock keybindings are addressed by NAME (the
first quoted field in `/usr/share/ohmydebn/install/keybinding/keybinding-custom.txt`),
never by slot number. Three verbs:

```bash
# add a keybinding, or change the stock keybinding of that name (command and/or key)
keybinding "Slack" "/usr/share/ohmydebn/bin/ohmydebn-launch-webapp https://slack.com" "['<Super>M']"
keybinding "Neovim" "/usr/share/ohmydebn/bin/ohmydebn-neovim" "['<Super>V']"
# remove a stock keybinding's key
keybinding-unbind "X"
# change a Cinnamon built-in (same verb and arguments as keybinding-cinnamon.txt)
keybinding-cinnamon "wm" "close" "['<Alt>F4']"
```

Workflow: `ohmydebn-keybindings-edit` (OhMyDebn Menu → Setup → Keybindings;
creates the file from the commented template, opens it, applies on close) or
edit the file and run `ohmydebn-keybindings-apply`. A key used by a `keybinding`
line is freed from whichever stock keybinding had it. Deleting a line reverts
that keybinding to stock on the next apply. Changes take effect immediately, no
Cinnamon restart. `ohmydebn-doctor` reports a file that was edited but not
applied. Super + K lists every hotkey that works right now, these included.

**Do NOT write custom keybindings with raw `gsettings`** - `ohmydebn-update`
rewrites the stock slots and a stray slot number will collide with a future
stock keybinding. Use the file above. Cinnamon Settings (`cinnamon-settings
keyboard`) is fine for one-off, machine-local tweaks of Cinnamon's own
shortcuts.

View current bindings:
- `gsettings list-recursively org.cinnamon.desktop.keybindings.wm`
- `/usr/share/ohmydebn/install/keybinding/*.txt` for the stock OhMyDebn bindings

**When re-binding a key that is already used:** check the stock files first and
tell the user what the key was bound to before, e.g. "Note: Super+X was bound
to X.com; it now opens Slack." `ohmydebn-keybindings-apply` prints the same
information when it frees a key.

### Display/Monitors

Configure through Cinnamon Settings > Displays, or via command line in an X11 session (`xrandr` can't configure displays in Cinnamon's Wayland session; use Displays there):
```bash
# List displays
xrandr

# Configure display (example)
xrandr --output eDP-1 --mode 1920x1080 --pos 0x0 --output HDMI-A-1 --mode 2560x1440 --pos 1920x0
```

### Window Management

Cinnamon window management is configured through:
- **Cinnamon Settings > Windows**: Window behavior, tiling, workspaces
- **Cinnamon Settings > Workspaces**: Workspace configuration
- **Manual editing**: `gsettings set org.cinnamon.desktop.wm.preferences <key> <value>` or `dconf-editor`

For advanced window management, additional extensions can be installed from Cinnamon Spices.

### Window Tiling

**Basic Window Tiling:**
- `Super + Left/Right/Up/Down`: Tile window to respective screen half
- Combine arrows for corner tiling (e.g., Super + Up then Right for upper right)
- No window gaps, maximizes screen area

**Automatic Tiling (gTile):**
- `Super + L`: Cycle automatic tiling mode (`Super + Shift + L` cycles backward)

**Advanced Window Tiling (gTile Extension):**
- `Ctrl + Shift + G`: Display gTile overlay
- Grid options: 2x2, 3x2, 4x4, or 6x6 (press 1, 2, 3, or 4 to select)
- Select tiles by pressing letter keys (e.g., 'a' then 'n' for left half in 4x4)
- Press same letter twice for single tile (e.g., 'a' twice for upper left corner)

**gTile Hotkeys with Window Gaps:**
- `Ctrl + Shift + 1/2/3 (numpad)`: Bottom corners/half with gaps (`Ctrl + Shift + Down` also tiles to the bottom half)
- `Ctrl + Shift + 4 (numpad) or H`: Left half with gaps
- `Ctrl + Shift + 5 (numpad) or Enter`: Full screen with gaps
- `Ctrl + Shift + 6 (numpad) or L`: Right half with gaps
- `Ctrl + Shift + 7/8/9 (numpad)`: Top corners/half with gaps (`Ctrl + Shift + Up` also tiles to the top half)

**Configure gTile:**
- System Settings → Extensions → gTile → Configure → Behavior tab

### Fonts

Fonts are managed through Cinnamon Settings > Fonts (OhMyDebn Menu → Appearance → Fonts), which provides options to:
- Change interface font, document font, monospace font, and window title font
- Adjust font rendering settings (hinting, antialiasing, scaling factor)
- Set font sizes for different UI elements

**Caskaydia Nerd Font** is included by default for terminal icons and glyphs.

### OhMyDebn Utilities

Additional tools available in OhMyDebn:
- **OhMyDebn Logo**: `Ctrl + Shift + O` (display animated logo)
- **OhMyDebn Demo**: `Ctrl + Alt + D` (animated logo showcase)
- **System Summary**: GUI version of fastfetch via OhMyDebn menu or `Ctrl + Shift + S`
- **System Monitoring**: btop performance monitor via `Super + T`
- **Audio Visualization**: Cava via terminal or `Ctrl + Super + A`

### Signing PDFs

`ohmydebn-pdf-sign` places the user's saved signatures, text and dates on a PDF and writes a separate signed copy; the original is never changed. Its commands need no display, so you can sign a PDF for the user:

```bash
ohmydebn-pdf-sign signatures --json                 # the user's saved signatures, by name
ohmydebn-pdf-sign pages lease.pdf --json            # each page's size in points, and whether it's digitally signed
pdftotext -cropbox -bbox lease.pdf -               # where the text is, in the same coordinates (poppler-utils, if installed)
ohmydebn-pdf-sign sign lease.pdf lease-signed.pdf --items items.json --json
ohmydebn-pdf-sign help items                        # the whole items.json format
ohmydebn-pdf-sign add-signature "Initials" photo.jpg  # save one from a scan or photo on white paper
```

`items.json` is a list such as `[{"signature": "Alex", "page": 1, "x": 72, "bottom": 700, "width": 150}, {"date": true, "page": 1, "x": 300, "y": 690}, {"text": "Alex Morgan", "page": 1, "x": 72, "y": 710, "size": 12}]`: points from the top-left corner of the page as shown, pages counted from 1. `sign` checks every item first, reports all problems at once and writes nothing then. Use only signatures the user has saved, and only to sign what they asked you to; tell them if the PDF is digitally signed (`pages` says so), since a signed copy breaks that. `ohmydebn-pdf-sign file.pdf` opens the app (Apps > Office > Sign a PDF).


### System

```bash
ohmydebn-update                  # Full system update (also updates installed AI tools such as OpenCode)
ohmydebn-version                 # Show OhMyDebn version
```

System control (lock, shutdown, reboot) is handled through:
- Cinnamon Menu (power options) or OhMyDebn Menu
- Hotkeys: `Ctrl + Alt + L` (lock), `Ctrl + Alt + End` (shutdown), `Ctrl + Alt + Del` (logout)
- Standard system commands: `cinnamon-screensaver-command -l` (lock, with either lock screen), `shutdown now`, `reboot`

## Troubleshooting

Start with Pattern 4 (Fix a problem); the reset and the reinstall are last resorts.

```bash
# Check the installation (read-only)
ohmydebn-doctor

# Reset all configured apps to defaults
ohmydebn-reset-config

# Full reinstall of OhMyDebn deb package
sudo /usr/bin/apt install --reinstall ohmydebn
```

## Decision Framework

When user requests system changes:

1. **Is it a stock ohmydebn command?** Use it directly
2. **Is it a config edit?** Edit in `~/.config/`, never in the read-only `/usr/share/ohmydebn/`
3. **Is it a theme customization?** Create a NEW custom theme directory
4. **Is it a package install?** Use `sudo /usr/bin/apt install <pkg>` (`ohmydebn-pkg-install` is an interactive picker for the user, and takes no arguments)
5. **Unsure if command exists?** Search with `ls /usr/share/ohmydebn/bin/ | grep ohmydebn`

## Development (AI Agents)

When contributing to OhMyDebn itself (e.g., fixing bugs, adding features), the install process is designed to be idempotent and can be run multiple times.

### Update Process

When a user runs `ohmydebn-update`, it first installs the latest ohmydebn package and then goes through the install process again so they get the new changes. The install process is idempotent, meaning:

- It can be safely run multiple times without causing issues
- It will only apply new changes needed
- Existing configurations are preserved unless explicitly updated
- Dependencies are checked and installed as needed

**Development workflow:** OhMyDebn's source is the git repository at https://github.com/dougburks/ohmydebn. Changes go through that repository, following its `AGENTS.md`. Never edit `/usr/share/ohmydebn/` on an installed system to make a change: it is overwritten on the next update. Users get released changes by running `ohmydebn-update`.

**Installation scripts** in `/usr/share/ohmydebn/install/` handle:
- Installing system dependencies via apt
- Setting up default configurations
- Creating necessary directories and symlinks
- Updating user configurations with new defaults

## Example Requests

- "Change my theme to catppuccin" -> `ohmydebn-theme-set catppuccin` or OhMyDebn Menu → Appearance → Theme
- "Add a keybinding for Super+E to open file manager" -> Super+E is already the stock "Gmail" keybinding, so pick a free key or retarget it: add a line to `~/.config/ohmydebn/keybindings.txt` (see Keybindings above) and run `ohmydebn-keybindings-apply`
- "Configure my external monitor" -> Use Cinnamon Settings > Displays, or the `xrandr` command in an X11 session
- "Make the window animations faster" -> Edit Cinnamon Settings > Effects or `gsettings set org.cinnamon window-effect-speed <value>`
- "Set up custom terminal prompt" -> Edit `~/.config/starship.toml` or use Starship presets
- "Build a theme from this wallpaper" -> `Ctrl + Shift + A` (Aether theme builder)
- "Reset my terminal/shell/editor configs to defaults" -> `ohmydebn-reset-config`
- "Take a screenshot of an area" -> `Shift + Print` or `Ctrl + Shift + Print` (to clipboard)
- "Show system information" -> `Ctrl + Shift + S` (fastfetch)
- "Open OhMyDebn menu" -> `Super + Space`, or the grin icon on the panel next to the Cinnamon menu
- "Launch AI assistant" -> `Super + A` (the default assistant, set in Setup > Defaults > Agent), the robot on the panel after the grin (Open, Make a theme, Make an app, Fix my desktop, Open another assistant), or Apps > AI
- "Quick AI console" / "drop-down terminal" -> `Super` + the key left of `1` (press again to hide it)
- "Update OpenCode to latest version" -> `ohmydebn-update` (updates OpenCode if it's installed)
- "Open apps menu" -> `Super + R` (GTK app launcher)
- "Show OhMyDebn logo" -> `Ctrl + Shift + O`
- "Show system summary" -> `Ctrl + Shift + S` (fastfetch GUI)
- "Monitor system performance" -> `Super + T` (btop)
- "Visualize audio" -> `cava` in terminal or `Ctrl + Super + A`
