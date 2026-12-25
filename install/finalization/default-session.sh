#!/bin/bash

# Make Cinnamon the default login session, so a plain login after install
# starts Cinnamon rather than whatever desktop the base image shipped
# (XFCE on Devuan/LCOS, GNOME on Ubuntu). Three layers, because display
# managers differ:
#
# 1. The x-session-manager alternative. SLiM (Devuan's default login
#    manager) has no session menu and no memory: F1 cycles sessions for a
#    single login, and with nothing chosen /etc/X11/Xsession falls through
#    to this alternative. LightDM's "Default Xsession" entry runs the same
#    thing. cinnamon-session and startxfce4 both register at priority 50,
#    and on a tie update-alternatives keeps whichever was installed first,
#    so on an XFCE base that stays XFCE. Pin cinnamon-session instead.
#
# 2. LightDM's user-session. LightDM starts a user's remembered session
#    (accountsservice / ~/.dmrc) when there is one, else user-session. A
#    drop-in in lightdm.conf.d sets that default for anyone with nothing
#    remembered yet. lightdm.conf itself loads after the drop-ins and would
#    win, so an explicit non-cinnamon user-session there is switched too,
#    with a .BEFORE.OHMYDEBN backup of the original, shared with
#    finalization/lightdm.sh's RPi edit.
#
# 2b. LightDM's autologin-session. With automatic login, LightDM starts
#    the session autologin-session names, whatever user-session says, so
#    the drop-in above changes nothing there. Parrot's VM image ships a
#    drop-in that logs its user straight into Plasma, and after installing
#    OhMyDebn every boot still started Plasma (found by the end-to-end
#    test). Once per machine, another desktop named there becomes
#    Cinnamon: by a drop-in of OhMyDebn's that LightDM reads after the
#    other drop-ins, or, when lightdm.conf is what names it (lightdm.conf
#    is read last), by editing that line, as for user-session above. The
#    other drop-in isn't edited: it may belong to a package, and dpkg would
#    then stop an upgrade of it to ask about the change. Once only, so
#    someone who later sets their automatic login to another desktop keeps
#    it; deleting the drop-in undoes it.
#
# 3. GDM's session for this user. GDM (Ubuntu, Zorin OS) reads neither of
#    the above: it starts the session AccountsService remembers for the
#    user, and with none remembered its own default, GNOME on Ubuntu. So
#    after installing OhMyDebn, Ubuntu still logged into GNOME (found by
#    the end-to-end test). When nothing is remembered yet, the installing
#    user's session is set to Cinnamon through AccountsService, the way the
#    greeter's session menu would set it. Other users keep GDM's default.
#
# Any of Cinnamon's own sessions counts as Cinnamon in 2 and 2b (Mint 27
# has cinnamon-wayland as well as cinnamon): only another desktop is
# switched, so someone on Wayland stays there.
#
# Apart from 2b, no layer touches a session a user has already chosen in
# the greeter: someone who logged into XFCE under LightDM picks Cinnamon
# once from the greeter's session menu, and LightDM remembers it from then
# on; under GDM, a desktop picked from the gear menu is remembered the
# same way.
#
# This runs on every update and has no marker on purpose: OhMyDebn is a
# Cinnamon desktop, so the defaults are put back to Cinnamon whenever
# they've drifted (`update-alternatives --auto x-session-manager`, or an
# edited lightdm.conf, lasts only until the next update). Choosing another
# desktop in the greeter's session menu, which both LightDM and GDM
# remember per user, is the way to keep one.
DEFAULT_DM_FILE=/etc/X11/default-display-manager
CINNAMON_SESSION=/usr/bin/cinnamon-session
LIGHTDM_DIR=/etc/lightdm
LIGHTDM_CONF=$LIGHTDM_DIR/lightdm.conf
LIGHTDM_DROPIN=$LIGHTDM_DIR/lightdm.conf.d/50-ohmydebn-session.conf
LIGHTDM_AUTOLOGIN_DROPIN=$LIGHTDM_DIR/lightdm.conf.d/99-ohmydebn-autologin-session.conf
LIGHTDM_STATE_DIR=/var/lib/ohmydebn
LIGHTDM_AUTOLOGIN_STATE=$LIGHTDM_STATE_DIR/lightdm-autologin-session
LIGHTDM_SETTING=/usr/share/ohmydebn/bin/ohmydebn-lightdm-setting
ACCOUNTS=org.freedesktop.Accounts

if [ -x $CINNAMON_SESSION ]; then
  CURRENT_SESSION_MANAGER=$(update-alternatives --query x-session-manager 2>/dev/null | sed -n 's/^Value: //p')
  if [ "$CURRENT_SESSION_MANAGER" != "$CINNAMON_SESSION" ]; then
    /usr/share/ohmydebn/bin/ohmydebn-headline "Setting Cinnamon as the default login session"
    if grep -qx '/usr/bin/slim' $DEFAULT_DM_FILE 2>/dev/null; then
      echo "SLiM has no session menu, so plain logins would otherwise keep starting the previous desktop."
      echo "To start a different desktop for one login, press F1 at the SLiM login screen."
    fi
    sudo update-alternatives --set x-session-manager $CINNAMON_SESSION
  fi

  if [ -d $LIGHTDM_DIR ]; then
    DROPIN_CONTENT="[Seat:*]
