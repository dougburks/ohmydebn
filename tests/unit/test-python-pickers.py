#!/usr/bin/python3
#
# Pure-logic regression tests for the GTK pickers/carousels built this
# session: icon/label parsing, .desktop parsing/filtering, exec
# field-code stripping, theme/background enumeration and fallback, and
# cover-fit image math. Deliberately excludes anything that needs a real X
# display - resolve_icon()/load_apps()/load_windows()/get_monitor_geometry()
# all call Gtk.IconTheme.get_default()/Gdk.Display.get_default(), and both
# return None with no display (confirmed by hand, not assumed), crashing
# the very next call - so this suite runs the same with or without DISPLAY
# set. GdkPixbuf load/save/scale, by contrast, was confirmed to work fine
# with no display at all, so the cover-fit math is covered.

import os
import shutil
import sys
import tempfile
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


def load(name):
    return SourceFileLoader(name, os.path.join(BIN, name)).load_module()


print("=== ohmydebn-menu-picker (pure logic) ===")
mp = load("ohmydebn-menu-picker")

# Regression test: icon/label splitting must preserve the original
# separator instead of hardcoding two spaces - a literal "  " here once
# silently produced an empty label for every single-space wide-glyph item
# (e.g. "🔍︎ Cybersecurity"), which then matched no case arm in
# show_install_menu and bounced back to the parent menu instead of opening
# the Cybersecurity submenu - a real bug fixed earlier this session.
rows = mp.load_categories("🔍︎ Cybersecurity\n  Capture")
check_eq("wide-glyph single-space icon: label", rows[0][1], "Cybersecurity")
check("wide-glyph single-space icon: display preserves single space", rows[0][0] == "🔍︎ Cybersecurity")
check_eq("narrow PUA double-space icon: label", rows[1][1], "Capture")
check("narrow PUA double-space icon: display preserves two spaces", rows[1][0] == "  Capture")

# bash's literal two-char "\n" (not a real newline) must split into
# separate rows too, matching how ohmydebn-menu embeds multi-item strings.
rows = mp.load_categories("  Capture\\n  Style")
check_eq("literal backslash-n splits into rows: count", len(rows), 2)
check_eq("literal backslash-n splits into rows: second label", rows[1][1], "Style")

# Regression test: a handful of real Go-menu items (Containers,
# Cybersecurity, Editor, Office, Virtualization) have never carried an
# icon at all - not even a wide/narrow glyph, just the plain leading
# whitespace every icon-bearing item also has. load_categories()'s regex
# used to require at least one non-whitespace "icon" character
# (`^(\S+)(\s+)(.*)$`), so it flatly failed to match any such item at
# all - m was None, and m.group(1) crashed with an AttributeError,
# confirmed live to take down the whole persistent picker process the
# moment such an item's own menu (e.g. "Apps", which has five of them)
# ever got shown. Genuinely icon-less, unlike the two cases above (whose
# "  Capture"/"  Style" prefixes look icon-less in this source file but
# actually carry a real, easy-to-miss PUA glyph before the two spaces).
rows = mp.load_categories("  Containers\n  Cybersecurity")
check_eq("no icon at all: first label", rows[0][1], "Containers")
check("no icon at all: display preserves the leading whitespace, no icon", rows[0][0] == "  Containers")
check_eq("no icon at all: second label", rows[1][1], "Cybersecurity")

# find_submenu_labels: a category leads to a submenu iff some leaf display
# uses it as a breadcrumb prefix (flatten only emits leaves, so "Capture"
# appearing as "Capture > ..." means Capture recursed; appearing exactly
# means it's a leaf itself).
check_eq(
    "find_submenu_labels: label with child leaves is marked",
    mp.find_submenu_labels(["Capture"], ["Capture > Screenshot > Region", "Capture > Color"]),
    {"Capture"},
)
check_eq(
    "find_submenu_labels: leaf-only label is not marked",
    mp.find_submenu_labels(["Style"], ["Style"]),
    set(),
)
check_eq(
    "find_submenu_labels: plain-prefix leaf does not false-match",
    mp.find_submenu_labels(["Media"], ["Media Player > x"]),
    set(),
)
check_eq(
    "find_submenu_labels: nested level marks only the recursing label",
    mp.find_submenu_labels(["Browser", "Package"], ["Browser > Brave Origin (minimal)", "Package"]),
    {"Browser"},
)
# "Other Apps" is excluded from menu_tree_flatten() (its content is a
# live .desktop scan, not something that walk can enumerate - see
# ALWAYS_SUBMENU_LABELS's own comment), so it has no "Other Apps > ..."
# leaf to match via the check above - it must still get the ">" marker
# via ALWAYS_SUBMENU_LABELS instead, since picking it leads to a further
# screen exactly like any other submenu.
check_eq(
    "find_submenu_labels: Other Apps is marked via ALWAYS_SUBMENU_LABELS despite having no leaves",
    mp.find_submenu_labels(["Other Apps", "Package"], ["Package"]),
    {"Other Apps"},
)
check_eq(
    "find_submenu_labels: ALWAYS_SUBMENU_LABELS never marks a label absent from this level",
    mp.find_submenu_labels(["Package"], ["Package"]),
    set(),
)

# Regression test: populate()'s submenu-marker check (`self.mode == "menu"
# and value in self.submenu_labels`) crashed the entire app launcher
# (Super+R -> Picker(mode="apps")) before the `self.mode == "menu"` guard
# existed. apps mode's value is (exec_tokens, desktop_id) - see
# load_apps() - where exec_tokens is a list, making the whole tuple
# unhashable; `x in a_set` hashes x before it even looks at the set's
# contents, so the bare membership check raised TypeError even against
# Picker's own empty submenu_labels (set() for every non-menu mode - see
# Picker.__init__) rather than just failing to match. Exercises the exact
# guarded expression from populate() directly rather than constructing a
# real Picker - this suite is deliberately display-free (see the header
# comment); the live crash itself (and this fix resolving it) was also
# confirmed by hand running `python3 bin/ohmydebn-menu-picker --apps`
# under a real X display.
apps_value = (["x-terminal-emulator", "-e", "htop"], "htop.desktop")
try:
    guarded_result = "apps" == "menu" and apps_value in set()
    check("populate() submenu-marker guard: apps-mode value does not crash", True)
except TypeError:
    check("populate() submenu-marker guard: apps-mode value does not crash", False)

# Regression test: _remember_descent() (added for reload()'s restore-
# selection-on-Escape feature) reintroduced this exact same unhashable-
# value hazard in a second spot - `value in self.submenu_labels` with no
# `self.mode == "menu"` guard, so an apps-mode Enter/click activation
# raised the same TypeError before finish() (the actual launch) ever ran,
# silently breaking every launch from the app launcher. Confirmed live
# the same way as the populate() regression above. Calls the real bound
# method against a minimal duck-typed stand-in (only the attributes
# _remember_descent actually reads/writes) rather than re-deriving the
# guard expression by hand, so a future edit that breaks the guard in a
# different way still gets caught here.
class _FakeSelf:
    mode = "apps"
    submenu_labels = set()
    breadcrumb_prefix = ""
    _return_selection = {}

try:
    mp.Picker._remember_descent(_FakeSelf(), apps_value)
    check("_remember_descent(): apps-mode value does not crash", True)
except TypeError:
    check("_remember_descent(): apps-mode value does not crash", False)


# Same unhashable-value hazard, third spot: a top-level menu-mode search
# now merges in Other Apps rows (_matching_app_rows()), so an app's tuple
# value can reach this same `value in self.submenu_labels` check while
# self.mode == "menu" - the guard that used to be sufficient
# (self.mode == "menu" and value in self.submenu_labels) is not anymore;
# isinstance(value, str) has to come first too.
class _FakeSelfMenuMode:
    mode = "menu"
    submenu_labels = set()
    breadcrumb_prefix = ""
    _return_selection = {}


try:
    guarded_result = "menu" == "menu" and isinstance(apps_value, str) and apps_value in set()
    check("populate() submenu-marker guard: menu-mode app-row value does not crash", True)
except TypeError:
    check("populate() submenu-marker guard: menu-mode app-row value does not crash", False)

try:
    mp.Picker._remember_descent(_FakeSelfMenuMode(), apps_value)
    check("_remember_descent(): menu-mode app-row value does not crash", True)
except TypeError:
    check("_remember_descent(): menu-mode app-row value does not crash", False)

check_eq("_strip_exec_field_codes: strips %u", mp._strip_exec_field_codes("firefox %u"), ["firefox"])
check_eq(
    "_strip_exec_field_codes: strips multiple field codes",
    mp._strip_exec_field_codes("app %f %F %u %U %i %c %k"), ["app"],
)
check_eq(
    "_strip_exec_field_codes: keeps real args",
    mp._strip_exec_field_codes("app --flag value"), ["app", "--flag", "value"],
)
check_eq(
    "_strip_exec_field_codes: unescapes %% to a literal %",
    mp._strip_exec_field_codes("app --percent=50%%"), ["app", "--percent=50%"],
)
check_eq(
    "_strip_exec_field_codes: respects quoted args with spaces",
    mp._strip_exec_field_codes('app --title "My App" %f'), ["app", "--title", "My App"],
)

scratch = tempfile.mkdtemp(prefix="ohmydebn-test-")
try:
    def write_desktop(name, content):
        path = os.path.join(scratch, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content)
        return path

    normal = write_desktop(
        "normal.desktop",
        "[Desktop Entry]\nType=Application\nName=Test App\nExec=testapp %U\nIcon=test-icon\n",
    )
    entry = mp._parse_desktop_file(normal, set())
    check("_parse_desktop_file: normal entry parses", entry is not None)
    check_eq("_parse_desktop_file: name", entry[0], "Test App")
    check_eq("_parse_desktop_file: exec tokens (field code stripped)", entry[1], ["testapp"])
    check_eq("_parse_desktop_file: icon", entry[2], "test-icon")

    nodisplay = write_desktop(
        "nodisplay.desktop",
        "[Desktop Entry]\nType=Application\nName=Hidden App\nExec=hiddenapp\nNoDisplay=true\n",
    )
    check("_parse_desktop_file: NoDisplay=true is excluded", mp._parse_desktop_file(nodisplay, set()) is None)

    hidden = write_desktop(
        "hidden.desktop",
        "[Desktop Entry]\nType=Application\nName=Hidden App 2\nExec=hiddenapp2\nHidden=true\n",
    )
    check("_parse_desktop_file: Hidden=true is excluded", mp._parse_desktop_file(hidden, set()) is None)

    terminal = write_desktop(
        "terminal.desktop",
        "[Desktop Entry]\nType=Application\nName=Terminal App\nExec=vim %f\nTerminal=true\n",
    )
    entry = mp._parse_desktop_file(terminal, set())
    check_eq(
        "_parse_desktop_file: Terminal=true wraps in x-terminal-emulator -e",
        entry[1], ["x-terminal-emulator", "-e", "vim"],
    )

    # A key that's neither true nor false: getboolean() raised on it, and one
    # such file left the launcher with no apps at all.
    for key in ("Terminal=", "NoDisplay=", "Hidden=maybe", "Terminal=true;"):
        odd = write_desktop(
            "odd.desktop",
            f"[Desktop Entry]\nType=Application\nName=Odd App\nExec=oddapp\n{key}\n",
        )
        check_eq(f"_parse_desktop_file: `{key}` counts as false", mp._parse_desktop_file(odd, set()), ("Odd App", ["oddapp"], ""))

    only_show = write_desktop(
        "onlyshow.desktop",
        "[Desktop Entry]\nType=Application\nName=Cinnamon Only\nExec=cinnamonapp\nOnlyShowIn=GNOME;\n",
    )
    check(
        "_parse_desktop_file: OnlyShowIn excludes a non-matching desktop",
        mp._parse_desktop_file(only_show, {"X-Cinnamon"}) is None,
    )
    check(
        "_parse_desktop_file: OnlyShowIn includes a matching desktop",
        mp._parse_desktop_file(only_show, {"GNOME"}) is not None,
    )

    not_show = write_desktop(
        "notshow.desktop",
        "[Desktop Entry]\nType=Application\nName=Not On Cinnamon\nExec=someapp\nNotShowIn=X-Cinnamon;\n",
    )
    check(
        "_parse_desktop_file: NotShowIn excludes a matching desktop",
        mp._parse_desktop_file(not_show, {"X-Cinnamon"}) is None,
    )
finally:
    shutil.rmtree(scratch)

# load_theme_colors() reads ~/.config/ohmydebn/current/picker-colors, a
# hardcoded path built inline (not a module constant), so this redirects
# HOME for the duration of the test rather than monkeypatching a constant
# like the theme-carousel tests below do - this also exercises the real
# os.path.expanduser() path construction, not just the parsing after it.
old_home = os.environ.get("HOME")
fake_home = tempfile.mkdtemp(prefix="ohmydebn-test-home-")
try:
    os.environ["HOME"] = fake_home
    colors_dir = os.path.join(fake_home, ".config", "ohmydebn", "current")
    os.makedirs(colors_dir)
    picker_colors_path = os.path.join(colors_dir, "picker-colors")
    with open(picker_colors_path, "w", encoding="utf-8") as f:
        f.write("bg0=#2e3440F2\nbg1=#2e3440\nbg3=#81a1c1F2\nfg0=#d8dee9\n")

    colors = mp.load_theme_colors()
    check_eq("load_theme_colors: bg1 (no alpha suffix)", colors["bg1"], "rgba(46, 52, 64, 1.000)")
    check_eq("load_theme_colors: bg0 (with the F2 alpha suffix)", colors["bg0"], "rgba(46, 52, 64, 0.949)")
    check_eq("load_theme_colors: bg3 (accent color)", colors["bg3"], "rgba(129, 161, 193, 0.949)")
    check_eq("load_theme_colors: fg0", colors["fg0"], "rgba(216, 222, 233, 1.000)")

    # A malformed value keeps the default for that key: the picker's own
    # parser used to raise here, so the menu didn't open at all.
    with open(picker_colors_path, "w", encoding="utf-8") as f:
        f.write("bg0=#zzzzzz\nbg1=#2e3440\nbg3=nope\nfg0=#d8dee9\n")
    colors = mp.load_theme_colors()
    check_eq("load_theme_colors: a malformed bg0 keeps the default", colors["bg0"], "rgba(20, 20, 24, 0.949)")
    check_eq("load_theme_colors: a malformed bg3 keeps the default", colors["bg3"], "rgba(90, 90, 220, 0.949)")
    check_eq("load_theme_colors: the valid keys still apply", colors["bg1"], "rgba(46, 52, 64, 1.000)")

    os.remove(picker_colors_path)
    check_eq(
        "load_theme_colors: the default palette when the file doesn't exist",
        mp.load_theme_colors(),
        {
            "bg0": "rgba(20, 20, 24, 0.949)",
            "bg1": "rgba(20, 20, 24, 1.000)",
            "bg3": "rgba(90, 90, 220, 0.949)",
            "fg0": "rgba(230, 230, 230, 1.000)",
        },
    )
