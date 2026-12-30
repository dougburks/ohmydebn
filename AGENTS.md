# AGENTS.md

Guidance for anyone changing this repository, whether a person or an AI coding agent. OhMyDebn turns a Debian-based distro into a Cinnamon desktop for power users. How to propose a change (discuss first, then a PR to the `dev` branch) is in [CONTRIBUTING.md](CONTRIBUTING.md).

This file is for developing OhMyDebn. The skill in `config/ohmydebn-skill/` is different: it ships to users so the AI tools on their desktop understand an installed OhMyDebn.

## Repository layout

- `bin/` - every command, named `ohmydebn-*`, plus the Python modules they import (`ohmydebn_*.py`) and the `omarchy` commands the Aether theme builder calls. Installed to `/usr/share/ohmydebn/bin`, and scripts call each other by that absolute path.
- `install.sh` - the bootstrap: checks the distro, sets up apt sources and the OhMyDebn repo, installs the `ohmydebn` package, then runs `ohmydebn.sh`.
- `ohmydebn.sh` - sources `install/{packaging,config,cleanup,finalization}/all.sh`. A new file under `install/` must be sourced from its directory's `all.sh` (`install/keybinding/` has none; it's sourced through `install/finalization/keybinding.sh`).
- `config/` - default configs, `*.tpl` templates rendered per theme, `tile-rules.json`, and the user-facing agent skill.
- `themes/` - the built-in OhMyDebn theme, shipped as the separate `ohmydebn-themes` package. The Omarchy themes are packaged from the omarchy repo by `build-package-ohmydebn-themes-omarchy.sh` in `ohmydebn-package-build`.
- `tests/` - the test suite (see below).
- `VERSION` - the `ohmydebn` package version.

Two sibling repositories go with this one:

- `ohmydebn-package-build` - builds every OhMyDebn deb (including `ohmydebn` itself from this repo) and publishes the apt repos. Third-party apps packaged for OhMyDebn (Codex, Pi, Grok Build, T3 Code...) get their build scripts there.
- `ohmydebn-docs` - the user documentation site and release notes.

## The install runs again on every update

`ohmydebn-update` updates the `ohmydebn` package and reruns `install.sh`, so everything under `install/` runs on new installs and on every update of existing ones. Keep it idempotent. A change that must happen only once is guarded by a marker file in `~/.local/state/ohmydebn-config/<name>`, or in `/var/lib/ohmydebn/<name>` for a setting that belongs to the whole machine rather than one user (such as the firewall). Marker names must be unique (the consistency tests check this). Never overwrite a file the user may have edited without such a guard and a reason.

## Testing

Run the whole suite with `tests/run.sh` (`--skip-apt-checks` skips the read-only apt queries). Everything must pass before a change is done.

