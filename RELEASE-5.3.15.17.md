# ruTorrent 5.3.15.17 (0.16.24): 3.x peer and upload limits survive the update

## Cause

Support ticket 748702: uploads dropped after the customer updated from
ruTorrent 3.10 to 5.3.15.

rTorrent 0.16 cannot use a 3.x `.rtorrent.rc`, so `03-config.sh` moved it to
`.rtorrent.rc.bak` and wrote `/tpls/.rtorrent.rc` instead. The two templates
have different limits, and nothing told the customer:

| Limit | 3.10-15 | 5.3.15.16 |
| --- | --- | --- |
| Minimum / maximum peers, downloading | 20 / 70 | 1 / 100 |
| Minimum / maximum peers, seeding | 10 / 70 | 1 / 50 |
| Uploads per torrent | 70 | 15 |
| Uploads for all torrents | 100 | no limit |

rTorrent connects to peers itself only while a torrent has fewer than the
minimum, so with a minimum of 1 a seeding torrent mostly waits for peers to
connect to it. libtorrent has the same rule in 0.13.6 (3.10) and 0.16.24; only
the settings changed.

How much of the ticket's drop came from this is not known: the customer's
shared disk also became much busier two days after the update.

## What changed

The published 5.3.15.16 image
(`repo.cylo.net/rutorrent@sha256:f08241f326ac37431acbf4408cf7c428f155d4af7c7fe0871fd9cfbcb5cd109e`)
with three files (`Dockerfile.peer-limits`):

- `/usr/local/bin/carry-over-rtorrent-limits.py` (new) writes the template with
  the six limits above taken from the old file, including values the customer
  had edited. `03-config.sh` runs it when it replaces a 3.x file. The old file
  stays in place until the new one is written, so an interrupted start does
  not lose the limits. If the script fails, the update carries on with the
  template's limits and logs a warning.
- `/tpls/.rtorrent.rc`, for new installs: minimum peers 20 downloading and 10
  seeding (were 1 and 1), 30 uploads per torrent (was 15). The maximum peers
  stay at 100 and 50, and there is still no limit for all torrents, now written
  out as a line that can be edited.

The limits in an existing 5.x `.rtorrent.rc` are never changed, whether or not
the customer edited them.

Only plain numbers in the range rTorrent accepts are copied, because rTorrent
does not start when it rejects one line of its configuration. That is also why
the old file is not used as it is: 0.16.24 rejects 3.10's
`pieces.preload.min_size.set = 1` and `min_rate.set = 1`. Rate limits, download
slots, memory and preload settings still come from the template, as before.

## Measurements

One 5.3.15.16 seed on builder.grant with synthetic downloaders that accept 1 MB/s
each. "Busy disk" is a 120 reads per second limit, 1 GB of memory and 256 KB
read-ahead, to stand in for a shared hard drive. Upload in MB/s, two runs:

| Uploads per torrent (maximum peers) | No disk limit | Busy disk | Busy disk, preload on |
| --- | --- | --- | --- |
| 15 (50) | 13.5, 15.0 | 13.8, 15.0 | 13.9, 15.0 |
| 30 (50) | 26.5, 30.0 | 24.7, 30.1 | 25.2, 30.1 |
| 50 (50) | 42.7, 50.0 | 26.7, 31.9 | 27.0, 36.9 |
| 70 (70) | 50.5, 60.0 | 24.6, 32.6 | 26.5, 37.4 |

- 30 uploads double the upload of a torrent with many downloaders. Beyond 30
  the busy disk is at its limit and more uploads add little, so 30 is the
  default for new installs.
- With four busy torrents the disk is at its limit already with 15 uploads
  each: 35.1 MB/s, against 36.5 with 30 and 35.6 with 3.10's 70 and 100 for
  all torrents. The higher default does not add reads there.
- Slow downloaders leave room on the disk. With 250 KB/s each, one run gave 3.8,
  7.5, 12.5 and 14.8 MB/s with 15, 30, 50 and 70 uploads, at 23, 45, 72 and 80
  reads per second. A customer with many of them gains from more than 30; the
  default stays at 30 because most Appboxes share their disk.
- Preload helped only at 50 uploads and above, in one of two runs. It stays
  off.

Minimum peers while seeding, with 50 uploads, downloaders of 500 KB/s that stay
90 seconds on average, and an announce every 60 seconds (compressed time).
Upload in MB/s; two values are two runs with different arrivals:

| Downloaders present | Connect to the seed themselves | Minimum 1 | Minimum 10 | Minimum 20 |
| --- | --- | --- | --- | --- |
| about 8 | 30% | 0.96, 1.93 | 3.79, 3.42 | 3.65, 3.37 |
| about 40 | 30% | 9.32, 5.91 | 9.32, 7.66 | 15.55, 13.40 |
| about 8 | 70% | 4.14 | 5.35 | 5.41 |
| about 40 | 70% | 16.11 | 16.10 | 16.10 |

With a minimum of 1, the seed misses many of the downloaders that do not connect
to it. The effect is largest in small swarms.

The cost is more frequent announces. While a torrent has fewer peers than the
minimum and peer exchange supplies none (private torrents), rTorrent announces
at the tracker's minimum interval instead of the normal one. Four seeding
torrents with 3 peers each, 25 minutes, tracker intervals of 30 minutes normal
and 5 minimum: 2 announces per torrent with a minimum of 1, 6 with a minimum of
10. Torrents without any peers made 6 with a minimum of 1 as well, so the change
affects those with 1 to 9 peers. 3.10 has the same rule and the same minimum of
10, so customers who update from it see no difference. This cost is why new
installs get 10 for seeding and not 20.

