#!/bin/bash

set -e

# When this run began - ohmydebn-headline appends each stage with its
# elapsed time to the stage timeline (~/.local/state/ohmydebn-logs/stages-*),
# so a run shows which stage took the time. Inherited unchanged when
# ohmydebn-update (which sets it first) runs this script.
export OHMYDEBN_RUN_START="${OHMYDEBN_RUN_START:-$EPOCHSECONDS}"

# Parse command line arguments
POWER_USER=false
ASSUME_YES=false
# Each option is read where it sits; nothing shifts them off, since $@ is
# passed on to ohmydebn.sh below as given (and ohmydebn.sh ignores it).
for arg in "$@"; do
  case $arg in
  --power-user)
    POWER_USER=true
    ;;
  --skip-upgrade)
    # Skips finalization's full system upgrade (apt full-upgrade of every
    # package) - the one stage that isn't installing OhMyDebn itself. For
    # test VMs and anyone who knowingly wants a faster first install;
    # ohmydebn-update does that upgrade on its next run. Deliberately not
    # the default: a fresh ISO can be months behind on security fixes and
    # nothing else on a new install applies them. Exported, since the
    # stage that honors it (install/finalization/updates.sh) is sourced
    # from ohmydebn.sh further down.
    export OHMYDEBN_SKIP_UPGRADE=1
    ;;
  --yes)
    # Skips every "Press Enter to continue" prompt below, for unattended runs
    # (CI smoke tests, scripted provisioning). Everything these prompts warn
    # about still happens - this only removes the pause to read it.
    ASSUME_YES=true
    ;;
  *)
    # Unknown option
    ;;
  esac
done

# Check what Linux distro we're running on
DISTRO_OK=false
OS_RELEASE="${OHMYDEBN_TEST_OS_RELEASE:-/etc/os-release}"
if [ -f "$OS_RELEASE" ]; then
  # shellcheck disable=SC1090
  . "$OS_RELEASE"
  case "$ID" in
  debian)
    # MX Linux 25 also lands here: it keeps Debian 13's own os-release
    # (ID=debian, VERSION_CODENAME=trixie) and debian.sources, adding its
    # repo in mx.sources, so it installs exactly as Debian does.
    [ "$VERSION_CODENAME" = "trixie" ] && DISTRO_OK=true
    ;;
  devuan | lcos)
    # Devuan 6 "excalibur" tracks Debian 13 "trixie" (ID_LIKE=debian) but
    # ships its own merged repos and no systemd. LCOS is built on Devuan
    # excalibur and keeps its codename, but reports its own ID=lcos (with
    # ID_LIKE="devuan debian"), so it needs naming here explicitly.
    [ "$VERSION_CODENAME" = "excalibur" ] && DISTRO_OK=true
    ;;
  linuxmint)
    # LMDE (Debian-based) sets DEBIAN_CODENAME; regular Mint (Ubuntu-based)
    # sets UBUNTU_CODENAME instead - both report ID=linuxmint, so both need
    # checking here. Regular Mint 22.x tracks Ubuntu 24.04 "noble" as its
    # base, and Mint 27 Ubuntu 26.04 "resolute" (VERSION_CODENAME is Mint's
    # own release name, e.g. "zena" - not useful for distro-family
    # detection).
    if [ "$DEBIAN_CODENAME" = "trixie" ]; then
      DISTRO_OK=true
    fi
    case "$UBUNTU_CODENAME" in
    noble | resolute) DISTRO_OK=true ;;
    esac
    ;;
  kali)
    [ "$VERSION_CODENAME" = "kali-rolling" ] && DISTRO_OK=true
    ;;
  parrot)
    # Parrot 7 "echo" is built on Debian 13 (its os-release carries
    # DEBIAN_VERSION_FULL=13.x) but reports its own ID and codename, with
    # its own repos at deb.parrot.sh.
    [ "$VERSION_CODENAME" = "echo" ] && DISTRO_OK=true
    ;;
  pop | zorin)
    # Pop!_OS and Zorin OS are built on Ubuntu (ID_LIKE="ubuntu debian").
    # Their own VERSION_CODENAME happens to match Ubuntu's, but
    # UBUNTU_CODENAME is the one that names the base: Pop!_OS 26.04 is
    # resolute, Zorin OS 18 noble, Zorin OS 17 jammy. Zorin has no
    # resolute-based release yet.
    case "$ID:$UBUNTU_CODENAME" in
    pop:noble | pop:resolute | zorin:noble) DISTRO_OK=true ;;
    esac
    ;;
  ubuntu)
    case "$VERSION_CODENAME" in
    noble | resolute) DISTRO_OK=true ;;
    esac
    ;;
  esac
