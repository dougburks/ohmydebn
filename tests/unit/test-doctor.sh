#!/bin/bash
#
# Unit tests for bin/ohmydebn-doctor, the read-only install self-check.
# Three mocked machines: a healthy systemd install (everything ok, exit
# 0), the same machine with a handful of things deliberately broken (each
# one named in the failures list, exit 1), and a healthy non-systemd
# (Devuan-style) install (timer check skipped, loginctl checked, exit 0).
# OHMYDEBN_DOCTOR_SYSROOT prefixes every system path and the external
# commands come from PATH mocks, so nothing here reads the real machine.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/ohmydebn-doctor"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

echo "=== bin/ohmydebn-doctor ==="

# elf <file> <machine bytes, printf octal>: just enough of an ELF header for
# the doctor's architecture check (the machine field is at byte 18).
elf() {
  { printf '\177ELF'; head -c 14 /dev/zero; printf "$2"; } >"$1"
}

# build_machine <systemd: yes|no>: a scratch SYSROOT + HOME describing a healthy install.
build_machine() {
  local systemd="$1"
  mock_init
  ROOT="$MOCK_DIR/root"
  H="$MOCK_DIR/home"
  OMD="$ROOT/usr/share/ohmydebn"
  mkdir -p "$OMD/bin" "$OMD/install/packaging" "$OMD/install/keybinding" "$OMD/config/ohmydebn-skill" \
    "$ROOT/etc/apt/sources.list.d" "$ROOT/usr/share/keyrings" "$ROOT/etc/X11" "$ROOT/etc/lightdm/lightdm.conf.d" \
    "$ROOT/usr/share/cinnamon/extensions/gTile@OhMyDebn" "$ROOT/usr/share/ohmydebn-themes/hackerman" \
    "$H/.local/state/ohmydebn-config" "$H/.config/ohmydebn/current/theme" "$H/.config/ohmydebn/themes" \
    "$H/.config/cinnamon/spices/gTile@OhMyDebn" "$H/.claude/skills" "$H/.gemini/antigravity/global_skills" "$H/.agents/skills" \
    "$H/.local/share/omarchy" "$H/.local/state/omarchy" "$H/.config/ohmydebn/backgrounds"
  [ "$systemd" = yes ] && mkdir -p "$ROOT/run/systemd/system"
  printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nID=debian\nVERSION_CODENAME=trixie\n' >"$ROOT/etc/os-release"
  echo "4.8.0" >"$OMD/VERSION"
  printf 'PACKAGES=(\n  alacritty\n  bat # comment\n  cinnamon-desktop-environment\n)\n' >"$OMD/install/packaging/dependencies.sh"
  printf 'keybinding-custom 0 "Browser" "/usr/share/ohmydebn/bin/ohmydebn-browser-tiled" "['"'"'<Super>B'"'"']" "Press Super + B"\nkeybinding-custom 1 "Update" "/usr/share/ohmydebn/bin/ohmydebn-update-gui" "['"'"'<Ctrl><Super>U'"'"']" "Press Ctrl+Super+U"\n' >"$OMD/install/keybinding/keybinding-custom.txt"
  for w in ohmydebn-ai ohmydebn-ai-cli ohmydebn-opencode-cli ohmydebn-claude-code-cli ohmydebn-codex-cli ohmydebn-grok-cli ohmydebn-crush-cli ohmydebn-omp-cli ohmydebn-pi-cli ohmydebn-herdr-cli ohmydebn-power omarchy; do
    printf '#!/bin/bash\n' >"$OMD/bin/$w"; chmod +x "$OMD/bin/$w"
  done
  : >"$ROOT/etc/apt/sources.list.d/ohmydebn.sources"; echo key >"$ROOT/usr/share/keyrings/ohmydebn-keyring.gpg"
  echo "/usr/sbin/lightdm" >"$ROOT/etc/X11/default-display-manager"
  : >"$ROOT/etc/lightdm/lightdm.conf.d/50-ohmydebn-session.conf"
  cp "$REPO_ROOT/bin/ohmydebn-lightdm-setting" "$OMD/bin/"
  : >"$ROOT/usr/share/cinnamon/extensions/gTile@OhMyDebn/metadata.json"
  : >"$H/.local/state/ohmydebn"; : >"$H/.local/state/ohmydebn-config/zshrc-20260116"
  echo hackerman >"$H/.config/ohmydebn/current/theme.name"
  printf 'accent = "#11aa22"\nbackground = "#000000"\n' >"$H/.config/ohmydebn/current/theme/colors.toml"
  printf 'bg0=#000000F2\nbg1=#000000\nbg3=#11aa22F2\nfg0=#ffffff\n' >"$H/.config/ohmydebn/current/picker-colors"
  : >"$H/.config/ohmydebn/backgrounds/wall.jpg"; ln -s "$H/.config/ohmydebn/backgrounds/wall.jpg" "$H/.config/ohmydebn/current/background"
  echo opencode >"$H/.config/ohmydebn/current/default-ai"
  printf '{"autoclose": {"type": "checkbox", "default": true, "value": true}}\n' >"$H/.config/cinnamon/spices/gTile@OhMyDebn/gTile@OhMyDebn.json"
  for d in .claude/skills .gemini/antigravity/global_skills .agents/skills; do ln -s /usr/share/ohmydebn/config/ohmydebn-skill "$H/$d/ohmydebn"; done
  printf "alias c='x'\nalias pi='x'\nalias codex='x'\nalias grok='x'\nalias crush='x'\nalias omp='x'\nalias claude='x'\nalias herdr='x'\nalias a='x'\n" >"$H/.zshrc"
  ln -s "$H/.config/ohmydebn" "$H/.config/omarchy"
  ln -s /usr/share/ohmydebn-themes "$H/.local/share/omarchy/themes"
  ln -s "$H/.config/ohmydebn/current" "$H/.local/state/omarchy/current"
  mkdir -p "$H/.config/fastfetch"; : >"$H/.config/ohmydebn/current/theme/config.jsonc"
  ln -s "$H/.config/ohmydebn/current/theme/config.jsonc" "$H/.config/fastfetch/config.jsonc"
  # The real -installed helpers, so the doctor checks the same lists the
  # installers use (they ask the mocked dpkg).
  stub_pkg_installed "$OMD/bin"
  for w in uxplay podman; do
    with_pkg_stub "$REPO_ROOT/bin/ohmydebn-$w-installed" >/dev/null
    install -m 755 "$MOCK_DIR/with-pkg-stub-ohmydebn-$w-installed" "$OMD/bin/ohmydebn-$w-installed"
  done
  cp "$REPO_ROOT/bin/ohmydebn-apt-pins" "$REPO_ROOT/bin/ohmydebn-lock-screen-set" "$OMD/bin/"

  # System: a finished update, a third-party repo with its pin, the
  # firewall on, a VM with SPICE, UEFI with fwupd's signed binary, and the
  # running kernel the newest one installed.
  mkdir -p "$H/.local/state/ohmydebn-logs" "$ROOT/etc/apt/preferences.d" "$ROOT/etc/ufw" "$ROOT/dev/virtio-ports" \
    "$ROOT/sys/firmware/efi" "$ROOT/usr/lib/fwupd/efi" "$ROOT/boot"
  printf 'Checking for an updated ohmydebn package\nOhMyDebn update complete - version: 4.8.0\n' >"$H/.local/state/ohmydebn-logs/update-1.log"
  ln -s "$H/.local/state/ohmydebn-logs/update-1.log" "$H/.local/state/ohmydebn-logs/update-latest.log"
  : >"$ROOT/etc/apt/sources.list.d/tailscale.list"; : >"$ROOT/etc/apt/preferences.d/tailscale.pref"
  echo "ENABLED=yes" >"$ROOT/etc/ufw/ufw.conf"
  : >"$ROOT/dev/virtio-ports/com.redhat.spice.0"
  : >"$ROOT/usr/lib/fwupd/efi/fwupdx64.efi.signed"
  : >"$ROOT/boot/vmlinuz-6.12.1-amd64"

  # Defaults, config files, shell and kernel mitigations: a browser that
  # resolves, an installed default AI, parseable TOML, Oh My Zsh, the menu
  # launcher, and both module blocks in place with none of them loaded.
  mkdir -p "$ROOT/usr/share/applications" "$H/.config/alacritty" "$ROOT/usr/share/oh-my-zsh" "$H/.local/share/applications" \
    "$ROOT/etc/modprobe.d" "$ROOT/proc"
  : >"$ROOT/usr/share/applications/firefox-esr.desktop"
  printf '[general]\nimport = ["~/.config/ohmydebn/current/theme/alacritty.toml"]\n' >"$H/.config/alacritty/alacritty.toml"
  printf 'export ZSH="/usr/share/oh-my-zsh"\nsource $ZSH/oh-my-zsh.sh\n' >>"$H/.zshrc"
  : >"$ROOT/usr/share/oh-my-zsh/oh-my-zsh.sh"
  : >"$H/.local/share/applications/ohmydebn-menu.desktop"
  echo "install algif_aead /bin/false" >"$ROOT/etc/modprobe.d/disable-algif-aead.conf"
  printf 'install %s /bin/false\n' esp4 esp6 rxrpc >"$ROOT/etc/modprobe.d/disable-esp4-esp6-rxrpc.conf"
  printf 'ext4 1000 1 - Live 0x0\nvirtio_net 100 0 - Live 0x0\n' >"$ROOT/proc/modules"
  cat >"$OMD/bin/ohmydebn-ai-set-default" <<'EOF2'
#!/bin/bash
case "$1" in
--current) cat "$HOME/.config/ohmydebn/current/default-ai" 2>/dev/null || echo opencode ;;
--list-installed) printf '%s\tOne\n' ${MOCK_AI_INSTALLED:-opencode} ;;
esac
EOF2
  chmod +x "$OMD/bin/ohmydebn-ai-set-default"

  # Neovim: the plugin package (two plugins, a parser, a Mason tool) and this
  # user's copy of it, with the current theme's colorscheme plugin (named
  # "pixel" by its spec, as OhMyDebn's default theme does it).
  local seed="$ROOT/usr/lib/ohmydebn-neovim-plugins" data="$H/.local/share/nvim"
  mkdir -p "$seed/config" "$seed/data/site/parser" "$seed/data/mason/packages/stylua" \
    "$data/lazy/LazyVim" "$data/lazy/blink.cmp/target/release" "$data/lazy/pixel" "$data/site/parser" "$data/mason/packages/stylua"
  echo '{ "LazyVim": { "commit": "a" }, "blink.cmp": { "commit": "b" }, "pixel": { "commit": "c" } }' >"$seed/config/lazy-lock.json"
  elf "$seed/data/site/parser/lua.so" '\076\000'
  elf "$data/site/parser/lua.so" '\076\000'
  elf "$data/lazy/blink.cmp/target/release/libblink_cmp_fuzzy.so" '\076\000'
  sha256sum "$seed/config/lazy-lock.json" | cut -d' ' -f1 >"$H/.local/state/ohmydebn-config/nvim-plugins-seeded"
  printf 'return {\n  { "bjarneo/pixel.nvim", name = "pixel" },\n  { "LazyVim/LazyVim", opts = { colorscheme = "pixel" } },\n}\n' \
    >"$H/.config/ohmydebn/current/theme/neovim.lua"

  # External commands. dpkg knows the packages a healthy machine has.
  mock_bin dpkg <<'EOF2'
