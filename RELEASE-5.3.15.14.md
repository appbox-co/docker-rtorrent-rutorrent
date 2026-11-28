# ruTorrent 5.3.15.14 (0.16.24): autodl-irssi Backup and Restore work

## Cause

Support ticket #816797: on ruTorrent 5.3.15.8 the customer could not use
the Backup and Restore buttons on the autodl-irssi tab.

autodl-rutorrent's `js/AutodlIrssiTab.js` (pinned upstream commit
`ffeebe1`) builds every other URL from `plugin.path`, but hard-codes these
two:

- Backup loads `plugins/autodl-irssi/getfile.php?file=autodl.cfg` in a hidden
  iframe;
- Restore posts the chosen file to `plugins/autodl-irssi/writeconfig.php`.

`autodl-irssi` is the folder name upstream installs the plugin under. Every
Appbox 5.x image installs it as `plugins/autodl-rutorrent`, so both requests
returned 404 inside a hidden iframe and nothing happened. On 5.3.15.13 the
same two scripts work at `plugins/autodl-rutorrent/`: Backup downloads
autodl.cfg, and Restore wrote an uploaded copy through autodl.

## What changed

The published 5.3.15.13 image
(`repo.cylo.net/rutorrent@sha256:7fac83a0da35de7a1380c385d9c862daaca3790e3ed4dfbd8609054cf8d67d92`)
with one change to the nginx template `rootfs/tpls/etc/nginx/conf.d/rutorrent.conf`
(installed at `/tpls/etc/nginx/conf.d/rutorrent.conf`, root:root 664 as in
5.3.15.13; `03-config.sh` renders it at start):

```nginx
rewrite ^/plugins/autodl-irssi/(getfile|writeconfig)\.php$ /plugins/autodl-rutorrent/$1.php last;
```

It sits at server level, so it runs before nginx picks a location. The
rewrite is internal: the query string is kept, the `\.php$` location runs the
real script, and the server's basic auth still applies. Nothing else under
`plugins/autodl-irssi/` is affected, so a customer's own copy of the plugin
under that name (`03-config.sh` copies custom plugins from
`/torrents/config/rutorrent/plugins/`) keeps its other files.

Fixing the two URLs in the script instead would not reach customers right
away. ruTorrent loads plugin scripts with `?v=` plus its own version, which
is 5315 on every 5.3.15.x image, and sends no Cache-Control, so browsers
keep the old script across image updates (as 5.3.15.12's canary showed for
File Manager). The nginx rule works with any copy of the script.

rTorrent, ruTorrent, the plugins, PHP 8.5.13, autodl and File Manager are
those of 5.3.15.13. Customers need no action after updating.

## Testing

`release/verify-autodl-backup-restore-image.sh` with
`release/autodl-backup-check.py`:

- the filesystem: only the template's checksum differs from 5.3.15.13, it
  is identical to the repository file, and compared with 5.3.15.13's copy it
  only adds lines, the rewrite among them;
- `works`: Backup returns autodl.cfg as a download, byte for byte; Restore
  writes an uploaded autodl.cfg with an added filter through autodl, then
  the original again, leaving the file and its owner as they were; both
  answer 401 without the login; `plugins/autodl-irssi/init.js` is still 404;
- `broken` (the control, on 5.3.15.13): both URLs answer 404 and autodl.cfg
  is unchanged;
- the 5.3.15.13 runtime, login and autodl send checks, on a fresh install,
  after a restart and after an upgrade from 5.3.15.13 on the same volumes.

## Build and gate

Trial on builder.grant from a `git archive` of the pushed commit `2d3a203`
(`local/rutorrent-trial:5.3.15.14-3fdf1e`):
`docker build --builder default --pull --no-cache --platform linux/amd64 -f Dockerfile.autodl-backup-restore`,
then `release/verify-autodl-backup-restore-image.sh` in trial mode. It passed:

- 5.3.15.13's 42 layers plus one, with labels, entrypoint, healthcheck and
  environment unchanged;
- of 33,580 filesystem entries, only the template's checksum changed, and it
  is identical to the repository file;
- fresh install and restart: runtime and login checks, `works` (Backup
  returned autodl.cfg as a download, Restore wrote and put back autodl.cfg
  through autodl, 401 without the login, 404 for `init.js`) and autodl's
  send check;
- upgrade from 5.3.15.13 on the same volumes: the control saw 404 from both
  URLs and an unchanged autodl.cfg; after the upgrade the session, data,
  theme and autodl.cfg were unchanged and every check passed;
- the registry reported `repo.cylo.net/rutorrent:5.3.15.14-0.16.24` absent
  (MANIFEST_UNKNOWN) before and after.

## Browser test

