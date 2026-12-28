#!/usr/bin/python3
#
# Tests for bin/ohmydebn-aether-url-guard. Follows the same convention as
# test-python-pickers.py for testing ohmydebn's other GTK pickers:
# build_confirmation() is pure - no GTK, no subprocess, no filesystem access
# - so it's loaded and called directly, no display required. show_dialog()
# is the one function that touches GTK; it gets a single smoke test that a
# real window actually renders (title, centered, undecorated), skipped
# rather than failed when there's no DISPLAY.

import os
import sys
import time
from importlib.machinery import SourceFileLoader

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
BIN = os.path.join(REPO_ROOT, "bin")

TESTS_RUN = 0
TESTS_FAILED = 0


def check(desc, condition):
    global TESTS_RUN, TESTS_FAILED
    TESTS_RUN += 1
    if condition:
        print(f"  ok - {desc}")
    else:
        print(f"  FAIL - {desc}")
        TESTS_FAILED += 1


def check_eq(desc, actual, expected):
    global TESTS_RUN, TESTS_FAILED
    TESTS_RUN += 1
    if actual == expected:
        print(f"  ok - {desc}")
    else:
        print(f"  FAIL - {desc}")
        print(f"    expected: {expected!r}")
        print(f"    actual:   {actual!r}")
        TESTS_FAILED += 1


print("=== ohmydebn-aether-url-guard (pure logic) ===")
guard = SourceFileLoader("ohmydebn_aether_url_guard", os.path.join(BIN, "ohmydebn-aether-url-guard")).load_module()

KNOWN_HOST = guard.KNOWN_PAYLOAD_HOST

# --- Dangerous/malformed URLs are refused, never reach a confirm dialog ---
outcome = guard.build_confirmation("https://evil.example.com/x")
check_eq("wrong scheme is refused", outcome[0], "refuse")
check("wrong scheme message names the bad scheme", "https" in outcome[1])

outcome = guard.build_confirmation("aether://something-else?colors=https://x/y")
check_eq("wrong action is refused", outcome[0], "refuse")

outcome = guard.build_confirmation("aether://apply?mode=dark")
check_eq("no payload param is refused", outcome[0], "refuse")

# urlsplit raises on this (an unclosed "[" reads as a broken IPv6 host):
# refused with the dialog, not a traceback.
try:
    outcome = guard.build_confirmation("aether://[x")
except ValueError:
    outcome = ("raised",)
check_eq("a malformed link is refused, not raised", outcome[0], "refuse")

# --- A repeated parameter is refused: the dialog and Aether could each read
# a different one (dict() keeps the last, Aether may take the first) ---
outcome = guard.build_confirmation(
    f"aether://apply?colors=https://evil.example.com/x.json&colors=https://{KNOWN_HOST}/y.json"
)
check_eq("a repeated colors= is refused", outcome[0], "refuse")
check("the refusal names the repeated parameter", "colors=" in outcome[1])
outcome = guard.build_confirmation(
    f"aether://apply?colors=https://{KNOWN_HOST}/y.json&as_omarchy_theme=a&as_omarchy_theme=b"
)
check_eq("any repeated parameter is refused", outcome[0], "refuse")

# --- A known-good payload host: calm title, no warning marker ---
url = f"aether://apply?colors=https://{KNOWN_HOST}/omarchy-themes/x/colors.toml&silent=true&as_omarchy_theme=cool"
outcome = guard.build_confirmation(url)
check_eq("known host: build_confirmation approves showing a confirm dialog", outcome[0], "confirm")
_, title, body, forward_url = outcome
check("known host: title is the calm one, not the warning one", "Unrecognized theme source" not in title)
check("known host: theme name appears first, with a blank line after it", body.startswith("Installs as theme: cool\n\n"))
check("known host: payload host is shown with no warning marker", f"colors: {KNOWN_HOST}\n" in body and "⚠" not in body)
check("known host: the raw URL is included verbatim for review", url in body)
check_eq("known host: the URL Aether would receive is byte-for-byte unmodified", forward_url, url)

# --- A mismatched payload host: still confirmable, but flagged ---
url = "aether://apply?colors=https://evil.example.com/colors.toml&silent=true"
outcome = guard.build_confirmation(url)
check_eq("mismatched host: still returns confirm, not refuse (user's call)", outcome[0], "confirm")
_, title, body, _forward_url = outcome
check("mismatched host: title is the warning one", "Unrecognized theme source" in title)
check("mismatched host: the bad host is named explicitly", "evil.example.com" in body)
check("mismatched host: warning marker is present", "⚠" in body)

# --- No as_omarchy_theme=: no theme-name line, no stray leading blank line ---
url = f"aether://apply?colors=https://{KNOWN_HOST}/x/colors.toml"
outcome = guard.build_confirmation(url)
_, _title, body, _forward_url = outcome
check("no as_omarchy_theme=: no 'Installs as theme' line", "Installs as theme" not in body)
check("no as_omarchy_theme=: body doesn't start with a blank line", not body.startswith("\n"))