#!/bin/bash
case "$*" in
"-s ohmydebn"|"-s ohmydebn-gtile"|"-s ohmydebn-themes"|"-s alacritty"|"-s bat"|"-s cinnamon-desktop-environment") exit 0 ;;
"-s ohmydebn-neovim-plugins"|"-s ufw"|"-s fwupd"|"-s fastfetch") exit 0 ;;
"-s chrony") [ -n "${MOCK_CHRONY_INSTALLED:-}" ] && exit 0 ;;
-s\ *) [[ " ${MOCK_EXTRA_PKGS:-} " == *" $2 "* ]] && exit 0 ;;
"--print-architecture") echo amd64; exit 0 ;;
--compare-versions\ *) exec /usr/bin/dpkg "$@" ;;
"--audit") [ -n "${MOCK_DPKG_AUDIT:-}" ] && echo "$MOCK_DPKG_AUDIT"; exit 0 ;;
esac
exit 1
EOF2
  mock_bin dpkg-query <<'EOF2'
#!/bin/bash
case "$*" in
*ohmydebn-neovim) echo "0.12.5-1" ;;
*" alacritty") echo "${MOCK_ALACRITTY_VERSION:-0.15.1-1}" ;;
*" code") [ -n "${MOCK_VSCODE_POLICY:-}" ] && printf installed ;;
*) echo "4.8.0" ;;
esac
EOF2
  mock_bin apt-mark <<'EOF2'
#!/bin/bash
[ "$1" = showhold ] && [ -n "${MOCK_HELD:-}" ] && echo "$MOCK_HELD"
exit 0
EOF2
  mock_bin df <<'EOF2'
#!/bin/bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/vda1 80000000 20000000 %s 25%% /\n' "${MOCK_FREE_KB:-50000000}"
EOF2
  mock_bin uname <<'EOF2'
#!/bin/bash
echo "${MOCK_KERNEL:-6.12.1-amd64}"
EOF2
  # Only asked on a machine with the Radeon 890M (add_pci); the real one
  # must never answer.
  mock_bin xrandr <<'EOF2'
#!/bin/bash
[ -n "${MOCK_XRANDR_FAIL:-}" ] && exit 1
printf 'Screen 0: minimum 320 x 200\neDP: connected primary 2880x1920+0+0\n'
[ -n "${MOCK_TEARFREE:-}" ] && printf '\tTearFree: %s \n\t\tsupported: off, on, auto\n' "$MOCK_TEARFREE"
exit 0
EOF2
  mock_bin pgrep <<'EOF2'
#!/bin/bash
exit "${MOCK_PGREP_EXIT:-0}"
EOF2
  mock_bin nvim <<'EOF2'
#!/bin/bash
[ "$1" = "--version" ] && printf 'NVIM v%s\nBuild type: Release\n' "${MOCK_NVIM_VERSION:-0.12.5}"
EOF2
  mock_bin apt-cache <<'EOF2'
#!/bin/bash
if [ "$2" = code ]; then
  printf 'code:\n  Installed: 1.0\n  Candidate: 1.0\n  Version table:\n *** 1.0 100\n%b' "${MOCK_VSCODE_POLICY:-}"
  printf '        100 /var/lib/dpkg/status\n'
  exit 0
fi
printf 'ohmydebn:\n  Installed: 4.8.0\n  Candidate: 4.8.0\n'
EOF2
  mock_bin update-alternatives <<'EOF2'
#!/bin/bash
echo "Value: ${MOCK_XSM:-/usr/bin/cinnamon-session}"
EOF2
  mock_bin systemctl <<'EOF2'
#!/bin/bash
exit "${MOCK_TIMER_EXIT:-0}"
EOF2
  mock_bin gsettings <<'EOF2'
#!/bin/bash
case "$*" in
"list-schemas") exit 0 ;;
"get org.cinnamon enabled-extensions") echo "['gTile@OhMyDebn']" ;;
"get org.cinnamon.desktop.screensaver custom-screensaver-command") echo "'${MOCK_LOCK_CMD:-}'" ;;
"get org.cinnamon.desktop.interface scaling-factor") [ -n "${MOCK_SCALING_FACTOR:-}" ] && echo "uint32 $MOCK_SCALING_FACTOR" || echo "''" ;;
"get org.cinnamon.desktop.keybindings custom-list") echo "['custom-0', 'custom-1'${MOCK_EXTRA_LIST:-}]" ;;
*custom-0/\ command) echo "'/usr/share/ohmydebn/bin/ohmydebn-browser-tiled'" ;;
*custom-1/\ command) echo "'${MOCK_CUSTOM1:-/usr/share/ohmydebn/bin/ohmydebn-update-gui}'" ;;
*) echo "''" ;;
esac
EOF2
  # The GTK typelib checks pass; the TOML checks really parse (python3's
  # own tomllib).
  mock_bin python3 <<'EOF2'
#!/bin/bash
case "$*" in *tomllib*) exec /usr/bin/python3 "$@" ;; esac
exit 0
EOF2
  mock_bin xdg-settings <<'EOF2'
#!/bin/bash
echo "${MOCK_BROWSER-firefox-esr.desktop}"
EOF2
  mock_bin chronyc <<'EOF2'
#!/bin/bash
[ -n "${MOCK_NO_CHRONY:-}" ] && exit 1
printf 'Reference ID    : 05A16FBE\nLeap status     : %s\n' "${MOCK_LEAP:-Normal}"
EOF2
  mock_bin timedatectl <<'EOF2'
#!/bin/bash
echo "${MOCK_NTP-yes}"
EOF2
  mock_bin apt <<'EOF2'
#!/bin/bash
[ "$*" = "list --upgradable" ] && [ -n "${MOCK_UPGRADABLE:-}" ] && printf '%s/trixie 9.9 all [upgradable from: 1.0]\n' $MOCK_UPGRADABLE
exit 0
EOF2
  # gdbus answers only the doctor's display-scale question, and only when
  # a test sets MOCK_UI_SCALE (as Cinnamon's Eval would reply).
  mock_bin gdbus <<'EOF2'
