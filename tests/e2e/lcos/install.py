#!/usr/bin/python3
#
# install.py: installs LCOS (the Lunduke Computer Operating System) to
# /dev/sda the way its installer, Calamares, would, for an e2e template.
# lcos/install.sh runs it in LCOS's live system. Calamares has no
# unattended mode, so this replays the install steps of the live system's
# own settings (/etc/calamares/settings.conf), in its order:
#
#   - The steps written in Python (mount, unpackfs, fstab, localecfg,
#     displaymanager, networkcfg, hwclock, packages, initramfscfg,
#     grubcfg, bootloader) are Calamares's own modules from the live
#     system, run with each one's configuration from the live system's
#     /etc/calamares/modules/. This file stands in for the part of
#     Calamares they talk to: the libcalamares module, with its global
#     storage (what earlier steps and the installer's pages chose) and
#     its helpers for running commands in the new system.
#   - The steps written in C++ (partition, machineid, luksbootkeyfile,
#     locale, keyboard, users, shellprocess, initramfs) are done here as
#     Calamares 3.3.14's code does them, with the answers a user would
#     give on its pages: the whole disk erased, one ext4 partition, BIOS
#     boot (the VM has no UEFI firmware), US English, the test user
#     logged in automatically. shellprocess runs LCOS's own commands from
#     its configuration.
#
# The last step, umount, is left to install.sh, which readies the new
# system for the harness first. The new system's mount point is left in
# /run/e2e-root for it.
#
# Usage: install.py <hostname>  (the test user's password on stdin)

import glob
import importlib.util
import os
import subprocess
import sys
import types

import yaml

DISK = "/dev/sda"
PART = DISK + "1"
USER = "e2e"
FULLNAME = "OhMyDebn Tester"
TIMEZONE = "America/New_York"   # Calamares's default location
LANG = "en_US.UTF-8"
ETC = "/etc/calamares"
MODULES = glob.glob("/usr/lib/*/calamares/modules")[0]


def log(*args):
    print("e2e:", *args, flush=True)


def load_yaml(path):
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return yaml.safe_load(f) or {}


# --- The libcalamares stand-in ------------------------------------------------

class GlobalStorage:
    def __init__(self):
        self.data = {}

    def value(self, key):
        return self.data.get(key)

    def insert(self, key, value):
        self.data[key] = value

    def contains(self, key):
        return key in self.data

    def remove(self, key):
        self.data.pop(key, None)

    def keys(self):
        return list(self.data.keys())


gs = GlobalStorage()


def _run(args, callback=None, stdin=None):
    """Runs args, giving each line of output to callback (a function or a
    list) and copying it to the log. Returns the exit code."""
    if isinstance(args, str):
        args = ["/bin/sh", "-c", args]
    p = subprocess.Popen(args, stdin=subprocess.PIPE if stdin is not None else subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                         errors="replace")
    if stdin is not None:
        p.stdin.write(stdin)
        p.stdin.close()
    for line in p.stdout:
        line = line.rstrip("\n")
        if callback is None:
            print("  " + line, flush=True)
        elif isinstance(callback, list):
            callback.append(line)
        else:
            callback(line)
    return p.wait()


def _in_target(args):
    if isinstance(args, str):
        args = ["/bin/sh", "-c", args]
    return ["chroot", gs.value("rootMountPoint")] + list(args)


def target_env_call(args, stdin=None, timeout=0):
    return _run(_in_target(args), stdin=stdin)


def check_target_env_call(args, stdin=None, timeout=0):
    rc = target_env_call(args, stdin, timeout)
    if rc != 0:
        raise subprocess.CalledProcessError(rc, args)
    return rc


def target_env_process_output(args, callback=None, stdin=None, timeout=0):
    rc = _run(_in_target(args), callback, stdin)
    if rc != 0:
        raise subprocess.CalledProcessError(rc, args)
    return 0


def host_env_process_output(args, callback=None, stdin=None, timeout=0):
    rc = _run(args, callback, stdin)
    if rc != 0:
        raise subprocess.CalledProcessError(rc, args)
    return 0


def mount(device, mount_point, fstype=None, options=None):
    os.makedirs(mount_point, exist_ok=True)
    cmd = ["mount"]
    if fstype:
        cmd += ["-t", fstype]
    if options:
        cmd += ["-o", options]
    return _run(cmd + [device, mount_point])


