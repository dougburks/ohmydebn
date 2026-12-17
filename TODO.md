# TODO

Work deferred during 4.16.0 testing, for the next release. Each item says what's wrong, where, and the likely fix; check the code before relying on line numbers.

## needrestart could stall updates (unconfirmed)

Debian's `docker.io` Recommends `needrestart`, so installing Docker on Debian brings it in. By default it's interactive: after an apt run that upgrades a library a running service uses, it opens a full-screen dialog. OhMyDebn sets neither `NEEDRESTART_MODE` nor `DEBIAN_FRONTEND`, so an update could stop there, and in the update GUI, with its terminal collapsed, it would look hung. `sudo needrestart` on the Debian 13 VM found nothing outdated, so the dialog couldn't be shown on demand.

Reproduce in a VM first (hold back a library upgrade, then update). If it stalls, run OhMyDebn's apt calls with `NEEDRESTART_MODE=l` (list only), next to `reboot-notice.sh`'s own notice.

## Tailscale and Cloudflare WARP without systemd: make them work

Without systemd, neither service starts: Tailscale's package starts `tailscaled` only through a systemd unit, and `cloudflare-warp`'s postinst only enables `warp-svc` with `systemctl`. Since 4.17.0 their installers and launchers say so and install nothing (`bin/ohmydebn-require-systemd`), and the docs say so too. Making them actually work on Devuan, LCOS and sysvinit MX Linux would take an init script for each service, packaged properly (per AGENTS.md) and tested in a VM. Worth it only if users ask.

## Remote Desktop Server on LCOS: make it work

LCOS replaces Xorg with XLibre, and Debian's `xorgxrdp` needs Xorg's `xserver-xorg-core`, so apt can't install it there. Since 4.17.0 the installer asks apt first (a simulation) and explains instead (`bin/ohmydebn-remote-desktop-server-install`); `tests/distro-checks.py` lists it as known. To make it work:

- On XLibre, install `xrdp` alone with its Xvnc backend (`tigervnc-standalone-server`), which doesn't depend on the X server's ABI. That needs sesman configuration and a VM test.
- Or ask LCOS whether they package an `xorgxrdp` built for XLibre.

## VS Code: answer its repository question in advance (4.21.0)

VS Code's `.deb` postinst asks whether to add Microsoft's apt repository (debconf `code/add-microsoft-repo`). Answer No, as happened by accident in 4.20.0 testing, and there's no `/etc/apt/sources.list.d/vscode.sources`: apt never updates VS Code, and `code.pref` pins a repo that isn't there (so the doctor's pin check, which only counts present sources, says nothing). `bin/ohmydebn-code-install` relies on that source for updates (see its comment above the `code.pref` write).

Likely fix: in `ohmydebn-code-install`, before `ohmydebn-apt-install-deb`, preseed `echo "code code/add-microsoft-repo boolean true" | sudo debconf-set-selections`, so the question never comes up. Check the template name in the current `.deb` first (`dpkg-deb -e`, then `templates`), and add a unit test. A machine that already answered No can be repaired with `sudo dpkg-reconfigure code`; consider whether the doctor should flag `code` installed without `vscode.sources`.

## Neovim: three `:checkhealth` findings (4.21.0)

From `:checkhealth` on Neovim 0.12.7 in 4.20.0 testing. None is new in 4.20.0.

- **fd isn't installed.** LazyVim lists `fd` as a requirement, and Snacks' explorer (`Space e`) needs it to search; its file picker falls back to `find`. OhMyDebn has never installed it. Debian's `fd-find` ships `/usr/bin/fdfind`, which LazyVim and Snacks accept. Add it to `install/packaging/dependencies.sh` after checking it exists on every supported distro (`tests/apt-checks.sh` and `tests/distro-checks.py` will tell).
- **Neovim announces its own updates.** `:checkhealth` reports "Nvim 0.13.0 is available" from an upstream release check. Only there, not at startup, but per AGENTS.md (apt updates it) the notice should go if Neovim has a switch for it. Look for one in `vim.health`'s System Info check, and do this with the Neovim 0.13 update (see "Updating Neovim or its plugins" in AGENTS.md).
- **A harmless luarocks error.** lazy's health check shows a red ERROR for hererocks' `luarocks`, though it also says no plugin needs luarocks. Setting `rocks = { enabled = false }` in `config/nvim/lua/config/lazy.lua` removes it. Check how `build-package-ohmydebn-neovim-plugins.sh` uses that file, and how existing users' copies get the change, before editing it.

## Remove all optional apps: say everything it removes (4.21.0)

Seen in 4.20.0 testing on Raspberry Pi OS. `bin/ohmydebn-pkg-remove-all-optional` lists the apps before asking, but:

- **Its `apt autoremove` removes what the list doesn't name.** After the purge it runs `sudo /usr/bin/apt -y autoremove`, which also took packages that were orphaned before the script ran (Raspberry Pi OS's old `linux-headers-*-rpi` and `linux-kbuild-*`), along with what the purged apps left (yt-dlp and its Python libraries after cliamp). Harmless here, but the confirmation only named the apps. Either say so in the message ("and anything apt no longer needs") or drop the step and leave autoremove to the user. The `-remove` scripts it calls autoremove their own dependencies (Claude Desktop's QEMU) either way.
- **The list mixes package names and script names.** Purged packages show as package names (`deja-dup`, `ohmydebn-opencode-cli`), dedicated ones as their script name (`pi`, `omp`, `herdr-app`, `opencode-desktop`). Show display names for both, e.g. from `ohmydebn-ai-set-default`'s `display_name` for the AI tools, and check `bin/ohmydebn-power-user-install`, which shows the `--distro-apps-only --list` output in its own prompt.

## Brave Origin: comments say its analytics have a switch (4.21.0)

Brave Origin's Settings > Privacy and security has no switch for product analytics (`brave.p3a.enabled`) or the daily usage ping (`brave.stats.reporting_enabled`), only for diagnostic reports; Brave Browser has all three. Found while making the 4.20.0 video, after the package was built, so only the docs were corrected then (`browser.md` gives a `jq` command to turn them back on). Three comments still say they can be turned back on in `brave://settings/privacy`: `bin/ohmydebn-brave-origin-install` (above the seed copy), `bin/ohmydebn-brave-analytics-off` (header) and `bin/ohmydebn-brave-browser-install` (true there, but check the wording). Point the Origin ones at `browser.md`'s command.

## Proposed, not yet agreed: removed-but-not-purged apps

`dpkg -s` returns 0 for a package that was removed but not purged (state `rc`), so an installer that checks it can think an app is still installed. A helper such as `ohmydebn-pkg-installed`, built on `dpkg-query -W -f '${db:Status-Status}'`, would let installers and launchers check for `installed` instead. The `-remove` scripts would keep `dpkg -s`.
