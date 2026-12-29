#!/usr/bin/env python3
"""Start and stop ruTorrent with 3,200 torrents on a slow disk.

Usage, as root on the dedicated builder:

    python3 release/start-stop-check.py <image> [--overlay] [--delay-ms 60] [--during-save | --cold]

Two containers run side by side, each on its own copy of the same session: the
image under test and the published 5.3.15.17 as the control. Each one is started,
downloads for a while, gets `docker stop -t 30` and is started again.

--overlay      test the files in this checkout on top of <image>, before building
--delay-ms     time added to every disk request while running and stopping. 23 matches
               ticket 900512. 60 leaves more torrents unsaved when the control is killed
--during-save  stop while the regular session save is running. Pieces that arrived
               after it began may then be downloaded again
--cold         also start with that delay and an empty page cache, then stop there
               (start times only, about 8 minutes with 23 ms)

The session holds 2,914 stopped torrents, 280 seeds (a quarter on an HTTP tracker
and a quarter on a UDP tracker that never answer) and 6 active downloads, one of
which finishes before the stop. The downloads are the last ones session.save
reaches. Fails when the image under test prints the old per-file listing, repeats
the upgrade notice, needs the forced kill, or checks a whole download again. Also
fails when the control does not, because then the run proves nothing.
"""
import argparse
import hashlib
import http.server
import json
import os
import random
import re
import secrets
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import xmlrpc.client
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

CONTROL = "repo.cylo.net/rutorrent@sha256:b9871d9b861b09724134b74940ee1d104dd25b3fcce5beb532f4cb66a025b209"  # 5.3.15.17
STOPPED, SEEDING, DOWNLOADS = 2914, 280, 6
PIECE, PIECES = 1 << 20, 512
# rTorrent does not load torrents in directory order. With 3,200 torrents these
# directory positions are loaded, and therefore saved, last. The run stops with a
# message when that is no longer so.
LOADED_LAST = [2037, 2038, 1013, 2039, 1014, 2040]
# The regular save starts 60 seconds after rTorrent. A download it has reached no
# longer needs a whole check after a kill, so stop before it starts, or soon after.
RUN_SECONDS, RUN_SECONDS_DURING_SAVE = 40, 75
RUN = "rutorrent-start-stop-" + secrets.token_hex(4)
LABEL = "appbox.release-gate=" + RUN
REPO = Path(__file__).resolve().parent.parent


def sh(*args, check=True):
    result = subprocess.run([str(a) for a in args], capture_output=True, text=True, timeout=900)
    if check and result.returncode:
        raise RuntimeError(f"{' '.join(str(a) for a in args[:3])}: {result.stderr[-800:]}")
    return result.stdout.strip()


# --- Trackers, run in a container of their own -------------------------------

def tracker():
    """8123 names the seeder as the only peer; 8124/tcp and 9999/udp never answer."""
    class Announce(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            peers = socket.inet_aton(socket.gethostbyname("seeder")) + struct.pack("!H", 51000)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"d8:intervali60e5:peers%d:" % len(peers) + peers + b"e")

        def log_message(self, *args):
            pass

    silent = socket.create_server(("0.0.0.0", 8124), backlog=512)
    silent_udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    silent_udp.bind(("0.0.0.0", 9999))
    held = []

    def hold():
        while True:
            held.append(silent.accept()[0])

    threading.Thread(target=hold, daemon=True).start()
    http.server.ThreadingHTTPServer(("0.0.0.0", 8123), Announce).serve_forever()


# --- Session fixture ---------------------------------------------------------

def encode(value):
    if isinstance(value, int):
        return b"i%de" % value
    if isinstance(value, str):
        value = value.encode()
    if isinstance(value, bytes):
        return b"%d:" % len(value) + value
    if isinstance(value, list):
        return b"l" + b"".join(map(encode, value)) + b"e"
    return b"d" + b"".join(encode(k) + encode(value[k]) for k in sorted(value)) + b"e"


