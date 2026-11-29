# ruTorrent 5.3.15.15 (0.16.24): each theme draws its own progress bar

## Cause

Support ticket #816797: with the club-QuickBox theme, the Done column's
progress bar was a solid green bar across the whole cell with the
percentage pushed to the right. It used to fill from left to right, in a
colour that runs from red to green, with the text near the middle.

Two things combined:

- `scripts/patch-rutorrent-stable-progress.py`, run by `03-config.sh` at every
  start, appended the Appbox theme's bar rules to ruTorrent's
  `css/stable.css`. Every theme loads that file, so every theme got the Appbox
  geometry (absolute positioning, full height, centred text) and the Appbox
  indigo fill, which replaces the colour ruTorrent sets on each bar.
- club-QuickBox's `plugins.css` sets
  `.meter-value { background-color: #1e824c !important; width: 96% !important }`.
  ruTorrent 5 sets the bar's width and colour as inline styles without
  `!important`, so the rule made every table bar 96% wide and green. The
  status-bar meters use `#meter-disk-value` and the like, so the rule only
  ever reached table bars. Its `.meter-text { left: 40% }` in `stable.css`
  then moved the text to the right of the Appbox bar.

club-QuickBox-v2 and ruTorrent's own themes were also drawn with parts of
the Appbox rules.

## What changed

The published 5.3.15.14 image
(`repo.cylo.net/rutorrent@sha256:2edd4f8b0ce0a917c0c21a37f93f65eeadb59e333247fa03dffc606c2c641e02`)
with four files (`Dockerfile.theme-progress-meter`), all root:root 664 as in
5.3.15.14:

- `plugins/theme/themes/appbox/stable.css` (new) holds the Appbox rules,
  unchanged. The theme plugin loads `<theme>/stable.css` after
  `css/stable.css` and the theme's `style.css`, for the selected theme only.
  Before this release the Appbox theme had no `stable.css` and the request
  answered 404.
- `/usr/local/bin/patch-rutorrent-stable-progress.py` keeps its `stable.js`
  changes and no longer writes `css/stable.css`, which is now ruTorrent's
  own file.
- club-QuickBox's `plugins.css` loses the 96% rule.
- club-QuickBox's `init.js` requests `plugins.css` as
  `plugins.css?appbox=5.3.15.15&v=5315`, and points the page's
  `css/stable.css` link at `css/stable.css?appbox=5.3.15.15&v=5315`. Both
  URLs go through ruTorrent's `cacheBust()`, so `v=` follows ruTorrent's
  version after a later upgrade.

The last change is for browsers. ruTorrent tags its CSS with its own version
(`?v=5315` on every 5.3.15.x image), and neither the image's nginx nor the
Appbox proxy sends Cache-Control, so Chrome keeps a file for 10% of its age
when it was fetched. club-QuickBox's `plugins.css` is dated 19 October, so a
copy fetched today would stay in use for about four days. 5.3.15.14 rewrote
`css/stable.css` at each container's first start, so a cached copy stays in
use for a few hours after a recent update and for days on a container that
ran for weeks. With either stale copy, club-QuickBox kept the indigo bar or
the 96% green one, with the label pushed right.

A theme's `init.js` reaches browsers inside `php/getplugins.php`, which is
revalidated on every load, so club-QuickBox's new URLs take effect on the
first load after the update. `index.html` has already loaded
`css/stable.css` by then, so `init.js` changes that link's `href`; the
browser replaces the sheet in place, in the same cascade position. The theme
plugin requests `plugins.css` after `init.js` runs. The theme's own
`style.css` and `stable.css` are unchanged and keep their URLs. On Firefox
`stable.js` adds its column alignment rules to the last sheet whose URL
contains `stable.css`, which is club-QuickBox's own `stable.css`, so
replacing the core sheet leaves them alone.

Other themes have no such hook and pick up `css/stable.css` when the cached
copy expires; until then they show the Appbox bar they had in 5.3.15.14. The
Appbox theme loads the same rules from both files in the meantime and looks
the same throughout.

