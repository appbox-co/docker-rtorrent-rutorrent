#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

root = Path(__file__).parents[1]
helper = root / "rootfs/usr/local/bin/carry-over-rtorrent-limits.py"
spec = importlib.util.spec_from_file_location("carry_over", helper)
carry_over = importlib.util.module_from_spec(spec)
spec.loader.exec_module(carry_over)

TEMPLATE = (root / "rootfs/tpls/.rtorrent.rc").read_text()
# The limits and preload lines of the .rtorrent.rc shipped in 3.10-15.
STOCK_3_10 = """# Appbox ruTorrent 3.11-4 config
throttle.max_downloads.global.set = 100
throttle.max_uploads.global.set   = 100

min_peers = 20
max_peers = 70
min_peers_seed = 10
max_peers_seed = 70
max_uploads = 70

pieces.preload.type.set = 1
pieces.preload.min_size.set = 1
pieces.preload.min_rate.set = 1"""


def values(config):
    return {name.strip(): value.strip() for name, _, value in
            (line.partition("=") for line in config.splitlines() if line.startswith("throttle."))}


class CarryOverTest(unittest.TestCase):
    def convert(self, old):
        with tempfile.TemporaryDirectory() as directory:
            source, destination = Path(directory) / "old", Path(directory) / ".rtorrent.rc"
            source.write_bytes(old)
            subprocess.run([sys.executable, helper, source, root / "rootfs/tpls/.rtorrent.rc", destination],
                           check=True, capture_output=True)
            self.assertEqual(sorted(p.name for p in Path(directory).iterdir()), [".rtorrent.rc", "old"])
            return destination.read_text()

    def test_every_limit_is_in_the_template(self):
        self.assertLessEqual(set(carry_over.LIMITS), set(values(TEMPLATE)))

    def test_stock_3_10_limits_are_kept_and_nothing_else_changes(self):
        converted = self.convert(STOCK_3_10.encode())
        expected = {"throttle.min_peers.normal.set": "20", "throttle.max_peers.normal.set": "70",
                    "throttle.min_peers.seed.set": "10", "throttle.max_peers.seed.set": "70",
                    "throttle.max_uploads.set": "70", "throttle.max_uploads.global.set": "100"}
        self.assertEqual(values(converted), values(TEMPLATE) | expected)

        def other_lines(config):
            return [line for line in config.splitlines() if line.partition("=")[0].strip() not in expected]
        self.assertEqual(other_lines(converted), other_lines(TEMPLATE))
        # 05-appbox.sh and 03-config.sh would treat this text as an old configuration.
        self.assertNotIn("Appbox ruTorrent", converted)

    def test_edited_limits_win_over_earlier_lines(self):
        old = b"max_uploads = 70\r\n#max_uploads = 5\r\n  throttle.max_uploads.set=350 \r\n" \
              b"min_peers_seed = -1\r\nmax_peers = 0\r\n# caf\xe9\r\n"
        converted = values(self.convert(old))
        self.assertEqual(converted["throttle.max_uploads.set"], "350")
        self.assertEqual(converted["throttle.min_peers.seed.set"], "-1")
        self.assertEqual(converted["throttle.max_peers.normal.set"], "0")

    def test_values_rtorrent_would_refuse_keep_the_default(self):
        for bad in ("70M", "", "-1", "65537", "$cat=5", "7 0", "٧"):
            with self.subTest(bad):
                self.assertEqual(self.convert(f"max_uploads = {bad}\n".encode()), TEMPLATE)

    def test_no_limits_gives_the_template(self):
        self.assertEqual(self.convert(b""), TEMPLATE)


if __name__ == "__main__":
    unittest.main()