# --- external_theme=/wallpaper= are recognized as payload params too ---
outcome = guard.build_confirmation(f"aether://apply?external_theme=https://{KNOWN_HOST}/x.json")
check_eq("external_theme= alone is a valid payload", outcome[0], "confirm")
outcome = guard.build_confirmation(f"aether://apply?wallpaper=https://{KNOWN_HOST}/x.jpg")
check_eq("wallpaper= alone is a valid payload", outcome[0], "confirm")

# Aether needs the `omarchy` shim in /usr/share/ohmydebn/bin on PATH to
# apply anything; the guard puts it there before exec'ing Aether, since a
# browser-launched handler inherits whatever PATH the session gave the
# browser (on Raspberry Pi OS, one without it).
check_eq("PATH: bin dir is prepended when absent",
         guard.ensure_ohmydebn_bin_on_path("/usr/local/bin:/usr/bin"),
         "/usr/share/ohmydebn/bin:/usr/local/bin:/usr/bin")
check_eq("PATH: left alone when already present, wherever it sits",
         guard.ensure_ohmydebn_bin_on_path("/usr/bin:/usr/share/ohmydebn/bin:/bin"),
         "/usr/bin:/usr/share/ohmydebn/bin:/bin")
check_eq("PATH: a prefix that merely starts the same isn't a match",
         guard.ensure_ohmydebn_bin_on_path("/usr/share/ohmydebn/bin-old:/usr/bin"),
         "/usr/share/ohmydebn/bin:/usr/share/ohmydebn/bin-old:/usr/bin")
check_eq("PATH: empty PATH becomes just the bin dir",
         guard.ensure_ohmydebn_bin_on_path(""), "/usr/share/ohmydebn/bin")

print()
print("=== ohmydebn-aether-url-guard show_dialog() (real GTK, needs a display) ===")

if os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"):
    import re
    import subprocess
    import threading

    result_holder = {}

    def gtile_auto_tiling_active():
        """True when the live gTile@OhMyDebn extension is enabled with a
        tiling mode other than "off" - read from the same spice settings
        file Cinnamon does. OHMYDEBN_TEST_GTILE_SETTINGS overrides the
        path so the skip branch itself can be exercised."""
        import json
        path = os.environ.get(
            "OHMYDEBN_TEST_GTILE_SETTINGS",
            os.path.expanduser("~/.config/cinnamon/spices/gTile@OhMyDebn/gTile@OhMyDebn.json"),
        )
        try:
            with open(path) as fp:
                mode = json.load(fp).get("tiling-mode", {}).get("value", "off")
        except (OSError, ValueError):
            return False
        if mode == "off":
            return False
        enabled = subprocess.run(
            ["gsettings", "get", "org.cinnamon", "enabled-extensions"],
            capture_output=True, text=True, check=False,
        ).stdout
        return "gTile@OhMyDebn" in enabled

    def run_dialog():
        result_holder["clicked"] = guard.show_dialog("Test dialog title", "Test dialog body\nline two", ["Cancel", "Apply"])

    thread = threading.Thread(target=run_dialog, daemon=True)
    thread.start()
    time.sleep(1)

    window_id = subprocess.run(
        ["xdotool", "search", "--name", "Test dialog title"],
        capture_output=True, text=True, check=False,
    ).stdout.strip()
    check("a real window titled correctly actually appears on screen", bool(window_id))

    if window_id:
        wid = window_id.splitlines()[0]
        geom = dict(
            line.split("=", 1)
            for line in subprocess.run(
                ["xdotool", "getwindowgeometry", "--shell", wid],
                capture_output=True, text=True, check=False,
            ).stdout.splitlines()
            if "=" in line
        )
        check("window geometry is queryable (window is mapped, not just requested)", "WIDTH" in geom)

        # `xdotool getdisplaygeometry` reports the combined virtual screen
        # across every connected monitor, not the one monitor GTK actually
        # centers the dialog on - on a dual-monitor setup that's a
        # different rectangle whenever the dialog lands on the non-primary
        # monitor (confirmed live: two 2560x1440 monitors side by side,
        # dialog centered on the second one, combined-screen center off by
        # a full monitor width, well outside any sane tolerance). Find the
        # actual monitor rectangle the window's center falls in via xrandr
        # instead, and check centering against that.
        def monitor_rects():
            out = subprocess.run(
                ["xrandr", "--query"], capture_output=True, text=True, check=False
            ).stdout
            rects = []
            for line in out.splitlines():
                if " connected" not in line:
                    continue
                m = re.search(r"(\d+)x(\d+)\+(\d+)\+(\d+)", line)
                if m:
                    w, h, x, y = (int(g) for g in m.groups())
                    rects.append((x, y, w, h))
            return rects

        if "WIDTH" in geom:
            win_x, win_y = int(geom["X"]), int(geom["Y"])
            win_w, win_h = int(geom["WIDTH"]), int(geom["HEIGHT"])
            center_x = win_x + win_w / 2
            center_y = win_y + win_h / 2
            rects = monitor_rects()
            mon = next(
                ((x, y, w, h) for x, y, w, h in rects if x <= center_x < x + w and y <= center_y < y + h),
                None,
            )
            if mon and gtile_auto_tiling_active():
                # gTile's automatic tiling modes place every "interesting"
                # new window - and Cinnamon counts an app-less dialog like
                # this one as interesting - so under Traditional/Scrollable
                # tiling the dialog lands wherever the tiling tree puts it
                # (only centered by luck, when the tree happens to be
                # empty). That's the desktop's configuration, not a guard
                # bug: skip the placement check rather than fail on it.
                print("  (skip - gTile automatic tiling is on; window placement is tiling's, not GTK's)")
            elif mon:
                mon_x, mon_y, mon_w, mon_h = mon
                # A loose tolerance (10% of the monitor's size) - this is
                # checking real window-manager placement, not GTK's exact
                # requested position.
                check(
                    "window is centered on screen, not e.g. top-left corner",
                    abs(center_x - (mon_x + mon_w / 2)) < mon_w * 0.1
                    and abs(center_y - (mon_y + mon_h / 2)) < mon_h * 0.1,
                )

        # windowkill uses XKillClient, which forcibly drops the whole X
        # connection - since this test runs in-process with the dialog
        # thread, that takes the entire test process down with it (confirmed
        # the hard way: this used to be windowkill and the suite silently
        # died mid-run, right after this line, no traceback). Escape is what
        # the dialog's own key handler treats as "close" - same as a user
        # dismissing it - so this exercises the graceful path instead of a
        # destructive workaround.
        # A synthetic xdotool key/windowactivate reaching this exact window's
        # GTK event loop turned out to depend on WM-specific input-focus
        # quirks unrelated to the guard's own code (confirmed activate+key
        # simply never arrived here, in this environment) - GLib.idle_add is
        # the deterministic way to end the dialog's main loop from another
        # thread instead, and no less real a test: it's the same main-loop
        # shutdown path window.close()'s own "destroy" handler triggers.
        from gi.repository import GLib

        # Enter must pick Cancel, not Apply: the first button has the focus.
        focused = {}
        done = threading.Event()

        def read_focus():
            for win in guard.Gtk.Window.list_toplevels():
                if win.get_name() == "guard-window" and win.get_focus() is not None:
                    focused["label"] = win.get_focus().get_label()
            done.set()
            return False

        GLib.idle_add(read_focus)
        done.wait(timeout=2)
        check_eq("the first button (Cancel) has the keyboard focus", focused.get("label"), "Cancel")

        GLib.idle_add(guard.Gtk.main_quit)

    thread.join(timeout=2)
    check("dialog thread exits cleanly once its main loop is told to stop", not thread.is_alive())