#!/bin/bash
if [[ "$*" == *org.Cinnamon.Eval* && -n "${MOCK_UI_SCALE:-}" ]]; then
  echo "(true, '$MOCK_UI_SCALE')"
fi
exit 0
EOF2
  for t in toilet ttfx alacritty notify-send script flock loginctl; do
    mock_bin "$t" <<'EOF2'
#!/bin/bash
exit 0
EOF2
  done
}

run_doctor() {
  # Mocks first, then the real coreutils the doctor itself needs (sed,
  # grep, readlink, date, ...) - env -i keeps the real desktop's variables
  # (DBUS, XDG_*) from leaking into the mocked machine.
  OUTPUT=$(env -i HOME="$H" PATH="$MOCK_BIN:/usr/bin:/bin" XDG_CURRENT_DESKTOP=X-Cinnamon DISPLAY=:0 \
    OHMYDEBN_DOCTOR_SYSROOT="$ROOT" "$@" /bin/bash "$SCRIPT" 2>&1)
  EXIT_CODE=$?
}

# --- healthy systemd install: everything ok ---
build_machine yes
run_doctor
assert_eq "healthy: exits 0" "0" "$EXIT_CODE"
assert_not_contains "healthy: no FAIL lines" "$OUTPUT" "FAIL -"
assert_contains "healthy: supported distro" "$OUTPUT" "ok - supported distro"
assert_contains "healthy: dependencies all installed" "$OUTPUT" "ok - every package in dependencies.sh is installed"
assert_contains "healthy: timer enabled under systemd" "$OUTPUT" "ok - update-check user timer enabled"
assert_contains "healthy: keybindings verified" "$OUTPUT" "ok - every custom keybinding runs the command keybinding-custom.txt says"
assert_contains "healthy: gTile booleans clean" "$OUTPUT" "ok - gTile checkbox settings are real booleans"
assert_contains "healthy: summary counts no failures" "$OUTPUT" " 0 failed"
assert_contains "healthy: nvim is the package's" "$OUTPUT" "ok - nvim on PATH is ohmydebn-neovim's (0.12.5)"
assert_contains "healthy: tested plugin set installed" "$OUTPUT" "ok - the tested plugin set is installed for this user"
assert_contains "healthy: every plugin present" "$OUTPUT" "ok - every plugin in the tested set is present"
assert_contains "healthy: parsers present" "$OUTPUT" "ok - every treesitter parser in the set is present"
assert_contains "healthy: Mason tools present" "$OUTPUT" "ok - every Mason tool in the set is present"
assert_contains "healthy: theme's plugin found by its spec's name" "$OUTPUT" "ok - the current theme's Neovim plugins are installed"
assert_contains "healthy: blink.cmp's matcher is this machine's" "$OUTPUT" "ok - ~/.local/share/nvim/lazy/blink.cmp/target/release/libblink_cmp_fuzzy.so is built for this machine"
assert_contains "healthy: the lua parser is this machine's" "$OUTPUT" "ok - ~/.local/share/nvim/site/parser/lua.so is built for this machine"
assert_contains "healthy: latest update completed" "$OUTPUT" "ok - the latest update completed"
assert_contains "healthy: third-party repo pinned" "$OUTPUT" "ok - third-party apt repos pinned to their own packages (1)"
assert_contains "healthy: alacritty config in 0.14+ form" "$OUTPUT" "ok - alacritty config has no keys deprecated in 0.14"
assert_contains "healthy: dpkg clean" "$OUTPUT" "ok - no half-installed packages (dpkg --audit)"
assert_contains "healthy: disk space" "$OUTPUT" "ok - at least 2 GB free on / (47 GB)"
assert_contains "healthy: home disk space" "$OUTPUT" "ok - at least 2 GB free on home directory"
assert_not_contains "healthy: no reboot needed" "$OUTPUT" "reboot needed"
assert_not_contains "healthy: nothing held" "$OUTPUT" "held packages"
assert_contains "healthy: firewall on" "$OUTPUT" "ok - firewall (ufw) enabled"
assert_contains "healthy: SPICE agent running" "$OUTPUT" "ok - VM display: spice-vdagentd running"
assert_contains "healthy: fwupd signed binary" "$OUTPUT" "ok - firmware updates: fwupd's signed EFI binary installed"
assert_not_contains "healthy: Debian machine skips the Ubuntu sources check" "$OUTPUT" "Ubuntu-based"
assert_contains "healthy: no DCONF_PROFILE" "$OUTPUT" "ok - DCONF_PROFILE not set in the session"
assert_contains "healthy: Cinnamon's lock screen named" "$OUTPUT" "lock screen: Cinnamon's"
assert_not_contains "healthy: no XScreenSaver checks" "$OUTPUT" "XScreenSaver lock screen:"
assert_contains "healthy: config files parse" "$OUTPUT" "ok - terminal config files parse"
assert_contains "healthy: module blocks in place" "$OUTPUT" "ok - vulnerable kernel modules blocked"
assert_contains "healthy: clock synchronized (chrony)" "$OUTPUT" "ok - clock synchronized"
assert_not_contains "healthy: no OhMyDebn updates waiting" "$OUTPUT" "updates available"
assert_contains "healthy: default browser installed" "$OUTPUT" "ok - default browser installed (firefox-esr.desktop)"
assert_contains "healthy: default AI installed" "$OUTPUT" "ok - default AI assistant installed (opencode)"
assert_contains "healthy: Oh My Zsh installed" "$OUTPUT" "ok - Oh My Zsh installed in /usr/share/oh-my-zsh"
assert_contains "healthy: menu launcher present" "$OUTPUT" "ok - ~/.local/share/applications/ohmydebn-menu.desktop present"
mock_cleanup

# --- system problems: each one caught and explained ---
build_machine yes
printf 'Checking for an updated ohmydebn package\nCould not refresh the OhMyDebn package repository - update stopped\n' >"$H/.local/state/ohmydebn-logs/update-1.log"
: >"$ROOT/etc/apt/sources.list.d/claude-code.list"                                 # a repo without its pin
echo "ENABLED=no" >"$ROOT/etc/ufw/ufw.conf"
rm "$ROOT/usr/lib/fwupd/efi/fwupdx64.efi.signed"
: >"$ROOT/boot/vmlinuz-6.12.9-amd64"                                               # newer kernel installed
run_doctor "MOCK_DPKG_AUDIT=The following packages are only half configured" MOCK_FREE_KB=900000 MOCK_HELD=linux-image-amd64 MOCK_PGREP_EXIT=1 DCONF_PROFILE=cosmic
assert_eq "system problems: exits 1" "1" "$EXIT_CODE"
assert_contains "system problems: stopped update names why" "$OUTPUT" "FAIL - the latest update completed (Could not refresh the OhMyDebn package repository - update stopped)"
assert_contains "system problems: unpinned repo named" "$OUTPUT" "FAIL - third-party apt repos pinned to their own packages (no pin for: claude-code)"
assert_contains "system problems: dpkg says how to fix" "$OUTPUT" "FAIL - no half-installed packages (dpkg --audit) (run: sudo dpkg --configure -a)"
assert_contains "system problems: low disk named" "$OUTPUT" "FAIL - at least 2 GB free on / (878 MB free)"
assert_contains "system problems: held package listed" "$OUTPUT" "held packages (not updated): linux-image-amd64"
assert_contains "system problems: reboot for the new kernel" "$OUTPUT" "reboot needed: kernel 6.12.9-amd64 is installed, 6.12.1-amd64 is running"

assert_contains "system problems: firewall off" "$OUTPUT" "FAIL - firewall (ufw) enabled (run: sudo ufw enable)"
assert_contains "system problems: SPICE agent not running" "$OUTPUT" "FAIL - VM display: spice-vdagentd running"
assert_contains "system problems: fwupd-signed missing" "$OUTPUT" "FAIL - firmware updates: fwupd's signed EFI binary installed (run: sudo apt install fwupd-signed)"
assert_contains "system problems: DCONF_PROFILE caught" "$OUTPUT" "FAIL - DCONF_PROFILE not set in the session (DCONF_PROFILE=cosmic)"
mock_cleanup

