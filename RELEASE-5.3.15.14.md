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
location ^~ /plugins/autodl-irssi/ {
    rewrite ^/plugins/autodl-irssi/(getfile|writeconfig)\.php$ /plugins/autodl-rutorrent/$1.php last;
    return 404;
}
```

The rewrite is internal, so the server's basic auth still applies, and any
other `plugins/autodl-irssi/` URL is still 404. `^~` stops nginx from
matching the regex `\.php$` location first.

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

- the filesystem: only the template's checksum differs from 5.3.15.13, and
  it is identical to the repository file;
- `works`: Backup returns autodl.cfg as a download, byte for byte; Restore
  writes an uploaded autodl.cfg with an added filter through autodl, then
  the original again, leaving the file and its owner as they were; both
  answer 401 without the login; `plugins/autodl-irssi/init.js` is still 404;
- `broken` (the control, on 5.3.15.13): both URLs answer 404 and autodl.cfg
  is unchanged;
- the 5.3.15.13 runtime, login and autodl send checks, on a fresh install,
  after a restart and after an upgrade from 5.3.15.13 on the same volumes.
