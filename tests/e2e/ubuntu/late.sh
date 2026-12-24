#!/bin/sh
#
# late.sh: the last step of the e2e Ubuntu templates' install, run
# inside the new system (autoinstall's late-commands, through curtin
# in-target). template-ubuntu.sh carries it in autoinstall.yaml. The Linux
# Mint, LMDE, Zorin OS, Parrot and Pop!_OS templates run it too, from
# mint22/finish.sh.
#
# It turns the fresh install into a test template, as debian13/late.sh
# does for Debian:
#   - passwordless sudo for the test user (the harness runs install.sh
#     --yes unattended, and its sudo calls can't answer a password prompt);
#     its SSH key comes from autoinstall's ssh section
#   - the test user is logged in automatically, so each clone boots
#     straight into a desktop session the harness can check: by GDM, which
#     Ubuntu Desktop uses, by LightDM, which Mint uses, and which
#     installing OhMyDebn (whose Cinnamon comes with LightDM) could make
#     Ubuntu's login manager (Parrot's image uses it too), by SDDM,
#     which Parrot also ships, and by greetd, under COSMIC's login screen
#     on Pop!_OS
#   - no machine ID and no SSH host keys, so every clone makes its own on
#     first boot instead of sharing the template's

set -eu

U=e2e

echo "$U ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/e2e
chmod 440 /etc/sudoers.d/e2e

# GDM reads automatic login from the [daemon] section of custom.conf,
# where Ubuntu ships the two settings commented out.
GDM_CONF=/etc/gdm3/custom.conf
if [ -f "$GDM_CONF" ]; then
  sed -i '/^[#[:space:]]*AutomaticLogin/d' "$GDM_CONF"
  sed -i "/^\[daemon\]/a AutomaticLoginEnable=true\nAutomaticLogin=$U" "$GDM_CONF"
fi
mkdir -p /etc/lightdm/lightdm.conf.d
printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$U" \
  >/etc/lightdm/lightdm.conf.d/50-e2e-autologin.conf
# SDDM logs into a session it's told, for a user without a last session:
# Plasma's own default, Wayland where it has it. /etc/sddm.conf overrides
# sddm.conf.d, so an autologin user set there is commented out.
if [ -x /usr/bin/sddm ]; then
  session=""
  for s in /usr/share/wayland-sessions/plasma.desktop /usr/share/xsessions/plasmax11.desktop \
    /usr/share/xsessions/plasma.desktop; do
    [ -e "$s" ] && { session=$(basename "$s" .desktop); break; }
  done
  mkdir -p /etc/sddm.conf.d
  printf '[Autologin]\nUser=%s\nSession=%s\n' "$U" "$session" \
    >/etc/sddm.conf.d/50-e2e-autologin.conf
  [ ! -f /etc/sddm.conf ] || sed -i 's/^\(User\|Session\)=/#&/' /etc/sddm.conf
fi
# COSMIC's login screen (Pop!_OS) runs under greetd, which logs a user in
# by itself with an initial session, once per boot: a command and the user
# it runs as (Pop's live system logs in this way too). The session is the
# one a user would pick on the login screen: COSMIC, or Cinnamon on X11
# once OhMyDebn has installed it, as OhMyDebn's docs tell Pop users to
# choose. greetd doesn't give an initial session the session type and
# desktop names the login screen passes for one it starts, and logind
# takes the type from them when the session opens (without them it's a
# text session), so e2e-session writes them as defaults for pam_env
# before greetd starts, and starts the session as the login screen would:
# an X11 one through startx. The initial session opens with the login
# screen's own PAM service (Pop's greetd 0.10.0 reads initial_session's
# service setting but doesn't use it), so pam_env goes there, before
# pam_systemd, as an optional step whose values only fill in what's unset:
# a login through the login screen keeps the type it passes. COSMIC's
# first-run setup is marked done, as Pop's live system does: it's a window
# in every first COSMIC login, before OhMyDebn.
GREETD_CONF=/etc/greetd/cosmic-greeter.toml
if [ -f "$GREETD_CONF" ]; then
  cat >/usr/local/sbin/e2e-session <<'SESSION'