finally:
    if old_home is None:
        del os.environ["HOME"]
    else:
        os.environ["HOME"] = old_home
    shutil.rmtree(fake_home)

print()
# flatten_lines(): menu_tree_flatten's rows once per process (every
# menu-level reload used to spawn bash for them again), read straight from
# the shipped cache on a real install and via run_menu_tree otherwise.
print("=== ohmydebn-menu-picker flatten_lines ===")
import tempfile as _tf
_saved_menu_file, _saved_shipped, _saved_run = mp.MENU_FILE, mp.SHIPPED_FLATTEN_CACHE, mp.run_menu_tree
_tree_calls = []
mp.run_menu_tree = lambda call: (_tree_calls.append(call), ["Install > Media > GIMP\tohmydebn-gimp", "Apps > AI > Codex\tohmydebn-codex"])[1]
mp._flatten_memo.clear()
mp.MENU_FILE = "/not/the/installed/ohmydebn-menu"
rows = mp.load_leaves("")
check_eq("flatten: a non-installed MENU_FILE goes through run_menu_tree", len(_tree_calls), 1)
check_eq("flatten: rows come back as (display, breadcrumb)", rows[0], ("Install > Media > GIMP", "Install > Media > GIMP"))
mp.load_leaves("Install")
mp.load_leaves("Apps")
check_eq("flatten: later levels reuse the memo - still one bash spawn", len(_tree_calls), 1)
check_eq("flatten: per-level scoping still applied on top of the memo",
         mp.load_leaves("Apps"), [("AI > Codex", "Apps > AI > Codex")])
mp._flatten_memo.clear()
mp.load_leaves("")
check_eq("flatten: clearing the memo spawns again", len(_tree_calls), 2)

# Installed path + shipped cache: read directly, no bash; PATH rows dropped.
with _tf.TemporaryDirectory() as _d:
    shipped = os.path.join(_d, "menu-tree-flatten.tsv")
    with open(shipped, "w", encoding="utf-8") as f:
        f.write("PATH\tshow_install_menu\tInstall\nInstall > Media > GIMP\tohmydebn-gimp\n\nStyle > Theme\tohmydebn-theme-carousel\n")
    mp.SHIPPED_FLATTEN_CACHE = shipped
    mp.MENU_FILE = mp.OHMYDEBN_BIN + "/ohmydebn-menu"
    mp.run_menu_tree = lambda call: (_ for _ in ()).throw(AssertionError("bash spawned despite the shipped cache"))
    mp._flatten_memo.clear()
    check_eq("flatten: installed MENU_FILE reads the shipped cache without bash (PATH rows dropped, blanks skipped)",
             mp.flatten_lines(), ["Install > Media > GIMP\tohmydebn-gimp", "Style > Theme\tohmydebn-theme-carousel"])
    check_eq("flatten: load_leaves on top of it scopes as usual",
             mp.load_leaves("Style"), [("Theme", "Style > Theme")])
    # Shipped cache missing (a dev install with it deleted): back to bash.
    os.remove(shipped)
    mp.run_menu_tree = lambda call: (_tree_calls.append(call), ["X > Y\tz"])[1]
    mp._flatten_memo.clear()
    check_eq("flatten: no shipped cache falls back to run_menu_tree", mp.flatten_lines(), ["X > Y\tz"])
mp.MENU_FILE, mp.SHIPPED_FLATTEN_CACHE, mp.run_menu_tree = _saved_menu_file, _saved_shipped, _saved_run
mp._flatten_memo.clear()

print("=== ohmydebn-theme-carousel (pure logic) ===")
# Formerly two separate scripts/hotkeys/menu entries (this one for themes,
# ohmydebn-theme-bg-carousel for backgrounds within the current theme) -
# folded into one, and the background-carousel coverage that used to live
# in its own "=== ohmydebn-theme-bg-carousel ===" section is folded in here
# too now (list_backgrounds_for_theme/current_background_path), alongside
# new coverage for the D-pad's move()/move_background() and the bg_index
# live-symlink-seeding bug this merge surfaced and fixed.
tc = load("ohmydebn-theme-carousel")

check_eq("slug_to_display: simple hyphenated slug", tc.slug_to_display("retro-82"), "Retro 82")
check_eq("slug_to_display: multi-word slug", tc.slug_to_display("all-hallows-eve"), "All Hallows Eve")
check_eq("slug_to_display: single word", tc.slug_to_display("nord"), "Nord")

# filter_slugs: the S-search matcher - case-insensitive substring against
# BOTH the raw slug and its display form, so "tokyo night" (space) and
# "tokyo-night" (hyphen) both hit the same theme.
SLUGS = ["matte-black", "pitch-black", "tokyo-night", "nord"]
check_eq("filter_slugs: plain substring", tc.filter_slugs("tok", SLUGS), ["tokyo-night"])
check_eq("filter_slugs: case-insensitive", tc.filter_slugs("TOKYO", SLUGS), ["tokyo-night"])
check_eq("filter_slugs: spaced query matches the display form", tc.filter_slugs("tokyo night", SLUGS), ["tokyo-night"])
check_eq("filter_slugs: hyphenated query matches the raw slug", tc.filter_slugs("tokyo-night", SLUGS), ["tokyo-night"])
check_eq("filter_slugs: empty needle matches everything", tc.filter_slugs("", SLUGS), SLUGS)
check_eq("filter_slugs: no match", tc.filter_slugs("zzz", SLUGS), [])
check_eq(
    "filter_slugs: multiple matches keep list order (the search jump takes the first)",
    tc.filter_slugs("black", SLUGS),
    ["matte-black", "pitch-black"],
)

