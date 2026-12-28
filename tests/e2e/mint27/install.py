# install.py: installs Linux Mint 27 or LMDE 7 unattended with
# live-installer's own engine (installer.py in /usr/lib/live-installer),
# run by install.sh in the live system. live-installer has no unattended
# mode, so this fills in what its window would, with the choices a user
# makes for "Erase a disk and install" on the whole disk: the GUI's own
# steps, without the GUI.
# It's tied to live-installer's internals, so a new Mint release can change
# what it needs (LMDE 7's older engine has LVM and badblocks options, Mint
# 27's newer one a swap file): the build then fails with the engine's
# error in the install log.
#
# It writes the new root partition's device to /run/e2e-root, since the
# engine unmounts the new system when it's done. Run it with python3 -OO,
# as live-installer itself runs: without -O, __debug__ is true and the
# engine skips the install.

import os
import secrets
import sys

import distro

sys.path.insert(0, "/usr/lib/live-installer")
import partitioning  # noqa: E402
import installer  # noqa: E402

DISK = "/dev/sda"

if __debug__:
    sys.exit("install.py: run it with python3 -OO, or live-installer won't install")

setup = installer.Setup()
# The GUI's own test for Mint rather than LMDE: Mint's live medium is
# casper's, at /cdrom, LMDE's live-boot's, at /run/live/medium.
setup.is_mint = (os.path.exists("/usr/share/doc/ubuntu-system-adjustments/copyright")
                 or "ubuntu" in distro.like())
setup.oem_mode = False
setup.oem_config = False
setup.language = "en_US"
setup.timezone = "Etc/UTC"
setup.keyboard_model = "pc105"
setup.keyboard_layout = "us"
setup.keyboard_variant = ""
setup.real_name = "OhMyDebn Tester"
setup.username = "e2e"
# The template builder names the machine after the release (mint27, lmde7).
with open("/e2e/hostname") as f:
    setup.hostname = f.read().strip()
# A random password nobody ever sees: the harness logs in by SSH key and
# the desktop logs in by itself.
setup.password1 = setup.password2 = secrets.token_urlsafe(32)
setup.autologin = True
setup.ecryptfs = False
# "Erase a disk and install": the whole disk, no encryption, no LVM, the
# engine's own swap (a swap file on Mint 27, a swap partition on LMDE 7;
# each engine ignores the other's fields).
setup.automated = True
setup.disk = DISK
setup.diskname = os.path.basename(DISK)
setup.grub_device = DISK
setup.gptonefi = partitioning.is_efi_supported()
setup.luks = False
setup.lvm = False
setup.badblocks = False
setup.swapfile = None
setup.swapfile_size = 0
setup.skip_mount = False
setup.partitions = []
setup.disks = []

# partitioning.py reads the installer window's setup through this global,
# which the GUI sets when it builds its partition page.
partitioning.installer = type("Window", (), {"setup": setup})()

errors = []


def progress(percentage, pulse=False, done=False, message=""):
    print(f"e2e: [{percentage}%] {message}" if not pulse else f"e2e: {message}", flush=True)


def critical_error(message=""):
    print(f"e2e: CRITICAL ERROR: {message}", flush=True)
    errors.append(message)


engine = installer.InstallerEngine(setup)
engine.set_progress_hook(progress)
engine.set_error_hook(critical_error)
setup.print_setup()

engine.start_installation()
if errors:
    sys.exit(1)
engine.finish_installation()
if errors:
    sys.exit(1)

with open("/run/e2e-root", "w") as f:
    f.write(engine.auto_root_partition + "\n")
print(f"e2e: installed; the root partition is {engine.auto_root_partition}")
