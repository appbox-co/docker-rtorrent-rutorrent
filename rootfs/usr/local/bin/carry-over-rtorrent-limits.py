#!/usr/bin/env python3
"""Write the current default .rtorrent.rc with the peer and upload limits of an
old Appbox configuration (rTorrent 0.9.6), so that an update does not change them.

Only plain numbers for the settings below are copied. rTorrent does not start
when it rejects a single line, and 0.16 rejects some of the old ones, such as
pieces.preload.min_size.set = 1.
"""

import os
from pathlib import Path
import re
import sys

# rTorrent setting: (its short name in 0.9.6, lowest value). For the seed
# limits, -1 means "same as downloading".
LIMITS = {
    "throttle.min_peers.normal.set": ("min_peers", 0),
    "throttle.max_peers.normal.set": ("max_peers", 0),
    "throttle.min_peers.seed.set": ("min_peers_seed", -1),
    "throttle.max_peers.seed.set": ("max_peers_seed", -1),
    "throttle.max_uploads.set": ("max_uploads", 0),
    "throttle.max_uploads.global.set": ("max_uploads_global", 0),
}
HIGHEST = 65536  # libtorrent refuses to load torrents above this
SETTINGS = {short: setting for setting, (short, _) in LIMITS.items()} | {setting: setting for setting in LIMITS}


def read_limits(old):
    """The limits rTorrent applied: the last valid line for each setting."""
    limits = {}
    for line in old.splitlines():
        name, _, value = (part.strip() for part in line.partition("="))
        setting = SETTINGS.get(name)
        if setting is None:
            continue
        if re.fullmatch(r"-?[0-9]{1,5}", value) and LIMITS[setting][1] <= int(value) <= HIGHEST:
            limits[setting] = int(value)
        else:
            print(f"  Ignoring '{line.strip()}': not a number rTorrent accepts")
    return limits


def apply_limits(limits, template):
    lines = template.splitlines(keepends=True)
    for index, line in enumerate(lines):
        setting = line.partition("=")[0].strip()
        if setting in limits:
            lines[index] = f"{setting} = {limits[setting]}\n"
    return "".join(lines)


def main(old, template, destination):
    limits = read_limits(old.read_text(encoding="utf-8", errors="replace"))
    new = destination.with_name(destination.name + ".new")
    new.write_text(apply_limits(limits, template.read_text(encoding="utf-8")), encoding="utf-8")
    os.replace(new, destination)
    for setting, value in limits.items():
        print(f"  Kept {setting} = {value}")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:4]))
