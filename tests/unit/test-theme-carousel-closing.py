#!/usr/bin/python3
#
# Tests for bin/ohmydebn-theme-carousel once a theme is being applied
# (or the carousel is closing): no key and no thumbnail click may change
# anything. Left/Right relabeled the theme being applied as another one,
# and R twice ran ohmydebn-theme-remove on the user theme that
# ohmydebn-theme-set was copying from. The carousel's own on_key_press,
# move and move_background are taken from the script's source and run
# against a stand-in, so neither GTK nor a display is needed.

import ast
import os
import sys
import types

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SCRIPT = os.path.join(REPO_ROOT, "bin", "ohmydebn-theme-carousel")

TESTS_RUN = 0
TESTS_FAILED = 0


def check(desc, condition, detail=""):
    global TESTS_RUN, TESTS_FAILED
    TESTS_RUN += 1
    if condition:
        print(f"  ok - {desc}")
    else:
        print(f"  FAIL - {desc}{f' ({detail})' if detail else ''}")
        TESTS_FAILED += 1


print("=== bin/ohmydebn-theme-carousel: no input while a theme is applied ===")

source = open(SCRIPT).read()
methods = {}
for node in ast.walk(ast.parse(source)):
    if isinstance(node, ast.ClassDef) and node.name == "Carousel":
        for item in node.body:
            if isinstance(item, ast.FunctionDef) and item.name in ("on_key_press", "move", "move_background"):
                methods[item.name] = ast.get_source_segment(source, item)
check("the three methods are in the script", len(methods) == 3, ", ".join(sorted(methods)))


class Recorder:
    """Stands in for the carousel: records every call made on it, and any
    attribute nobody set fails loudly as a call that was recorded."""

    def __init__(self, **values):
        self.calls = []
        self.__dict__.update(values)

    def __getattr__(self, name):
        def record(*args, **kwargs):
            self.calls.append(name)
        return record


namespace = {}
for name, src in methods.items():
    # Gdk is only reached past the guard; a stand-in that records lookups
    # shows whether it was.
    gdk = types.SimpleNamespace()
    exec("\n".join(line[4:] if line.startswith("    ") else line for line in src.splitlines()),
         {"Gdk": gdk, "time": None}, namespace)

carousel = Recorder(_closing=True, _search_open=False, _remove_armed=False,
                    slugs=["nord", "tokyo-night", "my-theme"], index=2,
                    backgrounds=["a.jpg", "b.jpg"], bg_index=0)
for key in ("Left", "Right", "r", "s", "Return", "Escape"):
    event = types.SimpleNamespace(keyval=key, state=0, string=key)
    try:
        handled = namespace["on_key_press"](carousel, None, event)
    except Exception as e:  # reaching Gdk.KEY_* means the guard let it through
        handled = f"went on to handle it ({type(e).__name__})"
    check(f"applying: {key} is swallowed", handled is True, str(handled))
check("applying: no key changed anything", carousel.calls == [] and carousel.index == 2, str(carousel.calls))

namespace["move"](carousel, 1)
namespace["move_background"](carousel, 1)
check("applying: a side-ring click doesn't change the theme", carousel.index == 2, str(carousel.index))
check("applying: a background click doesn't change the background", carousel.bg_index == 0, str(carousel.bg_index))
check("applying: nothing is redrawn", carousel.calls == [], str(carousel.calls))

browsing = Recorder(_closing=False, slugs=["nord", "tokyo-night"], index=0, backgrounds=["a.jpg", "b.jpg"], bg_index=0)
namespace["move"](browsing, 1)
namespace["move_background"](browsing, 1)
check("browsing: clicks still move", browsing.index == 1 and browsing.bg_index == 1,
      f"{browsing.index} {browsing.bg_index}")

print(f"\n{TESTS_RUN - TESTS_FAILED}/{TESTS_RUN} passed")
sys.exit(1 if TESTS_FAILED else 0)
