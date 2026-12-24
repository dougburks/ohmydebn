#!/bin/sh
#
# dracut-e2e.sh: a dracut hook, run in the initrd once the live system is
# mounted at $NEWROOT, that sets up the install of an e2e Pop!_OS 26.04
# template, whose live system boots with dracut rather than casper.
# template-popos.sh adds it to the ISO's initrd, with the /e2e folder, as
# /var/lib/dracut/hooks/pre-pivot/95-e2e.sh. It does what
# mint27/casper-bottom-e2e does for 24.04's casper: copies /e2e into the
# live system and enables e2e-install.service there, which installs at
# boot (see install.sh).
#
# dracut sources its hooks rather than running them, so this must not
# exit.

cp -r /e2e "$NEWROOT/"
cp /e2e/e2e-install.service "$NEWROOT/etc/systemd/system/"
mkdir -p "$NEWROOT/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/e2e-install.service "$NEWROOT/etc/systemd/system/multi-user.target.wants/"