# --- the XScreenSaver lock screen (Appearance > Lock Screen) ---
XSS_LOCK=/usr/share/ohmydebn/bin/ohmydebn-lock
# xss_machine: XScreenSaver chosen and set up as ohmydebn-lock-screen-set
# leaves it, with the daemon running.
xss_machine() {
  build_machine yes
  mkdir -p "$H/.config/autostart"
  : >"$H/.config/autostart/ohmydebn-xscreensaver.desktop"
  printf 'mode:\t\tblank\nlock:\t\tFalse\ndpmsEnabled:\t\tTrue\ndpmsQuickOff:\t\tFalse\nfade:\t\tFalse\n' >"$H/.xscreensaver"
  mock_bin xscreensaver-command <<'EOF2'
#!/bin/bash
[ -z "${MOCK_XSS_DOWN:-}" ]
EOF2
}
xss_machine
run_doctor MOCK_LOCK_CMD=$XSS_LOCK MOCK_EXTRA_PKGS=xscreensaver XDG_SESSION_TYPE=x11
assert_contains "xscreensaver: named" "$OUTPUT" "lock screen: XScreenSaver"
assert_contains "xscreensaver: installed" "$OUTPUT" "ok - XScreenSaver lock screen: xscreensaver installed"
assert_contains "xscreensaver: starts at login" "$OUTPUT" "ok - XScreenSaver lock screen: starts at login"
assert_contains "xscreensaver: its settings" "$OUTPUT" "ok - XScreenSaver lock screen: ~/.xscreensaver leaves locking and power saving to Cinnamon"
assert_contains "xscreensaver: running" "$OUTPUT" "ok - XScreenSaver lock screen: xscreensaver running"
assert_contains "xscreensaver: no fade" "$OUTPUT" "ok - XScreenSaver lock screen: locks without fading out first"
assert_not_contains "xscreensaver: no failures of its own" "$OUTPUT" "FAIL - XScreenSaver"
mock_cleanup

xss_machine
rm "$H/.config/autostart/ohmydebn-xscreensaver.desktop"
printf 'lock:\t\tTrue\n' >"$H/.xscreensaver"
run_doctor MOCK_LOCK_CMD=$XSS_LOCK MOCK_XSS_DOWN=1 XDG_SESSION_TYPE=x11
assert_contains "xscreensaver problems: not installed" "$OUTPUT" "FAIL - XScreenSaver lock screen: xscreensaver installed"
assert_contains "xscreensaver problems: no autostart" "$OUTPUT" "FAIL - XScreenSaver lock screen: starts at login"
assert_contains "xscreensaver problems: settings, and how to fix them" "$OUTPUT" "FAIL - XScreenSaver lock screen: ~/.xscreensaver leaves locking and power saving to Cinnamon (choose Cinnamon, then XScreenSaver again, in Appearance > Lock Screen)"
assert_contains "xscreensaver problems: not running" "$OUTPUT" "FAIL - XScreenSaver lock screen: xscreensaver running (the next lock starts it"
assert_contains "xscreensaver problems: fades (no fade line means XScreenSaver's default)" "$OUTPUT" "FAIL - XScreenSaver lock screen: locks without fading out first (turn off Fade to Black in xscreensaver-settings"
mock_cleanup

# DPMS off, as ohmydebn-lock-screen-set first set it: XScreenSaver then
# turns the server's DPMS off while locked, and Cinnamon can't turn the
# screen off.
xss_machine
sed -i 's/^dpmsEnabled:.*/dpmsEnabled:\t\tFalse/' "$H/.xscreensaver"
run_doctor MOCK_LOCK_CMD=$XSS_LOCK MOCK_EXTRA_PKGS=xscreensaver XDG_SESSION_TYPE=x11
assert_contains "xscreensaver, DPMS off: fails" "$OUTPUT" "FAIL - XScreenSaver lock screen: ~/.xscreensaver leaves locking and power saving to Cinnamon"
mock_cleanup

xss_machine
sed -i 's/^dpmsQuickOff:.*/dpmsQuickOff:\t\tTrue/' "$H/.xscreensaver"
run_doctor MOCK_LOCK_CMD=$XSS_LOCK MOCK_EXTRA_PKGS=xscreensaver XDG_SESSION_TYPE=x11
assert_contains "xscreensaver, quick off: fails" "$OUTPUT" "FAIL - XScreenSaver lock screen: ~/.xscreensaver leaves locking and power saving to Cinnamon"
mock_cleanup

xss_machine
run_doctor MOCK_LOCK_CMD=$XSS_LOCK MOCK_EXTRA_PKGS=xscreensaver XDG_SESSION_TYPE=wayland
assert_contains "xscreensaver on Wayland: fails, says what to do" "$OUTPUT" "FAIL - XScreenSaver lock screen: an X11 session (XScreenSaver can't lock Wayland - choose Cinnamon in Appearance > Lock Screen)"
mock_cleanup

build_machine yes
run_doctor "MOCK_LOCK_CMD=light-locker-command -l"
assert_contains "custom lock command: named, not checked" "$OUTPUT" "lock screen: a custom command set in Cinnamon's screensaver settings"
mock_cleanup

# --- Raspberry Pi OS: another board family's image isn't a pending reboot ---
build_machine yes
mock_bin uname <<'EOF2'
#!/bin/bash
echo "6.18.50+rpt-rpi-2712"
EOF2
rm "$ROOT"/boot/vmlinuz-*
: >"$ROOT/boot/vmlinuz-6.18.50+rpt-rpi-v8"; : >"$ROOT/boot/vmlinuz-6.18.50+rpt-rpi-2712"
run_doctor
assert_not_contains "Pi: other board families' kernels don't ask for a reboot" "$OUTPUT" "reboot needed"
mock_cleanup

# --- the Radeon 890M (Framework Laptop 13 Pro AMD): TearFree on kernel 7,
# and dcdebugmask on every kernel ---
# add_pci <vendor> <device>: a PCI device in the mocked sysfs.
add_pci() {
  local dir="$ROOT/sys/bus/pci/devices/0000:c1:00.$((++PCI_COUNT))"
  mkdir -p "$dir"
  echo "$1" >"$dir/vendor"
  echo "$2" >"$dir/device"
}
# dcdebugmask <value>: the amdgpu driver loaded with that value.
dcdebugmask() {
  mkdir -p "$ROOT/sys/module/amdgpu/parameters"
  echo "$1" >"$ROOT/sys/module/amdgpu/parameters/dcdebugmask"
}
PCI_COUNT=0
build_machine yes
dcdebugmask 0
run_doctor MOCK_KERNEL=7.0.0-38-generic
assert_not_contains "890M: no Radeon 890M, no TearFree check" "$OUTPUT" "TearFree"
assert_not_contains "890M: no Radeon 890M, no dcdebugmask check" "$OUTPUT" "dcdebugmask"
add_pci 0x1022 0x14e8
add_pci 0x1002 0x150e
run_doctor MOCK_KERNEL=7.0.0-38-generic
assert_contains "890M: TearFree off on kernel 7 is caught, with the docs" "$OUTPUT" \
  "FAIL - Radeon 890M on kernel 7: TearFree on (the screen may briefly flash corrupted blocks - see https://ohmydebn.org/hardware-notes/#framework-laptop-13-pro-amd-ryzen-ai-300-series)"
assert_contains "890M: the driver's default dcdebugmask (0) is caught, with the docs" "$OUTPUT" \
  "FAIL - Radeon 890M: display power saving off (amdgpu.dcdebugmask) (the laptop may freeze - see https://ohmydebn.org/hardware-notes/#framework-laptop-13-pro-amd-ryzen-ai-300-series)"
assert_eq "890M: either one fails the run" "1" "$EXIT_CODE"
run_doctor MOCK_KERNEL=7.0.0-38-generic MOCK_TEARFREE=auto
assert_contains "890M: the driver's default TearFree (auto) isn't on" "$OUTPUT" "FAIL - Radeon 890M on kernel 7: TearFree on"
dcdebugmask 3088
run_doctor MOCK_KERNEL=7.2.1-generic MOCK_TEARFREE=on
assert_contains "890M: TearFree on is ok" "$OUTPUT" "ok - Radeon 890M on kernel 7: TearFree on"
assert_contains "890M: dcdebugmask 0xC10 (as the driver prints it) is ok" "$OUTPUT" "ok - Radeon 890M: display power saving off (amdgpu.dcdebugmask)"
assert_eq "890M: both set passes the run" "0" "$EXIT_CODE"
dcdebugmask 0xE10
run_doctor MOCK_KERNEL=7.2.1-generic MOCK_TEARFREE=on
assert_contains "890M: dcdebugmask with extra bits is ok" "$OUTPUT" "ok - Radeon 890M: display power saving off (amdgpu.dcdebugmask)"
dcdebugmask 1040
run_doctor MOCK_KERNEL=7.2.1-generic MOCK_TEARFREE=on
assert_contains "890M: dcdebugmask without Idle Power States (0x410) is caught" "$OUTPUT" "FAIL - Radeon 890M: display power saving off (amdgpu.dcdebugmask)"
dcdebugmask '$(touch pwned)'
run_doctor MOCK_KERNEL=7.2.1-generic MOCK_TEARFREE=on
assert_contains "890M: a dcdebugmask that isn't a number is a skip" "$OUTPUT" "skip - Radeon 890M: display power saving off (amdgpu.dcdebugmask) (the amdgpu driver didn't report it)"
rm -r "$ROOT/sys/module/amdgpu"
run_doctor MOCK_KERNEL=7.0.0-38-generic MOCK_XRANDR_FAIL=1
assert_contains "890M: no display to ask is a TearFree skip" "$OUTPUT" "skip - Radeon 890M on kernel 7: TearFree on (xrandr couldn't read the display)"
assert_contains "890M: amdgpu not loaded is a dcdebugmask skip" "$OUTPUT" "skip - Radeon 890M: display power saving off (amdgpu.dcdebugmask) (the amdgpu driver didn't report it)"
dcdebugmask 0
run_doctor MOCK_KERNEL=6.17.0-20-generic
assert_not_contains "890M: kernel 6.17 has no TearFree check" "$OUTPUT" "TearFree"
assert_contains "890M: kernel 6.17 still has the dcdebugmask check" "$OUTPUT" "FAIL - Radeon 890M: display power saving off (amdgpu.dcdebugmask)"
mock_cleanup