#!/bin/sh
# e2e-session [--env]: the e2e test user's desktop session, which greetd
# starts at boot (see the e2e template's late.sh): Cinnamon on X11 once
# OhMyDebn has installed it, otherwise COSMIC. With --env, it writes the
# session's type and desktop names for pam_env instead, as defaults for
# whatever greetd didn't set (/run/e2e-session.conf).
if [ -f /usr/share/xsessions/cinnamon.desktop ]; then
  FILE=/usr/share/xsessions/cinnamon.desktop TYPE=x11
else
  FILE=/usr/share/wayland-sessions/cosmic.desktop TYPE=wayland
fi
NAMES=$(sed -n 's/^DesktopNames=//p' "$FILE" | head -n 1)
EXEC=$(sed -n 's/^Exec=//p' "$FILE" | head -n 1)
if [ "${1:-}" = --env ]; then
  {
    echo "XDG_SESSION_TYPE DEFAULT=$TYPE OVERRIDE=\${XDG_SESSION_TYPE}"
    if [ -n "$NAMES" ]; then
      echo "XDG_CURRENT_DESKTOP DEFAULT=$NAMES OVERRIDE=\${XDG_CURRENT_DESKTOP}"
      echo "XDG_SESSION_DESKTOP DEFAULT=${NAMES%%:*} OVERRIDE=\${XDG_SESSION_DESKTOP}"
    fi
  } >/run/e2e-session.conf
  exit 0
fi
# Exec is a command line, split into words here as the login screen does.
# shellcheck disable=SC2086
if [ "$TYPE" = x11 ]; then
  exec startx /usr/bin/env $EXEC
else
  exec $EXEC
fi
SESSION
  chmod 755 /usr/local/sbin/e2e-session
  sed -i '/^session.*pam_env\.so.*envfile=\/etc\/default\/locale/a session optional        pam_env.so readenv=0 conffile=/run/e2e-session.conf' \
    /etc/pam.d/cosmic-greeter
  grep -q 'conffile=/run/e2e-session.conf' /etc/pam.d/cosmic-greeter
  printf '\n[initial_session]\ncommand = "/usr/local/sbin/e2e-session"\nuser = "%s"\n' "$U" \
    >>"$GREETD_CONF"
  mkdir -p /etc/systemd/system/cosmic-greeter.service.d
  printf '[Service]\nExecStartPre=/usr/local/sbin/e2e-session --env\n' \
    >/etc/systemd/system/cosmic-greeter.service.d/e2e-session.conf
  install -d -o "$U" -g "$U" "/home/$U/.config"
  install -o "$U" -g "$U" -m 644 /dev/null "/home/$U/.config/cosmic-initial-setup-done"
fi

# An empty /etc/machine-id makes systemd generate a new one on first boot.
# /var/lib/dbus/machine-id is normally a link to it; a copy would go stale.
: >/etc/machine-id
[ -L /var/lib/dbus/machine-id ] || rm -f /var/lib/dbus/machine-id

# New host keys on each clone's first boot. Ubuntu starts sshd from
# ssh.socket, so the keys must exist before either. A service normally
# waits for basic.target, which waits for every socket, ssh.socket
# included: ordering it before ssh.socket as well made a loop, which
# systemd broke by dropping sockets.target. So it runs early in boot
# instead, with only the root filesystem mounted.
rm -f /etc/ssh/ssh_host_*
cat >/etc/systemd/system/e2e-ssh-host-keys.service <<'UNIT'
[Unit]
Description=Generate SSH host keys for this e2e test VM
DefaultDependencies=no
After=local-fs.target
Before=sockets.target ssh.socket ssh.service shutdown.target
Conflicts=shutdown.target
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key

[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A

[Install]
WantedBy=multi-user.target
UNIT
systemctl enable e2e-ssh-host-keys.service
