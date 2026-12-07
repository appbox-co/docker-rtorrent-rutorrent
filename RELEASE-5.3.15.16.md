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
when it did not contain `"webui.ignore_timeouts":1`.

ruTorrent cannot read that template. It is a PHP serialisation whose
private property name, `\0WebUISettings\0jsonString`, lost its two NUL
bytes, so the declared length (25) no longer matches (23), `unserialize()`
fails and `php/getsettings.php` answers `{}`. The interface then runs on
ruTorrent's own defaults, in which "Ignore messages about timeouts"
(Settings, User Interface) is off, and ruTorrent saves checkboxes as 1 or 0.
So any user who changed their layout or settings, and had not ticked that
option, saved `"webui.ignore_timeouts":0`, and the next start put the
unreadable template back: everything they had saved was gone. The
customer's file had `"webui.ignore_timeouts":0`.

## What changed

The published 5.3.15.15 image
(`repo.cylo.net/rutorrent@sha256:dc0635b28939ca231a983b1495e8eb3882f0c14ce03a852d3074b3aac363d622`)
with `05-appbox.sh` (installed at `/etc/cont-init.d/05-appbox.sh`, root:root
775 as in 5.3.15.15; `Dockerfile.webui-settings`). It copies the template
only when `WebUISettings.dat` is missing and never replaces a saved file.

The template is left as it is. New installs still get it and, as before,
start from ruTorrent's own defaults, because ruTorrent cannot read it.
Repairing it would make the Appbox defaults it holds (such as closed
category panels and "Ignore messages about timeouts" ticked) take effect on
new installs for the first time, which is a separate decision.

Nothing else changed: rTorrent, ruTorrent, the plugins, PHP 8.5.13, nginx,
autodl and the basic-auth behaviour are those of 5.3.15.15.

## Testing

`release/verify-webui-settings-image.sh`, with `release/webui-settings-check.py`,
which reads and writes settings through nginx with the login, as the browser
does (`php/getsettings.php` and `php/setsettings.php`):

- the image is 5.3.15.15's 46 layers plus one, with labels, entrypoint,
  healthcheck and environment unchanged;
- of 33,582 filesystem entries, only `/etc/cont-init.d/05-appbox.sh`
  differs, identical to the repository file and root:root 775;
- fresh install: `WebUISettings.dat` is the template; settings saved with a
  changed layout, alternate colours and "Ignore messages about timeouts"
  unticked are served back byte for byte after a restart;
- upgrade from 5.3.15.15 on the same volumes: on 5.3.15.15, the control, a
  restart put the template back over the saved settings; settings saved
  again on 5.3.15.15 were served byte for byte after the upgrade and after a
  further restart;
- the runtime, login, autodl Backup/Restore and autodl send checks pass at
  each step, and the upgrade keeps `.rtorrent.rc`, the session, completed
  data, `theme.dat` and `autodl.cfg`.

Trials on builder.grant from `git archive`s of pushed commits: `3f3a24e`
failed at the first seeding check, which expected ruTorrent to serve the
template's settings; it serves `{}` because it cannot read the template,
which is how the cause above was found. `66fc095`
(`local/rutorrent-trial:5.3.15.16-23d958`) passed.

## Review

Two reviewers that did not write the change (Claude Opus 5.5 and Claude
Sonnet 5.5) read it before release. Both found the fix correct and no other
startup path that replaces a saved `WebUISettings.dat`. Both pointed out
that AGENTS-README still said the file is restored when invalid; fixed.
Opus re-read the follow-up for the unreadable template, confirmed with PHP
that the template fails to load as it is and loads with its NUL bytes put
back, agreed with leaving it, and asked that the README and Dockerfile say
the reset hit users who had not ticked the option; done.

## Release build

Built on builder.grant from a `git archive` of the pushed commit `b57a2a0`:
`docker build --builder default --pull --no-cache --platform linux/amd64 -f Dockerfile.webui-settings -t repo.cylo.net/rutorrent:5.3.15.16-0.16.24 .`,
then `release/verify-webui-settings-image.sh` in release mode, which passed
every check above. Pushed as `repo.cylo.net/rutorrent@sha256:f08241f326ac37431acbf4408cf7c428f155d4af7c7fe0871fd9cfbcb5cd109e` (an OCI index with the linux/amd64 image,
config `sha256:6773b73d…4756d3`, and its attestation).

## Canary

On grant, 2026-12-06 and 2026-12-07 (instance 267574, Chrome through the
Appbox proxy), reading settings through `php/getsettings.php` with the
login, as the browser does:

- On 5.3.15.15, a layout saved with alternate colours, compact rows, a
  wider Name column and "Ignore messages about timeouts" unticked (156
  keys) was served as `{}` after a dashboard restart at 20:25 UTC: the
  ticket's report.
- The same layout, saved again at 20:26 UTC, was served byte for byte
  (sha256 `ff7829e2870b6588…`) after switching the instance to 5.3.15.16
  in the dashboard (container start 21:06 UTC, config
  `sha256:6773b73d…`), and the interface showed it. The file on the host
  kept its 20:26 timestamp.
- After a dashboard restart on 5.3.15.16 (container start 21:23 UTC), the
  same bytes were served and the interface opened with the saved layout.

## Publish

2026-12-07 06:38 UTC: `20261206_rutorrent_5_3_15_16_publish.sql` (cylo-api
master at 20ebbf3a) made 5.3.15.16 (app_versions 1708) the only default and
public, and moved the app row to 5.3.15.16 / `5.3.15.16-0.16.24`.
5.3.15.15 (1633) stays enabled. The canary instance was uninstalled.

Ticket 816797's instance (78313) was switched to 5.3.15.16 at 06:41 UTC and
came back healthy at 06:44 UTC, running the pushed image (config
`sha256:6773b73d…`). Its `WebUISettings.dat`, last saved by the customer at
04:36 UTC with "Ignore messages about timeouts" unticked, kept its size,
timestamp and checksum through the update.
