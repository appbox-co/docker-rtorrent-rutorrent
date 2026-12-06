# ruTorrent 5.3.15.16 (0.16.24): saved layout and settings survive restarts

## Cause

Support ticket #816797: the customer's pane sizes, column order and widths,
hidden columns and interface settings such as "Alternate list background
color" went back to the defaults whenever ruTorrent restarted: after an
update, a restart from the dashboard, or the automatic stop when the
Appbox's storage was full.

ruTorrent keeps them in `share/users/<user>/settings/WebUISettings.dat` and
saves the whole set whenever one changes. `rootfs/etc/cont-init.d/05-appbox.sh`,
which runs at every start, copied `/tpls/WebUISettings.dat` over that file
when it did not contain `"webui.ignore_timeouts":1`. ruTorrent saves
checkboxes as 1 or 0, so a user who unticked "Ignore messages about
timeouts" (Settings, User Interface) lost every saved setting at each start.
The customer's file had `"webui.ignore_timeouts":0`.

## What changed

The published 5.3.15.15 image
(`repo.cylo.net/rutorrent@sha256:dc0635b28939ca231a983b1495e8eb3882f0c14ce03a852d3074b3aac363d622`)
with `05-appbox.sh` (installed at `/etc/cont-init.d/05-appbox.sh`, root:root
775 as in 5.3.15.15; `Dockerfile.webui-settings`). It copies the template
only when `WebUISettings.dat` is missing and never replaces a saved file.
New installs still start from the template, with "Ignore messages about
timeouts" ticked.

Nothing else changed: rTorrent, ruTorrent, the plugins, PHP 8.5.13, nginx,
autodl and the basic-auth behaviour are those of 5.3.15.15.