fi

# The unsupported-distro warning asks once per release: the release the
# user said yes to is recorded, and later runs (every ohmydebn-update) just
# print a one-line note instead of stopping - in the update GUI, the
# warning used to open the terminal and wait for Enter on every update.
# Keyed to the release, so moving an install to a different unsupported
# release (say, the next Ubuntu interim) asks again.
UNSUPPORTED_OK_FILE=~/.local/state/ohmydebn-config/unsupported-distro-accepted
UNSUPPORTED_RELEASE="${ID:-unknown} ${VERSION_ID:-${VERSION_CODENAME:-}}"
if [ "$DISTRO_OK" = false ] && [ -f "$UNSUPPORTED_OK_FILE" ] &&
  [ "$(cat "$UNSUPPORTED_OK_FILE")" = "$UNSUPPORTED_RELEASE" ]; then
  echo "Note: ${PRETTY_NAME:-This distro} isn't one OhMyDebn supports, so this run is untested there."
elif [ "$DISTRO_OK" = false ] && [ "$ASSUME_YES" = false ]; then
  clear
  cat <<EOF
WARNING!

OhMyDebn is designed for Debian 13, Devuan 6, LCOS, Linux Mint 22/27, Linux Mint Debian Edition 7, Kali Linux (Rolling), MX Linux 25, Parrot OS 7, Pop!_OS 24.04/26.04, Raspberry Pi OS, Ubuntu 24.04/26.04, and Zorin OS 18.

Trying to install OhMyDebn on anything else is untested and unsupported.

IF IT BREAKS YOUR SYSTEM, YOU GET TO KEEP BOTH PIECES!

Press Enter if you are sure you want to continue or Ctrl-c to cancel.
EOF
  read -r _
  mkdir -p "$(dirname "$UNSUPPORTED_OK_FILE")"
  echo "$UNSUPPORTED_RELEASE" >"$UNSUPPORTED_OK_FILE"
fi

# Check what user is running the script
if [ "$UID" -eq 0 ] && [ "$ASSUME_YES" = false ]; then
  clear
  cat <<EOF
Looks like you're running as root.

Instead of running as root, you most likely want to
run this as a normal user that has sudo privileges.

Press Enter if you are sure you want to continue as root
or Ctrl-c to cancel.
EOF
  read -r _
fi

# Only show welcome message on new installations
if [ ! -f ~/.local/state/ohmydebn ]; then
  # Unlike the two clear calls above, this one isn't skipped outright under
  # --yes (the message and the setup below it still run) - but clear itself
  # still needs to be, since it fails outright with no TERM/TTY (a headless
  # CI/container run, under --yes) and set -e would take the whole install
  # down over a cosmetic screen-clear no one is there to see.
  if [ "$ASSUME_YES" = false ]; then
    clear
  fi
  cat <<EOF
Welcome to OhMyDebn!

OhMyDebn is a debonair Linux desktop for power users. It gives you the stability of the Debian or Ubuntu distros, the ease of use of the Cinnamon desktop, and the power of AI, containers, and virtualization.

Debonair strides bold,
Elegance in every step,
Stars bow to its charm.
 -- AI, probably

WARNING!

- OhMyDebn is intended for a clean new installation.
- OhMyDebn will make changes to your APT configuration.
- If it breaks your system, you get to keep both pieces!

