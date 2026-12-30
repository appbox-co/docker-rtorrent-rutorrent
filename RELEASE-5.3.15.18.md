# ruTorrent 5.3.15.18 (0.16.24): quicker start, and a stop that keeps downloads

Public in the app catalogue and the default since 30 December 2026.

## Cause

Support ticket 900512: about 3,490 torrents on a busy disk, 5.3.15.17. After a
restart the app took more than two minutes to come back, and part-finished
downloads were then checked from the beginning.

At start, `05-appbox.sh` printed the directory of every session file, with five
processes per file, on every start of an install that once ran ruTorrent 3.x.
Nothing reads that output. It took 82 seconds for this customer. The "UPGRADE
DETECTED" notice also came back on every start, because the script looked for
folders that stay after the upgrade.

At stop, rTorrent does not exit within the limit, for two separate reasons:

- `session.save` writes two files per torrent, stopped torrents included, and
  waits for the disk each time. 3,200 torrents need about a minute at 23 ms per
  disk request.
- rTorrent waits for tracker requests before it exits. It cancels HTTP requests
  after 10 seconds, but a UDP tracker that does not answer holds it for about 75
  seconds, on a fast disk too. No setting changes that.

s6 gives the services 25 seconds and then always waited another 10, so Docker's
limit of 30 seconds ended the container first.

The kill alone does not cause the check. After a clean stop, rTorrent stores the
real modification time of each file. If a download then continues and rTorrent is
killed before it has saved that torrent again, the stored time no longer matches,
and rTorrent discards the progress and checks the whole file.
`session.save` works in load order, so a download near the end was never reached.

## What changed

The published 5.3.15.17 image
(`repo.cylo.net/rutorrent@sha256:b9871d9b861b09724134b74940ee1d104dd25b3fcce5beb532f4cb66a025b209`)
with two files and one setting (`Dockerfile.start-stop`):

- `05-appbox.sh`: the listing is gone; the line with the number of torrents
  stays. The notice prints once, on the start that backs up the 3.x
  configuration.
- `.rtlocal.rc`: the regular save and the save at a stop now begin with unfinished
  torrents and those finished in the last hour, then do all others. The timer
  itself has not changed.
- `S6_KILL_GRACETIME`: 3 seconds instead of 10. The container now stops before
  Docker has to kill it. The Docker and platform limits are unchanged.

## What stays the same

- When the app is stopped while the regular save is running, unfinished torrents
  were saved at the beginning of that save and their final save waits behind the
  rest of it. If time runs out, pieces that arrived in between are downloaded
  again. Files are not checked from the beginning. A torrent that was added or
  started in between can still be.
- rTorrent's own `session_save` timer still saves in load order every 20 minutes.
  Configurations of customers use that name too, so it was left alone. A stop during
  that save has the same effect, counted from the last five-minute save.
- rTorrent itself can still be ended after 25 seconds, by s6 instead of Docker,
  when a UDP tracker does not answer or the disk is slow. Changes made to other
  torrents since the last five-minute save, such as a label, can still be lost, as
  before.
- Pieces that finished in the 15 minutes before the stop are checked again. That
  is rTorrent's own protection against data that had not reached the disk.
- A kill without a stop signal (out of memory, host crash) can still cost a whole
  check.
- rTorrent reads all its session files at start. On a slow disk with nothing
  cached, that is most of the start.

rTorrent 0.16.33 saves the session before it waits for trackers, which may make
the new save order unnecessary after an rTorrent update.

## Testing

`release/start-stop-check.py` starts 5.3.15.17 and the image under test side by
side with 3,200 torrents: 2,914 stopped, 280 seeding (a quarter on a UDP tracker
that never answers) and 6 downloads, one of which finishes before the stop. A
device-mapper delay slows the disk. 23 ms per request matches the customer's 82
seconds for the listing. 60 ms, the default, leaves more torrents unsaved at the
kill. These runs used the changed files on top of 5.3.15.17 (`--overlay`), on
builder.grant.

Each cell is 5.3.15.17 → with the changes. All three runs passed on 30 December 2026:

| | `--delay-ms 23` | `--delay-ms 60` (default) | 60 ms, `--during-save` |
|---|---|---|---|
| Services start | 27.2 → 1.8 s | 30.1 → 1.8 s | 30.3 → 1.8 s |
| rTorrent answers | 30.9 → 6.1 s | 34.1 → 6.1 s | 34.1 → 6.2 s |
| Stop | 30.3 → 28.4 s | 30.6 → 28.9 s | 30.7 → 28.6 s |
| Exit code | 137 → 0 | 137 → 0 | 137 → 0 |
| Whole downloads checked again, of 6 | 3 → 0 | 4 → 0 | 4 → 0 |
| rTorrent answers after the restart | 30.7 → 5.2 s | 25.8 → 5.3 s | 31.5 → 4.8 s |
| Upgrade notice on the second start | yes → no | yes → no | yes → no |

The delay is off during the starts in this table; the listing alone took 25 to 29
seconds on the builder without it. In the first two runs every piece that had arrived
before the stop was saved. In the `--during-save` run two of the six downloads lost
their newest pieces, 32 and 82 of 1 MB, which are downloaded again. 5.3.15.17 kept
those pieces, after checking the whole files.

A start with 23 ms per request and nothing cached (`--delay-ms 23 --cold`), run with an
earlier version of the `.rtlocal.rc` change and the same `05-appbox.sh`:

| | 5.3.15.17 | With the changes |
|---|---|---|
| Services start | 113.1 s | 11.1 s |
| rTorrent answers | 336.8 s | 309.6 s |

The script starts 102 seconds sooner there, but rTorrent then reads its session files
itself, which the listing had already cached for it. The app is back only 27 seconds
sooner.