- `tests/lint.sh` - `bash -n` and `shellcheck -S warning` on every shell script, `py_compile` on the Python ones.
- `tests/consistency.sh` - about 40 cross-file checks: menu case arms match their items, the menu search index matches the menu tree, no duplicate packages or keybindings, every third-party apt repo is pinned, every `-install` script runs `apt update` first, every AI installer asks the default question with its own name, tile rules match launcher titles, and more. Read the failing check's comment; it explains the bug it guards against.
- `tests/unit/test-*.sh` - mocked unit tests built on `tests/lib/test-helpers.sh` (`mock_init`, `mock_bin`, `mock_log`, `assert_eq`, `assert_contains`...).
- `tests/apt-checks.sh` - read-only checks that every package OhMyDebn names exists.
- `tests/distro-checks.py` - asks each supported distro's own archives (with its pins, architecture and Recommends setting; Zorin OS through Ubuntu 24.04's, since Zorin's own repos publish empty package lists) whether the `ohmydebn` package, the optional packages and every installer's packages install on top of that distro's desktop. It simulates with a private apt root, so it touches nothing, but it downloads every distro's package lists, so it isn't part of `run.sh`: run it before a release. A distro or installer it can't account for fails; a failure already written up goes in its `KNOWN` list.
- `tests/e2e/` - the end-to-end harness (in progress): real installs in throwaway VMs on a Proxmox VE host, driven from a controller VM through an API token limited to one resource pool. `host-setup.sh` and the `template-*.sh` builders (an unattended install per distro, such as `template-debian13.sh` with its preseed in `debian13/`, and `template-ubuntu.sh` for Ubuntu 24.04 and 26.04 with its autoinstall answers in `ubuntu/`, `template-mint22.sh` with its preseed in `mint22/`, `template-mint27.sh` for Mint 27 on X11 or Wayland, which installs with live-installer's engine from `mint27/`, `template-lmde7.sh`, which does the same for LMDE 7, `template-zorin18.sh` for Zorin OS 18, whose preseed is in `zorin18/`, `template-kali.sh`, which installs Kali from its ISO with Debian's installer, its preseed in `kali/`, `template-devuan6.sh`, the first template without systemd (SysV init and SLiM), its preseed in `devuan6/`, `template-mx25.sh` for MX Linux 25 started with SysV init or systemd (MX installs the init it was started with), which installs with MX's own installer from `mx25/`, its files added to the live system through the live initrd's extra-files folder, `template-popos.sh` for Pop!_OS 24.04 and 26.04, which installs with the command line of Pop's installer (distinst) from `popos/` and logs in through COSMIC's login screen with greetd's initial session, `template-lcos.sh` for LCOS, which replays the steps of LCOS's installer, Calamares, from `lcos/`, running Calamares's own Python modules from the live system, and `template-parrot7.sh`, which starts from Parrot's own VM image, since Parrot installs only with Calamares, which can't run unattended) run as root on the host; everything else runs on the controller. Site details (host address, node name, storage and bridge names) live in `~/.config/ohmydebn-e2e/config` on the controller (from `config.example`), next to the token and the host's CA certificate, and never in the repository. `check-access.sh` checks the token can do what the harness needs and nothing more, `smoke.sh` that a template boots into a usable test VM (clone, guest agent address, SSH, automatic login to the template's own desktop and, where that's Cinnamon, a screenshot through its D-Bus screenshot service), `install-test.sh` runs a fresh install from the testing repo with the `dev` branch's `install.sh` in the desktop session, reboots, runs `ohmydebn-doctor`, then applies a theme of the user's own and removes it while it's in use, checking the desktop changes both times, and `update-test.sh` installs stable with `main`'s `install.sh` (what users have), switches to testing with `ohmydebn-channel`, runs `ohmydebn-update`, and checks the same way, without the theme step. A question the update stops at (a package asking about a config file the distro shipped modified) gets its default answer, as a user pressing Enter would, and `run.sh`'s summary lists it. One known crash that isn't OhMyDebn's is retried: in a VM without 3D acceleration, Cinnamon sometimes segfaults in Mesa's software renderer a few seconds after login (a Mesa 25 bug fixed in 26.2, seen on Devuan 6 and Zorin OS 18), so a boot that shows it is rebooted once more, and the summary lists that too. What the tests share (cloning, SSH, running a command in the Cinnamon session, the firewall and repo preparation, the after-reboot checks, cleanup) is in `vm.sh`. `tests/e2e/run.sh` is the pre-release run: every test on every template in the pool, several at a time, ending with a table of results in `~/e2e-results/<time>-run/summary.txt`. None of this is part of `tests/run.sh`.

Unit test rules:

- Nothing may touch the real system. Test a script by copying it with `sed`, pointing `/usr/share/ohmydebn/bin` (and any other absolute path) at the mock directory, and mocking `sudo`, `apt`, `dpkg` and friends. `install.sh` and some scripts read `OHMYDEBN_TEST_*` overrides (`OS_RELEASE`, `APT_DIR`, `SKIP_CONFIG`, `SYSTEMD_DIR`...) for paths that can't be patched.
- Always give the script under test its stdin: `</dev/null`, or the answers it should read. Inherited stdin can hang the suite.
- New behavior gets a test. A bug fix gets a test that fails without the fix; check that it does.
- Never run `install.sh`, `ohmydebn-update` or an installer on your own machine to try a change. Test real runs in a VM.

## What OhMyDebn installs

Every app OhMyDebn offers is a standard Debian package, installed system-wide with apt and updated by apt: from the vendor's own signed apt repository, as a `.deb` the vendor publishes, or built by `ohmydebn-package-build` and served from OhMyDebn's repository. Never a vendor's `curl | bash` install script, a per-user install into `~/.local/bin`, or a binary that updates itself. So before adding an app, check that the vendor has an apt repository or `.deb`, or that its license lets OhMyDebn repackage and redistribute it. If neither, leave the app out rather than download it onto the user's machine some other way. Antigravity's CLI and Task Manager OG were both left out for this.

Usage data starts off. An app that sends its maker analytics, usage metrics or crash reports by default gets them turned off wherever it has a switch, and the user decides from there:

- Set it where the app reads it however it's started: the package's system-wide config (Codex's `/etc/codex/config.toml`), a first-run seed for new profiles plus a one-time edit of existing ones (Brave's `Local State`), a user setting written once under a state marker at install and in an `install/config/` step (Crush, VS Code), or the launchers (Grok, T3 Code). A variable set at login doesn't reach every desktop session (GDM starts a Wayland session without `~/.xsessionrc` or `~/.profile`).
- Never overrule the user. A one-time write keeps a value already there, and its marker keeps a later change. A launcher first asks a helper whether the user chose, in the environment or the app's own config (`ohmydebn-grok-telemetry-chosen`, `ohmydebn-t3code-telemetry-chosen`), and leaves the setting alone if so. Not an enforced policy (Brave's policies, Claude Code's managed settings): the user couldn't change it back.
- Say on the app's docs page what's off and how to turn it back on in the app's own way.
- A switch that costs the user features is a decision for the maintainer, not a default: Claude Code's metrics switch also stops its feature flags, so it was left on.

## Script conventions

- `#!/bin/bash` and `set -euo pipefail` for new scripts, two-space indentation.
- Comments explain why, and this codebase is generous with them: follow the surrounding density, and keep a comment true when you change the code under it.
- Section headings in terminal output come from `ohmydebn-headline`.
- Naming, for an app `<app>`: `ohmydebn-<app>` (opens it, installing first if needed), `-install`, `-remove`, `-run` (the payload inside a terminal window), `-cli` (runs in the current terminal), `-gui`, `-tiled`.
- Installers:
  - check `ohmydebn-pkg-installed` first, and do nothing if the package is already installed (never `dpkg -s`, which also says yes to a package that was removed but not purged; the `-remove` scripts do use it, to purge what's left)
  - ask "Press Enter to continue or Ctrl-C to cancel." before changing anything, unless called with `--skip-prompt`, which means "part of an install or automation: ask nothing"
  - run `sudo /usr/bin/apt update` before `apt install`
  - pin any third-party apt repo to its own packages in `/etc/apt/preferences.d/`, and have the `-remove` script delete the same pin file
  - check a downloaded apt signing key with `ohmydebn-pgp-fingerprint` against the fingerprint the vendor publishes before installing it, and write the apt source line yourself rather than downloading it
  - install a vendor's `.deb` download with `ohmydebn-apt-install-deb <name> <url> [sha256]` (never `dpkg -i`), which installs its dependencies too; pass the vendor's checksum when they publish one
- Any yes/no question that follows "Press Enter" defaults to No (`[y/N]`), so a reflexive second Enter changes nothing.
- A new package dependency goes in exactly one place: `install/packaging/dependencies.sh`, `install/packaging/power-user.sh`, or the `ohmydebn` package's `--depends` in `ohmydebn-package-build/build-package-ohmydebn.sh`.
- Don't count on apt Recommends being installed: MX Linux disables them. Install anything you need explicitly.
- Detect behavior at runtime rather than by distro name where you can: for example, check `/run/systemd/system` for systemd, and ask apt whether a package exists.

## The menu

`bin/ohmydebn-menu` builds each menu with `menu "Title" "icon  Label\n..."` and a `case` on the result. `bin/ohmydebn-menu-tree` builds the search index by parsing the literal text of every `show_*_menu` function, so:

- Each item needs a matching `case` arm, and each arm a matching item.
- A list built at runtime (such as Setup > Defaults > Agent, which shows what's installed) must live in a function not named `show_*_menu`, and must branch with `if`/`elif`, not `case`.
- Keep labels short. The longest are about 40 characters including the icon, and longer ones don't fit.
- Privileged actions run in a terminal: `present_terminal "Title" "command"` for a one-shot command, or `terminal` for a full-screen interactive one such as the package picker (Install > Package, Remove > Package).

## Windows and tiling

A launcher that opens a terminal window passes `--title`, and `config/tile-rules.json` places windows by `wmClass` plus an optional title regex. `wmClass` is the WM_CLASS class (the second string `xprop WM_CLASS` prints) and must match exactly.

## Checklists

### Adding an AI tool

First check it can be installed the way [What OhMyDebn installs](#what-ohmydebn-installs) requires.

1. If OhMyDebn packages it, a build script in `ohmydebn-package-build`, naming its package and version with `package_version` before it downloads anything (see that repo's README). apt updates it, so turn off everything in the app that updates it or points the user at updating it: its self-updater, any auto-update setting, and its startup check for new versions. A notice to run its own update command is the problem too: that command fails on apt's copy, or installs a second one outside apt (`omp update` did, into `~/.bun`). Use whatever switch the app has: an environment variable its launchers set (Grok, Pi), the package's system-wide config (Codex), a build-time setting (Herdr App), or a user setting written once under a state marker, at install and in an `install/config/` step for existing installs (Oh My Pi, herdr). If it has no switch, say so in the build script and why the check is harmless (Crush). Its usage data starts off too, as [What OhMyDebn installs](#what-ohmydebn-installs) says, with how to turn it back on in its `ai.md` section.
2. `bin/ohmydebn-<name>`, `-install`, `-remove`, and `-run`/`-cli` for terminal tools. The installer asks `ohmydebn-ai-set-default --ask <name> || true` unless `--skip-prompt`.
3. Add the name to `ohmydebn-ai-set-default` (the name list, `display_name` and `package_of`), `ohmydebn-ai`, `ohmydebn-ai-cli`, and the doctor's valid-name list.
4. An Apps > AI item in `bin/ohmydebn-menu`, which only opens the tool.
5. A zsh alias in `install/config/zsh.sh` (with its own state marker), a `tile-rules.json` rule for its window, and a line in `bin/ohmydebn-pkg-remove-all-optional`.
6. The consistency lists (`AI_INSTALLER_TO_NAME`, `TITLE_OWNERS`), a `tests/unit/test-ohmydebn-<name>.sh`, and the name in the AI dispatch, zsh, doctor and removal tests.
7. If T3 Code should find it, a link in the T3 Code package's `agent-bin`.

### Adding a stock hotkey

1. Append a line to `install/keybinding/keybinding-custom.txt` with the next free slot number: one higher than the highest in the file, never a removed slot's number. New installs get it from the full pass in `install/keybinding/keybinding.sh`.
2. Add `add_stock_keybinding <slot>` after the existing ones in `keybinding.sh`. It gives existing installs just that slot, once, and its own marker (`keybinding-add-<slot>`) keeps a user's later removal from being undone.
3. Don't bump the `KEYBINDING_STATE` marker to add a hotkey. That reruns the whole stock pass, resetting every stock hotkey the user changed in Cinnamon's settings. Bump it only when existing stock hotkeys must all be rewritten. A smaller change to one existing hotkey gets a targeted fix: `rename_stock_keybinding` for its name, `retarget_stock_keybinding` for its command.
4. A row in `ohmydebn-docs/docs/hotkeys.md`, and tests in `tests/unit/test-keybinding.sh`.

### Removing a stock hotkey

1. Delete its line from `keybinding-custom.txt`. The full pass reads slot numbers from the file, so the gap is fine; never reuse the number.
2. Add `remove_stock_keybinding <slot> <part of its command>` after the existing ones in `keybinding.sh`. It takes the slot out of existing installs' list once (marker `keybinding-remove-<slot>`), and only while it still runs that command, so a slot the user gave another job is left alone.
3. Don't bump `KEYBINDING_STATE` for this either.
4. Remove its row from `ohmydebn-docs/docs/hotkeys.md`, and add tests in `tests/unit/test-keybinding.sh`.

### Supporting another distro

1. Find out what it actually reports: `/etc/os-release`, `/etc/apt/sources.list.d/`, the login manager. Derivatives vary: MX Linux reports itself as Debian 13, while Ubuntu derivatives report their own `ID` with `ID_LIKE=ubuntu`.
2. The distro check in `install.sh`, the supported list in its warning text, and the same check in `bin/ohmydebn-doctor`.
3. The apt-sources step in `install.sh` must leave the distro's own sources alone.
4. A case in `tests/unit/test-install-distro-detection.sh` using the distro's real `os-release`.
5. `installation.md`, `requirements.md`, `faq.md` and `introduction.md` in `ohmydebn-docs`, the home page's two distro lists and Base Distro card (`overrides/home.html` there), and a line under Supported distros in the release notes, then test the whole install in a VM.

### Updating Neovim or its plugins

Neovim comes from `ohmydebn-neovim` (upstream's release build) and each user's LazyVim plugins, parsers and Mason tools from `ohmydebn-neovim-plugins`, both built in `ohmydebn-package-build`. The tested plugin versions are `config/nvim/lazy-lock.json` in this repo, and `install/finalization/nvim-plugins.sh` refreshes users' plugins, after the update's package upgrade, whenever the plugin package's copy of that lockfile changes.

1. A Neovim bug-fix release: bump `VERSION` in `build-package-ohmydebn-neovim.sh` and rebuild it. The plugin package accepts any Neovim in the same minor series.
2. New plugin versions: run `LAZY_UPDATE=1 build-package-ohmydebn-neovim-plugins.sh`, which writes the new lockfile here. A plugin set that differs from the one published under the script's `VERSION` is built as a candidate in `ohmydebn-packages-candidates`, not published. Install it on a VM with `sudo apt install --reinstall --allow-downgrades ./<deb>`, run `ohmydebn-update` there (which puts the new plugins into the user's Neovim), and test Neovim; then bump that script's `VERSION` (the test date), rebuild, and commit the lockfile.
3. A new Neovim minor release (such as 0.13): do both, since the plugin package depends on the minor version it was built with.

### Updating the Omarchy themes

`ohmydebn-themes-omarchy` and `ohmydebn-themes-omarchy-intros` are built in `ohmydebn-package-build` from three Omarchy repositories, each at a pinned tag and commit:

- `omacom/omarchy`, the release: each theme's `colors.toml`, `neovim.lua` and so on, from the omarchy checkout next to `ohmydebn-package-build` (`OMARCHY_THEMES_TAG` and `OMARCHY_THEMES_COMMIT` in `common.sh`).
- `omacom/omarchy-themes-backgrounds`, the backgrounds since Omarchy 4.6, as `<theme>/<file>` (`OMARCHY_BACKGROUNDS_TAG` and `OMARCHY_BACKGROUNDS_COMMIT` in `common.sh`). The themes script clones it, and the intros script checks each clip has its background there.
- `omacom/omarchy-themes-intros`, the intro clips, as `<theme>/<background name>.mp4` (`INTROS_TAG` and `INTROS_COMMIT` in the intros script).

The two asset repositories are released on their own, with date tags (`v2026.12.01`), and Omarchy itself takes their newest, so take each one's newest tag that still fits the release: once a later Omarchy replaces a theme, new tags drop its files (those from v2026.12.23 on have no Retro 82 backgrounds, which 4.6 still needs). A new asset tag on its own ships by raising the package's `REVISION`. Both packages' version is the Omarchy release's.

They don't wait out the release checklist's 7-day cooldown. Nearly everything in them is data, and a broken theme is cosmetic, so the cooldown would buy little. The exception is code: a built-in theme's `neovim.lua` runs in every user's Neovim at startup, and OhMyDebn trusts it because it comes from its own package. So instead of waiting, review the code in the diff (step 2) and pin the reviewed commits (step 1). That review is what makes skipping the wait safe; don't skip both.

1. Check out the release's tag in the omarchy checkout (`git fetch --tags`, then `git checkout <tag>`) and set `OMARCHY_THEMES_TAG` and `OMARCHY_THEMES_COMMIT` (the tag's commit: `git rev-parse <tag>^{commit}`). Set the backgrounds' and intros' tags and commits the same way (`git ls-remote --tags https://github.com/omacom/<repo>` lists them with their commits; for an annotated tag, the commit is its `^{}` line). The builds stop if a tag later moves off its commit. A release candidate's version uses `~` (`4.5.0~rc3`) so the final release sorts above it; both scripts do this themselves. Set both scripts' `REVISION` back to 1.
2. See what changed: `git diff --stat <old tag> <new tag> -- themes` in the omarchy checkout, and the same between the old and new tags of each asset repository. Read the full diff of every file that runs rather than being read as data: every `neovim.lua`, and any other script or config that can run commands, should a theme add one. A theme's `neovim.lua` should only choose and configure a colorscheme; stop and ask about anything that runs a command, reads or writes files, touches the network, or loads code from somewhere else. Then look at every new or changed background and intro clip (a contact sheet of each clip's frames, made with ffmpeg's `tile` filter, shows a whole clip at once). One showing the OMARCHY wordmark is left out: backgrounds named `*omarchy*` are left out by name; any other goes in `EXCLUDED_BACKGROUNDS` (as `<theme>/backgrounds/<file>`) or `EXCLUDED_INTROS` (as `<theme>/<file>.mp4`), by its exact file name, extension included.
3. Read the commits that add themes or backgrounds for anything not covered by Omarchy's MIT license, and trace where images came from. Starship (SpaceX's photographs) and Anduril BlueChip (Anduril's own company theme) are in `EXCLUDED_THEMES`, and Tokyo Night's Liftoff, a recolored SpaceX photograph, in `EXCLUDED_BACKGROUNDS`.
4. A theme Omarchy removes or renames stays applied for users who have it (their copy is in `~/.config/ohmydebn/current`), but drops out of the pickers and fails the doctor's theme check. Switch them to its replacement once, as `install/config/theme-replaced.sh` does for Osaka Jade. Test for the old theme's `colors.toml`, not its folder: config steps run before the update's package upgrades, and the old intros package can keep the folder until then. A background renumbered under the same name after the number (Nord's in 4.6) needs nothing: `install/finalization/background-renamed.sh` gives the current theme's copies in `~/.config/ohmydebn/current/theme` the new names (an intro is found by its background's name), and moves the background in use and the ones remembered per theme to them. Any other rename or removal means the theme's first background for those users.
5. Where this repo depends on the new themes (a switch like that), raise the `ohmydebn-themes-omarchy` version `build-package-ohmydebn.sh` requires. The intros package requires the themes from its own release by itself.
6. Update theme names in `bin/ohmydebn-theme-set-icon`. In `ohmydebn-docs`: the theme sections and the list of themes with intros in `desktop-themes.md`, the swatches in `overrides/home.html`, screenshots taken with `tools/theme-screenshots`, and the release notes.
7. Build the themes, then the intros, then `ohmydebn` if step 5 changed it. Check the themes package against the tag's `themes/` folder plus the backgrounds repository's files, minus what's left out. It should have no `backgrounds/intros` folders: only the intros package ships clips, re-encoded.

### Theming another app

Add an `ohmydebn-theme-set-<app>` hook, call it from `bin/ohmydebn-theme-set`, and add it to the stub list in `tests/unit/test-theme-set-staging.sh`. A hook does nothing when its app isn't installed, writes files atomically (temporary file, then rename), and never replaces a setting the user chose themselves.

## Release notes

Every user-visible change gets a line under the upcoming version in `ohmydebn-docs/docs/release-notes.md`, written for end users: what they see or gain, in plain language, with no script names, paths or internals. Sections are Supported distros (only when the release adds one; it comes first, since it's what decides whether a reader can use the release at all), New, Improvements, Fixes, Removed (only when the release takes something away; say why, and what users who have it should expect) and Updated components. An updated component is just its name and new version.

## Release checklist

Work through this before every release, in order. The sibling repositories are assumed to be checked out next to this one (`../ohmydebn-package-build`, `../ohmydebn-docs`). Fix what's clearly correct to fix. For anything that implies a design decision (removing code nothing calls vs. wiring it up, changing a behavior users may rely on), stop and ask the maintainer rather than guessing.

1. **Confirm the version.** `VERSION` must match the upcoming section of `../ohmydebn-docs/docs/release-notes.md`, and that section is the release being prepared.
2. **Check for component updates.** For every component `../ohmydebn-package-build` builds from an upstream release, compare its build script's `VERSION` with upstream's newest stable release that is at least 7 days old, not a pre-release. The wait is a cooldown: a malicious release (a hijacked maintainer account, a compromised build pipeline) is usually caught and pulled within days, and a broken one usually gets a quick point release (Codex 0.167.0 was followed by 0.167.2 five days later). Several of these are AI coding agents that run with the user's full access, so this matters more for them, not less. Take a newer release only for a security fix, or for an upstream fix to a bug OhMyDebn users hit, and say why in the commit. Check a release's age by its publish date (GitHub's `published_at`; npm's `time` field for Grok Build). Then update it, or skip it on purpose (Touchegg stays at 2.0.17 because 2.0.18 has only an RPM; the build script says so). The Omarchy themes and intros are exempt from the wait, in exchange for a review of the code in their diff (see Updating the Omarchy themes). GitHub's "latest" flag can lag behind (OpenCode's pointed at a 1.x release while 2.2.x was current), so list the recent releases. For Grok Build, the real release is the version `@xai-official/grok` pins on npm, not the platform packages' dist-tags. The Neovim plugins have their own process (see Updating Neovim or its plugins). An update means rebuilding that package and a line under Updated components.
3. **Check the release notes against what actually changed.** Read every commit since the last release tag (`git log v<last>..HEAD`) in this repo, `../ohmydebn-package-build` and `../ohmydebn-docs`. Every user-visible change needs a line, in end-user language, and nothing may be listed that didn't ship. Every "Updated components" version must match the build script's `VERSION` in `../ohmydebn-package-build` and what the testing repo actually serves (`reprepro -b ../ohmydebn-packages-testing list trixie <package>`).
4. **Verify the docs against the source, not against themselves.** Go through every page of `../ohmydebn-docs/docs/` and the home page's template `../ohmydebn-docs/overrides/home.html`, plus `AGENTS.md`, `README.md` and `config/ohmydebn-skill/SKILL.md`. Check each claim (menu paths, hotkeys, command names, file paths, supported distros, what a feature does) by reading the code that implements it: `bin/ohmydebn-menu`, `install/keybinding/keybinding-custom.txt`, the scripts themselves. Confirming that a name still exists is not enough; read what the function does now.
5. **Check that every new feature is documented, not just that nothing documented is false.** For each item in the release's New and Improvements sections, confirm the matching docs page explains how to use it. A feature can ship with only a release-notes line and no how-to anywhere.
6. **Check the supported-distro list agrees everywhere it appears:** `install.sh`'s distro check and its warning text, `bin/ohmydebn-doctor`, and `installation.md`, `requirements.md`, `faq.md` and `introduction.md` in the docs, and both distro lists and the Base Distro card on the home page (`../ohmydebn-docs/overrides/home.html`).
7. **Review the whole tree, not just what changed since the last release**, for spelling and grammar errors, logic bugs, security issues, usability problems, readability, orphaned code, and code that needs refactoring. Issues introduced several releases ago are just as worth catching. In particular:
   - Security: unquoted variables, `sudo` calls broader than needed, downloads without verification, third-party apt repos without a pin, temporary files in predictable places, files written world-writable.
   - Usability: prompts and messages that are unclear or inconsistent, questions whose default isn't No, menu labels longer than about 40 characters.
   - Orphaned code: `bin/` scripts that no menu entry, keybinding, other script or doc refers to; functions nothing calls; comments that describe code that has since changed or been removed. `bin/ohmydebn-theme-install-all` (installs every theme from the Omarchy manual's extra-themes page) and `bin/ohmydebn-brave-origin-remove` (removes Brave Origin, the default browser) have no caller on purpose: they stay, run by hand, so don't report them.
8. **Run the full test suite:** `tests/run.sh` with the apt checks included, then `tests/distro-checks.py`. Everything must pass. Then run `mkdocs build --strict` in `../ohmydebn-docs`.
9. **Check the package side.** In `../ohmydebn-package-build`, confirm every build script changed since the last release has been built into the testing repo. Compare the testing and stable repos (`reprepro -b <repo> list trixie` for each) and account for every difference: each one must be something this release intends to ship. `upload-to-repo-stable.sh` publishes everything in `../ohmydebn-packages-staging`, so nothing unintended may be sitting there.
10. **Run the end-to-end tests.** Once testing serves every package this release ships (step 9) and `dev` is pushed (the install test fetches `dev`'s `install.sh`), copy `tests/e2e/*.sh` to `~/ohmydebn-e2e-scripts` on the controller and run `bash ~/ohmydebn-e2e-scripts/run.sh --keep-failed` there: a fresh install from testing and an update from stable on every template, about 35 minutes for all of them. Every test must pass. A test that fails keeps its VM for a look; destroy it once you're done. Then read the rest of `summary.txt` and the tests' notes: each question listed as answered with its default is one users get too, a boot retried after the known Mesa crash is worth noting if it becomes common or shows up on a new distro, and a note that stable already failed a check is a bug this release should fix. Check every update test really updated: one that says testing has the same `ohmydebn` as stable means `VERSION` wasn't raised.
11. **List what else needs testing in a VM.** For each change, which supported distros it affects and what to try that the end-to-end tests don't: distros with no template (Raspberry Pi OS), and features they don't exercise. The maintainer runs these; an agent can't.
12. **Make the social media video.** Do it now rather than after the release: it needs a desktop running the new version (from the testing repo), not a published release, and looking closely at each new feature on camera finds what tests and VM runs miss (4.18.0's AI button picker had a row with no icon). A fix it turns up goes in before the release, with a rebuild of its package. The scripts are in `../ohmydebn-docs/tools/release-video/`: edit `record.sh` and `build.py` there for the release's New and Improvements items, and commit them with the release, so git keeps each release's version. The recordings, the video and the posts go in `~/git/ohmydebn-<version>-video/`, next to the repositories rather than in one; start `posts.md` from the previous release's, or from `posts-template.md` when it's gone, and check each post against the template's length limits. Record on the desktop without leaving anything changed: put back any setting a clip changes, and never lock the real session (record the lock screen in a nested X display). The result is a captioned 1920x1080 video of under a minute with a silent audio track, a still, and `posts.md` with one long post for LinkedIn, X and Mastodon (3,000 characters at most, LinkedIn's limit) and a short one for Bluesky (300 at most), each linking to the release's section of the release notes, plus the video's alt text (1,500 characters at most, Mastodon's limit).
13. **Clean up.** Remove stray temporary files and directories left in any of the three repos by agent sandboxes, test runs or the video's build, and confirm `git status` in each shows only intended changes.

The maintainer then does the release itself: merges `dev` into `main` in this repo and the docs repo, builds the `ohmydebn` package from the clean release commit, promotes everything to stable with `upload-to-repo-stable.sh`, purges the Cloudflare cache if any republished file kept its name, tags `v<version>`, and publishes the GitHub release. Once it's published, the maintainer posts the video.