# --- a chosen default AI is still checked: a known name is ok, anything
# else fails ---
build_machine yes
run_doctor
assert_contains "chosen default AI: valid" "$OUTPUT" "ok - default AI is valid (opencode)"
echo nonsense >"$H/.config/ohmydebn/current/default-ai"
run_doctor
assert_contains "chosen default AI: an unknown name fails" "$OUTPUT" "FAIL - default AI is valid"
mock_cleanup

# --- no default AI chosen yet: no validity line (it used to claim the
# fallback was OpenCode, which holds only when OpenCode is installed), and
# no failure; the Defaults section says none is chosen ---
build_machine yes
rm "$H/.config/ohmydebn/current/default-ai"
run_doctor
assert_not_contains "no default AI: no claim that it falls back to OpenCode" "$OUTPUT" "unset - opencode"
assert_not_contains "no default AI: no validity line" "$OUTPUT" "default AI is valid"
assert_not_contains "no default AI: not a failure" "$OUTPUT" "FAIL - default AI"
mock_cleanup

# --- a colors.toml with a repeated key (as ohmydebn-theme-set-colors wrote for
# Aether themes before 4.9.0): not a failure - every reader of colors.toml
# goes line by line; only strict TOML refuses it ---
build_machine yes
printf 'accent = "#6473dc"\nselection_foreground = "#0b020f"\nselection_foreground = "#f9e9c5"\n' >"$H/.config/ohmydebn/current/theme/colors.toml"
run_doctor
assert_contains "Aether repeated key: config files still ok" "$OUTPUT" "ok - terminal config files parse"
assert_not_contains "Aether repeated key: no FAIL lines" "$OUTPUT" "FAIL -"
mock_cleanup

# --- fastfetch's config link dangling: caught, with the command that fixes it ---
build_machine yes
rm "$H/.config/ohmydebn/current/theme/config.jsonc"
run_doctor
assert_contains "fastfetch link dangling: says how to fix" "$OUTPUT" "FAIL - ~/.config/fastfetch/config.jsonc resolves to a file (run: /usr/share/ohmydebn/bin/ohmydebn-theme-set-fastfetch)"
mock_cleanup

# --- optional apps: only checked when installed, and their gaps named ---
build_machine yes
run_doctor
assert_contains "healthy: fastfetch config resolves" "$OUTPUT" "ok - ~/.config/fastfetch/config.jsonc resolves to a file"
assert_not_contains "no optional apps: no section for them" "$OUTPUT" "== Optional apps =="
run_doctor "MOCK_EXTRA_PKGS=uxplay gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-x podman uidmap passt"
assert_contains "UxPlay complete: ok" "$OUTPUT" "ok - UxPlay has the GStreamer plugins it needs"
assert_contains "Podman complete: ok" "$OUTPUT" "ok - Podman has what rootless containers need"
assert_not_contains "no containers.conf: no IPv6 note" "$OUTPUT" "IPv6 is off"
run_doctor "MOCK_EXTRA_PKGS=uxplay gstreamer1.0-plugins-base podman uidmap"
assert_contains "UxPlay without plugins: names them" "$OUTPUT" "FAIL - UxPlay has the GStreamer plugins it needs (missing: gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-x - run: ohmydebn-uxplay-install)"
assert_contains "Podman without passt: names it" "$OUTPUT" "FAIL - Podman has what rootless containers need (missing: passt - run: ohmydebn-podman-install)"
mkdir -p "$H/.config/containers"
printf '\n[network]\npasta_options = ["-4"]\n' >"$H/.config/containers/containers.conf"
run_doctor "MOCK_EXTRA_PKGS=podman uidmap passt"
assert_contains "old SO-CRATES IPv6 line: a note" "$OUTPUT" "IPv6 is off in all your Podman containers"
assert_not_contains "old SO-CRATES IPv6 line: not a failure" "$OUTPUT" "FAIL - Podman"
# A config written for alacritty 0.13 (Linux Mint 22), now that alacritty
# is newer (Mint 27): it parses, but every window warns about its keys.
printf 'import = ["~/.config/ohmydebn/current/theme/alacritty.toml"]\n\n[shell]\nprogram = "/usr/bin/zsh"\n' >"$H/.config/alacritty/alacritty.toml"
run_doctor MOCK_ALACRITTY_VERSION=0.16.1-1
assert_contains "pre-0.14 alacritty config on 0.16: still parses" "$OUTPUT" "ok - terminal config files parse"
assert_contains "pre-0.14 alacritty config on 0.16: caught" "$OUTPUT" "FAIL - alacritty config has no keys deprecated in 0.14 (run: ohmydebn-update)"
run_doctor MOCK_ALACRITTY_VERSION=0.13.2-1
assert_not_contains "pre-0.14 alacritty config on 0.13: the right form there" "$OUTPUT" "keys deprecated in 0.14"
printf '[general]\nimport = ["a.toml"]\n\n[shell]\nprogram = "/usr/bin/zsh"\n' >"$H/.config/alacritty/alacritty.toml"
run_doctor MOCK_ALACRITTY_VERSION=0.16.1-1
assert_contains "only [shell] left over: caught" "$OUTPUT" "FAIL - alacritty config has no keys deprecated in 0.14"
mock_cleanup

# --- defaults, config, shell and security problems: each caught and explained ---
build_machine yes
printf '[general\nbroken = ' >"$H/.config/alacritty/alacritty.toml"                 # unparseable
rm "$ROOT/usr/share/oh-my-zsh/oh-my-zsh.sh" "$H/.local/share/applications/ohmydebn-menu.desktop"
rm "$ROOT/etc/modprobe.d/disable-esp4-esp6-rxrpc.conf"
run_doctor MOCK_BROWSER=gone.desktop MOCK_AI_INSTALLED=codex MOCK_LEAP="Not synchronised" "MOCK_UPGRADABLE=ohmydebn ohmydebn-neovim"
assert_eq "defaults etc: exits 1" "1" "$EXIT_CODE"
assert_contains "defaults etc: broken TOML named" "$OUTPUT" "FAIL - terminal config files parse (broken: ~/.config/alacritty/alacritty.toml)"
assert_contains "defaults etc: Super+B does nothing" "$OUTPUT" "FAIL - Super+B opens a browser (the default (gone.desktop) isn't installed and there's no x-www-browser"
assert_contains "defaults etc: uninstalled default AI is a note, not a failure" "$OUTPUT" "default AI assistant (opencode) isn't installed - Super+A offers to install it"
assert_not_contains "defaults etc: no FAIL for the AI default" "$OUTPUT" "FAIL - default AI assistant"
SAVED_OUTPUT=$OUTPUT SAVED_EXIT_CODE=$EXIT_CODE
rm -f "$H/.config/ohmydebn/current/default-ai"
run_doctor MOCK_AI_INSTALLED=codex
assert_contains "defaults etc: none chosen, OpenCode not installed: every one is offered" "$OUTPUT" "no AI assistant chosen yet - Super+A and the panel's AI button offer every one"
assert_not_contains "defaults etc: none chosen: not called OpenCode's install" "$OUTPUT" "default AI assistant (opencode) isn't installed"
OUTPUT=$SAVED_OUTPUT EXIT_CODE=$SAVED_EXIT_CODE
assert_contains "defaults etc: missing Oh My Zsh caught" "$OUTPUT" "FAIL - Oh My Zsh installed in /usr/share/oh-my-zsh"
assert_contains "defaults etc: missing menu launcher caught" "$OUTPUT" "FAIL - ~/.local/share/applications/ohmydebn-menu.desktop present"
assert_contains "defaults etc: missing module block named" "$OUTPUT" "FAIL - vulnerable kernel modules blocked (missing /etc/modprobe.d/disable-esp4-esp6-rxrpc.conf"
assert_contains "defaults etc: unsynced clock caught" "$OUTPUT" "FAIL - clock synchronized (chronyc tracking: Not synchronised)"
assert_contains "defaults etc: waiting OhMyDebn updates listed" "$OUTPUT" "OhMyDebn updates available: ohmydebn ohmydebn-neovim - run: ohmydebn-update"
mock_cleanup