The trial image behind an nginx that adds a test login, opened over an SSH
tunnel, with three filters in autodl.cfg. The page ran autodl-rutorrent's
unchanged script (the Restore form still posts to
`plugins/autodl-irssi/writeconfig.php`), as a customer's cached copy would:

- Backup: `GET plugins/autodl-irssi/getfile.php?file=autodl.cfg` returned 200
  and the browser handed the attachment to its downloader;
- Restore: choosing a copy of autodl.cfg with one extra filter and clicking
  Restore posted to `plugins/autodl-irssi/writeconfig.php` (200), and
  autodl.cfg then had four filters, including the restored one.

## Review

Two reviewers who did not write the change, Claude Opus 5.5 and Claude
Sonnet 5.5, both suggested replacing the first version's
`location ^~ /plugins/autodl-irssi/ { rewrite ...; return 404; }` with one
server-level `rewrite`. Opus pointed out that the location also took over
every other URL under that prefix, so a customer who had installed
autodl-rutorrent themselves under upstream's folder name would have lost
its other files. Changed in `c8efb5f`. The trial and browser test above ran on the first
version; the gate's second trial, below, ran on the new one. Opus also noted that
the gate compared the template with the repository file but not with
5.3.15.13's copy; it now also requires that diff to add lines only, with the
rewrite among them.

Second trial, on `c8efb5f` (`local/rutorrent-trial:5.3.15.14-6c2c89`), with the
server-level rewrite and the new template check: passed. 5.3.15.13's 42 layers
plus one; only the template changed, adding 6 lines to 5.3.15.13's and
removing or changing none; on a fresh install, after a restart and after an
upgrade from 5.3.15.13, Backup returned autodl.cfg as a download, Restore
wrote and put back autodl.cfg, both answered 401 without the login, and the
runtime, login and autodl send checks passed; the control on 5.3.15.13 saw
404 from both URLs. The browser test was not repeated: the two URLs the
buttons call and the responses they get are the ones the gate checks.

## Release

Release build: `docker build --builder default --pull --no-cache --platform linux/amd64 -f Dockerfile.autodl-backup-restore -t repo.cylo.net/rutorrent:5.3.15.14-0.16.24 .`
on builder.grant from the exact pushed commit
`ad22ac8b76ee48e30c5c987de3a10375057eaaae`.
`release/verify-autodl-backup-restore-image.sh` passed in release mode with the
second trial's results. The registry reported the tag absent before and after
the checks, and the first push succeeded.

## Published

- `repo.cylo.net/rutorrent:5.3.15.14-0.16.24`
- Digest: `sha256:2edd4f8b0ce0a917c0c21a37f93f65eeadb59e333247fa03dffc606c2c641e02`
  (OCI index: linux/amd64 `sha256:0e0ba56ab0553473ddd01ce13660614fe05da6557045f1fb4c8948eec0bea9c2` plus attestation)

Catalogue: cylo-api `migrations/20261128_rutorrent_5_3_15_14.sql` (admin-only,
not default) and `..._publish.sql`.


## Canary

2026-11-28 on grant, instance 267139 (`rutorrent.grant.appboxes.co`), in Chrome
through the Appbox proxy:

1. Installed 5.3.15.13. On the autodl-irssi tab, Backup requested
   `plugins/autodl-irssi/getfile.php?file=autodl.cfg` (404) and Restore, with
   a file chosen, posted to `plugins/autodl-irssi/writeconfig.php` (404);
   autodl.cfg was unchanged. This is the ticket's fault.
2. Switched the instance to 5.3.15.14 from its page (about 4 minutes) and
   reloaded ruTorrent. The plugin script was unchanged; the Restore form
   still posts to `plugins/autodl-irssi/writeconfig.php`.
3. Backup's URL returned 200 with autodl.cfg (66 bytes; fetched by script
   rather than the button, so no file was saved to the operator's Downloads).
4. Restore with a copy of autodl.cfg plus one filter posted to
   `plugins/autodl-irssi/writeconfig.php` (200), and autodl.cfg then held the
   restored filter. No console errors.

## Published as the default

appbox-co/cylo-api#316 merged (858677b2), and `20261128_rutorrent_5_3_15_14_publish.sql`
was applied at 2026-11-28 22:42:14 UTC. 5.3.15.14 (row 1630) is the default in place
of 5.3.15.13; 5.3.15.12 and 5.3.15.10 stay admin-only and older versions stay enabled.
Instances are offered the update (latest_ver 5.3.15.14 on 5.3.15.7 and 5.3.15.13
samples). No fleet update was run. The ticket's customer (instance 78313) was
updated to 5.3.15.14 at their request's resolution: healthy, rewrite rendered,
filters and theme unchanged, Backup URL 401 without the login. The grant canary
was uninstalled afterwards (no container or app directory left).