job = types.ModuleType("libcalamares.job")
job.configuration = {}
job.setprogress = lambda progress: None
utils = types.ModuleType("libcalamares.utils")
utils.debug = lambda msg: print("  debug:", msg, flush=True)
utils.warning = lambda msg: print("  warning:", msg, flush=True)
utils.error = lambda msg: print("  error:", msg, flush=True)
utils.target_env_call = target_env_call
utils.check_target_env_call = check_target_env_call
utils.target_env_process_output = target_env_process_output
utils.host_env_process_output = host_env_process_output
utils.mount = mount
utils.gettext_path = lambda: None
utils.gettext_languages = lambda: []
libcalamares = types.ModuleType("libcalamares")
libcalamares.job = job
libcalamares.utils = utils
libcalamares.globalstorage = gs
sys.modules["libcalamares"] = libcalamares
sys.modules["libcalamares.job"] = job
sys.modules["libcalamares.utils"] = utils


def python_step(name):
    job.configuration = load_yaml(f"{ETC}/modules/{name}.conf")
    path = f"{MODULES}/{name}/main.py"
    spec = importlib.util.spec_from_file_location(f"calamares_{name}", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    result = module.run()
    if result is not None:
        raise SystemExit(f"e2e: step {name} failed: {result[0]}: {result[1]}")


# --- The steps written in C++ -------------------------------------------------

def out(*args):
    return subprocess.run(list(args), check=True, capture_output=True, text=True).stdout.strip()


def sh(*args):
    subprocess.run(list(args), check=True)


def target(*args):
    check_target_env_call(list(args))


def write_target(path, text):
    with open(gs.value("rootMountPoint") + path, "w") as f:
        f.write(text)


def partition():
    # Erase disk: a new MBR table, one ext4 partition for the whole disk,
    # flagged bootable, with GRUB in the disk's MBR.
    sh("wipefs", "-a", DISK)
    sh("parted", "-s", DISK, "mklabel", "msdos", "mkpart", "primary", "ext4", "1MiB", "100%",
       "set", "1", "boot", "on")
    sh("udevadm", "settle")
    sh("mkfs.ext4", "-F", "-q", PART)
    gs.insert("firmwareType", "bios")
    gs.insert("partitions", [{
        "device": PART, "mountPoint": "/", "fs": "ext4", "fsName": "ext4",
        "uuid": out("blkid", "-s", "UUID", "-o", "value", PART),
        "partuuid": out("blkid", "-s", "PARTUUID", "-o", "value", PART),
        "partlabel": "", "parttype": "", "partattrs": 0, "features": {},
        "claimed": True,
    }])
    gs.insert("bootLoader", {"installPath": DISK})


def machineid():
    # LCOS's machineid.conf: the D-Bus machine ID only (not systemd's,
    # which LCOS, with SysV init, doesn't use).
    conf = load_yaml(f"{ETC}/modules/machineid.conf")
    if conf.get("systemd"):
        sh("rm", "-f", gs.value("rootMountPoint") + "/etc/machine-id")
        sh("systemd-machine-id-setup", "--root=" + gs.value("rootMountPoint"))
    if conf.get("dbus"):
        sh("rm", "-f", gs.value("rootMountPoint") + "/var/lib/dbus/machine-id")
        target("dbus-uuidgen", "--ensure")


def luksbootkeyfile():
    pass  # no encrypted partition


def locale():
    target("rm", "-f", "/etc/localtime")
    target("ln", "-s", "/usr/share/zoneinfo/" + TIMEZONE, "/etc/localtime")


def keyboard():
    write_target("/etc/vconsole.conf", "KEYMAP=us\n")
    os.makedirs(gs.value("rootMountPoint") + "/etc/X11/xorg.conf.d", exist_ok=True)
    write_target("/etc/X11/xorg.conf.d/00-keyboard.conf",
                 'Section "InputClass"\n'
                 '        Identifier "system-keyboard"\n'
                 '        MatchIsKeyboard "on"\n'
                 '        Option "XkbLayout" "us"\n'
                 '        Option "XkbModel" "pc105"\n'
                 'EndSection\n')
    write_target("/etc/default/keyboard",
                 'XKBMODEL="pc105"\nXKBLAYOUT="us"\nXKBVARIANT=""\nBACKSPACE="guess"\n')


def users(hostname, password):
    conf = load_yaml(f"{ETC}/modules/users.conf")
    with open(gs.value("rootMountPoint") + "/etc/group") as f:
        have = {line.split(":")[0] for line in f}
    for group in conf.get("defaultGroups", []):
        if group["name"] not in have and not group.get("must_exist"):
            cmd = ["groupadd"] + (["--system"] if group.get("system") else []) + [group["name"]]
            target_env_call(cmd)
    target("useradd", "-m", "-U", "-s", "/bin/bash", "-c", FULLNAME, USER)
    groups = [g["name"] for g in conf.get("defaultGroups", [])]
    target("usermod", "-aG", ",".join(groups), USER)
    target("chown", "-R", f"{USER}:{USER}", f"/home/{USER}")
    # Calamares sets the password with usermod -p and its own crypt();
    # chpasswd hashes it the same way without it showing on a command line.
    check_target_env_call(["chpasswd"], stdin=f"{USER}:{password}\n")
    # No root password given: the root account is locked.
    target("usermod", "-p", "!", "root")
    write_target("/etc/hostname", hostname + "\n")
    if conf.get("hostname", {}).get("writeHostsFile", True):
        write_target("/etc/hosts",
                     "# Standard host addresses\n"
                     "127.0.0.1  localhost\n"
                     "::1        localhost ip6-localhost ip6-loopback\n"
                     "ff02::1    ip6-allnodes\n"
                     "ff02::2    ip6-allrouters\n"
                     "# This host address\n"
                     f"127.0.1.1  {hostname}\n")


def shellprocess():
    conf = load_yaml(f"{ETC}/modules/shellprocess.conf")
    for entry in conf.get("script", []):
        cmd = entry["command"] if isinstance(entry, dict) else entry
        if isinstance(entry, dict) and entry.get("name"):
            log("  " + entry["name"])
        cmd = cmd.replace("${USER}", USER).replace("${ROOT}", "/")
        ignore = cmd.startswith("-")
        if ignore:
            cmd = cmd[1:]
        args = ["/bin/sh", "-c", cmd]
        rc = _run(args if conf.get("dontChroot") else _in_target(args))
        if rc != 0 and not ignore:
            raise SystemExit(f"e2e: shellprocess command failed ({rc}): {cmd}")


def initramfs():
    conf = load_yaml(f"{ETC}/modules/initramfs.conf")
    target("update-initramfs", "-k", str(conf.get("kernel", "all")), "-c", "-t")


def main():
    hostname = sys.argv[1]
    password = sys.stdin.readline().strip()
    settings = load_yaml(f"{ETC}/settings.conf")
    branding = load_yaml(f"{ETC}/branding/{settings['branding']}/branding.desc")
    gs.insert("branding", branding.get("strings", {}))
    # What the installer's pages store: the user, autologin, the locale.
    gs.insert("username", USER)
    gs.insert("fullname", FULLNAME)
    gs.insert("hostname", hostname)
    gs.insert("autoLoginUser", USER)
    gs.insert("locale", "en")
    gs.insert("localeConf", {k: LANG for k in (
        "LANG", "LC_NUMERIC", "LC_TIME", "LC_MONETARY", "LC_PAPER", "LC_NAME",
        "LC_ADDRESS", "LC_TELEPHONE", "LC_MEASUREMENT", "LC_IDENTIFICATION")})
    gs.insert("locationRegion", TIMEZONE.split("/")[0])
    gs.insert("locationZone", TIMEZONE.split("/")[1])
    gs.insert("hasInternet", True)

    native = {
        "partition": partition, "machineid": machineid, "luksbootkeyfile": luksbootkeyfile,
        "locale": locale, "keyboard": keyboard, "users": lambda: users(hostname, password),
        "shellprocess": shellprocess, "initramfs": initramfs,
    }
    steps = [s for part in settings["sequence"] if "exec" in part for s in part["exec"]]
    for step in steps:
        if step == "umount":
            continue
        log(f"Calamares step: {step}")
        if step in native:
            native[step]()
        elif os.path.exists(f"{MODULES}/{step}/main.py"):
            python_step(step)
        else:
            raise SystemExit(f"e2e: no way to run Calamares step {step}")
    with open("/run/e2e-root", "w") as f:
        f.write(gs.value("rootMountPoint") + "\n")


if __name__ == "__main__":
    main()