`styles/appbox-input.css` (compiled into the Appbox theme's `style.css`)
still has an older copy of the Appbox bar rules. The new `stable.css` loads
after it and wins where they differ, and says so in its header.

Nothing else changed: rTorrent, ruTorrent, the plugins, PHP 8.5.13, nginx,
autodl and the basic-auth behaviour are those of 5.3.15.14.

## Testing

`release/verify-theme-progress-meter-image.sh`, with
`release/progress-meter-check.py`:

- the image is 5.3.15.14's 43 layers plus three, with labels, entrypoint,
  healthcheck and environment unchanged;
- of 33,582 filesystem entries, only the three changed files' checksums
  differ and `appbox/stable.css` is new, each identical to the repository
  file and root:root 664;
- `fixed`, on a fresh install, after a restart and after an upgrade from
  5.3.15.14 on the same volumes: `css/stable.css` has no Appbox rules on disk
  or as served, the Appbox theme's `stable.css` is served with them,
  club-QuickBox's `plugins.css` is served under
  `?appbox=5.3.15.15&v=5315` without the 96% rule, and with club-QuickBox
  selected `php/getplugins.php` hands out the `init.js` that requests that
  URL and `css/stable.css?appbox=5.3.15.15&v=5315`, which is served
  without the Appbox rules. On 5.3.15.14, `control` finds the old rules and
  a 404 for the Appbox theme's `stable.css`;
- the runtime, login, autodl Backup/Restore and autodl send checks of
  5.3.15.14 pass at each step, and the upgrade keeps `.rtorrent.rc`, the
  session, completed data, `theme.dat` and `autodl.cfg`.

Trials on builder.grant, each from a `git archive` of a pushed commit:
`6df02ae` (`local/rutorrent-trial:5.3.15.15-869a32`, the gate passed from
`193fdae`, which only changes the check script: `php/getplugins.php` strips
whitespace and comments from the scripts it hands out), then, after the
review, `68803aa` (`local/rutorrent-trial:5.3.15.15-d28134`). Both passed.

## Browser test

Each run: 5.3.15.14 behind an nginx that adds a test login, opened over an
SSH tunnel in a browser profile that had never seen that address, with one
torrent at 50%. Then the container was replaced by the trial image on the
same volumes, as an Update does, and the page opened again with the browser
cache from 5.3.15.14 still in place.

On 5.3.15.14 every theme had the Appbox bar: club-QuickBox's was 96% of the
cell and green with the label at 90%, ruTorrent's standard theme and
Oblivion had the indigo bar, and club-QuickBox-v2's track sat at the top of
the cell with the label above it.

First run (`6df02ae`, a 5.3.15.14 container a few minutes old, so its
`css/stable.css` was already stale in the cache), on the first normal load
after the update:

- club-QuickBox: the browser fetched `plugins.css?appbox=5.3.15.15&v=5315`
  and the changed `css/stable.css`, and took the theme's unchanged
  `style.css` and `stable.css` from its cache. The bar filled half the cell
  in `rgb(90, 85, 51)`, the colour ruTorrent computes halfway between the
  theme's red and green, with the label at the centre.
- Appbox: every computed style of the 157 elements in the list header and
  the torrent's row, including the progress cell's `::before`, matched
  5.3.15.14 except the progress cell's `background-position`
  (`0px 0px` became `0% 0%`, the same position, on a transparent cell
  without an image).
- The standard theme, Oblivion and MaterialDesign drew their own bars, half
  full, with their own colours and fonts and the label centred.
- club-QuickBox-v2 drew its own 6 px track with the fill at half of it and
  the label on the right. The fill starts 3 px right of the track, from
  ruTorrent's `.stable tbody td div { margin: 0.15rem 0.25rem }`, which the
  Appbox rules had overridden; stock ruTorrent shows v2 the same way.

Second run (`68803aa`), as for a container that ran for weeks: before the
first load, `css/stable.css` in the 5.3.15.14 container was dated 30 days
back, so the browser cached it for about three days. After the update, on
the first normal load:

- club-QuickBox: the browser took `css/stable.css?v=5315` from its cache
  (5.3.15.14's copy), then, after `init.js` changed the link, fetched
  `css/stable.css?appbox=5.3.15.15&v=5315` and
  `plugins.css?appbox=5.3.15.15&v=5315`. The bar was the same as in the
  first run: half the cell, `rgb(90, 85, 51)`, label at the centre.
- Appbox: the same single `background-position` difference from 5.3.15.14.
- The standard theme still drew the Appbox bar from the cached
  `css/stable.css`, as on 5.3.15.14, until that copy expires.

The browser was Chromium, where `stable.js` sets column alignment on the
cells rather than in a stylesheet, so the Firefox path that writes into the
last `stable.css` sheet was checked in the source, not in a browser.

## Review

Two reviewers that did not write the change (Claude Opus 5.5 and Claude
Sonnet 5.5) read it before release:

- Both found that `css/stable.css` keeps its URL, so a browser holding
  5.3.15.14's copy would keep the Appbox rules (an indigo bar, the label
  pushed right) for days on a container that had run for weeks. Fixed:
  club-QuickBox's `init.js` points the link at a new URL, checked by the gate
  and by the second browser run.
- Opus, on the fix: the new URL had `v=5315` typed in, so it would not
  follow a later ruTorrent version. Fixed: it goes through `cacheBust()`.
- Opus: `styles/appbox-input.css` still has an older copy of the Appbox bar
  rules, and the new `stable.css` overrides it. Noted in the `stable.css`
  header; folding the two together waits for the next rebuild of the theme's
  `style.css`.
- Sonnet: the startup script's `stable.js` edits no longer match ruTorrent 5.
  Not changed: two of the four (the `overflow` removal and the 0 to 100%
  clamp) still match upstream `js/stable.js`.

## Release build

Built on builder.grant from a `git archive` of the pushed commit `37ff8e5`:
`docker build --builder default --pull --no-cache --platform linux/amd64 -f Dockerfile.theme-progress-meter -t repo.cylo.net/rutorrent:5.3.15.15-0.16.24 .`,
then `release/verify-theme-progress-meter-image.sh` in release mode, which
passed every check above. Pushed as `repo.cylo.net/rutorrent@sha256:dc0635b28939ca231a983b1495e8eb3882f0c14ce03a852d3074b3aac363d622` (an OCI index with the
linux/amd64 image and its attestation).

## Canary

On grant, 2026-11-29 (instance 267178, Chrome through the Appbox proxy), with
club-QuickBox selected and a 32 MiB test torrent at 50%:

- On 5.3.15.14 the bar was 96% of the cell and green (`rgb(30, 130, 76)`),
  with the label at 90%: the ticket's report.
- After switching the instance to 5.3.15.15 in the dashboard, the first
  normal load kept the cached club-QuickBox `stable.css`, fetched
  `css/stable.css` and `plugins.css` under `appbox=5.3.15.15`, and drew the
  bar at half the cell in `rgb(90, 85, 51)` with the label at the centre.
- Through the proxy, the Appbox theme's `stable.css` answered 200 with the
  bar rules, and `css/stable.css` had none of them.

## Publish

2026-11-29 21:11 UTC: `20261129_rutorrent_5_3_15_15_publish.sql` (cylo-api
master at 11b9622b) made 5.3.15.15 (app_versions 1633) the only default and
public, and moved the app row to 5.3.15.15 / `5.3.15.15-0.16.24`.
5.3.15.14 (1630) stays enabled. The canary instance was uninstalled.

Ticket 816797's instance (78313) was switched to 5.3.15.15 and came back
healthy at 21:14 UTC, running the pushed image (config
`sha256:1154a30c…62d3a8`), with club-QuickBox still selected, its session
torrents in place, no Appbox rules in `css/stable.css`, and the new
club-QuickBox files.