Press Enter to continue or Ctrl-c to cancel.
EOF
  if [ "$ASSUME_YES" = false ]; then
    read -r _
  fi

  # Update time
  sudo /usr/bin/chronyc makestep >/dev/null 2>&1 || true

  # Check to see if we have an APT configuration. OHMYDEBN_TEST_APT_DIR
  # lets the unit test point this at a scratch directory.
  APT_DIR="${OHMYDEBN_TEST_APT_DIR:-/etc/apt}"
  DEBIANSOURCES=$APT_DIR/sources.list.d/debian.sources
  PROXMOXSOURCES=$APT_DIR/sources.list.d/proxmox.sources
  # The repair below is only for Debian itself (and what reports itself as
  # Debian: MX Linux, Raspberry Pi OS, Proxmox). Every other distro keeps
  # its sources exactly as they are, whatever they look like: Mint, Kali,
  # Parrot, Devuan and LCOS, Ubuntu and its derivatives (their own ID, with
  # ID_LIKE=ubuntu) all keep their repos somewhere this doesn't look, and
  # so would any unsupported distro the user goes ahead on after the
  # warning above (or with --yes, which skips it), such as the old
  # Raspbian. Replacing those with Debian trixie's repos would mix
  # another distro's packages in (Devuan's would pull systemd back in).
  if [ "$ID" != "debian" ]; then
    echo "Keeping ${ID:-this distro}'s own APT sources"
  elif [ -f $DEBIANSOURCES ] || [ -f $PROXMOXSOURCES ]; then
    echo "Found an APT sources file in /etc/apt/sources.list.d/"
  else
    # Some Debian installation methods have a broken APT configuration so try to work around that.
    SOURCESLIST=$APT_DIR/sources.list
    if ! grep -q "debian.org" $SOURCESLIST >/dev/null 2>&1; then
      echo "$SOURCESLIST does not have any debian.org references."
      if [ -f $SOURCESLIST ]; then
        echo "Renaming $SOURCESLIST to $SOURCESLIST.orig"
        sudo mv $SOURCESLIST $SOURCESLIST.orig
      fi
      # Reaching this point already guarantees $DEBIANSOURCES doesn't
      # exist (checked above), so no need to re-check it here.
      echo "Creating $DEBIANSOURCES and adding the following:"
      cat <<EOF | sudo tee -a $DEBIANSOURCES
Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://security.debian.org/debian-security
Suites: trixie-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
    fi
  fi

  # Two commands, not `apt update && apt install`: under set -e a failure
  # on the left of && doesn't stop the script, which then failed later at
  # curl with a less useful message. NEEDRESTART_SUSPEND: see
  # bin/ohmydebn-update-system-pkgs.
  sudo /usr/bin/apt update
  sudo /usr/bin/env NEEDRESTART_SUSPEND=1 /usr/bin/apt install -y curl gpg

fi

# The key comes before the apt source that names it (below). The source
# used to be written first, so a failed download left a repo apt refused
# as unsigned, and a rerun stopped at its first apt update (the one above,
# for curl and gpg) until the user deleted ohmydebn.sources by hand.
#
# Fetched and dearmored in a private temp directory, and only put in place
# once it's a real, non-empty key: gpg --dearmor creates its output file even
# when the download fails, and an empty keyring used to stick - every rerun
# saw the file, skipped this, and apt kept failing with NO_PUBKEY. -s (not
# -f) also repairs a machine that already has the empty file.
#
# The key must also be OhMyDebn's own, and only that one: apt trusts every
# key in the keyring, so one swapped or added in transit (or on the download
# server) would be trusted for every later update. Checked with gpg itself,
# since ohmydebn-pgp-fingerprint isn't installed yet at this point.
KEYRING="${OHMYDEBN_TEST_KEYRING:-/usr/share/keyrings/ohmydebn-keyring.gpg}"
OHMYDEBN_KEY_FINGERPRINT=983364A21C37D16AB53B959E7D8932E3EE41B9D1
if [ ! -s "$KEYRING" ]; then
  KEY_DIR=$(mktemp -d)
  if ! curl -fsSL https://packages.ohmydebn.org/repo-key.asc -o "$KEY_DIR/repo-key.asc" ||
    ! gpg --homedir "$KEY_DIR" --dearmor -o "$KEY_DIR/ohmydebn-keyring.gpg" "$KEY_DIR/repo-key.asc" ||
    [ ! -s "$KEY_DIR/ohmydebn-keyring.gpg" ]; then
    rm -rf "$KEY_DIR"
    echo "Couldn't download the OhMyDebn repository key. Check your Internet connection and run the installer again." >&2
    exit 1
  fi
  # The fingerprint of each primary key (the fpr line right after a pub line).
  KEY_FINGERPRINTS=$(gpg --homedir "$KEY_DIR" --show-keys --with-colons "$KEY_DIR/repo-key.asc" 2>/dev/null |
    awk -F: '$1 == "pub" { want = 1; next } want && $1 == "fpr" { print $10; want = 0 }')
  if [ "$KEY_FINGERPRINTS" != "$OHMYDEBN_KEY_FINGERPRINT" ]; then
    rm -rf "$KEY_DIR"
    echo "The downloaded OhMyDebn repository key isn't OhMyDebn's, so it wasn't installed. Nothing was changed; try again later." >&2
    exit 1
  fi
  sudo install -m 644 "$KEY_DIR/ohmydebn-keyring.gpg" "$KEYRING"
  rm -rf "$KEY_DIR"
