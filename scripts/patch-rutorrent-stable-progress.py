#!/usr/bin/env python3
"""Patch ruTorrent stable table progress markup.

The Appbox theme styles the bar itself, in
plugins/theme/themes/appbox/stable.css; other themes keep their own bars.
"""

import re
from pathlib import Path


STABLE_JS_FILES = [
    Path("/var/www/rutorrent/js/stable.js"),
    Path("/var/www/rutorrent/plugins/theme/themes/club-QuickBox/images/stable.js"),
]

OLD_TEXT = """<span class='meter-text' style='overflow: visible'>"""
NEW_TEXT = """<span class='meter-text'>"""

OLD_VALUE = """<div class='meter-value' style='float: left; height: 18px !important; margin-top: 4px !important; background-color: """
NEW_VALUE = """<div class='meter-value' style='background-color: """


def patch_stable_js_file(path: Path) -> bool:
    if not path.exists():
        return False

    content = path.read_text()
    patched = content.replace(OLD_TEXT, NEW_TEXT).replace(OLD_VALUE, NEW_VALUE)
    patched = patched.replace('.addClass("meter-text").css({overflow:"visible"}).text(celldata)', '.addClass("meter-text").text(celldata)')
    patched = re.sub(
        r"const nval = iv\(val\);\s*return \{\s*width: `\$\{nval\}%`,",
        "const nval = Math.max(0, Math.min(100, iv(val)));\n  return {\n    width: `${nval}%`,",
        patched,
    )

    if patched != content:
        path.write_text(patched)
        return True
    return False


def patch_stable_js() -> bool:
    changed = False
    found = False
    for path in STABLE_JS_FILES:
        if path.exists():
            found = True
            changed = patch_stable_js_file(path) or changed

    if not found:
        raise SystemExit("no stable.js files found to patch")

    return changed


def main() -> None:
    if patch_stable_js():
        print("Patched stable table progress")
    else:
        print("stable table progress already patched")


if __name__ == "__main__":
    main()