# --- a module block the user turned off, by emptying its file (for an IPsec VPN) ---
build_machine yes
: >"$ROOT/etc/modprobe.d/disable-esp4-esp6-rxrpc.conf"
echo 'esp4 100 0 - Live 0x0' >>"$ROOT/proc/modules"
run_doctor
assert_contains "block turned off: noted" "$OUTPUT" "skip - kernel module blocks (turned off in /etc/modprobe.d/disable-esp4-esp6-rxrpc.conf)"
assert_not_contains "block turned off: its module may be loaded" "$OUTPUT" "FAIL - vulnerable kernel modules blocked"
assert_contains "block turned off: the other is still checked" "$OUTPUT" "ok - vulnerable kernel modules blocked"
echo 'algif_aead 100 0 - Live 0x0' >>"$ROOT/proc/modules"
run_doctor
assert_contains "block turned off: the other's module still fails" "$OUTPUT" "(still loaded: algif_aead - reboot to unload)"
mock_cleanup

# --- a .zshrc still on the downloaded ~/.oh-my-zsh (one the update didn't move) ---
build_machine yes
sed -i 's#^export ZSH=.*#export ZSH="$HOME/.oh-my-zsh"#' "$H/.zshrc"
run_doctor
assert_contains "own ~/.oh-my-zsh, missing: that copy is what's checked" "$OUTPUT" "FAIL - ~/.oh-my-zsh installed (~/.zshrc uses it)"
mkdir -p "$H/.oh-my-zsh"
: >"$H/.oh-my-zsh/oh-my-zsh.sh"
run_doctor
assert_contains "own ~/.oh-my-zsh, present: ok" "$OUTPUT" "ok - ~/.oh-my-zsh installed (~/.zshrc uses it)"
mock_cleanup

# --- a default browser that's gone, with x-www-browser to fall back on; a
# loaded blocked module; timedatectl when chrony can't answer ---
build_machine yes
mkdir -p "$ROOT/usr/bin"; : >"$ROOT/usr/bin/x-www-browser"
echo "esp4 5000 0 - Live 0x0" >>"$ROOT/proc/modules"
run_doctor MOCK_BROWSER=gone.desktop MOCK_NO_CHRONY=1 MOCK_NTP=no
assert_contains "fallback browser: Super+B still works" "$OUTPUT" "ok - Super+B opens a browser (x-www-browser)"
assert_contains "fallback browser: says the default is gone" "$OUTPUT" "default browser gone.desktop not found - choose one in Setup > Defaults > Browser"
assert_contains "loaded module: needs a reboot" "$OUTPUT" "FAIL - vulnerable kernel modules blocked (still loaded: esp4 - reboot to unload)"
assert_contains "no chrony: timedatectl's answer used" "$OUTPUT" "FAIL - clock synchronized (timedatectl says it isn't)"
run_doctor MOCK_BROWSER=gone.desktop MOCK_NO_CHRONY=1 MOCK_NTP=""
assert_contains "no chrony, no timedatectl answer: skipped" "$OUTPUT" "skip - clock synchronized (neither chronyc nor timedatectl could tell)"
# chrony installed but never started (Kali leaves new services off): say how
# to turn it on, for systemd and for sysvinit.
run_doctor MOCK_NO_CHRONY=1 MOCK_NTP=no MOCK_CHRONY_INSTALLED=1 MOCK_PGREP_EXIT=1
assert_contains "chrony not running: says how to start it" "$OUTPUT" "FAIL - clock synchronized (chrony isn't running - run: sudo systemctl enable --now chrony)"
run_doctor MOCK_NTP=yes MOCK_NO_CHRONY=1 MOCK_CHRONY_INSTALLED=1 MOCK_PGREP_EXIT=1
assert_contains "chrony not running but synced by something else: ok" "$OUTPUT" "ok - clock synchronized"
mock_cleanup

# --- an update that never finished, and one that's still running ---
build_machine yes
printf 'Checking for an updated ohmydebn package\nInstalling packages\n' >"$H/.local/state/ohmydebn-logs/update-1.log"
run_doctor
assert_contains "unfinished update: reported" "$OUTPUT" "FAIL - the latest update completed (it didn't finish"
sleep 60 &
mkdir -p "$MOCK_DIR/run"; echo "$!" >"$MOCK_DIR/run/ohmydebn-update-$(id -u).lock"
run_doctor XDG_RUNTIME_DIR="$MOCK_DIR/run"
assert_contains "running update: skipped, not failed" "$OUTPUT" "skip - the latest update completed (an update is running now)"
# Without a runtime dir, ohmydebn-update keeps its lock in ~/.cache.
rm -f "$MOCK_DIR/run/ohmydebn-update-$(id -u).lock"
mkdir -p "$H/.cache"; echo "$!" >"$H/.cache/ohmydebn-update-$(id -u).lock"
run_doctor
assert_contains "running update, no runtime dir: found in ~/.cache" "$OUTPUT" "skip - the latest update completed (an update is running now)"
kill %1 2>/dev/null
mock_cleanup

# --- an Ubuntu-based distro with Debian's sources mixed in ---
build_machine yes
printf 'PRETTY_NAME="Zorin OS 18"\nID=zorin\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' >"$ROOT/etc/os-release"
echo "URIs: https://deb.debian.org/debian" >"$ROOT/etc/apt/sources.list.d/debian.sources"
run_doctor
assert_contains "Ubuntu-based with Debian sources: caught" "$OUTPUT" "FAIL - Ubuntu-based: no Debian apt sources mixed in (deb.debian.org found in /etc/apt)"
rm "$ROOT/etc/apt/sources.list.d/debian.sources"
run_doctor
assert_contains "Ubuntu-based with its own sources: ok" "$OUTPUT" "ok - Ubuntu-based: no Debian apt sources mixed in"
assert_contains "Zorin OS 18: a supported distro" "$OUTPUT" "ok - supported distro"
printf 'PRETTY_NAME="Zorin OS 17.3"\nID=zorin\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=jammy\nUBUNTU_CODENAME=jammy\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Zorin OS 17: not supported" "$OUTPUT" "FAIL - supported distro (install.sh would warn: unsupported)"
printf 'PRETTY_NAME="Zorin OS"\nID=zorin\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=resolute\nUBUNTU_CODENAME=resolute\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Zorin OS on resolute: not supported" "$OUTPUT" "FAIL - supported distro (install.sh would warn: unsupported)"
printf 'PRETTY_NAME="Pop!_OS 26.04 LTS"\nID=pop\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=resolute\nUBUNTU_CODENAME=resolute\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Pop!_OS 26.04 (Ubuntu 26.04 resolute): a supported distro" "$OUTPUT" "ok - supported distro"
printf 'PRETTY_NAME="Pop!_OS 24.04 LTS"\nID=pop\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Pop!_OS 24.04: a supported distro" "$OUTPUT" "ok - supported distro"
printf 'PRETTY_NAME="Parrot Security 7.4 (echo)"\nID=parrot\nID_LIKE=debian\nVERSION_CODENAME=echo\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Parrot 7: a supported distro" "$OUTPUT" "ok - supported distro"
printf 'PRETTY_NAME="Parrot Security 6.4"\nID=parrot\nID_LIKE=debian\nVERSION_CODENAME=lory\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Parrot 6: not supported" "$OUTPUT" "FAIL - supported distro (install.sh would warn: unsupported)"
printf 'PRETTY_NAME="Linux Mint 27"\nID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=adrien\nUBUNTU_CODENAME=resolute\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Linux Mint 27 (Ubuntu 26.04 resolute): a supported distro" "$OUTPUT" "ok - supported distro"
printf 'PRETTY_NAME="Linux Mint 21.3"\nID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=virginia\nUBUNTU_CODENAME=jammy\n' >"$ROOT/etc/os-release"
run_doctor
assert_contains "Linux Mint 21: not supported" "$OUTPUT" "FAIL - supported distro (install.sh would warn: unsupported)"
mock_cleanup

