"""Check where the table progress bar's CSS comes from, inside a running container.

The release gate pipes this file to `docker exec -i -e USERNAME -e PASSWORD
<container> python3 - MODE`. Every URL is fetched through the image's nginx
with the login, as a browser would.

  fixed    ruTorrent's css/stable.css carries no Appbox bar rules, on disk
           or as served; the Appbox theme's stable.css is served and holds
           them; club-QuickBox's plugins.css has no 96% rule and is served
           under its new URL; with club-QuickBox selected,
           php/getplugins.php hands browsers the init.js that requests that
           URL and points css/stable.css at a new URL too. The selected
           theme is put back afterwards.
  control  5.3.15.14: css/stable.css carries the Appbox rules, the Appbox
           theme has no stable.css (404) and club-QuickBox's plugins.css
           has the 96% rule.

The last line printed is a JSON summary.
"""
import base64
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

WEB = "/var/www/rutorrent"
THEMES = "/plugins/theme/themes"
MARKER = b"Appbox progress meter"
QB_RULE = b"width: 96% !important"
QB_URL = THEMES + "/club-QuickBox/plugins.css?appbox=5.3.15.15&v=5315"
# Lines of club-QuickBox's init.js, compared without whitespace: the key,
# the css/stable.css link pointed at its new URL, and the plugins.css loader.
QB_INIT = [
    b'plugin.QuickBoxCSSKey = "appbox=5.3.15.15";',
    b'$(\'link[href^="./css/stable.css"]\').attr("href", "./css/stable.css?" + plugin.QuickBoxCSSKey + "&v=5315");',
    b'injectCSS(this.path + name + ".css?" + plugin.QuickBoxCSSKey, onLoadFunc);',
]
CORE_URL = "/css/stable.css?appbox=5.3.15.15&v=5315"
THEME_DAT = "/torrents/config/rutorrent/share/users/%s/settings/theme.dat"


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


def served(path, expect=200):
    status, body = request(path)
    if status != expect:
        fail("%s answered %s, expected %s" % (path, status, expect))
    return body


def on_disk(path):
    with open(WEB + path, "rb") as handle:
        return handle.read()


def select_theme(name):
    status, body = request("/plugins/theme/action.php", urllib.parse.urlencode({"theme": name}).encode())
    expected = ("theWebUI.theme = %s;" % json.dumps(name)).encode()
    if status != 200 or expected not in body:
        fail("selecting %s answered %s: %r" % (name, status, body[:200]))


def check_fixed():
    core = served(CORE_URL)
    if MARKER in core or core != on_disk("/css/stable.css"):
        fail("css/stable.css still carries the Appbox bar rules")

    appbox = served(THEMES + "/appbox/stable.css")
    if appbox != on_disk(THEMES + "/appbox/stable.css") or b".meter-value {" not in appbox:
        fail("the Appbox theme's stable.css is not served with the bar rules")

    quickbox = served(QB_URL)
    if quickbox != on_disk(THEMES + "/club-QuickBox/plugins.css") or QB_RULE in quickbox:
        fail("club-QuickBox's plugins.css is not served without the 96% rule under its new URL")

    theme_dat = THEME_DAT % os.environ["USERNAME"]
    with open(theme_dat, "rb") as handle:
        saved = handle.read()
    try:
        select_theme("club-QuickBox")
        # getplugins.php strips whitespace from the scripts it hands out.
        plugins = re.sub(rb"\s+", b"", served("/php/getplugins.php"))
        if b'theWebUI.theme="club-QuickBox";' not in plugins or any(re.sub(rb"\s+", b"", line) not in plugins for line in QB_INIT):
            fail("php/getplugins.php does not hand out club-QuickBox's new CSS URLs")
    finally:
        # Put the selected theme back byte for byte; writing in place keeps
        # the file's owner and mode.
        with open(theme_dat, "r+b") as handle:
            handle.write(saved)
            handle.truncate()
    return {
        "core_stable_css": "no Appbox bar rules",
        "appbox_stable_css": "%d bytes served" % len(appbox),
        "quickbox_plugins_css": "served at %s without the 96%% rule" % QB_URL,
        "core_stable_css_url": CORE_URL,
        "getplugins": "club-QuickBox init.js requests css/stable.css and plugins.css with appbox=5.3.15.15",
    }


def check_control():
    if MARKER not in served("/css/stable.css"):
        fail("control: css/stable.css has no Appbox bar rules")
    served(THEMES + "/appbox/stable.css", expect=404)
    if QB_RULE not in served(THEMES + "/club-QuickBox/plugins.css?v=5315"):
        fail("control: club-QuickBox's plugins.css has no 96% rule")
    return {"core_stable_css": "Appbox bar rules", "appbox_stable_css": 404, "quickbox_plugins_css": "96% rule"}


def main():
    mode = sys.argv[1] if len(sys.argv) == 2 else ""
    if mode == "fixed":
        summary = check_fixed()
    elif mode == "control":
        summary = check_control()
    else:
        fail("usage: progress-meter-check.py fixed|control")
    print(json.dumps(summary))


main()