def decode(data, i=0):
    kind = data[i:i + 1]
    if kind == b"i":
        end = data.index(b"e", i)
        return int(data[i + 1:end]), end + 1
    if kind in b"ld":
        items, i = [], i + 1
        while data[i:i + 1] != b"e":
            item, i = decode(data, i)
            items.append(item)
        return (items if kind == b"l" else dict(zip(items[::2], items[1::2]))), i + 1
    colon = data.index(b":", i)
    end = colon + 1 + int(data[i:colon])
    return data[colon + 1:end], end


def torrent(name, length, piece, pieces, tracker_url, started, done, mtime, directory, bitfield=None):
    """Returns the info hash and the three session files rTorrent keeps for a torrent."""
    total = len(pieces) // 20
    info = {"name": name, "length": length, "piece length": piece, "pieces": pieces, "private": 1}
    digest = hashlib.sha1(encode(info)).hexdigest().upper()
    earlier = int(time.time()) - 9999
    return digest, {
        ".torrent": encode({"announce": tracker_url, "info": info}),
        ".torrent.rtorrent": encode({
            "state": started, "state_changed": earlier, "state_counter": 1, "complete": int(done == total), "hashing": 0,
            "directory": directory, "chunks_done": done, "chunks_wanted": total - done, "priority": 2, "key": 1,
            "timestamp.started": earlier, "timestamp.finished": earlier if done == total else 0,
            "total_uploaded": 1, "total_downloaded": 1, "ignore_commands": 0, "views": [], "tied_to_file": "",
            "loaded_file": "", "custom1": "", "custom2": "", "custom3": "", "custom4": "", "custom5": ""}),
        ".torrent.libtorrent_resume": encode({
            "bitfield": bitfield or done, "peers": [], "trackers": {},
            "files": [{"mtime": mtime, "completed": done, "priority": 1}]}),
    }


