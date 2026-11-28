"""Check autodl-irssi's Backup and Restore buttons inside a running container.

The release gate pipes this file to `docker exec -i -e USERNAME -e PASSWORD
<container> python3 - MODE`.

The buttons call the URLs below (autodl-rutorrent's AutodlIrssiTab.js), which
name the plugin folder autodl-irssi; this image installs the plugin as
autodl-rutorrent.

  works    Backup returns autodl.cfg as a download; Restore replaces
           autodl.cfg with an uploaded copy (once with an added filter, then
           with the original, so the file ends as it started); both refuse
           requests without the login; any other plugins/autodl-irssi/ URL
           is still 404.
  broken   the control: both URLs answer 404 and autodl.cfg is unchanged.

The last line printed is a JSON summary.
"""
import base64
import json
import os
import secrets
import sys
import urllib.error
import urllib.request

AUTODL_CFG = "/torrents/config/autodl/autodl.cfg"
BACKUP = "/plugins/autodl-irssi/getfile.php?file=autodl.cfg"
RESTORE = "/plugins/autodl-irssi/writeconfig.php"
OTHER = "/plugins/autodl-irssi/init.js"


def fail(message):
    print("FAIL: " + message, file=sys.stderr)
    sys.exit(1)


def request(path, body=None, content_type=None, auth=True):
    headers = {}
    if auth:
        login = "%s:%s" % (os.environ["USERNAME"], os.environ["PASSWORD"])
        headers["Authorization"] = "Basic " + base64.b64encode(login.encode()).decode()
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request("http://127.0.0.1" + path, data=body, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as response:
            return response.status, response.headers.get("Content-Disposition") or "", response.read()
    except urllib.error.HTTPError as error:
        return error.code, "", error.read()


def restore(content):
    boundary = "appbox-gate-" + secrets.token_hex(8)
    body = (
        ("--%s\r\nContent-Disposition: form-data; name=\"restoring\"\r\n\r\n1\r\n" % boundary).encode()
        + ("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"autodl.cfg\"\r\n"
           "Content-Type: application/octet-stream\r\n\r\n" % boundary).encode()
        + content
        + ("\r\n--%s--\r\n" % boundary).encode()
    )
    return request(RESTORE, body, "multipart/form-data; boundary=" + boundary)


def read_cfg():
    with open(AUTODL_CFG, "rb") as handle:
        return handle.read()


def works():
    original = read_cfg()
    owner = os.stat(AUTODL_CFG)
    status, disposition, body = request(BACKUP)
    if status != 200 or "attachment" not in disposition or body != original:
        fail("Backup returned HTTP %s (%r), %d bytes, expected autodl.cfg as a download" % (status, disposition, len(body)))
    for path in (BACKUP, RESTORE):
        unauthenticated = request(path, b"" if path == RESTORE else None, auth=False)[0]
        if unauthenticated != 401:
            fail("%s answered HTTP %s without the login, expected 401" % (path, unauthenticated))
    if request(OTHER)[0] != 404:
        fail("%s is served; only Backup and Restore should be" % OTHER)

    marker = "Appbox gate restore " + secrets.token_hex(4)
    probe = original + ("\n[filter %s]\nenabled = false\nmatch-releases = *%s*\n" % (marker, marker)).encode()
    status = restore(probe)[0]
    if status != 200 or marker.encode() not in read_cfg():
        fail("Restore answered HTTP %s and did not write the uploaded autodl.cfg" % status)
    status = restore(original)[0]
    if status != 200 or read_cfg() != original:
        fail("restoring the original autodl.cfg failed (HTTP %s)" % status)
    after = os.stat(AUTODL_CFG)
    if (after.st_uid, after.st_gid) != (owner.st_uid, owner.st_gid):
        fail("Restore changed autodl.cfg's owner from %d:%d to %d:%d"
             % (owner.st_uid, owner.st_gid, after.st_uid, after.st_gid))
    print(json.dumps({"backup": "200 attachment, %d bytes" % len(body), "restore": "written and put back",
                      "without_login": 401, "other_url": 404}))


def broken():
    original = read_cfg()
    statuses = [request(BACKUP)[0], restore(original + b"\n# appbox gate control\n")[0]]
    if statuses != [404, 404] or read_cfg() != original:
        fail("control: expected 404 from Backup and Restore and an unchanged autodl.cfg, got %s" % statuses)
    print(json.dumps({"backup": 404, "restore": 404, "autodl_cfg": "unchanged"}))


if len(sys.argv) == 2 and sys.argv[1] == "works":
    works()
elif len(sys.argv) == 2 and sys.argv[1] == "broken":
    broken()
else:
    fail("usage: autodl-backup-check.py works|broken")
