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
  `plugins.css?appbox=5.3.15.15&v=5315`.

The last change is for browsers. ruTorrent tags theme CSS with its own
version (`?v=5315` on every 5.3.15.x image), and neither the image's nginx
nor the Appbox proxy sends Cache-Control, so Chrome keeps a file for 10% of
its age. club-QuickBox's `plugins.css` is dated 19 October, so a copy fetched
today would stay in use for about four days. A theme's `init.js` reaches
browsers inside `php/getplugins.php`, which is revalidated on every load, and
the theme plugin requests `plugins.css` after it runs, so the new URL takes
effect on the first load after the update. `style.css` and `stable.css` are
requested before `init.js` runs; they are unchanged.

`css/stable.css` keeps its URL. In 5.3.15.14 the startup script rewrote it at
each container's first start, so a cached copy stays in use for 10% of the
container's age when it was fetched: a few hours for a container updated
the day before, up to several days for one that ran for weeks. Until then a
club-QuickBox bar is indigo, at the right width. The Appbox theme loads the
same rules from both files in the meantime and looks the same throughout.

Nothing else changed: rTorrent, ruTorrent, the plugins, PHP 8.5.13, nginx,
autodl and the basic-auth behaviour are those of 5.3.15.14.
