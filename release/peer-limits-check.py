#!/usr/bin/env python3
"""Check rTorrent's live peer and upload limits, and that every loaded torrent
uses them. Runs inside the container with XML-RPC on the health port.

Usage: peer-limits-check.py MIN_PEERS MAX_PEERS MIN_PEERS_SEED MAX_PEERS_SEED MAX_UPLOADS MAX_UPLOADS_GLOBAL
"""
import json
import sys
import xmlrpc.client

NAMES = ("min_peers.normal", "max_peers.normal", "min_peers.seed", "max_peers.seed", "max_uploads", "max_uploads.global")

rpc = xmlrpc.client.ServerProxy("http://127.0.0.1:8001/")
expected = dict(zip(NAMES, map(int, sys.argv[1:]), strict=True))
live = {name: getattr(rpc, "throttle." + name)() for name in NAMES}
assert live == expected, f"rTorrent has {live}, expected {expected}"

torrents = rpc.d.multicall2("", "main", "d.complete=", "d.peers_min=", "d.peers_max=", "d.uploads_max=")
for complete, *limits in torrents:
    kind = "seed" if complete else "normal"
    wanted = [expected["min_peers." + kind], expected["max_peers." + kind], expected["max_uploads"]]
    assert limits == wanted, f"a torrent (complete={complete}) has {limits}, expected {wanted}"
print(json.dumps({"limits": live, "torrents": len(torrents)}))