def build_fixture(app, seeder):
    """Fills two /torrents trees and returns the info hashes of the downloads."""
    for root in (app, seeder):
        for folder in ("config/rtorrent/session", "config/rtorrent/log", "config/rutorrent", "completed", "downloading"):
            (root / folder).mkdir(parents=True)
        (root / "config/rtorrent/.session").symlink_to("session")
    # What an upgrade from 3.10 leaves behind.
    (app / "config/rutorrent/html").mkdir()
    (app / "config/rtorrent/.rtorrent.rc.bak").write_text("# Appbox ruTorrent\n")

    session = []
    for i in range(STOPPED):
        session.append(torrent(f"stopped-{i}", 1000 << 22, 1 << 22, random.randbytes(20000), "http://tracker:8123/announce",
                               0, 1000, 0, "/torrents/completed"))
    trackers = ["http://tracker:8123/announce", "http://tracker:8123/announce", "http://silent:8124/announce",
                "udp://silent:9999/announce"]
    for i in range(SEEDING):
        data, path = random.randbytes(65536), app / f"completed/seed-{i}"
        path.write_bytes(data)
        session.append(torrent(path.name, len(data), len(data), hashlib.sha1(data).digest(), trackers[i % 4],
                               1, 1, int(path.stat().st_mtime), "/torrents/completed"))

    downloads, seeds = [], []
    for i in range(DOWNLOADS):
        done = PIECES - 12 if i == 0 else PIECES * 3 // 5
        full, part, hashes = seeder / f"completed/download-{i}", app / f"downloading/download-{i}", b""
        with open(full, "wb") as whole, open(part, "wb") as begun:
            for n in range(PIECES):
                data = random.randbytes(PIECE)
                whole.write(data)
                begun.write(data if n < done else bytes(PIECE))
                hashes += hashlib.sha1(data).digest()
        bits = bytes(sum(0x80 >> b for b in range(8) if byte * 8 + b < done) for byte in range(PIECES // 8))
        fixed = (part.name, PIECES * PIECE, PIECE, hashes, "http://tracker:8123/announce", 1)
        downloads.append(torrent(*fixed, done, int(part.stat().st_mtime), "/torrents/downloading", bits))
        seeds.append(torrent(*fixed, PIECES, int(full.stat().st_mtime), "/torrents/completed"))

    # Fill the gaps in the directory so that file order is creation order.
    for i in range(1200):
        (app / f"config/rtorrent/session/pad-{i:044d}").touch()
    for position, item in sorted(zip(LOADED_LAST, downloads), key=lambda pair: pair[0]):
        session.insert(position, item)
    for root, items in ((app, session), (seeder, seeds)):
        for digest, files in items:
            for suffix, data in files.items():
                (root / f"config/rtorrent/session/{digest}{suffix}").write_bytes(data)
    return [digest for digest, _ in downloads]


# --- One container on its own delayed disk -----------------------------------

class App:
    def __init__(self, name, image, overlay, work, downloads, options):
        self.name, self.work, self.downloads, self.options = name, work, downloads, options
        self.container = f"{RUN}-{name}"
        self.root = work / name
        self.disk = work / f"{name}.xfs"
        self.loop = None
        self.image, self.overlay = image, overlay

    def table(self, delay):
        return f"0 {self.disk.stat().st_size // 512} delay {self.loop} 0 {delay}"

    def set_delay(self, delay):
        sh("dmsetup", "suspend", self.container)
        sh("dmsetup", "reload", self.container, "--table", self.table(delay))
        sh("dmsetup", "resume", self.container)

    def mount(self):
        sh("mount", "-t", "xfs", "-o", "nouuid", f"/dev/mapper/{self.container}", self.root)

    def prepare(self):
        sh("cp", "--sparse=always", self.work / "base.xfs", self.disk)
        self.loop = sh("losetup", "--find", "--show", self.disk)
        sh("dmsetup", "create", self.container, "--table", self.table(0))
        self.root.mkdir()
        self.mount()
        config = self.root / "config/rtorrent/.rtorrent.rc"
        config.write_text(sh("docker", "run", "--rm", "--entrypoint", "cat", self.image, "/tpls/.rtorrent.rc") + (
            "\nthrottle.global_down.max_rate.set_kb = 6144"
            "\nlog.open_file = \"check\", /torrents/config/rtorrent/log/check.log"
            "\nlog.add_output = \"resume_data\", \"check\"\nlog.add_output = \"error\", \"check\"\n"))
        os.chown(config, 1000, 1000)
        extra = []
        if self.overlay:
            # The container changes the owner of these files, so give it copies.
            for number, target in enumerate(("/etc/cont-init.d/05-appbox.sh", "/tpls/etc/rtorrent/.rtlocal.rc")):
                copy = self.work / f"overlay-{number}"
                sh("cp", "-p", f"{REPO}/rootfs{target}", copy)
                extra += ["-v", f"{copy}:{target}"]
            grace = re.search(r'^ENV S6_KILL_GRACETIME="(\d+)"', (REPO / "Dockerfile.start-stop").read_text(), re.M)
            extra += ["-e", "S6_KILL_GRACETIME=" + grace.group(1)]
        sh("docker", "create", "--name", self.container, "--label", LABEL, "--network", RUN, "-e", "USERNAME=check",
           "-e", "PASSWORD=" + secrets.token_hex(12), "-e", "RT_INC_PORT=51000", "-e", "RT_DHT_PORT=51001",
           "-e", "RT_PREALLOCATE_TYPE=1", *extra, "-v", f"{self.root}:/torrents", self.image)

    def cleanup(self):
        sh("docker", "rm", "-fv", self.container, check=False)
        sh("umount", self.root, check=False)
        sh("dmsetup", "remove", "--retry", self.container, check=False)
        if self.loop:
            sh("losetup", "-d", self.loop, check=False)

    def rpc(self, method, *args, wait=300):
        """Calls rTorrent on its own socket. Retries while it is not up yet or too busy to answer."""
        deadline = time.time() + wait
        while True:
            try:
                return self.rpc_once(method, args)
            except OSError:
                if time.time() > deadline:
                    raise RuntimeError(f"{self.name}: rTorrent did not answer {method} in {wait} s")
                time.sleep(0.2)

    def rpc_once(self, method, args):
        pid = sh("docker", "inspect", "-f", "{{.State.Pid}}", self.container)
        body = xmlrpc.client.dumps(args, methodname=method).encode()
        headers = b"CONTENT_LENGTH\0%d\0SCGI\x001\0" % len(body)
        folder = os.open(f"/proc/{pid}/root/var/run/rtorrent", os.O_PATH)
        try:
            with socket.socket(socket.AF_UNIX) as connection:
                connection.settimeout(30)
                connection.connect(f"/proc/self/fd/{folder}/scgi.socket")
                connection.sendall(b"%d:" % len(headers) + headers + b"," + body)
                answer = b"".join(iter(lambda: connection.recv(65536), b""))
        finally:
            os.close(folder)
        if b"<?xml" not in answer:
            raise ConnectionError("empty answer")
        return xmlrpc.client.loads(answer[answer.index(b"<?xml"):])[0][0]

    def log_lines(self, since):
        result = subprocess.run(["docker", "logs", "-t", "--since", f"{since:.3f}", self.container], capture_output=True, text=True)
        return sorted((result.stdout + result.stderr).splitlines())

    def start(self):
        """Starts the container and returns its log and the seconds to init, services and rTorrent's first answer."""
        sh("docker", "start", self.container)
        began = stamp(sh("docker", "inspect", "-f", "{{.State.StartedAt}}", self.container))
        self.rpc("system.client_version", wait=900)
        answered = time.time() - began
        lines = self.log_lines(began)
        services = next(stamp(line.split()[0]) - began for line in lines if "legacy-services: starting" in line)
        return "\n".join(lines), round(services, 1), round(answered, 1)

    def chunks(self):
        return [self.rpc("d.completed_chunks", digest) for digest in self.downloads]

    def saved_chunks(self):
        result = []
        for digest in self.downloads:
            data = decode((self.root / f"config/rtorrent/session/{digest}.torrent.libtorrent_resume").read_bytes())[0]
            bits = data[b"bitfield"]
            result.append(bits if isinstance(bits, int) else sum(byte.bit_count() for byte in bits))
        return result

    def check_log(self):
        return (self.root / "config/rtorrent/log/check.log").read_text(errors="replace")

    def run(self):
        report = {}
        self.prepare()
        if self.options.cold:
            sh("umount", self.root)
            self.mount()
            self.set_delay(self.options.delay_ms)
            _, report["services start (s)"], report["rTorrent answers (s)"] = self.start()
            return report

        log, report["services start (s)"], report["rTorrent answers (s)"] = self.start()
        report["listing"] = "Session files found from previous installation" in log
        report["notice on first start"] = "UPGRADE DETECTED" in log
        if set(self.rpc("download_list")[-DOWNLOADS:]) != set(self.downloads):
            raise RuntimeError(f"{self.name}: the downloads are not loaded last, update LOADED_LAST")

        self.set_delay(self.options.delay_ms)
        time.sleep(RUN_SECONDS_DURING_SAVE if self.options.during_save else RUN_SECONDS)
        report["pieces before stop"] = self.chunks()
        began = time.time()
        sh("docker", "stop", "-t", "30", self.container)
        report["stop (s)"] = round(time.time() - began, 1)
        report["exit code"] = int(sh("docker", "inspect", "-f", "{{.State.ExitCode}}", self.container))
        report["pieces saved"] = self.saved_chunks()
        # rTorrent empties this log at every start, so read it before the next one.
        report["session save errors"] = self.check_log().count("Storage errors saving session data")

        self.set_delay(0)
        log, _, report["rTorrent answers after restart (s)"] = self.start()
        report["notice on second start"] = "UPGRADE DETECTED" in log
        began = time.time()
        while any(self.rpc("d.hashing", digest) for digest in self.downloads) and time.time() - began < 300:
            time.sleep(0.5)
        report["checks finished after (s)"] = round(time.time() - began, 1)
        report["pieces after restart"] = self.chunks()
        report["torrents after restart"] = len(self.rpc("download_list"))
        report["whole files checked again"] = sum(
            1 for line in self.check_log().splitlines() if "clear|recheck" in line and any(d in line for d in self.downloads))
        return report


def stamp(text):
    return datetime.fromisoformat(text[:26].rstrip("Z") + "+00:00").timestamp()


# --- The check ---------------------------------------------------------------

def failures(report, during_save):
    """What is wrong with a run, as a list of sentences."""
    found = []
    if report["listing"]:
        found.append("prints every session file at start")
    if not report["notice on first start"]:
        found.append("does not print the upgrade notice on the first start")
    if report["notice on second start"]:
        found.append("repeats the upgrade notice on the next start")
    if report["exit code"] != 0:
        found.append(f"was killed after {report['stop (s)']} s")
    if report["pieces before stop"][0] != PIECES:
        found.append("did not finish the first download before the stop, so that case was not tested")
    if report["torrents after restart"] != STOPPED + SEEDING + DOWNLOADS:
        found.append(f"has {report['torrents after restart']} torrents after the restart")
    if not during_save and any(saved < before for saved, before in zip(report["pieces saved"], report["pieces before stop"])):
        found.append("lost downloaded pieces")
    if report["whole files checked again"]:
        found.append(f"checked {report['whole files checked again']} whole downloads again")
    if report["session save errors"]:
        found.append("logged session save errors")
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("image")
    parser.add_argument("--overlay", action="store_true")
    parser.add_argument("--delay-ms", type=int, default=60)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--during-save", action="store_true")
    mode.add_argument("--cold", action="store_true")
    options = parser.parse_args()
    assert os.geteuid() == 0, "run as root: it mounts loop devices"

    storage = Path(sh("docker", "info", "-f", "{{.DockerRootDir}}"))
    apps = []
    with tempfile.TemporaryDirectory(prefix=RUN + "-", dir=storage) as folder:
        work = Path(folder)
        try:
            base, seeder = work / "base", work / "seeder"
            base.mkdir()
            seeder.mkdir()
            sh("truncate", "-s", "8G", work / "base.xfs")
            sh("mkfs.xfs", "-q", work / "base.xfs")
            sh("mount", "-o", "loop", work / "base.xfs", base)
            downloads = build_fixture(base, seeder)
            sh("chown", "-R", "1000:1000", base, seeder)
            sh("umount", base)

            sh("docker", "network", "create", "--internal", "--label", LABEL, RUN)
            sh("docker", "run", "-d", "--name", RUN + "-tracker", "--label", LABEL, "--network", RUN, "--network-alias", "tracker",
               "--network-alias", "silent", "--entrypoint", "python3", "-v", f"{Path(__file__).resolve()}:/check.py:ro", CONTROL,
               "/check.py", "tracker")
            sh("docker", "run", "-d", "--name", RUN + "-seeder", "--label", LABEL, "--network", RUN, "--network-alias", "seeder",
               "-e", "USERNAME=check", "-e", "PASSWORD=" + secrets.token_hex(12), "-e", "RT_INC_PORT=51000", "-e", "RT_DHT_PORT=51001",
               "-v", f"{seeder}:/torrents", CONTROL)

            apps = [App("control", CONTROL, False, work, downloads, options),
                    App("tested", options.image, options.overlay, work, downloads, options)]
            with ThreadPoolExecutor() as pool:
                reports = [future.result() for future in [pool.submit(app.run) for app in apps]]
            for app, report in zip(apps, reports):
                print(json.dumps({app.name: report}, indent=1), flush=True)
        finally:
            for app in apps:
                app.cleanup()
            sh("umount", work / "base", check=False)
            for name in ("tracker", "seeder"):
                sh("docker", "rm", "-fv", f"{RUN}-{name}", check=False)
            sh("docker", "network", "rm", RUN, check=False)

    if options.cold:
        return
    control, tested = (failures(report, options.during_save) for report in reports)
    print("control:", "; ".join(control) or "no failure", flush=True)
    if not reports[0]["whole files checked again"]:
        sys.exit("FAIL: the control did not check a whole download again, so this run proves nothing")
    if tested:
        sys.exit("FAIL: the image under test " + "; ".join(tested))
    print("PASS")


if __name__ == "__main__":
    tracker() if sys.argv[1:] == ["tracker"] else main()