else:
    print("  (skip - no DISPLAY/WAYLAND_DISPLAY available)")

# The theme name is shown in the dialog: one that could fake or hide its
# other lines is refused.
for what, name in (("line breaks", "Nord%0Awallpaper:%20wallpapers.hel1.your-objectstorage.com"),
                   ("a Unicode line separator", "Nord%E2%80%A8colors:%20x"),
                   ("text that reorders", "Nord%E2%80%AEx"),
                   ("too long a name", "N" * 101)):
    check_eq(f"theme name with {what}: refused",
             guard.build_confirmation(f"aether://apply?as_omarchy_theme={name}&wallpaper=https://evil.example/x.png")[0],
             "refuse")
outcome = guard.build_confirmation("aether://apply?as_omarchy_theme=Ros%C3%A9%20Pine&wallpaper=https://evil.example/x.png")
check_eq("theme name with an accent and a space: shown", outcome[0], "confirm")
check("theme name with an accent and a space: as it is", "Installs as theme: Rosé Pine" in outcome[2])
check_eq("payload_host: a host with a line separator isn't shown",
         guard.payload_host("https://evil.example\u2028colors/x"), "(unparsable)")

# A malformed picker-colors value keeps the default for that key: the
# guard's own parser used to raise, so the dialog never appeared and the
# Aether link silently did nothing.
import shutil  # noqa: E402
import tempfile  # noqa: E402

old_home = os.environ.get("HOME")
fake_home = tempfile.mkdtemp(prefix="ohmydebn-test-home-")
try:
    os.environ["HOME"] = fake_home
    colors_dir = os.path.join(fake_home, ".config", "ohmydebn", "current")
    os.makedirs(colors_dir)
    with open(os.path.join(colors_dir, "picker-colors"), "w", encoding="utf-8") as f:
        f.write("bg0=#zz1418\nbg1=#2e3440\n")
    colors = guard.load_theme_colors()
    check_eq("load_theme_colors: a malformed value keeps the default", colors["bg0"], "rgba(20, 20, 24, 0.949)")
    check_eq("load_theme_colors: a valid value applies", colors["bg1"], "rgba(46, 52, 64, 1.000)")
finally:
    os.environ["HOME"] = old_home if old_home is not None else ""
    shutil.rmtree(fake_home)

print()
print(f"{TESTS_RUN - TESTS_FAILED}/{TESTS_RUN} passed")
sys.exit(1 if TESTS_FAILED else 0)