rTorrent 0.16.24 can also save one torrent twice at the same time in a small session.
With 10 torrents, 5.3.15.17 logged "failed to rename libtorrent resume file" in two of
three runs. The changed files logged no save error in any of the three.

`scripts/session-release-gate.py` was not run: it only accepts 5.3.15.4. Its check
of the timer line in `scripts/session-test-in-container.py` is updated.

Release gate: `release/verify-start-stop-image.sh <image>`. It checks that only the two
files and `S6_KILL_GRACETIME` differ from 5.3.15.17, repeats the login, settings, limits
and autodl checks of earlier releases, checks the upgrade notice with a real 3.10-15
install, and runs `release/start-stop-check.py`.

## Review

Reviewed by Claude Opus 5.6 and Claude Sonnet 5.6, each on its own. Both said "not
ready" for the first version. Opus read the reworked version again and found nothing
blocking in the code.

- Both: the first version could write the files of one torrent twice at the same time.
  Fixed: one method queues each torrent once per save.
- Both: this note said that `session-release-gate.py` still applies. Corrected.
- Both: the image gate, the `appbox.yml` version and the `AGENTS-README.md` entries are
  missing. Added in the release step.
- Opus: the check used unexplained numbers and could retry forever. It now explains
  them, checks the load order and has a deadline.
- Opus: the README and `.rtlocal.rc` overstated when rTorrent checks a whole file, and
  nothing said that both s6 limits together must stay below Docker's 30 seconds. Fixed.
- Sonnet: the check did not confirm that a download finishes before the stop, or that
  all torrents come back. It now fails on both.
- Sonnet: this note overstated what rTorrent does five seconds into a stop. Removed.
- Opus, second reading: "every save" was wrong, because rTorrent has a 20-minute save of
  its own, and the default delay was not explained. Both are now described.

After the second reading, one more fault turned up in the check itself: it looked for
save errors after the restart, when rTorrent had already emptied that log. It now looks
right after the stop, and the three runs in the first table were repeated with it.

The release gate was reviewed separately, by the same two models. Neither found a way for
it to pass a bad image, and both had the same main finding: it ran
`start-stop-check.py` in the background next to its other checks, which could fail a good
image on timing and leave containers behind after an interrupt. It now runs last, on its
own.

## Release build

Built on builder.grant on 30 December 2026 from a `git archive` of the pushed commit
`ab682fa`, with the command in `Dockerfile.start-stop`. The image is
`sha256:afb2f48bc656f2713d5d4fbd8e0589a698f8833bd6a0953383be426fa5eef293`
(an OCI index). Pushed later that day as `repo.cylo.net/rutorrent:5.3.15.18-0.16.24`; the
registry returns the same digest.

`release/verify-start-stop-image.sh` passed in release mode. The two other modes of
`release/start-stop-check.py` then ran next to each other on the same image and passed
too. 5.3.15.17 → 5.3.15.18:

| | `--delay-ms 23` | `--delay-ms 60` (in the gate) | 60 ms, `--during-save` |
|---|---|---|---|
| Services start | 31.1 → 2.0 s | 30.0 → 2.2 s | 31.0 → 2.0 s |
| rTorrent answers | 36.2 → 7.1 s | 35.3 → 2.3 s | 31.0 → 7.3 s |
| Stop | 30.4 → 28.8 s | 30.7 → 28.6 s | 30.8 → 28.6 s |
| Exit code | 137 → 0 | 137 → 0 | 137 → 0 |
| Whole downloads checked again, of 6 | 3 → 0 | 4 → 0 | 3 → 0 |
| rTorrent answers after the restart | 31.3 → 5.6 s | 31.0 → 1.5 s | 31.7 → 5.1 s |
| Upgrade notice on the second start | yes → no | yes → no | yes → no |

All 3,200 torrents came back in every run, without a session save error. In the
`--during-save` run two of the six downloads lost their newest pieces, 40 and 98 of
1 MB, which are downloaded again.

An earlier build from `b0815ef`, with the same two files, passed the same checks while
all of them ran at the same time.

## Canary

2026-12-30, instance 269150 on the ipv4test Appbox. It was installed as 3.10-15 and
given 302 generated torrents: a complete one, one with 40 of 64 pieces and 300 small
stopped ones. The dashboard then updated it to 5.3.15.17, restarted it, switched it to
5.3.15.18 and restarted it again.

| | 5.3.15.17 | 5.3.15.18 |
|---|---|---|
| `05-appbox.sh` to services, first start | 3.9 s | 0.4 s |
| `05-appbox.sh` to services, after a restart | 3.0 s | 0.2 s |
| Session files listed at each start | 302 | none |
| Upgrade notice after a restart | yes | no |
| Stop for the dashboard restart | 22 s, exit 0 | 4 s, exit 0 |

- The container ran the pushed image, `sha256:afb2f48b…`.
- After every step all 302 torrents were there, the unfinished one still had its 40
  pieces, and the checksums of both data files were the same. rTorrent was not checking
  either torrent when I looked, within a minute of each start.
- A label set seconds before the last restart was kept, and so were the upload and peer
  limits (70 and 70).
- The web page and `/RPC2` gave 401 without the login and 200 with it. Show and Hide
  worked on the password in the dashboard.

A small session does not reach the forced kill, so the canary does not repeat the
whole-download checks. `release/start-stop-check.py` covers those.

The canary instance was uninstalled.

## Publish

2026-12-30 22:00 UTC: `20261230_rutorrent_5_3_15_18_publish.sql` (cylo-api
`db3af9df`) made 5.3.15.18 (app_versions 1898) the only default and public, and
moved the app row to 5.3.15.18 / `5.3.15.18-0.16.24`. 5.3.15.17 (1830) stays
enabled. No installed instance was moved.