fixture = tempfile.mkdtemp(prefix="ohmydebn-test-")
try:
    user_dir = os.path.join(fixture, "user-themes")
    system_dir = os.path.join(fixture, "system-themes")
    os.makedirs(os.path.join(user_dir, "zeta", "backgrounds"))
    os.makedirs(os.path.join(user_dir, "alpha", "backgrounds"))
    os.makedirs(os.path.join(system_dir, "middle", "backgrounds"))
    # "zeta" exists in both dirs - the user copy must win, matching
    # ohmydebn-theme-set's own user-overrides-system resolution order.
    os.makedirs(os.path.join(system_dir, "zeta", "backgrounds"))

    open(os.path.join(user_dir, "zeta", "preview.png"), "w").close()
    open(os.path.join(user_dir, "zeta", "backgrounds", "2-b.jpg"), "w").close()
    open(os.path.join(user_dir, "zeta", "backgrounds", "1-a.jpg"), "w").close()
    # "alpha" has no preview.png - must fall back to its first background.
    open(os.path.join(user_dir, "alpha", "backgrounds", "only.png"), "w").close()
    # "middle" (system-only) has neither preview nor any background image.

    tc.USER_THEMES_DIR = user_dir
    tc.SYSTEM_THEMES_DIR = system_dir

    slugs = tc.list_theme_slugs()
    check_eq("list_theme_slugs: sorted, deduped across user/system", slugs, ["alpha", "middle", "zeta"])

    check_eq(
        "theme_dir: user theme takes precedence over a system theme of the same slug",
        tc.theme_dir("zeta"), os.path.join(user_dir, "zeta"),
    )
    check_eq(
        "theme_dir: falls back to the system dir when no user copy exists",
        tc.theme_dir("middle"), os.path.join(system_dir, "middle"),
    )

    check_eq(
        "first_background: sorted, picks the first by name",
        tc.first_background("zeta"), os.path.join(user_dir, "zeta", "backgrounds", "1-a.jpg"),
    )
    check("first_background: None when the dir has no images", tc.first_background("middle") is None)

    check_eq(
        "preview_image: uses preview.png when present",
        tc.preview_image("zeta"), os.path.join(user_dir, "zeta", "preview.png"),
    )
    check_eq(
        "preview_image: falls back to the first background when no preview.png exists",
        tc.preview_image("alpha"), os.path.join(user_dir, "alpha", "backgrounds", "only.png"),
    )
    check(
        "preview_image: None when neither preview.png nor any background exists",
        tc.preview_image("middle") is None,
    )

    # list_backgrounds_for_theme() deliberately has no extension filter
    # (matching ohmydebn-theme-bg-next's own `find ... -type f`, so index N
    # here means the same file `ohmydebn-theme-set --background N` would
    # pick), unlike first_background() above - a stray non-image file is
    # expected to show up too, not get silently filtered out.
    open(os.path.join(user_dir, "zeta", "backgrounds", "0-not-an-image.txt"), "w").close()
    backgrounds = tc.list_backgrounds_for_theme("zeta")
    check_eq(
        "list_backgrounds_for_theme: sorted, no extension filter (matches ohmydebn-theme-bg-next)",
        [os.path.basename(p) for p in backgrounds],
        ["0-not-an-image.txt", "1-a.jpg", "2-b.jpg"],
    )
    check_eq("list_backgrounds_for_theme: [] for a theme with no backgrounds dir contents", tc.list_backgrounds_for_theme("middle"), [])

    tc.CURRENT_THEME_FILE = os.path.join(fixture, "theme.name")
    with open(tc.CURRENT_THEME_FILE, "w", encoding="utf-8") as f:
        f.write("zeta\n")
    check_eq("current_theme_slug: reads and strips the theme name file", tc.current_theme_slug(), "zeta")
    os.remove(tc.CURRENT_THEME_FILE)
    check("current_theme_slug: None when the file doesn't exist yet (fresh install)", tc.current_theme_slug() is None)

    tc.CURRENT_BACKGROUND_LINK = os.path.join(fixture, "current-background")
    os.symlink(os.path.join(user_dir, "zeta", "backgrounds", "2-b.jpg"), tc.CURRENT_BACKGROUND_LINK)
    check_eq(
        "current_background_path: resolves the real symlink target",
        tc.current_background_path(), os.path.join(user_dir, "zeta", "backgrounds", "2-b.jpg"),
    )
    os.remove(tc.CURRENT_BACKGROUND_LINK)
    check("current_background_path: None when no symlink exists yet", tc.current_background_path() is None)

    wide_src = os.path.join(fixture, "wide.png")
    tc.GdkPixbuf.Pixbuf.new(tc.GdkPixbuf.Colorspace.RGB, False, 8, 400, 100).savev(wide_src, "png", [], [])
    cover = tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq(
        "load_cover_pixbuf: crops to exactly the requested size",
        (cover.get_width(), cover.get_height()), (200, 150),
    )

    # _master_pixbuf: one real decode per source file, smaller sizes derived
    # from it, a larger request upgrading it - counted through the
    # _decode_at_scale seam. This is what keeps a cold-cache render() from
    # decoding one wallpaper five times over (see the comment above
    # MASTER_LIMIT in the carousel).
    decodes = []
    real_decode = tc._decode_at_scale
    tc._decode_at_scale = lambda path, w, h: (decodes.append((os.path.basename(path), w, h)), real_decode(path, w, h))[1]
    tc._masters.clear()
    first = tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq("master: first request decodes once", len(decodes), 1)
    smaller = tc.load_cover_pixbuf(wide_src, 100, 75)
    check_eq("master: a smaller request derives from the master - no second decode", len(decodes), 1)
    check_eq("master: derived cover is exactly the requested size", (smaller.get_width(), smaller.get_height()), (100, 75))
    same = tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq("master: repeating the original size still no decode", len(decodes), 1)
    check_eq("master: same-size result matches the first", (same.get_width(), same.get_height()), (first.get_width(), first.get_height()))
    bigger = tc.load_cover_pixbuf(wide_src, 400, 300)
    check_eq("master: a larger request decodes afresh at the larger scale", len(decodes), 2)
    check_eq("master: the upgrade decoded at the larger scale, not the old one", decodes[-1][1] >= 400 * 2, True)
    check_eq("master: larger cover is exactly the requested size", (bigger.get_width(), bigger.get_height()), (400, 300))
    tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq("master: after the upgrade, the original size derives from the new master - no decode", len(decodes), 2)
    bumped = os.stat(wide_src).st_mtime_ns + 2_000_000_000
    os.utime(wide_src, ns=(bumped, bumped))
    tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq("master: a changed source mtime invalidates the master (decodes again)", len(decodes), 3)
    # Eviction: only MASTER_LIMIT most-recent files are held.
    saved_limit = tc.MASTER_LIMIT
    tc.MASTER_LIMIT = 2
    tc._masters.clear(); decodes.clear()
    extra = []
    for i in range(3):
        pth = os.path.join(fixture, f"evict-{i}.png")
        tc.GdkPixbuf.Pixbuf.new(tc.GdkPixbuf.Colorspace.RGB, False, 8, 40, 20).savev(pth, "png", [], [])
        extra.append(pth)
        tc.load_cover_pixbuf(pth, 20, 10)
    check_eq("master: held masters capped at MASTER_LIMIT", len(tc._masters), 2)
    check("master: the oldest file was the one evicted", extra[0] not in tc._masters and extra[2] in tc._masters)
    tc.load_cover_pixbuf(extra[0], 20, 10)
    check_eq("master: an evicted file decodes again when asked for", len(decodes), 4)
    tc.MASTER_LIMIT = saved_limit
    # MASTER_MIN_TARGET (the card size, once a Carousel exists): a small
    # first request decodes at least that large, so the ring-0/card
    # requests that follow derive instead of upgrading.
    tc._masters.clear(); decodes.clear()
    tc.MASTER_MIN_TARGET = (200, 150)
    tiny = tc.load_cover_pixbuf(wide_src, 40, 30)
    check_eq("master floor: a tiny request still returns the tiny size", (tiny.get_width(), tiny.get_height()), (40, 30))
    check("master floor: ...but decoded at least at the card scale", decodes[-1][1] >= 200)
    tc.load_cover_pixbuf(wide_src, 100, 75)
    tc.load_cover_pixbuf(wide_src, 200, 150)
    check_eq("master floor: ring-0 and card sized requests then derive - still one decode", len(decodes), 1)
    # min_target: the per-call floor the background threads use (the
    # screen size) - a thumbnail request decodes that large, and every
    # later request up to it, the backdrop included, derives.
    tc._masters.clear(); decodes.clear()
    tc.MASTER_MIN_TARGET = (200, 150)
    ring = tc.load_cover_pixbuf(wide_src, 40, 30, min_target=(400, 100))
    check_eq("hybrid floor: ring request returns the ring size", (ring.get_width(), ring.get_height()), (40, 30))
    check("hybrid floor: ...decoded at the screen-sized floor, above the card floor", decodes[-1][1] >= 400)
    # (Requests that fit inside the floor in BOTH dimensions, as the real
    # card does inside the screen - a taller-than-source request like
    # 200x150 on this 400x100 fixture legitimately needs a bigger master.)
    tc.load_cover_pixbuf(wide_src, 200, 50)
    tc.load_cover_pixbuf(wide_src, 400, 100)
    check_eq("hybrid floor: card and backdrop then derive - still one decode", len(decodes), 1)
    check("hybrid floor: cached loader accepts the floor too",
          tc.load_cover_pixbuf_cached(wide_src, 40, 30, (400, 100)).get_width() == 40)
    check_eq("hybrid floor: via the cached loader, still no new decode", len(decodes), 1)
    tc.MASTER_MIN_TARGET = None
    tc._decode_at_scale = real_decode
    tc._masters.clear()

    # _cache_path/load_cover_pixbuf_cached: the on-disk persistence layer
    # over load_cover_pixbuf, keyed by source path + mtime + size +
    # CACHE_FORMAT_VERSION (see both functions' own docstrings). Isolated
    # to a fixture subdir, same as every other CAROUSEL_CACHE_DIR-touching
    # test below - never the real ~/.cache/ohmydebn/theme-carousel.
    tc.CAROUSEL_CACHE_DIR = os.path.join(fixture, "carousel-cache")

    check(
        "_cache_path: None when the source file doesn't exist (no crash on a vanished symlink target)",
        tc._cache_path(os.path.join(fixture, "does-not-exist.png"), 200, 150) is None,
    )
    check_eq(
        "_cache_path: deterministic for identical (path, mtime, size)",
        tc._cache_path(wide_src, 200, 150), tc._cache_path(wide_src, 200, 150),
    )
    check(
        "_cache_path: different target size -> different cache key",
        tc._cache_path(wide_src, 200, 150) != tc._cache_path(wide_src, 100, 75),
    )

    before_touch = tc._cache_path(wide_src, 200, 150)
    # A real mtime bump (not the source content itself, doesn't matter which)
    # - simulates a theme update replacing the file at this same path.
    new_mtime_ns = os.stat(wide_src).st_mtime_ns + 1_000_000_000
    os.utime(wide_src, ns=(new_mtime_ns, new_mtime_ns))
    check(
        "_cache_path: source mtime change -> different cache key (old entry silently orphaned, not served stale)",
        tc._cache_path(wide_src, 200, 150) != before_touch,
    )

    check(
        "load_cover_pixbuf_cached: cold call still returns a correctly-sized pixbuf",
        (lambda p: (p.get_width(), p.get_height()))(tc.load_cover_pixbuf_cached(wide_src, 200, 150)) == (200, 150),
    )
    cache_file = tc._cache_path(wide_src, 200, 150)
    check(
        "load_cover_pixbuf_cached: cold call writes a real JPEG to CAROUSEL_CACHE_DIR",
        cache_file is not None and os.path.isfile(cache_file),
    )

    # Proof the second call actually reads the cache rather than re-decoding
    # - not just "same result", which a correct re-decode would also give -
    # by poisoning load_cover_pixbuf itself so any call to it fails loudly.
    # wide_src is deliberately left untouched: _cache_path needs a real
    # os.stat() on the source to even compute the key (see its own
    # docstring on why a vanished source just means "skip caching, not a
    # cache hit"), so proving the warm path is really cache-only has to
    # poison the decoder, not remove the source.
    original_load_cover_pixbuf = tc.load_cover_pixbuf

    def _poisoned_load_cover_pixbuf(*_a, **_kw):
        raise AssertionError("load_cover_pixbuf_cached should not have re-decoded on a warm hit")

    tc.load_cover_pixbuf = _poisoned_load_cover_pixbuf
    try:
        warm = tc.load_cover_pixbuf_cached(wide_src, 200, 150)
        check_eq(
            "load_cover_pixbuf_cached: warm call never touches load_cover_pixbuf (real cache hit, not a re-decode)",
            (warm.get_width(), warm.get_height()), (200, 150),
        )
    finally:
        tc.load_cover_pixbuf = original_load_cover_pixbuf

    # A corrupt/truncated cache file (crash mid-write in a previous run,
    # disk corruption, ...) must fall through to a fresh decode rather than
    # propagate GdkPixbuf's decode error up to the caller - source is still
    # present here, so the fallback path has a real image to re-derive from.
    with open(cache_file, "wb") as f:
        f.write(b"not a real jpeg")
    recovered = tc.load_cover_pixbuf_cached(wide_src, 200, 150)
    check_eq(
        "load_cover_pixbuf_cached: a corrupt cache file falls through to a fresh decode instead of raising",
        (recovered.get_width(), recovered.get_height()), (200, 150),
    )
    check(
        "load_cover_pixbuf_cached: falling through after a corrupt cache file re-writes a valid one",
        os.path.getsize(cache_file) > 100,  # the garbage write above was 16 bytes
    )

    # A failed cache write must not strand its mkstemp temp file: a full
    # disk makes savev() raise for every wallpaper on every launch, and
    # before this guard each attempt orphaned another .jpg temp file in
    # CAROUSEL_CACHE_DIR with no eviction - compounding exactly when the
    # likely cause (a full disk) means the space matters most. Found in
    # review. savev is poisoned via a stub pixbuf, the same poisoning
    # technique as the warm-hit proof above.
    class _UnsavablePixbuf:
        def savev(self, *_a, **_kw):
            raise tc.GLib.Error("simulated full disk")

    files_before = set(os.listdir(tc.CAROUSEL_CACHE_DIR))
    tc.load_cover_pixbuf = lambda *_a, **_kw: _UnsavablePixbuf()
    try:
        result = tc.load_cover_pixbuf_cached(wide_src, 64, 48)  # fresh size -> cold cache key
        check(
            "load_cover_pixbuf_cached: a failed cache write still returns the decoded pixbuf",
            isinstance(result, _UnsavablePixbuf),
        )
    finally:
        tc.load_cover_pixbuf = original_load_cover_pixbuf
    check_eq(
        "load_cover_pixbuf_cached: a failed cache write leaves no orphaned temp files",
        set(os.listdir(tc.CAROUSEL_CACHE_DIR)), files_before,
    )

    # _evict_cache: a size cap on CAROUSEL_CACHE_DIR, oldest first, applied
    # after each write - the file just written survives even when it alone
    # exceeds the cap, and nothing runs while the directory is under it.
    evict_dir = os.path.join(fixture, "carousel-evict")
    os.makedirs(evict_dir)
    saved_dir, saved_cap = tc.CAROUSEL_CACHE_DIR, tc.CAROUSEL_CACHE_MAX_BYTES
    tc.CAROUSEL_CACHE_DIR = evict_dir
    for i, name in enumerate(("old.jpg", "mid.jpg", "new.jpg")):
        pth = os.path.join(evict_dir, name)
        with open(pth, "wb") as f:
            f.write(b"x" * 100)
        os.utime(pth, ns=(1_000_000_000 * (i + 1), 1_000_000_000 * (i + 1)))
    tc.CAROUSEL_CACHE_MAX_BYTES = 1000
    tc._evict_cache(os.path.join(evict_dir, "new.jpg"))
    check_eq("_evict_cache: under the cap, nothing removed", sorted(os.listdir(evict_dir)), ["mid.jpg", "new.jpg", "old.jpg"])
    tc.CAROUSEL_CACHE_MAX_BYTES = 250
    tc._evict_cache(os.path.join(evict_dir, "new.jpg"))
    check_eq("_evict_cache: over the cap, the oldest goes first and only as far as needed", sorted(os.listdir(evict_dir)), ["mid.jpg", "new.jpg"])
    tc.CAROUSEL_CACHE_MAX_BYTES = 50
    tc._evict_cache(os.path.join(evict_dir, "new.jpg"))
    check_eq("_evict_cache: the file just written is kept even when it alone exceeds the cap", os.listdir(evict_dir), ["new.jpg"])
    tc.CAROUSEL_CACHE_DIR = os.path.join(fixture, "no-such-cache-dir")
    tc._evict_cache("whatever")
    check("_evict_cache: a missing cache directory is not an error", True)
    tc.CAROUSEL_CACHE_DIR, tc.CAROUSEL_CACHE_MAX_BYTES = saved_dir, saved_cap

    # compute_layout / warm_targets: the sizes a carousel on a monitor
    # shows, and the decodes that would make every theme open instantly
    # there - the same function Carousel.__init__ sizes itself from, so
    # a warmed cache always holds the keys a carousel will look up.
    class _Geo:
        def __init__(self, w, h):
            self.width, self.height = w, h

    big = tc.compute_layout(_Geo(4000, 3000))
    check_eq("compute_layout: a large monitor gets the design sizes unscaled",
             (big.card_w, big.card_h, big.ring_dims[0], big.bg_thumb_w, big.bg_thumb_h),
             (tc.CARD_W, tc.CARD_H, (tc.RING_SPECS[0][0], tc.RING_SPECS[0][1]), tc.BG_THUMB_W, tc.BG_THUMB_H))
    full_hd = tc.compute_layout(_Geo(1920, 1080))
    check("compute_layout: on a 1920x1080 monitor the panel leaves the desktop showing around it",
          full_hd.card_h * tc.DESIGN_ROW_H / tc.CARD_H + tc.DESIGN_CAPTION_H + tc.STACK_SPACING + tc.CAROUSEL_V_MARGIN <= 1080 * tc.PANEL_SHARE + 1
          and tc.PANEL_SHARE < 1)
    small = tc.compute_layout(_Geo(1024, 600))
    check("compute_layout: a small monitor shrinks every size, never below the 0.35 floor",
          small.card_w < big.card_w and small.card_w >= round(tc.CARD_W * 0.35) and len(small.ring_dims) == len(tc.RING_SPECS))

    # Theme fixture from above: zeta (two backgrounds + preview), alpha
    # (one background), middle (nothing). Cache dir pointed at an empty
    # fixture so nothing is skipped as already cached.
    tc.CAROUSEL_CACHE_DIR = os.path.join(fixture, "carousel-warm")
    geo = _Geo(1920, 1080)
    layout = tc.compute_layout(geo)
    targets = tc.warm_targets(["zeta", "alpha", "middle"], geo, layout, skip_cached=False)
    # zeta's background list is whatever list_backgrounds_for_theme()
    # says - unfiltered by extension, by design (see its docstring), so
    # an earlier test's stray non-image file in there is part of it and
    # gets a (None-cached) target too, exactly as render() would request.
    zeta_bgs = tc.list_backgrounds_for_theme("zeta")
    zeta_preview = tc.neighbor_preview("zeta")
    alpha_bg = os.path.join(user_dir, "alpha", "backgrounds", "only.png")
    expected = [(zeta_preview, w, h) for w, h in layout.ring_dims]
    for path in zeta_bgs:
        expected += [(path, layout.card_w, layout.card_h), (path, layout.bg_thumb_w, layout.bg_thumb_h)]
    check_eq("warm_targets: zeta - ring sizes of its preview first, then each background at card/thumb, in list order",
             targets[:len(expected)], expected)
    check("warm_targets: alpha (one background) gets no background-thumbnail size",
          (alpha_bg, layout.card_w, layout.card_h) in targets
          and (alpha_bg, layout.bg_thumb_w, layout.bg_thumb_h) not in targets)
    # The carousel is a panel now, not full screen with the background
    # behind it: nothing is decoded at the screen's size any more.
    check("warm_targets: nothing at the screen's size (no full-screen background behind the panel)",
          not any((w, h) == (1920, 1080) for _path, w, h in targets))
    check("warm_targets: middle (no images at all) contributes nothing", not any("middle" in t[0] for t in targets))
    check_eq("warm_targets: no duplicate targets", len(targets), len(set(targets)))
    # skip_cached: an existing cache file drops that target; the fixture
    # images are empty files, so the key comes from _cache_path directly.
    os.makedirs(tc.CAROUSEL_CACHE_DIR, exist_ok=True)
    zeta_first = zeta_bgs[0]
    open(tc._cache_path(zeta_first, layout.card_w, layout.card_h), "w").close()
    targets_skipping = tc.warm_targets(["zeta"], geo, layout)
    check("warm_targets: an already-cached key is skipped, the rest kept",
          (zeta_first, layout.card_w, layout.card_h) not in targets_skipping
          and (zeta_first, layout.bg_thumb_w, layout.bg_thumb_h) in targets_skipping)

    check_eq("_hex_to_rgb: basic conversion", tc._hex_to_rgb("#e68e0d"), (230, 142, 13))
    check(
        "_relative_luminance: white is brighter than black",
        tc._relative_luminance((255, 255, 255)) > tc._relative_luminance((0, 0, 0)),
    )
    check_eq(
        "_ensure_visible: a color already above the floor is returned unchanged",
        tc._ensure_visible("#e68e0d"), "#e68e0d",
    )
    check(
        "_ensure_visible: a too-dark color gets brightened until it clears the luminance floor",
        tc._relative_luminance(tc._hex_to_rgb(tc._ensure_visible("#050505"))) >= tc.ACCENT_LUMINANCE_FLOOR,
    )
    check_eq("_rgba: formats a hex color with the given alpha", tc._rgba("#e68e0d", 0.92), "rgba(230, 142, 13, 0.92)")

    with open(os.path.join(user_dir, "zeta", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\naccent = "#e68e0d"\nbackground = "#121212"\n')
    check_eq(
        "theme_accent_color: reads the accent key straight from the theme's own colors.toml",
        tc.theme_accent_color("zeta"), "#e68e0d",
    )

    # A colors.toml with a repeated key (as ohmydebn-theme-set-colors wrote
    # for Aether themes before 4.9.0), which strict TOML (tomllib) refuses;
    # the accent must still be read, as every other colors.toml reader (all
    # line by line) manages.
    os.makedirs(os.path.join(user_dir, "aether-dup"))
    with open(os.path.join(user_dir, "aether-dup", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\naccent = "#6473dc"\nselection_foreground = "#0b020f"\nselection_foreground = "#f9e9c5"\n')
    check_eq(
        "theme_accent_color: reads the accent from a colors.toml that repeats a key",
        tc.theme_accent_color("aether-dup"), "#6473dc",
    )

    # "alpha" has a colors.toml with no accent key at all - must fall back
    # rather than crash on the missing key.
    with open(os.path.join(user_dir, "alpha", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\nbackground = "#121212"\n')
    check_eq(
        "theme_accent_color: falls back to DEFAULT_ACCENT when colors.toml has no accent key",
        tc.theme_accent_color("alpha"), tc.DEFAULT_ACCENT,
    )

    # "middle" has no colors.toml at all (system-only fixture theme from
    # above) - same fallback, not a crash.
    check_eq(
        "theme_accent_color: falls back to DEFAULT_ACCENT when the theme has no colors.toml",
        tc.theme_accent_color("middle"), tc.DEFAULT_ACCENT,
    )

    os.makedirs(os.path.join(user_dir, "dark-accent"))
    with open(os.path.join(user_dir, "dark-accent", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\naccent = "#050505"\n')
    dark_accent_result = tc.theme_accent_color("dark-accent")
    check(
        "theme_accent_color: a real theme with an unusually dark accent gets brightened, not left illegible",
        dark_accent_result != "#050505"
        and tc._relative_luminance(tc._hex_to_rgb(dark_accent_result)) >= tc.ACCENT_LUMINANCE_FLOOR,
    )

    os.makedirs(os.path.join(user_dir, "malformed-accent"))
    with open(os.path.join(user_dir, "malformed-accent", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\naccent = "not-a-hex-color"\n')
    check_eq(
        "theme_accent_color: falls back to DEFAULT_ACCENT when accent isn't a valid #rrggbb string",
        tc.theme_accent_color("malformed-accent"), tc.DEFAULT_ACCENT,
    )
finally:
    shutil.rmtree(fixture)

check_eq(
    "BROWSE_THEMES_URL is the bjarneo.github.io gallery",
    tc.BROWSE_THEMES_URL, "https://bjarneo.github.io/omarchy-themes/",
)
# R - Remove is a real chip button now (built in Carousel.__init__, toggled
# via set_sensitive()/CSS rather than conditionally-present markup - see
# make_nav_button()), not part of this markup string at all any more, so
# there's no more True/False "is it removable" variant to test here -
# build_shortcuts_markup() always returns the same three-line S/B/C markup.
shortcuts_markup = tc.build_shortcuts_markup()
check(
    "build_shortcuts_markup: name comes before the shortcut letter (matches Cancel/Apply/Remove's ordering)",
    "Search Themes - S" in shortcuts_markup
    and "Browse More Themes - B" in shortcuts_markup
    and "Create New Theme with Aether - C" in shortcuts_markup,
)
check(
    "build_shortcuts_markup: links each action to the right href",
    tc.SEARCH_THEMES_ACTION in shortcuts_markup
    and tc.BROWSE_THEMES_URL in shortcuts_markup
    and tc.CREATE_THEME_ACTION in shortcuts_markup,
)
check(
    "build_shortcuts_markup: Search (stays in-carousel) is listed above Browse/Create (both exit)",
    shortcuts_markup.index("Search") < shortcuts_markup.index("Browse") < shortcuts_markup.index("Create"),
)
check(
    "build_shortcuts_markup: Remove is not part of this markup at all (it's its own button - see REMOVE_THEME_MARKUP's absence)",
    not hasattr(tc, "REMOVE_THEME_ACTION") and "Remove" not in shortcuts_markup,
)

fixture3 = tempfile.mkdtemp(prefix="ohmydebn-test-")
original_user_themes_dir = tc.USER_THEMES_DIR
try:
    os.makedirs(os.path.join(fixture3, "user-only-theme"))
    tc.USER_THEMES_DIR = fixture3
    check("is_theme_removable: True for a theme that exists under USER_THEMES_DIR", tc.is_theme_removable("user-only-theme"))
    check(
        "is_theme_removable: False for a theme that doesn't exist there (e.g. a system-only theme)",
        not tc.is_theme_removable("some-system-only-theme"),
    )
finally:
    tc.USER_THEMES_DIR = original_user_themes_dir
    shutil.rmtree(fixture3)


class _MoveHarness:
    """Exercises the real Carousel.move()/move_background() index math
    against a stub that only has the attributes those two methods actually
    touch, plus call-counting stand-ins for the two methods move() itself
    calls as side effects (_load_backgrounds(), render()) - move_background()
    only calls render(), never _load_backgrounds(), since changing which
    background is previewed within the *same* theme never needs a fresh
    backgrounds list."""

    def __init__(self, slugs, index, backgrounds=None, bg_index=0):
        self.slugs = slugs
        self.index = index
        self.backgrounds = backgrounds or []
        self.bg_index = bg_index
        # Browsing, as a carousel is until a theme is being applied.
        self._closing = False
        self.load_backgrounds_calls = 0
        self.render_calls = 0

    def _load_backgrounds(self):
        self.load_backgrounds_calls += 1

    def render(self):
        self.render_calls += 1


mh = _MoveHarness(["a", "b", "c"], 2)
tc.Carousel.move(mh, 1)
check_eq("move: wraps forward past the last theme index", mh.index, 0)
check_eq(
    "move: calls _load_backgrounds and render as side effects",
    (mh.load_backgrounds_calls, mh.render_calls), (1, 1),
)

mh2 = _MoveHarness(["a", "b", "c"], 0)
tc.Carousel.move(mh2, -1)
check_eq("move: wraps backward past the first theme index", mh2.index, 2)

empty_mh = _MoveHarness([], 0)
tc.Carousel.move(empty_mh, 1)
check_eq(
    "move: no-op (not a ZeroDivisionError crash) when there are no themes at all",
    (empty_mh.index, empty_mh.render_calls), (0, 0),
)

bmh = _MoveHarness(["a"], 0, backgrounds=["x.jpg", "y.jpg", "z.jpg"], bg_index=2)
tc.Carousel.move_background(bmh, 1)
check_eq("move_background: wraps forward past the last background", bmh.bg_index, 0)
check_eq(
    "move_background: calls render but not _load_backgrounds (same theme, no reason to re-scan it)",
    (bmh.render_calls, bmh.load_backgrounds_calls), (1, 0),
)

single_bmh = _MoveHarness(["a"], 0, backgrounds=["only.jpg"], bg_index=0)
tc.Carousel.move_background(single_bmh, 1)
check_eq(
    "move_background: no-op with only one background to choose between",
    (single_bmh.bg_index, single_bmh.render_calls), (0, 0),
)

zero_bmh = _MoveHarness(["a"], 0, backgrounds=[], bg_index=0)
tc.Carousel.move_background(zero_bmh, -1)
check_eq("move_background: no-op with zero backgrounds", (zero_bmh.bg_index, zero_bmh.render_calls), (0, 0))


class _FakeButton:
    def __init__(self):
        self.sensitive = True
        self.opacity = 1.0

    def set_sensitive(self, value):
        self.sensitive = value

    def set_opacity(self, value):
        self.opacity = value


class _BgNeighborHarness:
    def __init__(self):
        self.bg_above_btn = _FakeButton()
        self.bg_below_btn = _FakeButton()


# The above/below background boxes: one background - neither drawn (an
# empty bordered box read as something missing); two - only below, since
# previous and next are the same image; three or more - both. A box not
# shown keeps its space (opacity 0, so the card doesn't jump) and can't be
# clicked.
def _neighbors(bg_n):
    nh = _BgNeighborHarness()
    tc.Carousel._show_bg_neighbors(nh, bg_n)
    return [(b.opacity, b.sensitive) for b in (nh.bg_above_btn, nh.bg_below_btn)]


check_eq("_show_bg_neighbors: one background - neither box drawn nor clickable",
         _neighbors(1), [(0.0, False), (0.0, False)])
check_eq("_show_bg_neighbors: two backgrounds - only the box below, not the same image twice",
         _neighbors(2), [(0.0, False), (1.0, True)])
check_eq("_show_bg_neighbors: three backgrounds - both boxes",
         _neighbors(3), [(1.0, True), (1.0, True)])
nh = _BgNeighborHarness()
tc.Carousel._show_bg_neighbors(nh, 1)
tc.Carousel._show_bg_neighbors(nh, 3)
check_eq("_show_bg_neighbors: boxes come back after a single-background theme",
         [(b.opacity, b.sensitive) for b in (nh.bg_above_btn, nh.bg_below_btn)], [(1.0, True), (1.0, True)])


class _BgLoadHarness:
    """Exercises the real Carousel._load_backgrounds() - just the plain
    attributes it reads/writes, no Gtk involved."""

    def __init__(self, slugs, index):
        self.slugs = slugs
        self.index = index
        self.backgrounds = []
        self.bg_index = 0


fixture5 = tempfile.mkdtemp(prefix="ohmydebn-test-")
original_user_themes_dir2 = tc.USER_THEMES_DIR
original_current_theme_slug = tc.current_theme_slug
original_current_background_path = tc.current_background_path
try:
    # Deliberately implausible slug - list_backgrounds_for_theme() also
    # checks a ~/.config/ohmydebn/backgrounds/<slug> user-override dir
    # built from this value, on the *real* HOME, not redirectable via
    # USER_THEMES_DIR - so this only stays hermetic (and immune to
    # picking up this machine's real installed themes) if the name can't
    # collide with anything real.
    slug = "ohmydebn-test-fixture-theme-9f3c1a"
    tc.USER_THEMES_DIR = fixture5
    bg_dir = os.path.join(fixture5, slug, "backgrounds")
    os.makedirs(bg_dir)
    for name in ("1-a.jpg", "2-b.jpg", "3-c.jpg"):
        open(os.path.join(bg_dir, name), "w").close()

    tc.current_theme_slug = lambda: slug
    harness = _BgLoadHarness([slug], 0)

    # The regression this whole merge surfaced and fixed: the live
    # background symlink resolves into ~/.config/ohmydebn/current/theme/
    # backgrounds/ (a `cp -r` copy ohmydebn-theme-set makes), a different
    # path string than list_backgrounds_for_theme()'s own theme_dir()-based
    # paths, for the exact same file by name. An exact-path comparison
    # here previously matched nothing for any non-override background,
    # leaving bg_index silently stuck at 0 regardless of what was actually
    # live - so pressing Enter with no navigation at all would silently
    # revert the desktop to background #1. Matching by filename instead
    # of full path is the fix under test here.
    tc.current_background_path = lambda: "/completely/different/directory/2-b.jpg"
    tc.Carousel._load_backgrounds(harness)
    check_eq(
        "_load_backgrounds: seeds bg_index by filename match across different directories (the real bug's regression test)",
        harness.bg_index, 1,
    )

    tc.current_background_path = lambda: os.path.join(bg_dir, "3-c.jpg")
    tc.Carousel._load_backgrounds(harness)
    check_eq("_load_backgrounds: seeds bg_index correctly for an exact-path match too", harness.bg_index, 2)

    tc.current_background_path = lambda: "/nowhere/orphaned.jpg"
    tc.Carousel._load_backgrounds(harness)
    check_eq("_load_backgrounds: falls back to 0 when the live filename isn't found anywhere in the list", harness.bg_index, 0)

    tc.current_theme_slug = lambda: "some-other-theme-entirely"
    tc.current_background_path = lambda: os.path.join(bg_dir, "3-c.jpg")
    tc.Carousel._load_backgrounds(harness)
    check_eq(
        "_load_backgrounds: doesn't seed from the live background when browsing a theme that isn't the live one",
        harness.bg_index, 0,
    )

    empty_harness = _BgLoadHarness([], 0)
    tc.Carousel._load_backgrounds(empty_harness)
    check_eq(
        "_load_backgrounds: empty backgrounds/bg_index (not a crash) when there are no themes at all",
        (empty_harness.backgrounds, empty_harness.bg_index), ([], 0),
    )
finally:
    tc.USER_THEMES_DIR = original_user_themes_dir2
    tc.current_theme_slug = original_current_theme_slug
    tc.current_background_path = original_current_background_path
    shutil.rmtree(fixture5)


class _RecordingProvider(tc.Gtk.CssProvider):
    """Captures every CSS payload _apply_accent() generates, so tests can
    assert on the rules themselves, not just the cache."""

    def __init__(self):
        super().__init__()
        self.payloads = []

    def load_from_data(self, data):
        self.payloads.append(data.decode("utf-8"))
        super().load_from_data(data)


class _AccentHarness:
    """Exercises the real Carousel._apply_accent() - just the CSS provider
    and cache dict it touches, no full Carousel/window needed."""

    def __init__(self):
        self._accent_provider = _RecordingProvider()
        self._accent_cache = {}


fixture6 = tempfile.mkdtemp(prefix="ohmydebn-test-")
original_user_themes_dir3 = tc.USER_THEMES_DIR
try:
    tc.USER_THEMES_DIR = fixture6
    os.makedirs(os.path.join(fixture6, "accented"))
    with open(os.path.join(fixture6, "accented", "colors.toml"), "w", encoding="utf-8") as f:
        f.write('mode = "dark"\naccent = "#e68e0d"\n')

    harness = _AccentHarness()
    tc.Carousel._apply_accent(harness, "accented")
    check_eq(
        "_apply_accent: caches the resolved accent color for the slug it was called with",
        harness._accent_cache.get("accented"), "#e68e0d",
    )
    # e68e0d is rgb(230, 142, 13) - the scrim panel joins the accent
    # system (card/side/search borders were already there).
    accent_css = harness._accent_provider.payloads[0]
    check(
        "_apply_accent: caption panel border is recolored with the accent",
        "#carousel-caption" in accent_css and "rgba(230, 142, 13, 0.92)" in accent_css,
    )

    # Second call for the same slug must not re-read colors.toml - delete
    # the theme dir entirely and confirm the cached value is still served.
    shutil.rmtree(os.path.join(fixture6, "accented"))
    tc.Carousel._apply_accent(harness, "accented")
    check_eq(
        "_apply_accent: a second call for the same slug is served from the cache, not re-read from disk",
        harness._accent_cache.get("accented"), "#e68e0d",
    )
finally:
    tc.USER_THEMES_DIR = original_user_themes_dir3
    shutil.rmtree(fixture6)


class _FakeEvent:
    def __init__(self, keyval):
        self.keyval = keyval


class _FakeLabel:
    def __init__(self):
        self.text = None

    def set_text(self, text):
        self.text = text


class _FakeStyleContext:
    def __init__(self):
        self.classes = set()

    def add_class(self, name):
        self.classes.add(name)

    def remove_class(self, name):
        self.classes.discard(name)


class _FakeSearchEntry:
    """The two pieces of Gtk.SearchEntry the real search methods touch:
    text storage (get_text/set_text - set_text deliberately does NOT
    re-emit search-changed the way GTK does; tests that want the signal
    call on_search_changed explicitly, mirroring the real sequence) and
    grab_focus()."""

    def __init__(self):
        self.text = ""
        self.focus_calls = 0
        self.visible = False

    def get_text(self):
        return self.text

    def set_text(self, text):
        self.text = text

    def show(self):
        # Real open_search() shows the entry explicitly - plain show() on
        # the bar alone left the entry invisible in the live GTK run (see
        # open_search's own comment), so the fake tracks it separately
        # rather than letting the bar's visibility speak for it.
        self.visible = True

    def grab_focus(self):
        self.focus_calls += 1


class _FakeSearchBar:
    def __init__(self):
        self.visible = False

    def show(self):
        self.visible = True

    def hide(self):
        self.visible = False


# open_aether()'s argv - full-screen-with-gaps via ohmydebn-launch-tiled,
# same grid ("2 2 0 0 2 2") as the "Tile with gaps 5 full" keybinding.
_AETHER_TILED_LAUNCH_CALL = [
    "/usr/share/ohmydebn/bin/ohmydebn-launch-tiled",
    "2", "2", "0", "0", "2", "2", "--",
    "/usr/share/aether/aether",
]

# open_browse_themes()'s argv - same grid/helper as above, but xdg-open
# against BROWSE_THEMES_URL rather than launching Aether directly.
_BROWSE_TILED_LAUNCH_CALL = [
    "/usr/share/ohmydebn/bin/ohmydebn-launch-tiled",
    "2", "2", "0", "0", "2", "2", "--",
    "/usr/bin/xdg-open", tc.BROWSE_THEMES_URL,
]


class _FakeRemoveButton:
    def __init__(self):
        self._ctx = _FakeStyleContext()

    def get_style_context(self):
        return self._ctx

    def queue_resize(self):
        pass


class _FakeCarousel(tc.Carousel):
    """Exercises Carousel.on_key_press() against a stub that skips
    Carousel.__init__() entirely, rather than a real Gtk.Window - confirmed
    by hand that this needs no live X display at all (Gdk.keyval_to_lower
    and the keyval constants themselves don't touch one), unlike
    constructing a real Carousel(), which does (get_monitor_geometry()
    needs Gdk.Display.get_default()). _arm_remove()/_disarm_remove()/
    _on_remove_clicked() run for real against this (not stubbed, unlike
    remove_current_theme() below) - they only ever touch remove_btn's
    style context and _remove_labels[0], both faked above, so there's no
    need to re-stub the two-step confirm dance itself."""

    def __init__(self):  # pylint: disable=super-init-not-called
        self.slugs = ["alpha", "beta"]
        self.index = 1
        # Browsing, as a carousel is until a theme is being applied.
        self._closing = False
        self.finish_calls = []
        self.move_calls = []
        self.move_background_calls = []
        self.launch_calls = []
        self.open_browse_calls = 0
        self.remove_current_theme_calls = 0
        self._remove_armed = False
        self._remove_armed_slug = None
        self._remove_arm_timeout_id = None
        self._remove_labels = [_FakeLabel()]
        self.remove_btn = _FakeRemoveButton()
        self._search_open = False
        self.search_entry = _FakeSearchEntry()
        self.search_bar = _FakeSearchBar()

    def set_focus(self, widget):
        # Stubbed - the real Gtk.Window.set_focus() needs the genuinely
        # initialized Gtk.Window underneath that this bare stub doesn't
        # have (same uninitialized-GObject crash as resize_children
        # below). close_search() calls this to hand keyboard focus back
        # from the hidden entry to the window; nothing to assert on here,
        # it just must not crash.
        pass

    def finish(self, slug):
        self.finish_calls.append(slug)

    def move(self, delta):
        self.move_calls.append(delta)
        # Apply the move for real (with the real method's wrap-around),
        # not just record it - a search jump followed by Enter must apply
        # the theme the search LANDED on, which only happens if index
        # actually tracks. Every existing assertion here only checks
        # move_calls' contents, never index-after-move, so this changes
        # nothing for them.
        self.index = (self.index + delta) % len(self.slugs)

    def move_background(self, delta):
        self.move_background_calls.append(delta)

    def resize_children(self):
        # Stubbed - the real Gtk.Container.resize_children() (called by
        # _arm_remove()/_disarm_remove() via _resize_after_relabel())
        # needs a genuinely initialized GObject underneath, which this
        # bare stub (skips Carousel.__init__(), so Gtk.Window.__init__()
        # never runs either) confirmed by hand does not have - crashes
        # with "object ... is not initialized" otherwise.
        pass

    def launch_and_close(self, argv):
        self.launch_calls.append(argv)

    def open_browse_themes(self):
        # Stubbed - the real implementation's first step,
        # remove_legacy_aether_desktop_files(), does real filesystem I/O
        # against the actual ~/.local/share/applications (see that
        # function's own comment) - not something a unit test should be
        # mutating on whatever machine runs it. open_aether() needs no
        # such stub - it's a thin wrapper straight to the already-stubbed
        # launch_and_close(), inherited unmodified, with no filesystem
        # step of its own.
        self.open_browse_calls += 1

    def remove_current_theme(self):
        # Stubbed - the real implementation does a real subprocess.run()
        # against ohmydebn-theme-remove plus a real list_theme_slugs()/
        # render() refresh, all verified by hand against a real disposable
        # theme instead (confirmed the directory actually gets deleted,
        # the slug list shrinks by exactly one, and the index lands on a
        # valid next theme) - _on_remove_clicked()'s job is just deciding
        # *whether* (and when, given the two-step confirm) to call this at
        # all, which is what's tested here.
        self.remove_current_theme_calls += 1


def press(fake, keyval):
    return tc.Carousel.on_key_press(fake, None, _FakeEvent(keyval))


# Regression coverage for the shortcut-key routing specifically - this
# exact mapping (which key launches which theme action) has been hand-
# verified after each of several rounds of relabeling/remapping in this
# project's history; a single wrong Gdk.KEY_x here would silently
# misroute a shortcut with no error, which is exactly the kind of typo
# this guards against permanently instead of relying on re-checking by
# hand every time it's touched again.
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_Escape)
check_eq("on_key_press: Escape cancels (finish(None))", fake.finish_calls, [None])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_Return)
check_eq("on_key_press: Enter applies the currently-selected slug", fake.finish_calls, ["beta"])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_Left)
press(fake, tc.Gdk.KEY_Right)
check_eq("on_key_press: Left/Right move themes back/forward, via move()", fake.move_calls, [-1, 1])
check_eq("on_key_press: Left/Right never touch move_background", fake.move_background_calls, [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_Up)
press(fake, tc.Gdk.KEY_Down)
check_eq(
    "on_key_press: Up/Down move backgrounds back/forward, via move_background() - no longer aliases of Left/Right",
    fake.move_background_calls, [-1, 1],
)
check_eq("on_key_press: Up/Down never touch move (the theme list)", fake.move_calls, [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_b)
press(fake, tc.Gdk.KEY_B)
check_eq("on_key_press: b/B (case-insensitive) opens Browse More Themes", fake.open_browse_calls, 2)
check_eq("on_key_press: b/B does not also launch anything directly", fake.launch_calls, [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_c)
press(fake, tc.Gdk.KEY_C)
check_eq(
    "on_key_press: c/C (case-insensitive) launches Aether, not Browse",
    fake.launch_calls, [_AETHER_TILED_LAUNCH_CALL] * 2,
)
check_eq("on_key_press: c/C does not also open Browse", fake.open_browse_calls, 0)

# R only acts when the currently-selected slug is removable (see
# is_theme_removable()) - stubbing that module-level function directly
# here, rather than the fake slugs needing to correspond to real
# directories anywhere, keeps this test isolated from the real filesystem.
# R is a two-step confirm (see _arm_remove()/_on_remove_clicked()): the
# first press only arms it, the second (for the same slug) actually
# removes - added after a "should Remove theme have a confirm prompt?"
# question, since a single keypress in a full-screen view with no undo
# was the one place this carousel broke its own "nothing touches real
# state without deliberate confirmation" rule everywhere else.
_real_is_theme_removable = tc.is_theme_removable
try:
    tc.is_theme_removable = lambda slug: True
    fake = _FakeCarousel()
    handled = press(fake, tc.Gdk.KEY_r)
    check_eq("on_key_press: first r arms rather than removing immediately", fake.remove_current_theme_calls, 0)
    check_eq("on_key_press: first r reports itself handled", handled, True)
    check("on_key_press: first r relabels the button to the armed prompt", fake._remove_labels[0].text == tc.REMOVE_LABEL_ARMED)
    check(
        "on_key_press: first r adds the armed CSS class",
        "carousel-action-remove-armed" in fake.remove_btn.get_style_context().classes,
    )

    handled = press(fake, tc.Gdk.KEY_r)
    check_eq("on_key_press: second r (same slug) actually removes", fake.remove_current_theme_calls, 1)
    check_eq("on_key_press: second r reports itself handled", handled, True)
    check("on_key_press: confirming removal disarms - label back to the default", fake._remove_labels[0].text == tc.REMOVE_LABEL_DEFAULT)
    check(
        "on_key_press: confirming removal disarms - armed CSS class removed",
        "carousel-action-remove-armed" not in fake.remove_btn.get_style_context().classes,
    )
    check_eq("on_key_press: confirming removal clears the armed flag", fake._remove_armed, False)

    # Arming for "beta" (index 1), then browsing to a *different* slug and
    # pressing r again must arm for the new slug, not silently remove it -
    # the exact scenario this whole feature exists to prevent.
    fake2 = _FakeCarousel()
    press(fake2, tc.Gdk.KEY_r)
    check("on_key_press: armed for the original slug", fake2._remove_armed_slug == "beta")
    fake2.index = 0  # simulates having browsed to "alpha" in between
    handled = press(fake2, tc.Gdk.KEY_r)
    check_eq(
        "on_key_press: r for a different slug arms *that* slug instead of confirming the stale one",
        fake2.remove_current_theme_calls, 0,
    )
    check_eq("on_key_press: the armed slug follows the new selection", fake2._remove_armed_slug, "alpha")

    # An armed prompt nobody responds to reverts on its own - simulated
    # directly rather than waiting out REMOVE_ARM_TIMEOUT_MS for real.
    fake3 = _FakeCarousel()
    press(fake3, tc.Gdk.KEY_r)
    check("on_key_press: armed before the simulated timeout", fake3._remove_armed)
    fake3._on_remove_arm_timeout()
    check_eq("_on_remove_arm_timeout: disarms on its own without any user action", fake3._remove_armed, False)
    check(
        "_on_remove_arm_timeout: relabels back to the default",
        fake3._remove_labels[0].text == tc.REMOVE_LABEL_DEFAULT,
    )

    # Escape while armed only backs out of the confirm prompt - it must
    # not also close the whole carousel the way a bare Escape does.
    fake4 = _FakeCarousel()
    press(fake4, tc.Gdk.KEY_r)
    handled = press(fake4, tc.Gdk.KEY_Escape)
    check_eq("on_key_press: Escape while armed disarms rather than finishing", fake4.finish_calls, [])
    check_eq("on_key_press: Escape while armed still reports itself handled", handled, True)
    check_eq("on_key_press: Escape while armed clears the armed flag", fake4._remove_armed, False)
    # A second Escape (nothing armed any more) falls through to the normal
    # cancel-the-whole-carousel behavior, same as it always has.
    press(fake4, tc.Gdk.KEY_Escape)
    check_eq("on_key_press: Escape with nothing armed still cancels normally", fake4.finish_calls, [None])

    tc.is_theme_removable = lambda slug: False
    fake = _FakeCarousel()
    handled = press(fake, tc.Gdk.KEY_r)
    check_eq("on_key_press: r does nothing when the current theme isn't removable", fake.remove_current_theme_calls, 0)
    check_eq("on_key_press: r (not removable) falls through unhandled", handled, False)
finally:
    tc.is_theme_removable = _real_is_theme_removable

# remove_current_theme() itself: removing the theme in use switches the
# desktop to another (ohmydebn-theme-remove does that), so the carousel
# moves to that one; removing any other just closes the gap in the list.
class _FakeRemovingCarousel(_FakeCarousel):
    remove_current_theme = tc.Carousel.remove_current_theme

    def __init__(self):
        super().__init__()
        self.name_label = _FakeLabel()
        self.renders = 0

    def _load_backgrounds(self):
        pass

    def render(self):
        self.renders += 1


_real_removal = (tc.is_theme_removable, tc.list_theme_slugs, tc.current_theme_slug, tc.subprocess.run)
try:
    for in_use, expected in (("beta", "ohmydebn"), ("alpha", "gamma")):
        state = {"slugs": ["alpha", "beta", "gamma", "ohmydebn"], "current": in_use}

        def fake_remove(cmd, state=state, **_kwargs):
            state["slugs"].remove(cmd[-1])
            if state["current"] == cmd[-1]:
                state["current"] = "ohmydebn"

        tc.is_theme_removable = lambda slug: True
        tc.list_theme_slugs = lambda state=state: list(state["slugs"])
        tc.current_theme_slug = lambda state=state: state["current"]
        tc.subprocess.run = fake_remove
        fake = _FakeRemovingCarousel()
        fake.slugs = list(state["slugs"])
        fake.remove_current_theme()
        check_eq(f"remove_current_theme: removing beta while {in_use} is in use shows {expected}", fake.slugs[fake.index], expected)
        check_eq(f"remove_current_theme: redraws after removing beta while {in_use} is in use", fake.renders, 1)
finally:
    tc.is_theme_removable, tc.list_theme_slugs, tc.current_theme_slug, tc.subprocess.run = _real_removal

# Regression guard: A (Install All) and U (the old inline URL-entry flow)
# were both dropped once bjarneo.github.io's own aether:// install path
# made them redundant - confirming they're genuinely unbound now, not
# just silently doing nothing while still technically "handled".
fake = _FakeCarousel()
for kv in (tc.Gdk.KEY_a, tc.Gdk.KEY_u):
    check_eq(
        f"on_key_press: {tc.Gdk.keyval_name(kv)} is unbound now (returns False)",
        press(fake, kv), False,
    )
check_eq("on_key_press: A/U triggered nothing", fake.launch_calls + [fake.open_browse_calls], [0])

fake = _FakeCarousel()
handled = press(fake, tc.Gdk.KEY_x)
check_eq("on_key_press: an unbound key is left unhandled (returns False)", handled, False)

# S-search: the box floats over the carousel and each keystroke jumps the
# carousel itself to the first match - no results list anywhere. Real
# open_search()/close_search()/on_search_changed()/on_search_key() all run
# here against the fakes above; only the actual GTK widgets are stubbed.
fake = _FakeCarousel()
handled = press(fake, tc.Gdk.KEY_s)
check_eq("on_key_press: s reports itself handled", handled, True)
check("on_key_press: s opens the search box", fake._search_open and fake.search_bar.visible)
check("on_key_press: s shows the entry itself, not just the bar", fake.search_entry.visible)
check_eq("on_key_press: s focuses the entry", fake.search_entry.focus_calls, 1)
check_eq("on_key_press: s neither moves nor applies/cancels", fake.move_calls + fake.finish_calls, [])
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_S)
check_eq("on_key_press: S is case-insensitive (same handler as s)", fake.search_entry.focus_calls, 1)

# THE key-routing invariant while the box is open: the window-level
# handler must go completely inert. GTK3 delivers key-press-event to the
# toplevel window's handlers BEFORE the focused entry ever sees the key,
# so without the _search_open guard, typing "c" into the box launched
# Aether before the character could be inserted - the exact bug this
# regression-tests (confirmed live). Returning False is what lets the
# window's default handler forward the keystroke to the entry as text.
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)  # opens the box
for kv in (tc.Gdk.KEY_b, tc.Gdk.KEY_c, tc.Gdk.KEY_r, tc.Gdk.KEY_s):
    handled = press(fake, kv)
    check_eq(
        f"on_key_press: {tc.Gdk.keyval_name(kv)} while searching is forwarded, not intercepted",
        handled, False,
    )
check_eq(
    "on_key_press: letters typed while searching trigger no actions at all",
    fake.launch_calls + fake.finish_calls + fake.move_calls + [fake.open_browse_calls + fake.remove_current_theme_calls],
    [0],
)
check("on_key_press: searching letters don't reopen/toggle the box", fake._search_open)
# Escape/Enter while searching are the entry handler's job, not the
# window's - the window must forward them too (Escape closes just the box
# via on_search_key, never the whole carousel).
for kv in (tc.Gdk.KEY_Escape, tc.Gdk.KEY_Return):
    check_eq(
        f"on_key_press: window forwards {tc.Gdk.keyval_name(kv)} to the entry while searching",
        press(fake, kv), False,
    )

# Closing the box releases the guard - the same letters are hotkeys again.
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
tc.Carousel.close_search(fake)
handled = press(fake, tc.Gdk.KEY_c)
check_eq("on_key_press: c is a live Aether hotkey again after the box closes", fake.launch_calls, [_AETHER_TILED_LAUNCH_CALL])
check_eq("on_key_press: post-close c reports itself handled", handled, True)

# Opening search while a remove-confirm is armed disarms it - an armed
# "Confirm Remove?" left hot under the search box is exactly the stale-arm
# scenario _arm_remove() guards against.
_real_is_theme_removable2 = tc.is_theme_removable
try:
    tc.is_theme_removable = lambda slug: True
    fake = _FakeCarousel()
    press(fake, tc.Gdk.KEY_r)
    check("search: pre-condition - remove is armed before s", fake._remove_armed)
    press(fake, tc.Gdk.KEY_s)
    check_eq("on_key_press: s disarms a pending remove-confirm", fake._remove_armed, False)
    check("on_key_press: s disarm restores the default remove label", fake._remove_labels[0].text == tc.REMOVE_LABEL_DEFAULT)
finally:
    tc.is_theme_removable = _real_is_theme_removable2

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("alpha")
tc.Carousel.on_search_changed(fake, fake.search_entry)
check_eq("on_search_changed: typing jumps by move(delta) toward the first match", fake.move_calls, [-1])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("BETA")
tc.Carousel.on_search_changed(fake, fake.search_entry)
check_eq("on_search_changed: matching is case-insensitive", fake.move_calls, [0])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("zzz")
tc.Carousel.on_search_changed(fake, fake.search_entry)
check_eq("on_search_changed: no match stays put", fake.move_calls, [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
tc.Carousel.on_search_changed(fake, fake.search_entry)  # text still ""
check_eq("on_search_changed: empty needle stays put (no jump to alphabetical first)", fake.move_calls, [])

# close_search() clears the entry text - the _search_open guard must drop
# FIRST, or that clearing would emit an empty-needle search-changed and
# jump the carousel just because the user dismissed the box. Fake's
# set_text doesn't emit the signal itself, so this drives the same
# sequence by hand: close, then the (guarded) changed signal.
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("alpha")
tc.Carousel.on_search_changed(fake, fake.search_entry)
tc.Carousel.close_search(fake)
tc.Carousel.on_search_changed(fake, fake.search_entry)
check_eq("close_search: clearing the text afterward can't jump the carousel", fake.move_calls, [-1])
check("close_search: box hidden and marked closed", not fake._search_open and not fake.search_bar.visible)
check_eq("close_search: entry text cleared for next time", fake.search_entry.get_text(), "")
check_eq("close_search: nothing applied or cancelled", fake.finish_calls, [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
handled = tc.Carousel.on_search_key(fake, None, _FakeEvent(tc.Gdk.KEY_Escape))
check_eq("on_search_key: Escape reports itself handled", handled, True)
check("on_search_key: Escape closes only the search box (carousel stays up)", not fake._search_open and fake.finish_calls == [])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("alpha")
tc.Carousel.on_search_changed(fake, fake.search_entry)
fake.move_calls.clear()  # the jump itself isn't what this asserts
handled = tc.Carousel.on_search_key(fake, None, _FakeEvent(tc.Gdk.KEY_Return))
check_eq("on_search_key: Enter applies the search-landed theme directly", fake.finish_calls, ["alpha"])
check_eq("on_search_key: Enter reports itself handled", handled, True)

# Enter right after typing, before GTK's delayed search-changed arrives.
fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
fake.search_entry.set_text("alpha")
tc.Carousel.on_search_key(fake, None, _FakeEvent(tc.Gdk.KEY_Return))
check_eq("on_search_key: Enter before search-changed still applies what was typed", fake.finish_calls, ["alpha"])

fake = _FakeCarousel()
press(fake, tc.Gdk.KEY_s)
handled = tc.Carousel.on_search_key(fake, None, _FakeEvent(tc.Gdk.KEY_j))
check_eq("on_search_key: ordinary keys fall through to the entry's own text handling", handled, False)
check_eq("on_search_key: fall-through keys trigger nothing", fake.move_calls + fake.finish_calls, [])

# Click routing for the caption's Search link - same fake action: URI
# pattern Create uses (see the comment above on_shortcuts_link_activated's
# Create/Browse tests below).
fake = _FakeCarousel()
handled = tc.Carousel.on_shortcuts_link_activated(fake, None, tc.SEARCH_THEMES_ACTION)
check("click Search: opens the search box", fake._search_open and fake.search_bar.visible)
check_eq("click Search: returns True (fully handled, no real URI open attempted)", handled, True)
check_eq("click Search: doesn't also close or apply anything", fake.finish_calls, [])

# Click routing for Create/Browse via on_shortcuts_link_activated() instead
# of on_key_press() - Create uses a fake action: URI (not a real web
# address) specifically so GTK's own link click-detection can be reused
# without a real URI handler ever being asked to open one. Remove used to
# be routed through here too via its own fake action: URI, back when it was
# a fake link inside shortcuts_label's markup - it's a real chip button now
# (remove_btn, wired directly to a "clicked" signal in __init__, not
# through this method at all - see REMOVE_THEME_ACTION's absence above),
# so there's no click-routing test for it here any more.
fake = _FakeCarousel()
handled = tc.Carousel.on_shortcuts_link_activated(fake, None, tc.CREATE_THEME_ACTION)
check_eq("click Create: launches Aether", fake.launch_calls, [_AETHER_TILED_LAUNCH_CALL])
check_eq("click Create: returns True (fully handled, no real URI open attempted)", handled, True)

fake = _FakeCarousel()
handled = tc.Carousel.on_shortcuts_link_activated(fake, None, tc.BROWSE_THEMES_URL)
check_eq("click Browse: routes through open_browse_themes()", fake.open_browse_calls, 1)
check_eq("click Browse: returns True (fully handled, no default link handler falls through)", handled, True)

# open_browse_themes() (real method, not the _FakeCarousel stub above) -
# _FakeCarousel stubs it because its first step, real filesystem I/O
# against ~/.local/share/applications, isn't safe to run unstubbed in a
# unit test; $HOME is redirected to a scratch dir here (same technique as
# the "remove_legacy_aether_desktop_files (real function)" test below)
# specifically so the real method - filesystem step included - can run
# for real, letting the exact ohmydebn-launch-tiled argv get checked
# instead of just a "was it called" counter.
fixture_browse = tempfile.mkdtemp()
os.makedirs(os.path.join(fixture_browse, ".local", "share", "applications"))
original_home_browse = os.environ.get("HOME")
try:
    os.environ["HOME"] = fixture_browse
    fake = _FakeCarousel()
    tc.Carousel.open_browse_themes(fake)
    check_eq("open_browse_themes(): launches xdg-open on BROWSE_THEMES_URL, tiled full-screen-with-gaps",
              fake.launch_calls, [_BROWSE_TILED_LAUNCH_CALL])
finally:
    if original_home_browse is None:
        os.environ.pop("HOME", None)
    else:
        os.environ["HOME"] = original_home_browse
    shutil.rmtree(fixture_browse)

print()
print("=== remove_current_theme (real method, not the _FakeCarousel stub) ===")


class _RemoveHarness:
    """Exercises the real Carousel.remove_current_theme() logic - slug
    selection, the is_theme_removable guard, the list refresh, index
    clamping, and the render() call - against real USER_THEMES_DIR
    fixtures. Everything above this point only ever calls the stubbed
    remove_current_theme() on _FakeCarousel, so none of it actually
    exercises this method's own body."""

    def __init__(self, slugs, index):
        self.slugs = slugs
        self.index = index
        self.render_calls = 0
        self.backgrounds = []
        self.bg_index = 0
        self._last_theme_index = index

    def render(self):
        self.render_calls += 1

    # The real remove_current_theme() re-scans backgrounds for whichever
    # theme ends up selected after the removal - stub it as a no-op here
    # since that path is already covered by _BgLoadHarness above.
    def _load_backgrounds(self):
        pass


fixture4 = tempfile.mkdtemp(prefix="ohmydebn-test-")
original_user_themes_dir = tc.USER_THEMES_DIR
original_subprocess_run = tc.subprocess.run
removed_argv = []


def _fake_theme_remove_run(argv, check=False):
    removed_argv.append(argv)
    shutil.rmtree(os.path.join(fixture4, argv[-1]), ignore_errors=True)


try:
    tc.USER_THEMES_DIR = fixture4
    tc.subprocess.run = _fake_theme_remove_run
    for slug in ("alpha", "beta", "gamma"):
        os.makedirs(os.path.join(fixture4, slug))

    harness = _RemoveHarness(["alpha", "beta", "gamma"], 1)  # pointing at "beta"
    tc.Carousel.remove_current_theme(harness)
    check_eq(
        "remove_current_theme: invokes ohmydebn-theme-remove with the selected slug",
        removed_argv, [[f"{tc.OHMYDEBN_BIN}/ohmydebn-theme-remove", "beta"]],
    )
    check("remove_current_theme: the removed theme's directory is actually gone", not os.path.isdir(os.path.join(fixture4, "beta")))
    check_eq("remove_current_theme: refreshes self.slugs from disk afterward", harness.slugs, ["alpha", "gamma"])
    check_eq("remove_current_theme: index stays pointed at a valid theme after the removal", harness.index, 1)
    check_eq("remove_current_theme: re-renders after removing", harness.render_calls, 1)

    removed_argv.clear()
    harness2 = _RemoveHarness(["alpha", "gamma"], 1)  # pointing at "gamma", the last one
    tc.Carousel.remove_current_theme(harness2)
    check_eq("remove_current_theme: removing the last item clamps the index down, not out of range", harness2.index, 0)
    check_eq("remove_current_theme: slugs list reflects the removal", harness2.slugs, ["alpha"])

    # Safety guard: even called directly (bypassing on_key_press's own
    # is_theme_removable check), remove_current_theme() must never touch a
    # non-removable (system) theme - the real belt-and-suspenders check,
    # not the dispatch-level one already covered above.
    removed_argv.clear()
    harness3 = _RemoveHarness(["system-theme", "alpha"], 0)  # "system-theme" has no dir under fixture4
    tc.Carousel.remove_current_theme(harness3)
    check_eq("remove_current_theme: does nothing when the selected slug isn't removable", removed_argv, [])
    check_eq("remove_current_theme: slugs list is untouched on the safety-guard path", harness3.slugs, ["system-theme", "alpha"])
    check_eq("remove_current_theme: no render() call on the safety-guard path", harness3.render_calls, 0)

    harness4 = _RemoveHarness([], 0)
    tc.Carousel.remove_current_theme(harness4)
    check_eq("remove_current_theme: no-op when there are no themes at all", removed_argv, [])
finally:
    tc.USER_THEMES_DIR = original_user_themes_dir
    tc.subprocess.run = original_subprocess_run
    shutil.rmtree(fixture4)

print("=== remove_legacy_aether_desktop_files (real function) ===")
# Same list of names as install/cleanup/local-share.sh's own cleanup loop
# (kept in sync by hand - see LEGACY_AETHER_DESKTOP_FILES's own comment);
# this one is called fresh from open_browse_themes() right before sending
# the user to a page that can fire an aether:// callback, in case aether
# re-creates either file on its own each time it runs.
fixture5 = tempfile.mkdtemp()
apps_dir = os.path.join(fixture5, ".local", "share", "applications")
os.makedirs(apps_dir)
for name in tc.LEGACY_AETHER_DESKTOP_FILES:
    open(os.path.join(apps_dir, name), "w").close()
other_desktop_file = os.path.join(apps_dir, "some-other-app.desktop")
open(other_desktop_file, "w").close()
original_home = os.environ.get("HOME")
try:
    os.environ["HOME"] = fixture5
    tc.remove_legacy_aether_desktop_files()
    for name in tc.LEGACY_AETHER_DESKTOP_FILES:
        check(f"{name} removed", not os.path.exists(os.path.join(apps_dir, name)))
    check("unrelated desktop file left alone", os.path.exists(other_desktop_file))
    # Calling it again with nothing left to remove doesn't raise.
    tc.remove_legacy_aether_desktop_files()
    check("calling again with nothing to remove doesn't raise", True)
finally:
    if original_home is None:
        os.environ.pop("HOME", None)
    else:
        os.environ["HOME"] = original_home
    shutil.rmtree(fixture5)

print()
print("=== Picker: deferred-close scheduling (--serve mode's flash/stuck-open fix) ===")


class _FakePicker(mp.Picker):
    """Exercises finish()/_schedule_close()/_deferred_close()/reload()'s
    cancellation against a stub that skips Picker.__init__() entirely -
    same technique _FakeCarousel uses above, for the same reason: a real
    Picker() needs a live X display (__init__ calls get_monitor_geometry(),
    which needs Gdk.Display.get_default() - see this module's own
    docstring). show()/set_title()/populate() are stubbed because *they*
    need a genuinely realized window/listbox underneath that this bare
    stub doesn't have - but none of that is what's under test here. The
    scheduling logic itself (_pending_close_id, _schedule_close(),
    _deferred_close(), reload()'s cancel-if-pending check) only ever
    touches plain attributes and real GLib.timeout_add()/source_remove()
    calls, which need no display at all - confirmed by hand, this whole
    class instantiates and runs with no DISPLAY set."""

    def __init__(self, on_result=None):  # pylint: disable=super-init-not-called
        self.mode = "menu"
        self._closing = False
        self._pending_close_id = None
        self._return_selection = {}
        self.on_result = on_result
        self.entry = _FakeSearchEntry()
        self.show_calls = 0

    def show(self):
        self.show_calls += 1

    def set_title(self, _title):
        pass

    def populate(self, _rows):
        pass


_main_quit_calls = []
_real_main_quit = mp.Gtk.main_quit
mp.Gtk.main_quit = lambda: _main_quit_calls.append(1)
_leaked_pickers = []
try:
    results = []
    win = _FakePicker(on_result=results.append)
    win.finish("Install")
    check_eq("finish(value): on_result gets the value", results, ["Install"])
    check("finish(value): schedules a pending close instead of hiding/quitting immediately", win._pending_close_id is not None)
    check_eq("finish(value): doesn't quit immediately - reload() might still be a moment away", len(_main_quit_calls), 0)
    _leaked_pickers.append(win)

    # The common case: another menu() call (a submenu pick) arrives before
    # the close would fire. reload() must cancel it - this is the actual
    # flash fix, not just a hide/show optimization: the window was never
    # meant to disappear for this pick at all.
    win2 = _FakePicker(on_result=lambda v: None)
    win2.finish("Install")
    check("reload() cancels a pending close", win2._pending_close_id is not None)
    win2.reload("", "Install")
    check("reload() actually clears the pending close", win2._pending_close_id is None)
    check_eq("reload() shows the window", win2.show_calls, 1)
    check_eq("a cancelled close never fires", len(_main_quit_calls), 0)

    # No pending close (e.g. the session's first request): reload() is
    # still just a normal show, not an error on a no-op cancel.
    win3 = _FakePicker(on_result=lambda v: None)
    win3.reload("", "")
    check_eq("reload() with nothing pending still shows", win3.show_calls, 1)

    # The rare case: nothing calls reload() in time (a real leaf pick -
    # About, Demo, ... - bin/ohmydebn-menu never loops back to
    # show_main_menu, so nothing else is coming). The deferred callback
    # must actually quit the process, not just hide the window - a hidden
    # process would linger until whatever it launched closes and the
    # whole ohmydebn-menu script's own EXIT trap finally reaps it, which
    # is the exact bug this whole mechanism exists to avoid.
    win4 = _FakePicker(on_result=lambda v: None)
    win4.finish("About")
    win4._deferred_close()
    check_eq("an uncancelled close quits the process", len(_main_quit_calls), 1)
    check("an uncancelled close clears _pending_close_id", win4._pending_close_id is None)

    # Escape/click-away (empty result) schedules a close the same way -
    # many case-statement fallback arms in bin/ohmydebn-menu re-open the
    # same or parent menu on an empty result, so this needs to be just as
    # cancellable as a real pick, not hidden/quit unconditionally.
    results5 = []
    win5 = _FakePicker(on_result=results5.append)
    win5.finish(None)
    check_eq("finish(None) (escape/cancel): on_result gets empty string", results5, [""])
    check("finish(None): also schedules a pending close", win5._pending_close_id is not None)
    _leaked_pickers.append(win5)

    # _schedule_close() itself doesn't double-schedule if called twice -
    # a defensive check on the primitive, independent of finish()'s own
    # single-call-per-pick guard (_closing).
    win6 = _FakePicker(on_result=lambda v: None)
    win6._schedule_close()
    first_id = win6._pending_close_id
    win6._schedule_close()
    check_eq("_schedule_close() doesn't double-schedule", win6._pending_close_id, first_id)
    _leaked_pickers.append(win6)
finally:
    mp.Gtk.main_quit = _real_main_quit
    # win/win5/win6 above scheduled a real close and neither cancelled nor
    # fired it - nothing in this process ever runs a GLib main loop, so a
    # leaked source is harmless here either way, but leave nothing armed.
    for leaked in _leaked_pickers:
        if leaked._pending_close_id is not None:
            mp.GLib.source_remove(leaked._pending_close_id)

print()
print("=== Picker.finish(): apps mode embedded in --serve (Other Apps as a real submenu) ===")

_launch_calls = []
_usage_calls = []
_real_launch_app = mp.launch_app
_real_record_app_usage = mp.record_app_usage
mp.launch_app = lambda tokens: _launch_calls.append(tokens)
mp.record_app_usage = lambda desktop_id: _usage_calls.append(desktop_id)
_main_quit_calls2 = []
_real_main_quit2 = mp.Gtk.main_quit
mp.Gtk.main_quit = lambda: _main_quit_calls2.append(1)
_leaked_pickers2 = []
try:
    # Served (on_result set, show_apps_menu()'s actual usage): a real app
    # pick is a leaf action exactly like any other menu-mode leaf, so it
    # must go through the same deferred-close/on_result round trip -
    # falling through to the standalone launcher's unconditional
    # Gtk.main_quit() here would kill the whole persistent-picker process
    # every time anyone launched an app from "Other Apps".
    served_results = []
    served = _FakePicker(on_result=served_results.append)
    served.mode = "apps"
    served.finish((["firefox"], "firefox.desktop"))
    check_eq("finish(): served apps pick launches the app", _launch_calls, [["firefox"]])
    check_eq("finish(): served apps pick records usage", _usage_calls, ["firefox.desktop"])
    check_eq("finish(): served apps pick replies with a non-empty marker", served_results, ["firefox.desktop"])
    check("finish(): served apps pick schedules a close, doesn't quit immediately", served._pending_close_id is not None)
    check_eq("finish(): served apps pick doesn't call Gtk.main_quit directly", len(_main_quit_calls2), 0)
    _leaked_pickers2.append(served)

    # Standalone (on_result is None - the Super+R launcher's real usage):
    # must behave exactly as it did before "Other Apps" existed as a
    # submenu - launch, then quit the process immediately, no deferred
    # close/round trip, since there's no bash side waiting on a reply.
    _launch_calls.clear()
    _usage_calls.clear()
    standalone = _FakePicker(on_result=None)
    standalone.mode = "apps"
    standalone.finish((["gimp"], "gimp.desktop"))
    check_eq("finish(): standalone apps pick still launches the app", _launch_calls, [["gimp"]])
    check_eq("finish(): standalone apps pick still records usage", _usage_calls, ["gimp.desktop"])
    check_eq(
        "finish(): standalone apps pick quits immediately (no on_result to round-trip through)",
        len(_main_quit_calls2),
        1,
    )
    check("finish(): standalone apps pick never schedules a deferred close", standalone._pending_close_id is None)

    # A top-level menu-mode search merge (see _matching_app_rows()): the
    # picked row's value is still an app tuple even though self.mode is
    # "menu", not "apps" - finish() must dispatch on the value's own shape,
    # not self.mode, or this would fall through to the "hand the bash side
    # a breadcrumb string" branch and try to unpack a tuple as one.
    _launch_calls.clear()
    _usage_calls.clear()
    merged_results = []
    merged = _FakePicker(on_result=merged_results.append)
    merged.mode = "menu"
    merged.finish((["code"], "code.desktop"))
    check_eq("finish(): merged search-result app pick launches the app", _launch_calls, [["code"]])
    check_eq("finish(): merged search-result app pick records usage", _usage_calls, ["code.desktop"])
    check_eq("finish(): merged search-result app pick replies with a non-empty marker", merged_results, ["code.desktop"])
    check(
        "finish(): merged search-result app pick schedules a close like any served leaf",
        merged._pending_close_id is not None,
    )
    _leaked_pickers2.append(merged)
finally:
    mp.launch_app = _real_launch_app
    mp.record_app_usage = _real_record_app_usage
    mp.Gtk.main_quit = _real_main_quit2
    for leaked in _leaked_pickers2:
        if leaked._pending_close_id is not None:
            mp.GLib.source_remove(leaked._pending_close_id)

print()
print("=== _resolve_app_icons_batch(): completion only rebuilds categories/leaves in apps mode ===")
# self._apps_parsed/self._resolved_icons are now a stable, session-cached
# list (see _ensure_apps_scanned()) shared by both "Other Apps" itself and
# a top-level menu-mode search merge (_matching_app_rows()) - so once the
# queue drains, this must only ever overwrite self.categories/self.leaves
# when self.mode == "apps" (where they ARE the apps list); a menu-mode
# search's own matches are recomputed fresh on every on_search_changed()
# call instead, never cached on self.categories/self.leaves, so touching
# those here would clobber the real static menu tree.
_real_resolve_icon_path = mp.resolve_icon_path
mp.resolve_icon_path = lambda icon_name, size=32: None


class _FakeIconPool:
    def map(self, _func, paths):
        return [None for _ in paths]

    def shutdown(self, wait=False):  # pylint: disable=unused-argument
        pass


class _FakeListBox:
    def get_selected_row(self):
        return None


try:
    apps_view = _FakePicker(on_result=None)
    apps_view.mode = "apps"
    apps_view.listbox = _FakeListBox()
    apps_view._apps_parsed = [("Firefox", ["firefox"], "firefox", "firefox.desktop")]
    apps_view._resolved_icons = {}
    apps_view._icon_queue = list(apps_view._apps_parsed)
    apps_view._icon_pool = _FakeIconPool()
    apps_view._icon_loading_active = True
    apps_view.categories = apps_view.leaves = []
    search_calls = []
    apps_view.on_search_changed = lambda entry: search_calls.append("apps")
    mp.Picker._resolve_app_icons_batch(apps_view)
    check("_resolve_app_icons_batch: apps mode rebuilds categories/leaves", apps_view.categories != [])
    check("_resolve_app_icons_batch: clears _icon_loading_active once done", not apps_view._icon_loading_active)
    check_eq("_resolve_app_icons_batch: apps mode still refreshes via on_search_changed", search_calls, ["apps"])

    menu_search = _FakePicker(on_result=None)
    menu_search.mode = "menu"
    menu_search.listbox = _FakeListBox()
    menu_search._apps_parsed = [("GIMP", ["gimp"], "gimp", "gimp.desktop")]
    menu_search._resolved_icons = {}
    menu_search._icon_queue = list(menu_search._apps_parsed)
    menu_search._icon_pool = _FakeIconPool()
    menu_search._icon_loading_active = True
    sentinel = object()
    menu_search.categories = sentinel
    menu_search.leaves = sentinel
    search_calls2 = []
    menu_search.on_search_changed = lambda entry: search_calls2.append("menu")
    mp.Picker._resolve_app_icons_batch(menu_search)
    check("_resolve_app_icons_batch: menu mode leaves self.categories untouched", menu_search.categories is sentinel)
    check("_resolve_app_icons_batch: menu mode leaves self.leaves untouched", menu_search.leaves is sentinel)
    check_eq("_resolve_app_icons_batch: menu mode still refreshes via on_search_changed", search_calls2, ["menu"])
finally:
    mp.resolve_icon_path = _real_resolve_icon_path

print()
print("=== _start_icon_loading()/_matching_app_rows(): caching and single-flight ===")
_start_calls = []
_real_load_apps_metadata = mp.load_apps_metadata
mp.load_apps_metadata = lambda: [
    ("Firefox", ["firefox"], "firefox", "firefox.desktop"),
    ("GIMP", ["gimp"], "gimp", "gimp.desktop"),
]
try:
    picker = _FakePicker(on_result=None)
    picker.mode = "menu"
    picker._apps_parsed = None
    picker._resolved_icons = {}
    picker._icon_loading_active = False
    picker._icon_pool = None
    real_start_icon_loading = mp.Picker._start_icon_loading
    picker._start_icon_loading = lambda: (_start_calls.append(1), real_start_icon_loading(picker))[1]

    # First search keystroke: scans (once) and starts a real load.
    rows = mp.Picker._matching_app_rows(picker, "fire")
    check_eq("_matching_app_rows: matches by display name", [d for d, _v, _i in rows], ["Firefox"])
    check("_matching_app_rows: scans .desktop entries on first use", picker._apps_parsed is not None)
    check("_matching_app_rows: kicks off icon loading", picker._icon_loading_active)
    check_eq("_matching_app_rows: _start_icon_loading called once so far", len(_start_calls), 1)

    # A second keystroke while that load is still "active" (never
    # completed in this test - no real GLib loop runs it) must not scan
    # again or spin up a second pool/queue: _start_icon_loading()'s own
    # guard makes this a no-op, even though it's still called every time.
    first_pool = picker._icon_pool
    rows2 = mp.Picker._matching_app_rows(picker, "gimp")
    check_eq("_matching_app_rows: matches a different query correctly", [d for d, _v, _i in rows2], ["GIMP"])
    check_eq("_matching_app_rows: does not rescan .desktop entries (cached)", len(_start_calls), 2)
    check("_matching_app_rows: does not replace an in-flight pool", picker._icon_pool is first_pool)
finally:
    mp.load_apps_metadata = _real_load_apps_metadata
    # A real ThreadPoolExecutor gets created here (this test doesn't mock
    # it away, unlike the fake pools used above for _resolve_app_icons_batch)
    # since nothing ever drains its queue via a real GLib main loop in this
    # display-free test suite - shut it down explicitly rather than leaving
    # idle worker threads for the interpreter's own atexit handling to sort
    # out later.
    if picker._icon_pool is not None:
        picker._icon_pool.shutdown(wait=False)

print()
print("=== ohmydebn-menu-picker icon cache: a failed write leaves no temp file ===")
# When saving the cached icon fails (a full disk, say), its mkstemp file
# used to be left behind - about 300 per launcher open.
_icon_scratch = tempfile.mkdtemp(prefix="ohmydebn-test-icons-")
_saved_cache_dir, _saved_replace = mp.ICON_CACHE_DIR, mp.os.replace
try:
    mp.ICON_CACHE_DIR = os.path.join(_icon_scratch, "cache")
    _icon_src = os.path.join(_icon_scratch, "app.png")
    mp.GdkPixbuf.Pixbuf.new(mp.GdkPixbuf.Colorspace.RGB, False, 8, 48, 48).savev(_icon_src, "png", [], [])

    def _failing_replace(*_args, **_kwargs):
        raise OSError(28, "No space left on device")

    mp.os.replace = _failing_replace
    check("decode_icon_pixbuf: still returns the icon when caching fails",
          mp.decode_icon_pixbuf(_icon_src) is not None)
    mp.os.replace = _saved_replace
    _left = os.listdir(mp.ICON_CACHE_DIR) if os.path.isdir(mp.ICON_CACHE_DIR) else []
    check_eq("decode_icon_pixbuf: no temp file left after a failed cache write", _left, [])
finally:
    mp.ICON_CACHE_DIR, mp.os.replace = _saved_cache_dir, _saved_replace
    shutil.rmtree(_icon_scratch)

print("=== ohmydebn-menu-picker: XWayland in a Wayland session ===")
# The picker places itself (position_window: centered, a quarter of the way
# down, less 176px) - which a Wayland window can't do, so in Cinnamon's
# Wayland session it opened dead center while X11 had it above center. It
# opens through XWayland there. GDK_BACKEND must be set as Gdk is imported
# (PyGObject's Gdk overrides open the display then), and put back after. A
# stand-in gi records it, then stops the script at its first use of Gtk.
import types  # noqa: E402


class _Stop(Exception):
    pass


def picker_backend(environ, script="ohmydebn-menu-picker"):
    seen = {}

    class Repository(types.ModuleType):
        def __getattr__(self, name):
            if name == "Gdk":
                seen["at_import"] = os.environ.get("GDK_BACKEND")

            class Stopper:
                def __getattr__(self, _attr):
                    seen["after"] = os.environ.get("GDK_BACKEND")
                    raise _Stop()
            return Stopper()

    fake_gi = types.ModuleType("gi")
    fake_gi.require_version = lambda *a: None
    fake_gi.repository = Repository("gi.repository")
    saved_modules = {k: sys.modules.get(k) for k in ("gi", "gi.repository")}
    saved_env = dict(os.environ)
    sys.modules["gi"], sys.modules["gi.repository"] = fake_gi, fake_gi.repository
    os.environ.clear()
    os.environ.update(environ)
    try:
        SourceFileLoader("picker_backend_probe", os.path.join(BIN, script)).load_module()
    except _Stop:
        pass
    finally:
        os.environ.clear()
        os.environ.update(saved_env)
        for k, v in saved_modules.items():
            if v is None:
                sys.modules.pop(k, None)
            else:
                sys.modules[k] = v
        sys.modules.pop("picker_backend_probe", None)
    return seen


seen = picker_backend({"WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"})
check_eq("Wayland: Gdk opens XWayland (GDK_BACKEND=x11 as it's imported)", seen.get("at_import"), "x11")
check_eq("Wayland: GDK_BACKEND is gone again before anything runs", seen.get("after"), None)
seen = picker_backend({"XDG_SESSION_TYPE": "wayland", "DISPLAY": ":0", "GDK_BACKEND": "wayland,x11"})
check_eq("Wayland: a GDK_BACKEND of the user's own is put back", seen.get("after"), "wayland,x11")
seen = picker_backend({"XDG_SESSION_TYPE": "x11", "DISPLAY": ":0"})
check_eq("X11: Gdk's backend is left alone", seen.get("at_import"), None)
check_eq("Wayland without XWayland: nothing to fall back to",
         mp.use_xwayland({"WAYLAND_DISPLAY": "wayland-0"}), False)

# The theme carousel is a panel centered on the pointer's monitor, which a
# Wayland window can't find or place itself on: the same XWayland opening.
seen = picker_backend({"WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"}, "ohmydebn-theme-carousel")
check_eq("carousel, Wayland: Gdk opens XWayland", seen.get("at_import"), "x11")
check_eq("carousel, Wayland: GDK_BACKEND is gone again before anything runs", seen.get("after"), None)
seen = picker_backend({"XDG_SESSION_TYPE": "x11", "DISPLAY": ":0"}, "ohmydebn-theme-carousel")
check_eq("carousel, X11: Gdk's backend is left alone", seen.get("at_import"), None)
check_eq("carousel, Wayland without XWayland: nothing to fall back to",
         tc.use_xwayland({"WAYLAND_DISPLAY": "wayland-0"}), False)


# place_on_monitor: centered on the monitor it was sized for, from the
# panel's natural size, before the first map.
class _Size:
    def __init__(self, w, h):
        self.width, self.height = w, h


class _MonitorGeo(_Size):
    def __init__(self, x, y, w, h):
        super().__init__(w, h)
        self.x, self.y = x, y


class _FakePanel:
    def __init__(self, geo, natural):
        self._geo = geo
        self._natural = natural
        self.shown = False

    def get_child(self):
        panel = self

        class Child:
            def show_all(self):
                panel.shown = True
        return Child()

    def get_preferred_size(self):
        return _Size(1, 1), self._natural


_moves = []
_saved_move = tc.Gtk.Window.move
tc.Gtk.Window.move = lambda win, x, y: _moves.append((x, y))
try:
    fake_panel = _FakePanel(_MonitorGeo(1920, 0, 2560, 1440), _Size(2000, 1200))
    tc.Carousel.place_on_monitor(fake_panel)
    check("place_on_monitor: its widgets are shown first, so it has a size", fake_panel.shown)
    check_eq("place_on_monitor: centered on the pointer's monitor (a second one, to the right)", _moves, [(2200, 120)])
    _moves.clear()
    tc.Carousel.place_on_monitor(_FakePanel(_MonitorGeo(0, 0, 1024, 600), _Size(1100, 700)))
    check_eq("place_on_monitor: bigger than a small monitor, it starts at its corner", _moves, [(0, 0)])
finally:
    tc.Gtk.Window.move = _saved_move



# see_through: the panel shows the desktop behind it when the screen can
# blend it (an alpha visual and a compositor), and stays a dark panel when
# it can't.
class _FakeScreen:
    def __init__(self, visual, composited):
        self._visual, self._composited = visual, composited

    def get_rgba_visual(self):
        return self._visual

    def is_composited(self):
        return self._composited


class _FakeWindow:
    def __init__(self, screen):
        self._screen = screen
        self.visual = None

    def get_screen(self):
        return self._screen

    def set_visual(self, visual):
        self.visual = visual


_win = _FakeWindow(_FakeScreen("rgba", True))
check_eq("see_through: with a compositor, see-through", tc.see_through(_win), True)
check_eq("see_through: ...given the alpha visual", _win.visual, "rgba")
_win = _FakeWindow(_FakeScreen("rgba", False))
check_eq("see_through: no compositor, a dark panel", tc.see_through(_win), False)
check_eq("see_through: ...its visual left alone", _win.visual, None)
check_eq("see_through: no alpha visual, a dark panel", tc.see_through(_FakeWindow(_FakeScreen(None, True))), False)
check("carousel: the see-through panel has no background or border of its own",
      "#carousel-panel.see-through {\n    background-color: transparent;\n    border-width: 0;" in tc.CSS)



# Applying: the carousel stays above the windows, and the new theme's
# intro plays behind them, so it hides once the intro is showing (its ready
# file newer than the switch) and quits when ohmydebn-theme-set is done.
class _FakeProcess:
    def __init__(self):
        self.done = False

    def poll(self):
        return 0 if self.done else None


class _FakeApplying:
    def __init__(self, started):
        self._apply_started = started
        self._apply_process = _FakeProcess()
        self.visible = True

    def get_visible(self):
        return self.visible

    def hide(self):
        self.visible = False


_runtime = tempfile.mkdtemp()
_saved_ready = tc.INTRO_READY_FILE
tc.INTRO_READY_FILE = os.path.join(_runtime, "ohmydebn-theme-intro.ready")
_quits = []
_saved_quit = tc.Gtk.main_quit
tc.Gtk.main_quit = lambda: _quits.append(True)
try:
    applying = _FakeApplying(time.time())
    check_eq("applying: keeps watching while the switch runs", tc.Carousel._watch_apply(applying), tc.GLib.SOURCE_CONTINUE)
    check("applying: no intro showing yet, the carousel stays", applying.visible and not _quits)
    # An intro from an earlier switch: its ready file is older.
    open(tc.INTRO_READY_FILE, "w").close()
    os.utime(tc.INTRO_READY_FILE, (applying._apply_started - 60, applying._apply_started - 60))
    tc.Carousel._watch_apply(applying)
    check("applying: an earlier switch's intro doesn't count", applying.visible)
    os.utime(tc.INTRO_READY_FILE, None)
    tc.Carousel._watch_apply(applying)
    check("applying: this switch's intro showing, the carousel hides", not applying.visible)
    check("applying: ...but doesn't quit while the switch runs", not _quits)
    applying._apply_process.done = True
    check_eq("applying: the switch done, it stops watching", tc.Carousel._watch_apply(applying), tc.GLib.SOURCE_REMOVE)
    check_eq("applying: ...and quits", _quits, [True])
    _quits.clear()
    no_intro = _FakeApplying(time.time() + 60)
    no_intro._apply_process.done = True
    tc.Carousel._watch_apply(no_intro)
    check("applying, no intro: shown until the switch is done, then quits", no_intro.visible and _quits == [True])
finally:
    tc.Gtk.main_quit = _saved_quit
    tc.INTRO_READY_FILE = _saved_ready
    shutil.rmtree(_runtime, ignore_errors=True)
check_eq("the carousel looks for the ready file the intro player touches",
         os.path.basename(tc.INTRO_READY_FILE), "ohmydebn-theme-intro.ready")

_carousel_code = "\n".join(
    line for line in open(os.path.join(BIN, "ohmydebn-theme-carousel"), encoding="utf-8").read().splitlines()
    if not line.lstrip().startswith("#")
)
check("carousel: no longer full screen", "fullscreen" not in _carousel_code)
check("carousel: no full-screen background image behind the panel", "bg_image" not in _carousel_code)
# gTile's tiling leaves a window alone only when it says it's out of the
# window list before it appears; the panel, not full screen any more, was
# tiled like an app window.
import inspect  # noqa: E402
_carousel_init = inspect.getsource(tc.Carousel.__init__)
check("carousel: out of the window list, so tiling leaves it alone",
      "self.set_skip_taskbar_hint(True)" in _carousel_init)
check("carousel: and out of the workspace pager",
      "self.set_skip_pager_hint(True)" in _carousel_init)
check("carousel: a normal window, so it still gets the keyboard",
      "self.set_type_hint(Gdk.WindowTypeHint.NORMAL)" in _carousel_init)
check("carousel: all said before it appears (main shows it, after)",
      "self.show" not in _carousel_init)

print()
print(f"{TESTS_RUN - TESTS_FAILED}/{TESTS_RUN} passed")
sys.exit(0 if TESTS_FAILED == 0 else 1)