fi

# Architectures: only this machine's own. Without it apt asks the repo for
# every architecture dpkg has turned on, and on a distro with i386 on as
# well (MX Linux and LMDE by default) every apt update printed "Notice:
# Skipping acquire of configured file 'main/binary-i386/Packages' as
# repository ... doesn't support architecture 'i386'". Packages for "all"
# architectures are listed in each architecture's index, so they still come.
# OHMYDEBN_TEST_OHMYDEBN_SOURCES and OHMYDEBN_TEST_SYSTEM_STATE_DIR let
# tests/unit/test-install-sources-arch.sh use scratch paths.
OHMYDEBN_SOURCES="${OHMYDEBN_TEST_OHMYDEBN_SOURCES:-/etc/apt/sources.list.d/ohmydebn.sources}"
if [ ! -f "$OHMYDEBN_SOURCES" ]; then
  sudo tee "$OHMYDEBN_SOURCES" <<EOF
Types: deb
URIs: https://packages.ohmydebn.org/
Architectures: $(dpkg --print-architecture)
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/ohmydebn-keyring.gpg
EOF
fi

# Installs from before the line was written get it once, before this run's
# apt update, so the notice stops with this update. A machine-wide marker
# (the file is the system's, not one user's) keeps a line the user later
# takes out from coming back. Inserted after the URIs line, which
# ohmydebn-channel keeps, rather than appended: after a trailing blank
# line, an appended field would start a second, broken stanza.
SOURCES_ARCH_STATE="${OHMYDEBN_TEST_SYSTEM_STATE_DIR:-/var/lib/ohmydebn}/ohmydebn-sources-architectures"
if [ ! -f "$SOURCES_ARCH_STATE" ]; then
  if ! grep -q '^Architectures:' "$OHMYDEBN_SOURCES" 2>/dev/null; then
    sudo sed -i "/^URIs:/a Architectures: $(dpkg --print-architecture)" "$OHMYDEBN_SOURCES"
  fi
  sudo mkdir -p "${SOURCES_ARCH_STATE%/*}"
  sudo touch "$SOURCES_ARCH_STATE"
fi

# The second half: removed without being purged (`apt remove ohmydebn`), the
# package still answers dpkg -s, for its autostart file in /etc, but nothing
# below it is there to run. (ohmydebn-pkg-installed ships in the package, so
# it can't be asked here.)
if ! dpkg -s "ohmydebn" >/dev/null 2>&1 ||
  [ "$(dpkg-query -W -f='${db:Status-Status}' ohmydebn 2>/dev/null)" = config-files ]; then
  sudo /usr/bin/apt update
  sudo /usr/bin/env NEEDRESTART_SUSPEND=1 /usr/bin/apt install -y ohmydebn
fi

# Exported so install/packaging/power-user.sh (sourced later, from
# ohmydebn.sh below) can see it - the --power-user removal step has to run
# after install/packaging/dependencies.sh installs its packages, not here,
# since cinnamon-desktop-environment hard-depends on
# "gnome-calculator | galculator" and purging gnome-calculator before
# galculator exists would briefly leave that dependency unsatisfied.
export POWER_USER

export PATH="/usr/share/ohmydebn/bin:$PATH"

# ohmydebn.sh applies the desktop-config layer (gsettings, systemctl, Cinnamon
# theming) on top of the apt package layer above - it needs a running session
# bus, X/Cinnamon, and a real init system, none of which exist in a headless
# container. OHMYDEBN_TEST_SKIP_CONFIG lets a smoke test stop right after the
# package layer succeeds - the part that actually differs across Debian/Kali/
# Mint - without the config layer's inevitable failure there masking a
# genuine package-layer result.
if [ -n "${OHMYDEBN_TEST_SKIP_CONFIG:-}" ]; then
  echo "OHMYDEBN_TEST_SKIP_CONFIG set - skipping desktop-config layer (ohmydebn.sh)"
  exit 0
fi

source /usr/share/ohmydebn/ohmydebn.sh "$@"