user-session=cinnamon"
    if [ ! -f $LIGHTDM_DROPIN ] || [ "$(cat $LIGHTDM_DROPIN)" != "$DROPIN_CONTENT" ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Setting Cinnamon as LightDM's default session"
      sudo mkdir -p "$(dirname $LIGHTDM_DROPIN)"
      echo "$DROPIN_CONTENT" | sudo tee $LIGHTDM_DROPIN >/dev/null
    fi
    # Only an active (uncommented) user-session line that isn't already
    # Cinnamon needs changing - lightdm.conf ships with it commented out.
    if grep -qE '^[[:space:]]*user-session[[:space:]]*=' $LIGHTDM_CONF 2>/dev/null &&
      ! grep -qE '^[[:space:]]*user-session[[:space:]]*=[[:space:]]*cinnamon[^[:space:]]*[[:space:]]*$' $LIGHTDM_CONF; then
      echo "Updating user-session in $LIGHTDM_CONF, which would otherwise override the LightDM drop-in."
      # The original is backed up once (as in finalization/lightdm.sh): this
      # runs again whenever user-session has drifted, and must not replace
      # the original with an already-edited copy.
      if [ ! -e "$LIGHTDM_CONF.BEFORE.OHMYDEBN" ]; then
        sudo cp -p "$LIGHTDM_CONF" "$LIGHTDM_CONF.BEFORE.OHMYDEBN"
      fi
      sudo sed -i -E 's/^([[:space:]]*user-session[[:space:]]*=).*/\1cinnamon/' $LIGHTDM_CONF
    fi

    # Layer 2b, once per machine.
    if [ ! -f $LIGHTDM_AUTOLOGIN_STATE ]; then
      AUTOLOGIN_SESSION=$($LIGHTDM_SETTING autologin-session || true)
      if [ -n "$AUTOLOGIN_SESSION" ] && [[ "$AUTOLOGIN_SESSION" != cinnamon* ]]; then
        AUTOLOGIN_FILE=$($LIGHTDM_SETTING --file autologin-session || true)
        /usr/share/ohmydebn/bin/ohmydebn-headline "Setting Cinnamon as LightDM's automatic login session"
        echo "LightDM's automatic login started $AUTOLOGIN_SESSION (set in $AUTOLOGIN_FILE)."
        if [ "$AUTOLOGIN_FILE" = "$LIGHTDM_CONF" ]; then
          if [ ! -e "$LIGHTDM_CONF.BEFORE.OHMYDEBN" ]; then
            sudo cp -p "$LIGHTDM_CONF" "$LIGHTDM_CONF.BEFORE.OHMYDEBN"
          fi
          sudo sed -i -E 's/^([[:space:]]*autologin-session[[:space:]]*=).*/\1cinnamon/' $LIGHTDM_CONF
        else
          sudo mkdir -p "$(dirname $LIGHTDM_AUTOLOGIN_DROPIN)"
          printf '[Seat:*]\nautologin-session=cinnamon\n' | sudo tee $LIGHTDM_AUTOLOGIN_DROPIN >/dev/null
        fi
        if [ "$($LIGHTDM_SETTING autologin-session || true)" = cinnamon ]; then
          echo "It starts Cinnamon from the next boot."
        else
          echo "It still doesn't start Cinnamon: change autologin-session to cinnamon in $($LIGHTDM_SETTING --file autologin-session || true)."
        fi
      fi
      sudo mkdir -p $LIGHTDM_STATE_DIR
      sudo touch $LIGHTDM_AUTOLOGIN_STATE
    fi
  fi

  # Layer 3, GDM. busctl prints a string reply as: s "<value>", and an
  # object path as: o "<path>". A session already chosen, or an
  # AccountsService that can't be asked, is left alone.
  if grep -qE '/gdm3?$' $DEFAULT_DM_FILE 2>/dev/null && command -v busctl >/dev/null 2>&1; then
    ACCOUNT=$(busctl --system call $ACCOUNTS /org/freedesktop/Accounts $ACCOUNTS FindUserById x "$(id -u)" 2>/dev/null |
      sed -n 's/^o "\(.*\)"$/\1/p')
    if [ -n "$ACCOUNT" ] &&
      [ "$(busctl --system get-property $ACCOUNTS "$ACCOUNT" $ACCOUNTS.User Session 2>/dev/null)" = 's ""' ]; then
      /usr/share/ohmydebn/bin/ohmydebn-headline "Setting Cinnamon as your login session"
      sudo busctl --system call $ACCOUNTS "$ACCOUNT" $ACCOUNTS.User SetSession s cinnamon ||
        echo "Couldn't set it: choose Cinnamon from the login screen's session menu."
    fi
  fi
fi