These are short runs with synthetic downloaders and a read limit in place of a
hard drive, so they compare the settings with each other and do not predict a
customer's speed.

## Customers who already updated

This release does not change installs that already moved from 3.x to 5.x: from
the file alone, a limit the customer chose looks the same as one the update
set. When such a customer reports lower uploads, copy the limits from
`/torrents/config/rtorrent/.rtorrent.rc.old` to `.rtorrent.rc` under their
current names and restart the app. Installs still on 3.x keep their limits
when they update to this release.

## Testing

`release/verify-peer-limits-image.sh`, with `release/peer-limits-check.py`, which
reads the limits from the running rTorrent and from each loaded torrent:

- the image is 5.3.15.16's 47 layers plus three, with labels, entrypoint,
  healthcheck and environment unchanged;
- of 33,584 filesystem entries, only `/etc/cont-init.d/03-config.sh`,
  `/tpls/.rtorrent.rc` and the new
  `/usr/local/bin/carry-over-rtorrent-limits.py` differ, all identical to the
  repository files;
- fresh install: the new default limits, also after a restart;
- upgrade from 5.3.15.16 with uploads per torrent edited to 27: `.rtorrent.rc`
  is byte for byte the same and rTorrent uses 1, 100, 1, 50, 27 and no limit
  for all torrents;
- update from the published 3.10-15 image with uploads edited to 40: rTorrent
  uses the old 20, 70, 10, 70, 40 and 100, also for a torrent added afterwards
  and after a restart, and `.rtorrent.rc.bak` and `.rtorrent.rc.old` are the old
  file. The control, 5.3.15.16 on a copy of the same data, uses 1, 100, 1, 50,
  15 and no limit;
- the runtime, login, saved settings, autodl Backup/Restore and autodl send
  checks pass on the fresh install and the upgrade from 5.3.15.16.

`scripts/test-carry-over-rtorrent-limits.py` covers edited, repeated and
invalid values. Three failures were tested by hand on the trial images:

- container killed while the script runs: the next start keeps the old limits
  (`82c85d7`, which moved the old file away first, lost them);
- script fails: warning in the log, template limits, app healthy;
- writing the new file fails with a simulated "No space left on device": the start stops with the
  old file in place, and restarting the same container then keeps its limits.

Trials on builder.grant from `git archive`s of pushed commits: `82c85d7`,
`c36ced9` and `c3cb35d` (`local/rutorrent-trial:5.3.15.17-c3cb35d`, the final
code) passed. An earlier trial from uncommitted files failed at its last step
because the gate kept a checksum in the container's `/tmp`, which a restart
clears; the gate now keeps it outside the container.

## Review

Two reviewers that did not write the change (Claude Opus 5.6 and Claude Sonnet
5.6) read `82c85d7`. Neither found it too complex or out of scope.

- Opus: a start interrupted after the old file was moved lost the limits. Fixed
  in `c36ced9`.
- Opus: the minimum peers had no measurement yet and their cost was not
  mentioned. Both are above.
- Both: the documentation said that an update never changes a 5.x
  `.rtorrent.rc`, but two other migrations can edit it. It now says that the
  limits are never changed.
- Opus, second reading: with the storage full, a cut-short file could replace
  the old one. Fixed in `c3cb35d`, and Opus asked for no further round.

## Release build

Built on builder.grant from a `git archive` of the pushed commit `bf2a46a`:
`docker build --builder default --pull --no-cache --platform linux/amd64 -f Dockerfile.peer-limits -t repo.cylo.net/rutorrent:5.3.15.17-0.16.24 .`,
then `release/verify-peer-limits-image.sh` in release mode, which passed every
check above. Pushed as `repo.cylo.net/rutorrent@sha256:b9871d9b861b09724134b74940ee1d104dd25b3fcce5beb532f4cb66a025b209`
(an OCI index with the linux/amd64 image, config `sha256:90c938d5…bb7be86`, and
its attestation). Pulled again from the registry, it has the digest that the gate
tested, and the three changed files match the commit.

## Canary

2026-12-27, instance 268884 on the ipv4test Appbox, installed as 3.10-15:

- Uploads per torrent was changed from 70 to 45 in `.rtorrent.rc` and the app
  restarted, so rTorrent 0.9.6 ran with 20, 70, 10, 70, 45 and 100. It was
  seeding one test torrent.
- Switch Version in the dashboard moved it to 5.3.15.17 at 22:23 UTC. The
  container ran the pushed image (config `sha256:90c938d5…`), and rTorrent
  0.16.24 used the same six limits.
- `.rtorrent.rc.old` had the checksum of the edited 3.10 file, and the test
  torrent was still seeding with its data unchanged.
- After a dashboard restart (container start 22:25 UTC) the limits and the
  torrent were the same.
- The login from the install worked, the web page and `/RPC2` gave 401 without
  one, and Show and Hide worked on the password in the dashboard.

The canary instance was uninstalled.

## Publish

2026-12-27 22:34 UTC: `20261227_rutorrent_5_3_15_17_publish.sql` (cylo-api
`1a27d2d7`) made 5.3.15.17 (app_versions 1830) the only default and public, and
moved the app row to 5.3.15.17 / `5.3.15.17-0.16.24`. 5.3.15.16 (1708) stays
enabled. No installed instance was moved.
