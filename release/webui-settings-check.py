"""Check that ruTorrent keeps a user's saved interface settings, inside a running container.

The release gate pipes this file to `docker exec -i -e USERNAME -e PASSWORD
<container> python3 - MODE [SHA256]`. Settings are read and written through
nginx with the login, the way the browser does: GET php/getsettings.php and
POST v=<json> to php/setsettings.php.

  seeded       a fresh install's WebUISettings.dat is the image's template.
               (ruTorrent cannot read that template, see RELEASE-5.3.15.16.md,
               so it serves no settings until the user saves some.)
  save         changes the layout and settings the way a user does, including
               "Ignore messages about timeouts" unticked (saved as 0), and
               prints the SHA-256 of the settings ruTorrent now serves.
  kept SHA256  after a restart or an upgrade, ruTorrent still serves exactly
               the settings that `save` stored.
  reset SHA256 the control on 5.3.15.15: after a restart, WebUISettings.dat is
               the template again and the saved settings are gone.

The last line printed is a JSON summary.
"""
import base64
import hashlib
import json
import os
import re
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request

TEMPLATE = "/tpls/WebUISettings.dat"


def settings_file():
    return "/torrents/config/rutorrent/share/users/%s/settings/WebUISettings.dat" % os.environ["USERNAME"]


def fail(message):
    print("FAIL: " + message, file=sys.stderr)
    sys.exit(1)


def request(path, body=None):
    login = "%s:%s" % (os.environ["USERNAME"], os.environ["PASSWORD"])
    headers = {"Authorization": "Basic " + base64.b64encode(login.encode()).decode()}
    if body is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    req = urllib.request.Request("http://127.0.0.1" + path, data=body, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


def served():
    status, body = request("/php/getsettings.php")
    if status != 200:
        fail("php/getsettings.php answered %s" % status)
    return body


def is_template():
    with open(settings_file(), "rb") as saved, open(TEMPLATE, "rb") as template:
        return saved.read() == template.read()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check_seeded():
    if not is_template():
        fail("a fresh install's WebUISettings.dat is not the template")
    return {"seeded": "WebUISettings.dat is the template"}


def check_save():
    settings = json.loads(served())
    settings.update({
        "webui.ignore_timeouts": 0,
        "webui.alternate_color": 1,
        "webui.vsplit": 0.5,
        "webui.hsplit": 0.7,
        "webui.appbox_gate": secrets.token_hex(8),
    })
    stored = json.dumps(settings, separators=(",", ":")).encode()
    status, body = request("/php/setsettings.php", b"v=" + urllib.parse.quote(stored).encode())
    if status != 200:
        fail("php/setsettings.php answered %s: %r" % (status, body[:200]))
    if served() != stored:
        fail("ruTorrent does not serve the settings it was just given")
    with open(settings_file(), "rb") as handle:
        if b'"webui.ignore_timeouts":0' not in handle.read():
            fail("WebUISettings.dat does not hold the unticked timeouts option")
    return {"saved": "layout, alternate colours and timeouts option changed", "sha256": sha(stored)}


def check_kept(expected):
    current = served()
    if sha(current) != expected:
        fail("ruTorrent serves different settings from the ones saved (%s, expected %s)" % (sha(current), expected))
    return {"kept": "the saved settings, byte for byte", "sha256": expected}


def check_reset(saved):
    if sha(served()) == saved or not is_template():
        fail("control: the saved settings survived the restart")
    return {"reset": "the restart put the template back"}


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "seeded" and len(sys.argv) == 2:
        summary = check_seeded()
    elif mode == "save" and len(sys.argv) == 2:
        summary = check_save()
    elif mode == "kept" and len(sys.argv) == 3 and re.fullmatch(r"[0-9a-f]{64}", sys.argv[2]):
        summary = check_kept(sys.argv[2])
    elif mode == "reset" and len(sys.argv) == 3 and re.fullmatch(r"[0-9a-f]{64}", sys.argv[2]):
        summary = check_reset(sys.argv[2])
    else:
        fail("usage: webui-settings-check.py seeded|save|kept SHA256|reset SHA256")
    print(json.dumps(summary))


main()