# --- Neovim, broken in each of the ways the doctor checks ---
build_machine yes
N="$H/.local/share/nvim"
echo stale >"$H/.local/state/ohmydebn-config/nvim-plugins-seeded"                 # refresh never finished
rm -r "$N/lazy/LazyVim"                                                            # a plugin missing
rm "$N/site/parser/lua.so"                                                         # a parser missing
rm -r "$N/mason/packages/stylua"                                                   # a Mason tool missing
printf 'return { { "bjarneo/hackerman.nvim", dependencies = { "bjarneo/aether.nvim" } } }\n' >"$H/.config/ohmydebn/current/theme/neovim.lua"
elf "$N/lazy/blink.cmp/target/release/libblink_cmp_fuzzy.so" '\267\000'         # arm64 build on amd64
run_doctor MOCK_NVIM_VERSION=0.10.4                                                # the distro's nvim shadows it
assert_eq "broken neovim: exits 1" "1" "$EXIT_CODE"
assert_contains "broken neovim: shadowing nvim named" "$OUTPUT" "FAIL - nvim on PATH is ohmydebn-neovim's (nvim reports 0.10.4, package is 0.12.5-1"
assert_contains "broken neovim: unfinished refresh says how to fix" "$OUTPUT" "FAIL - the tested plugin set is installed for this user (run: ohmydebn-update)"
assert_contains "broken neovim: missing plugin named" "$OUTPUT" "FAIL - every plugin in the tested set is present (missing: LazyVim)"
assert_contains "broken neovim: missing parser named" "$OUTPUT" "FAIL - every treesitter parser in the set is present (missing: lua)"
assert_contains "broken neovim: missing Mason tool named" "$OUTPUT" "FAIL - every Mason tool in the set is present (missing: stylua)"
assert_contains "broken neovim: theme plugin and its dependency named" "$OUTPUT" "FAIL - the current theme's Neovim plugins are installed (missing: bjarneo/aether.nvim bjarneo/hackerman.nvim)"
assert_contains "broken neovim: wrong-architecture matcher caught" "$OUTPUT" "FAIL - ~/.local/share/nvim/lazy/blink.cmp/target/release/libblink_cmp_fuzzy.so is built for this machine (wrong architecture)"
assert_contains "broken neovim: missing parser file caught" "$OUTPUT" "FAIL - ~/.local/share/nvim/site/parser/lua.so is built for this machine (missing)"
mock_cleanup

# --- no plugin package (a non-standard install): Neovim checks skipped ---
build_machine yes
sed -i 's/^"-s ohmydebn-neovim-plugins"|//' "$MOCK_BIN/dpkg"
run_doctor
assert_contains "no plugin package: Neovim checks skipped" "$OUTPUT" "skip - Neovim checks (ohmydebn-neovim-plugins not installed)"
assert_eq "no plugin package: still exits 0" "0" "$EXIT_CODE"
mock_cleanup

# --- the same machine, broken in several specific ways ---
build_machine yes
rm "$H/.agents/skills/ohmydebn"                                                    # one skill link gone
printf '{"useMonitorCenter": {"type": "checkbox", "default": "false", "value": "false"}}\n' >"$H/.config/cinnamon/spices/gTile@OhMyDebn/gTile@OhMyDebn.json"
rm "$H/.config/ohmydebn/backgrounds/wall.jpg"                                      # dangling background link
echo "3.9.0" >"$OMD/VERSION"                                                       # package/tree version mismatch
sed -i 's/  bat # comment/  bat # comment\n  gir1.2-wnck-3.0/' "$OMD/install/packaging/dependencies.sh"  # a dependency dpkg doesn't know
run_doctor MOCK_CUSTOM1=/usr/bin/something-else
assert_eq "broken: exits 1" "1" "$EXIT_CODE"
assert_contains "broken: missing skill link named" "$OUTPUT" "FAIL - skill link ~/.agents/skills/ohmydebn"
assert_contains "broken: other skill links still ok" "$OUTPUT" "ok - skill link ~/.claude/skills/ohmydebn"
assert_contains "broken: string booleans in gTile settings caught" "$OUTPUT" "FAIL - gTile checkbox settings are real booleans"
assert_contains "broken: dangling background caught" "$OUTPUT" "FAIL - current background symlink resolves to a file"
assert_contains "broken: version mismatch caught with both values" "$OUTPUT" "FAIL - package version matches VERSION file (dpkg 4.8.0 vs file 3.9.0)"
assert_contains "broken: missing dependency named" "$OUTPUT" "missing: gir1.2-wnck-3.0"
assert_contains "broken: wrong keybinding command named" "$OUTPUT" "differs: custom-1"
assert_contains "broken: what the keybinding runs instead is shown" "$OUTPUT" "custom-1 runs: /usr/bin/something-else"
assert_contains "broken: and what it should run" "$OUTPUT" "expected: /usr/share/ohmydebn/bin/ohmydebn-update-gui"
assert_contains "broken: summary lists failures" "$OUTPUT" "  failed:"
mock_cleanup

# --- the user's own keybindings.txt: a retargeted stock slot is not a failure ---
build_machine yes
echo 'keybinding "Update" "/usr/bin/something-else" "['"'"'<Super>U'"'"']"' >"$H/.config/ohmydebn/keybindings.txt"
printf 'custom 1\nuser 1000\n' >"$H/.local/state/ohmydebn-config/keybindings-user-touched"
sha256sum <"$H/.config/ohmydebn/keybindings.txt" | cut -d' ' -f1 >"$H/.local/state/ohmydebn-config/keybindings-user-sha256"
run_doctor MOCK_CUSTOM1=/usr/bin/something-else "MOCK_EXTRA_LIST=, 'custom-1000'"
assert_eq "user keybindings: exits 0" "0" "$EXIT_CODE"
assert_contains "user keybindings: retargeted stock slot exempted" "$OUTPUT" "ok - every custom keybinding runs the command keybinding-custom.txt says"
assert_contains "user keybindings: file parses" "$OUTPUT" "ok - keybindings.txt parses"
assert_contains "user keybindings: applied" "$OUTPUT" "ok - keybindings.txt applied"
assert_contains "user keybindings: user slot listed" "$OUTPUT" "ok - user keybinding slots in custom-list (1)"
echo '# edited since' >>"$H/.config/ohmydebn/keybindings.txt"
run_doctor MOCK_CUSTOM1=/usr/bin/something-else
assert_eq "user keybindings edited: exits 1" "1" "$EXIT_CODE"
assert_contains "user keybindings edited: says how to fix" "$OUTPUT" "FAIL - keybindings.txt applied (edited but not applied - run ohmydebn-keybindings-apply)"
assert_contains "user keybindings edited: missing user slot named" "$OUTPUT" "FAIL - user keybinding slots in custom-list (missing: custom-1000)"
mock_cleanup

# --- healthy non-systemd (Devuan-style) install with SLiM ---
build_machine no
echo "/usr/bin/slim" >"$ROOT/etc/X11/default-display-manager"
run_doctor
assert_eq "no systemd: exits 0" "0" "$EXIT_CODE"
assert_contains "no systemd: timer check skipped, not failed" "$OUTPUT" "skip - update-check user timer"
assert_contains "no systemd: loginctl checked instead" "$OUTPUT" "ok - elogind's loginctl present for the power menu"
assert_contains "no systemd: SLiM session alternative checked" "$OUTPUT" "ok - SLiM: x-session-manager alternative is cinnamon-session"
assert_not_contains "no systemd: no FAIL lines" "$OUTPUT" "FAIL -"
run_doctor MOCK_NO_CHRONY=1 MOCK_NTP=no MOCK_CHRONY_INSTALLED=1 MOCK_PGREP_EXIT=1
assert_contains "no systemd, chrony not running: sysvinit's way to start it" "$OUTPUT" "FAIL - clock synchronized (chrony isn't running - run: sudo update-rc.d chrony enable && sudo service chrony start)"
mock_cleanup

# --- SLiM with the alternative still on XFCE: the default-session bug shape ---
build_machine no
echo "/usr/bin/slim" >"$ROOT/etc/X11/default-display-manager"
run_doctor MOCK_XSM=/usr/bin/startxfce4
assert_eq "SLiM on XFCE: exits 1" "1" "$EXIT_CODE"
assert_contains "SLiM on XFCE: names the wrong alternative" "$OUTPUT" "FAIL - SLiM: x-session-manager alternative is cinnamon-session (is: /usr/bin/startxfce4)"
mock_cleanup

# --- LightDM automatic login: the session it starts ---
build_machine yes
run_doctor
assert_not_contains "LightDM, no automatic login: no autologin line" "$OUTPUT" "automatic login"
printf '[Seat:*]\nautologin-user=%s\nautologin-session=plasma\n' "$(id -un)" >"$ROOT/etc/lightdm/lightdm.conf.d/50-autologin.conf"
run_doctor
assert_contains "LightDM, autologin into Plasma: noted with the file" "$OUTPUT" \
  "skip - LightDM: automatic login starts Cinnamon (it starts plasma, set in /etc/lightdm/lightdm.conf.d/50-autologin.conf)"
printf '[Seat:*]\nautologin-session=cinnamon\n' >"$ROOT/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
run_doctor
assert_contains "LightDM, OhMyDebn's drop-in: ok" "$OUTPUT" "ok - LightDM: automatic login starts Cinnamon (cinnamon)"
printf '[Seat:*]\nautologin-user=someone-else\nautologin-session=plasma\n' >"$ROOT/etc/lightdm/lightdm.conf.d/50-autologin.conf"
rm "$ROOT/etc/lightdm/lightdm.conf.d/99-ohmydebn-autologin-session.conf"
run_doctor
assert_not_contains "LightDM, autologin for someone else: no autologin line" "$OUTPUT" "automatic login"
mock_cleanup

# --- GDM (Ubuntu): the user's AccountsService session is what GDM starts ---
gdm_machine() {
  build_machine yes
  echo "/usr/sbin/gdm3" >"$ROOT/etc/X11/default-display-manager"
  mock_bin busctl <<'EOF2'
#!/bin/bash
case "$*" in
*FindUserById*)
  [[ -n "${MOCK_NO_ACCOUNTS:-}" ]] && exit 1
  echo 'o "/org/freedesktop/Accounts/User1000"' ;;
*get-property*) echo "s \"${MOCK_GDM_SESSION:-}\"" ;;
esac
EOF2
}
gdm_machine
run_doctor MOCK_GDM_SESSION=cinnamon
assert_contains "GDM, Cinnamon remembered: ok" "$OUTPUT" "ok - GDM: your login session is Cinnamon (cinnamon)"
assert_not_contains "GDM, Cinnamon remembered: no FAIL lines" "$OUTPUT" "FAIL -"
run_doctor
assert_eq "GDM, nothing remembered: exits 1" "1" "$EXIT_CODE"
assert_contains "GDM, nothing remembered: says what happens and how to fix" "$OUTPUT" "FAIL - GDM: your login session is Cinnamon (none chosen, so GDM starts its default desktop"
run_doctor MOCK_GDM_SESSION=ubuntu
assert_contains "GDM, GNOME chosen: the user's choice, skipped" "$OUTPUT" "skip - GDM: your login session is Cinnamon (you chose ubuntu"
run_doctor MOCK_NO_ACCOUNTS=1
assert_contains "GDM, no AccountsService: skipped" "$OUTPUT" "skip - GDM: your login session is Cinnamon (AccountsService couldn't be asked)"
mock_cleanup

# --- no session bus (run over ssh): gsettings-backed checks skip rather than fail ---
build_machine yes
mock_bin gsettings <<'EOF2'
#!/bin/bash
exit 1
EOF2
run_doctor
assert_contains "no bus: extension check skipped" "$OUTPUT" "skip - gTile@OhMyDebn enabled in Cinnamon (no session bus"
assert_contains "no bus: keybinding check skipped" "$OUTPUT" "skip - custom keybindings match keybinding-custom.txt"
assert_eq "no bus: still exits 0 when nothing else is wrong" "0" "$EXIT_CODE"
mock_cleanup


# --- the menu's window wrapper: a titled terminal running the pause script, which runs the doctor then waits ---
mock_init
mock_bin ohmydebn-terminal <<'EOF2'
#!/bin/bash
mock_log "ohmydebn-terminal $*"
EOF2
mock_bin ohmydebn-doctor <<'EOF2'
#!/bin/bash
mock_log "ohmydebn-doctor"
exit 1
EOF2
mock_bin ohmydebn-headline <<'EOF2'
#!/bin/bash
mock_log "ohmydebn-headline $*"
EOF2
for s_ in ohmydebn-doctor-gui ohmydebn-doctor-pause; do
  sed "s#/usr/share/ohmydebn/bin#$MOCK_BIN#g" "$REPO_ROOT/bin/$s_" >"$MOCK_BIN/$s_"; chmod +x "$MOCK_BIN/$s_"
done
PATH="$(mock_path)" bash "$MOCK_BIN/ohmydebn-doctor-gui" >/dev/null 2>&1
assert_contains "doctor-gui: opens a terminal titled for the tile rule" "$(cat "$MOCK_CALLS")" "ohmydebn-terminal --title OhMyDebn Doctor -e $MOCK_BIN/ohmydebn-doctor-pause"
: >"$MOCK_CALLS"
PATH="$(mock_path)" bash "$MOCK_BIN/ohmydebn-doctor-pause" </dev/null >/dev/null 2>&1
CALLS=$(cat "$MOCK_CALLS")
assert_contains "doctor-pause: runs the doctor" "$CALLS" "ohmydebn-doctor"
assert_contains "doctor-pause: keeps the window open afterwards even when the doctor reports failures" "$CALLS" "ohmydebn-headline Press Enter to close this window"
mock_cleanup

# --- VS Code without a repository gets no updates: a note, not a failure ---
build_machine yes
run_doctor
assert_not_contains "no VS Code: nothing said about it" "$OUTPUT" "Visual Studio Code"
run_doctor 'MOCK_VSCODE_POLICY= '
assert_contains "VS Code, no repository: noted" "$OUTPUT" "Visual Studio Code gets no updates"
assert_contains "VS Code, no repository: says how to get them" "$OUTPUT" "ohmydebn-code-remove && ohmydebn-code-install"
assert_eq "VS Code, no repository: not a failure (the user may have wanted it)" "0" "$EXIT_CODE"
run_doctor 'MOCK_VSCODE_POLICY=        500 https://packages.microsoft.com/repos/code stable/main amd64 Packages\n'
assert_not_contains "VS Code from Microsoft's repository: nothing said" "$OUTPUT" "Visual Studio Code"
run_doctor 'MOCK_VSCODE_POLICY=        500 http://archive.raspberrypi.com/debian trixie/main arm64 Packages\n'
assert_not_contains "VS Code from Raspberry Pi OS's own: nothing said" "$OUTPUT" "Visual Studio Code"
mock_cleanup

# --- ChatGPT's repo (added by its own .deb) is checked for its pin too ---
build_machine yes
: >"$ROOT/etc/apt/sources.list.d/chatgpt.sources"
run_doctor
assert_contains "chatgpt repo without its pin: flagged" "$OUTPUT" "no pin for: chatgpt"
: >"$ROOT/etc/apt/preferences.d/chatgpt.pref"
run_doctor
assert_contains "chatgpt repo with its pin: counted as pinned" "$OUTPUT" "ok - third-party apt repos pinned to their own packages (2)"
mock_cleanup

# --- Brave's repo is OhMyDebn's only as .sources: Zorin OS ships its own
# brave-browser-release.list, unpinned, and that's not a failure ---
build_machine yes
echo "deb [signed-by=/usr/share/keyrings/brave-browser-archive-keyring.gpg arch=amd64] https://brave-browser-apt-release.s3.brave.com/ stable main" \
  >"$ROOT/etc/apt/sources.list.d/brave-browser-release.list"
run_doctor
assert_not_contains "Zorin OS's own Brave .list: not flagged" "$OUTPUT" "no pin for"
assert_contains "Zorin OS's own Brave .list: not counted as ours" "$OUTPUT" "ok - third-party apt repos pinned to their own packages (1)"
: >"$ROOT/etc/apt/sources.list.d/brave-browser-release.sources"
run_doctor
assert_contains "OhMyDebn's Brave .sources without its pin: flagged by name" "$OUTPUT" "no pin for: brave-browser-release"
mock_cleanup

# --- the header's display scale: Cinnamon's own answer, else the setting ---
build_machine yes
run_doctor MOCK_UI_SCALE=2
assert_contains "scale: Cinnamon's ui_scale shown (a 2x HiDPI screen)" "$OUTPUT" "display: :0  scale: 2"
run_doctor MOCK_SCALING_FACTOR=0
assert_contains "scale: Cinnamon can't be asked, setting 0 shows as auto" "$OUTPUT" "scale: auto"
run_doctor MOCK_SCALING_FACTOR=2
assert_contains "scale: Cinnamon can't be asked, a fixed setting is shown" "$OUTPUT" "scale: 2"
run_doctor
assert_contains "scale: nothing to ask shows unknown" "$OUTPUT" "scale: unknown"

# --- the header's session type: DISPLAY is set in a Wayland session too
# (XWayland), so it couldn't tell the two apart ---
run_doctor XDG_SESSION_TYPE=wayland
assert_contains "session: Wayland shown" "$OUTPUT" "desktop: X-Cinnamon  session: wayland  display: :0"
run_doctor XDG_SESSION_TYPE=x11
assert_contains "session: X11 shown" "$OUTPUT" "session: x11  display: :0"
run_doctor WAYLAND_DISPLAY=wayland-0
assert_contains "session: no XDG_SESSION_TYPE, but a Wayland display" "$OUTPUT" "session: wayland"
run_doctor
assert_contains "session: nothing to tell by shows unknown" "$OUTPUT" "session: unknown"
assert_eq "scale: the header line changes no result" "0" "$EXIT_CODE"
mock_cleanup

test_summary
