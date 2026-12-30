#!/bin/sh
# Release gate for ruTorrent 5.3.15.18 (Dockerfile.start-stop): the 5.3.15.17
# image with a quicker start and a stop that keeps the progress of downloads.
# Only 05-appbox.sh and the .rtlocal.rc template may differ, identical to the
# repository files, and in the environment only S6_KILL_GRACETIME.
# release/start-stop-check.py starts and stops 5.3.15.17 and this image with
# 3,200 torrents on a slowed disk, at the same time as the other checks. After an
# update from the real 3.10 image the upgrade notice must print once, and not at
# all when 5.3.15.17 has already done that update (the control shows 5.3.15.17
# repeating it and listing the session). The runtime, login, saved settings, peer
# and upload limits, autodl Backup/Restore and autodl send checks must still pass.
#
# Needs sudo without a password, for start-stop-check.py.
#
# Usage: release/verify-start-stop-image.sh <image>
#
#   <image> is repo.cylo.net/rutorrent:5.3.15.18-0.16.24 for a release, or a
#   local/rutorrent-trial:<tag> image for a trial run.
#
# Exits 0 only when the local image passes every check and the authenticated
# registry definitively reports that the release tag does not exist yet. The
# registry check always targets the release tag, whatever image is tested.
# Any indeterminate registry answer fails.
set -eu
LC_ALL=C
export LC_ALL

RELEASE_REF="repo.cylo.net/rutorrent:5.3.15.18-0.16.24"
RELEASE_VERSION="5.3.15.18"
BASE_NAME="5.3.15.17"
BASE_REF="repo.cylo.net/rutorrent@sha256:b9871d9b861b09724134b74940ee1d104dd25b3fcce5beb532f4cb66a025b209"
RUTORRENT_REVISION="fe468360f94b02def11bbf67b16316bbe8081380"
PHP_VERSION="8.5.13"
LEGACY_REF="repo.cylo.net/rutorrent@sha256:826fe914f7fb473f61364752337ebd90601dfb021a12af71fabc84f9067502e1" # 3.10-15
# Paths in the image, the same below rootfs/ in the repository.
CHANGED_FILES="/etc/cont-init.d/05-appbox.sh /tpls/etc/rtorrent/.rtlocal.rc"
BASE_KILL_GRACETIME="S6_KILL_GRACETIME=10000"
KILL_GRACETIME="S6_KILL_GRACETIME=3000"
EXTRA_LAYERS=2
HEALTH_TIMEOUT=900

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[ "$#" -eq 1 ] || fail "usage: $0 <image>"
image_ref=$1
case "$image_ref" in
    "$RELEASE_REF") gate_mode=release ;;
    local/rutorrent-trial:*)
        case "${image_ref#local/rutorrent-trial:}" in
            ''|*[!A-Za-z0-9._-]*) fail "invalid trial tag: $image_ref" ;;
        esac
        gate_mode=trial
        ;;
    *) fail "unexpected image reference: $image_ref (expected $RELEASE_REF or local/rutorrent-trial:<tag>)" ;;
esac

release_dir=$(cd "$(dirname "$0")" && pwd)
repo_dir=$(dirname "$release_dir")
for tool in docker curl jq cmp diff od sha256sum sudo python3; do
    command -v "$tool" >/dev/null 2>&1 || fail "missing tool: $tool"
done
sudo -n true || fail "start-stop-check.py needs sudo without a password"

run_id="rutorrent-start-stop-gate-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
gate_label="appbox.release-gate=$run_id"
work_dir=$(mktemp -d)
gate_containers=""
gate_volumes=""
start_stop_pid=""

cleanup() {
    # start-stop-check.py removes its own containers and disks when it ends.
    [ -z "$start_stop_pid" ] || wait "$start_stop_pid" || true
    for gate_container in $gate_containers; do
        owner=$(docker inspect --format '{{index .Config.Labels "appbox.release-gate"}}' "$gate_container" 2>/dev/null || true)
        [ "$owner" = "$run_id" ] && docker rm -fv "$gate_container" >/dev/null 2>&1 || true
    done
    for gate_volume in $gate_volumes; do
        owner=$(docker volume inspect --format '{{index .Labels "appbox.release-gate"}}' "$gate_volume" 2>/dev/null || true)
        [ "$owner" = "$run_id" ] && docker volume rm "$gate_volume" >/dev/null 2>&1 || true
    done
    rm -rf "$work_dir"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

in_image() {
    gate_image=$1
    shift
    gate_entrypoint=$1
    shift
    docker run --rm --platform linux/amd64 --network none --entrypoint "$gate_entrypoint" "$gate_image" "$@"
}

registry_auth=""
registry_get() {
    printf 'header = "Authorization: Basic %s"\n' "$registry_auth" \
        | curl -sS --max-time 60 -K - -o "$work_dir/registry-body" -w '%{http_code}' \
            -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json' \
            "https://$1"
}

check_registry() {
    echo "== Registry: $RELEASE_REF must not exist"
    registry=${RELEASE_REF%%/*}
    repository_and_tag=${RELEASE_REF#*/}
    repository=${repository_and_tag%:*}
    tag=${repository_and_tag##*:}
    base_digest=${BASE_REF#*@}
    registry_auth=$(jq -r --arg host "$registry" '.auths[$host].auth // empty' "$HOME/.docker/config.json")
    [ -n "$registry_auth" ] || fail "no stored credentials for $registry"

    api_status=$(registry_get "$registry/v2/") || fail "registry unreachable"
    [ "$api_status" = 200 ] || fail "registry API check returned HTTP $api_status"
    known_status=$(registry_get "$registry/v2/$repository/manifests/$base_digest") || fail "registry unreachable"
    [ "$known_status" = 200 ] || fail "registry read of the $BASE_NAME digest returned HTTP $known_status; state is indeterminate"
    manifest_status=$(registry_get "$registry/v2/$repository/manifests/$tag") || fail "registry unreachable"
    case "$manifest_status" in
        200) fail "$RELEASE_REF already exists in the registry; refusing to replace it" ;;
        404)
            grep -q 'MANIFEST_UNKNOWN' "$work_dir/registry-body" \
                || fail "registry returned 404 without MANIFEST_UNKNOWN: $(head -c 300 "$work_dir/registry-body")"
            echo "$BASE_NAME digest readable; $RELEASE_REF is definitively absent (MANIFEST_UNKNOWN)"
            ;;
        *) fail "registry returned HTTP $manifest_status for $RELEASE_REF" ;;
    esac
}

show_logs() {
    docker logs --tail 80 "$1" 2>&1 | grep -v -i -E 'pass|token' >&2 || true
}

wait_healthy() {
    waited=0
    while :; do
        state=$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$1")
        case "$state" in
            "running healthy") echo "$1 healthy after ${waited}s"; return 0 ;;
            exited*|dead*)
                show_logs "$1"
                fail "$1 stopped during startup: $state"
                ;;
        esac
        [ "$waited" -lt "$HEALTH_TIMEOUT" ] || {
            show_logs "$1"
            fail "$1 did not become healthy within ${HEALTH_TIMEOUT}s ($state)"
        }
        sleep 3
        waited=$((waited + 3))
    done
}

new_volume() {
    docker volume create --label "$gate_label" "$1" >/dev/null
    gate_volumes="$gate_volumes $1"
}

# The catalogue's app-level environment for app 66 (template values
# replaced with test values), so the containers run as Appbox runs them.
APPBOX_ENV="-e EXTERNAL_DOMAIN=https://rtorrent.example.test -e RU_HTTP_TIME_OUT=300
 -e RU_RPC_TIME_OUT=300 -e RU_CACHED_PLUGIN_LOADING=true -e RU_FORBID_USER_SETTINGS=false
 -e RT_INC_PORT=50000 -e RT_DHT_PORT=6881 -e WAN_IP=127.0.0.1 -e MEMORY_LIMIT=1G
 -e UPLOAD_MAX_SIZE=1000G -e REAL_IP_FROM=172.20.0.0/12 -e REAL_IP_HEADER=X-Real-IP
 -e RT_SESSION_SAVE_SECONDS=300 -e XMLRPC_SIZE_LIMIT=10M -e RT_PREALLOCATE_TYPE=1
 -e RT_SEND_BUFFER_SIZE=0 -e RT_RECEIVE_BUFFER_SIZE=0"

# start_app NAME IMAGE TORRENTS_VOLUME PASSWD_VOLUME
#   Passes the install fields RUTORRENT_USER and RUTORRENT_PASSWORD (the
#   password from the environment, not the command line).
start_app() {
    gate_containers="$gate_containers $1"
    # shellcheck disable=SC2086
    docker run -d --name "$1" --label "$gate_label" --platform linux/amd64 --network none \
        -e RUTORRENT_USER=releasegate -e RUTORRENT_PASSWORD $APPBOX_ENV -e SKIP_APPBOX_CALLBACK=1 \
        -v "$3:/torrents" -v "$4:/passwd" "$2" >/dev/null
    wait_healthy "$1"
    wait_rpc "$1"
}

# The image's healthcheck passes about ten seconds before ruTorrent is
# usable: .rtlocal.rc schedules ruTorrent's php/initplugins.php 10 s after
# rTorrent starts (schedule init_plugins), and addtorrent.php reports
# "Failed" until it has run (see release/verify-image.sh). Wait until /RPC2
# answers with the test login, the ratio plugin's groups (group.rat_0.*,
# created by initplugins.php) exist and no initplugins.php process is still
# running, before any check runs.
wait_rpc() {
    rpc_waited=0
    until docker exec -i -e USERNAME=releasegate -e PASSWORD "$1" python3 - >/dev/null 2>&1 <<'RPCPY'
import base64, os, subprocess, sys, urllib.request, xmlrpc.client
auth = base64.b64encode(("%s:%s" % (os.environ["USERNAME"], os.environ["PASSWORD"])).encode()).decode()
req = urllib.request.Request("http://127.0.0.1/RPC2", data=xmlrpc.client.dumps((), "system.listMethods").encode(),
                             method="POST", headers={"Content-Type": "text/xml", "Authorization": "Basic " + auth})
with urllib.request.urlopen(req, timeout=10) as resp:
    methods = xmlrpc.client.loads(resp.read())[0][0]
running = subprocess.run(["pgrep", "-f", "rutorrent/php/initplugins.php"], capture_output=True).stdout.strip()
sys.exit(0 if "group.rat_0.ratio.command" in methods and not running else 1)
RPCPY
    do
        [ "$rpc_waited" -lt 180 ] || fail "$1: ruTorrent plugins were not initialised within 180s"
        sleep 3
        rpc_waited=$((rpc_waited + 3))
    done
    echo "$1 rTorrent XML-RPC up and ruTorrent plugins initialised after ${rpc_waited}s"
}

# The checks sign in with USERNAME and PASSWORD from the docker exec environment.
runtime_check() {
    app_name=$1
    shift
    docker exec -i -e USERNAME=releasegate -e PASSWORD "$app_name" python3 - "$@" < "$release_dir/runtime-checks.py"
}

auth_check() {
    docker exec -i -e USERNAME=releasegate -e PASSWORD "$1" python3 - "$2" < "$release_dir/auth-checks.py"
}

# send_check CONTAINER sent: autodl's own upload code, run in the
# container's irssi (release/autodl-send-check.py), as in 5.3.15.11.
send_check() {
    docker exec -i "$1" python3 - "$2" < "$release_dir/autodl-send-check.py"
}

# backup_check CONTAINER works: autodl-irssi's Backup and Restore buttons'
# URLs (release/autodl-backup-check.py), as in 5.3.15.14.
backup_check() {
    docker exec -i -e USERNAME=releasegate -e PASSWORD "$1" python3 - "$2" < "$release_dir/autodl-backup-check.py"
}

# settings_check CONTAINER MODE [SHA256]: the user's saved interface settings
# (release/webui-settings-check.py).
settings_check() {
    settings_container=$1
    shift
    docker exec -i -e USERNAME=releasegate -e PASSWORD "$settings_container" python3 - "$@" < "$release_dir/webui-settings-check.py"
}

# save_settings CONTAINER: change the settings as a user does and print the
# SHA-256 of what ruTorrent then serves.
save_settings() {
    save_output=$(settings_check "$1" save 2>&1) || {
        printf '%s\n' "$save_output" | tail -n 20 >&2
        return 1
    }
    printf '%s\n' "$save_output" | tail -n 1 | jq -r '.sha256'
}

# limits_check CONTAINER MIN_PEERS MAX_PEERS MIN_PEERS_SEED MAX_PEERS_SEED MAX_UPLOADS MAX_UPLOADS_GLOBAL
limits_check() {
    limits_container=$1
    shift
    docker exec -i "$limits_container" python3 - "$@" < "$release_dir/peer-limits-check.py"
}

# start_legacy NAME TORRENTS_VOLUME: ruTorrent 3.10 as Appbox installs it. Its
# start script posts the installed callback with curl until it gets a 200, so a
# stub answers.
start_legacy() {
    gate_containers="$gate_containers $1"
    docker run -d --name "$1" --label "$gate_label" --platform linux/amd64 --network none \
        -e RUTORRENT_USER=releasegate -e RUTORRENT_PASSWORD -e USERNAME=releasegate -e PASSWORD \
        -e EXTERNAL_DOMAIN=https://rtorrent.example.test -e LISTENING_PORT=50000 -e DHT_PORT=6881 -e INSTANCE_ID=1 \
        -v "$work_dir/curl-stub:/usr/local/bin/curl:ro" -v "$2:/torrents" "$LEGACY_REF" >/dev/null
    legacy_waited=0
    until docker exec "$1" test -S /torrents/config/rtorrent/.rtorrent.sock; do
        [ "$legacy_waited" -lt 180 ] || {
            show_logs "$1"
            fail "$1: rTorrent 0.9.6 did not start within 180s"
        }
        sleep 3
        legacy_waited=$((legacy_waited + 3))
    done
    echo "$1 (3.10) rTorrent up after ${legacy_waited}s"
}

# What 05-appbox.sh prints for an install that comes from 3.x.
NOTICE="UPGRADE DETECTED: Old Appbox ruTorrent"
LISTING="Session files found from previous installation"

# expect_log CONTAINER TEXT COUNT: how often all starts of a container together
# have printed a line.
expect_log() {
    log_count=$(docker logs "$1" 2>&1 | grep -cF "$2" || true)
    [ "$log_count" = "$3" ] || fail "$1 printed '$2' $log_count times, expected $3"
}

restart_app() {
    docker restart --time 30 "$1" >/dev/null
    wait_healthy "$1"
    wait_rpc "$1"
}

seed() {
    for seed_attempt in 1 2 3; do
        if seed_output=$(runtime_check "$1" seed 2>&1); then
            printf '%s\n' "$seed_output" | tail -n 1 | jq -r '.seeded'
            return 0
        fi
        printf '%s\n' "$seed_output" | tail -n 3 >&2
        echo "seed attempt $seed_attempt failed; retrying in 20s" >&2
        sleep 20
    done
    return 1
}

# step DESCRIPTION COMMAND...: run one check; on failure show the end of its
# output and fail the gate, otherwise print its last line (the JSON summary).
step() {
    step_description=$1
    shift
    step_output=$("$@" 2>&1) || {
        printf '%s\n' "$step_output" | tail -n 20 >&2
        fail "$step_description"
    }
    printf '%s\n' "$step_output" | tail -n 1
}

# Persistent state an upgrade must keep: .rtorrent.rc, the session's
# .torrent files, a file under /torrents/completed, the selected theme and
# the autodl configuration.
volume_state() {
    docker exec "$1" sh -c 'set -e
        sha256sum /torrents/config/rtorrent/.rtorrent.rc /torrents/completed/appbox-gate-marker.txt \
            /torrents/config/rutorrent/share/users/releasegate/settings/theme.dat /torrents/config/autodl/autodl.cfg
        cd /torrents/config/rtorrent/.session
        for f in *.torrent; do [ -f "$f" ] && echo "$f"; done'
}

THEME_DAT='O:6:"rTheme":3:{s:4:"hash";s:9:"theme.dat";s:8:"modified";b:0;s:7:"current";s:13:"club-QuickBox";}'

echo "== Gate $run_id: $image_ref ($gate_mode)"
grep -q "^  version: \"$RELEASE_VERSION\"\$" "$repo_dir/appbox.yml" \
    && grep -q "^  tag: \"${RELEASE_REF##*:}\"\$" "$repo_dir/appbox.yml" \
    || fail "appbox.yml image.version/tag do not match $RELEASE_REF"
check_registry

echo "== Image identity"
docker image inspect "$image_ref" >/dev/null 2>&1 || fail "$image_ref is not a local image"
docker image inspect "$BASE_REF" >/dev/null 2>&1 || docker pull --platform linux/amd64 "$BASE_REF" >/dev/null
[ "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image_ref")" = linux/amd64 ] || fail "image is not linux/amd64"
[ "$(docker image inspect --format '{{index .Config.Labels "io.appbox.rutorrent.revision"}}' "$image_ref")" = "$RUTORRENT_REVISION" ] \
    || fail "ruTorrent revision label differs from $BASE_NAME"
[ "$(docker image inspect --format '{{index .Config.Labels "io.appbox.rutorrent.base-image"}}' "$image_ref")" = "$BASE_REF" ] \
    || fail "base-image label is not the $BASE_NAME digest"
[ "$(docker image inspect --format '{{index .Config.Labels "io.appbox.php85-artifact"}}' "$image_ref")" = \
  "$(docker image inspect --format '{{index .Config.Labels "io.appbox.php85-artifact"}}' "$BASE_REF")" ] \
    || fail "php85-artifact label differs from $BASE_NAME"
for field in '{{json .Config.Entrypoint}}' '{{json .Config.Cmd}}' '{{json .Config.Healthcheck}}' '{{json .Config.User}}' '{{json .Config.ExposedPorts}}' '{{json .Config.Volumes}}' '{{json .Config.WorkingDir}}'; do
    [ "$(docker image inspect --format "$field" "$image_ref")" = "$(docker image inspect --format "$field" "$BASE_REF")" ] \
        || fail "image config $field differs from $BASE_NAME"
done
docker image inspect --format '{{json .Config.Env}}' "$BASE_REF" | jq -r '.[]' > "$work_dir/base-env"
docker image inspect --format '{{json .Config.Env}}' "$image_ref" | jq -r '.[]' > "$work_dir/image-env"
grep -qx "$BASE_KILL_GRACETIME" "$work_dir/base-env" || fail "$BASE_NAME does not have $BASE_KILL_GRACETIME"
sed "s/^$BASE_KILL_GRACETIME\$/$KILL_GRACETIME/" "$work_dir/base-env" | diff - "$work_dir/image-env" \
    || fail "the environment differs from $BASE_NAME in more than $KILL_GRACETIME"
docker image inspect --format '{{range .RootFS.Layers}}{{println .}}{{end}}' "$BASE_REF" | sed '/^$/d' > "$work_dir/base-layers"
docker image inspect --format '{{range .RootFS.Layers}}{{println .}}{{end}}' "$image_ref" | sed '/^$/d' > "$work_dir/image-layers"
base_layer_count=$(wc -l < "$work_dir/base-layers")
extra_layers=$(( $(wc -l < "$work_dir/image-layers") - base_layer_count ))
head -n "$base_layer_count" "$work_dir/image-layers" | cmp -s - "$work_dir/base-layers" \
    || fail "image does not start with the $BASE_NAME layers"
[ "$extra_layers" -eq "$EXTRA_LAYERS" ] || fail "image adds $extra_layers layer(s) to $BASE_NAME; expected $EXTRA_LAYERS"
echo "$BASE_NAME layers ($base_layer_count) plus $extra_layers; labels, entrypoint and healthcheck unchanged; environment changed only in $KILL_GRACETIME"

echo "== Filesystem: only the two files differ from $BASE_NAME"
# Every path's type, mode, owner and link target, and every regular file's
# SHA-256. Docker bind-mounts the three /etc files below per container.
fs_listing='find / -xdev \( -path /etc/hostname -o -path /etc/hosts -o -path /etc/resolv.conf \) -prune -o -printf "%y %m %u:%g %p -> %l\n" | sort; find / -xdev \( -path /etc/hostname -o -path /etc/hosts -o -path /etc/resolv.conf \) -prune -o -type f -exec sha256sum {} + | sort -k 2'
in_image "$BASE_REF" sh -c "$fs_listing" > "$work_dir/base-fs"
in_image "$image_ref" sh -c "$fs_listing" > "$work_dir/image-fs"
[ "$(wc -l < "$work_dir/image-fs")" -gt 10000 ] || fail "filesystem listing looks incomplete"
diff "$work_dir/base-fs" "$work_dir/image-fs" | sed -n 's/^> //p' | sort > "$work_dir/fs-added" || true
diff "$work_dir/base-fs" "$work_dir/image-fs" | sed -n 's/^< //p' | sort > "$work_dir/fs-removed" || true
for path in $CHANGED_FILES; do
    echo "$(sha256sum < "$repo_dir/rootfs$path" | cut -c1-64)  $path"
done | sort > "$work_dir/fs-expected-added"
for path in $CHANGED_FILES; do
    grep -E "^[0-9a-f]{64}  $path\$" "$work_dir/base-fs" || fail "$BASE_NAME has no $path"
done | sort > "$work_dir/fs-expected-removed"
cmp -s "$work_dir/fs-added" "$work_dir/fs-expected-added" \
    || { diff "$work_dir/fs-expected-added" "$work_dir/fs-added" >&2 || true; fail "unexpected filesystem additions or changes"; }
cmp -s "$work_dir/fs-removed" "$work_dir/fs-expected-removed" \
    || { diff "$work_dir/fs-expected-removed" "$work_dir/fs-removed" >&2 || true; fail "unexpected filesystem removals or changes"; }
echo "$(wc -l < "$work_dir/image-fs") entries; changed: $CHANGED_FILES (identical to rootfs/)"

# About five minutes, so it runs next to the checks below.
sudo -n python3 "$release_dir/start-stop-check.py" "$image_ref" > "$work_dir/start-stop" 2>&1 &
start_stop_pid=$!

PASSWORD=$(od -An -N18 -tx1 /dev/urandom | tr -d ' \n')
RUTORRENT_PASSWORD=$PASSWORD
export PASSWORD RUTORRENT_PASSWORD

DEFAULT_LIMITS="20 100 10 50 30 0"

echo "== Fresh install, then restart"
new_volume "$run_id-fresh-torrents"
new_volume "$run_id-fresh-passwd"
start_app "$run_id-fresh" "$image_ref" "$run_id-fresh-torrents" "$run_id-fresh-passwd"
fresh_summary=$(runtime_check "$run_id-fresh" check "$PHP_VERSION") || fail "fresh install runtime checks failed"
echo "$fresh_summary" | tail -n 1
fresh_hash=$(echo "$fresh_summary" | tail -n 1 | jq -r '.addtorrent_upload')
step "fresh install login checks failed" auth_check "$run_id-fresh" login
step "a fresh install does not have the default limits" limits_check "$run_id-fresh" $DEFAULT_LIMITS
fresh_settings=$(save_settings "$run_id-fresh") || fail "could not save settings on a fresh install"
echo "saved settings $fresh_settings"
step "autodl Backup or Restore failed on a fresh install" backup_check "$run_id-fresh" works
step "autodl could not send a torrent to rTorrent on a fresh install" send_check "$run_id-fresh" sent
restart_app "$run_id-fresh"
step "login checks after restart failed" auth_check "$run_id-fresh" login
step "runtime checks after restart failed" runtime_check "$run_id-fresh" check "$PHP_VERSION" "$fresh_hash"
step "the default limits did not survive a restart" limits_check "$run_id-fresh" $DEFAULT_LIMITS
expect_log "$run_id-fresh" "$NOTICE" 0
step "the saved settings did not survive a restart" settings_check "$run_id-fresh" kept "$fresh_settings"
step "autodl Backup or Restore failed after a restart" backup_check "$run_id-fresh" works
step "autodl could not send a torrent to rTorrent after a restart" send_check "$run_id-fresh" sent
docker rm -fv "$run_id-fresh" >/dev/null

echo "== Upgrade from $BASE_NAME with the same /torrents and /passwd"
new_volume "$run_id-up-torrents"
new_volume "$run_id-up-passwd"
start_app "$run_id-old" "$BASE_REF" "$run_id-up-torrents" "$run_id-up-passwd"
# A customer who changed one limit and kept the other defaults.
docker exec "$run_id-old" sed -i 's/^throttle.max_uploads.set = 30$/throttle.max_uploads.set = 27/' /torrents/config/rtorrent/.rtorrent.rc
restart_app "$run_id-old"
EDITED_LIMITS="20 100 10 50 27 0"
step "$BASE_NAME does not use the edited limit" limits_check "$run_id-old" $EDITED_LIMITS
old_settings=$(save_settings "$run_id-old") || fail "could not save settings on $BASE_NAME"
seeded=$(seed "$run_id-old") || fail "could not add a torrent on $BASE_NAME"
case "$seeded" in
    [0-9A-F][0-9A-F][0-9A-F][0-9A-F]*) ;;
    *) fail "unexpected seed hash: $seeded" ;;
esac
docker exec "$run_id-old" sh -c 'echo appbox-gate > /torrents/completed/appbox-gate-marker.txt && chown rtorrent:rtorrent /torrents/completed/appbox-gate-marker.txt'
printf '%s' "$THEME_DAT" | docker exec -i -u rtorrent "$run_id-old" sh -c 'cat > /torrents/config/rutorrent/share/users/releasegate/settings/theme.dat'
docker exec -u rtorrent "$run_id-old" sh -c 'for i in 1 2 3 4 5; do printf "\n[filter Gate filter %s]\nenabled = false\nmatch-releases = *gate%s*\nupload-type = rtorrent\n" "$i" "$i"; done >> /torrents/config/autodl/autodl.cfg'
docker exec "$run_id-old" python3 -c 'import xmlrpc.client; xmlrpc.client.ServerProxy("http://127.0.0.1:8001/").session.save()'
volume_state "$run_id-old" > "$work_dir/state-old"
grep -q "^$seeded\.torrent\$" "$work_dir/state-old" || fail "seeded torrent missing from the $BASE_NAME session"
docker stop --time 30 "$run_id-old" >/dev/null
start_app "$run_id-new" "$image_ref" "$run_id-up-torrents" "$run_id-up-passwd"
volume_state "$run_id-new" > "$work_dir/state-new"
diff "$work_dir/state-old" "$work_dir/state-new" || fail "upgrade changed .rtorrent.rc, the session, completed data, theme.dat or autodl.cfg"
upgrade_summary=$(runtime_check "$run_id-new" check "$PHP_VERSION" "$seeded") || fail "upgrade runtime checks failed"
echo "$upgrade_summary" | tail -n 1
step "the upgrade changed a 5.x customer's limits" limits_check "$run_id-new" $EDITED_LIMITS
step "login checks after upgrade failed" auth_check "$run_id-new" login
step "the saved settings did not survive the upgrade" settings_check "$run_id-new" kept "$old_settings"
step "autodl Backup or Restore failed after the upgrade" backup_check "$run_id-new" works
step "autodl could not send a torrent to rTorrent after the upgrade" send_check "$run_id-new" sent
restart_app "$run_id-new"
step "the saved settings did not survive a restart after the upgrade" settings_check "$run_id-new" kept "$old_settings"
echo "upgrade kept .rtorrent.rc, the session torrents, completed data, the theme, autodl.cfg and the saved interface settings, also after a restart"
docker rm -fv "$run_id-old" "$run_id-new" >/dev/null

echo "== Update from ruTorrent 3.10 with the same /torrents"
docker image inspect "$LEGACY_REF" >/dev/null 2>&1 || docker pull --platform linux/amd64 "$LEGACY_REF" >/dev/null
printf '#!/bin/sh\necho "HTTP/1.1 200 OK"\n' > "$work_dir/curl-stub"
chmod 755 "$work_dir" "$work_dir/curl-stub"
for name in legacy-torrents legacy-passwd control-torrents control-passwd; do new_volume "$run_id-$name"; done
start_legacy "$run_id-legacy" "$run_id-legacy-torrents"
# A customer who changed one limit and kept 3.10's others.
docker exec "$run_id-legacy" sed -i 's/^max_uploads = 70$/max_uploads = 40/' /torrents/config/rtorrent/.rtorrent.rc
docker exec "$run_id-legacy" grep -qx 'max_uploads = 40' /torrents/config/rtorrent/.rtorrent.rc || fail "3.10's max_uploads line is not as expected"
legacy_sum=$(docker exec "$run_id-legacy" sha256sum /torrents/config/rtorrent/.rtorrent.rc | cut -c1-64)
docker stop --time 30 "$run_id-legacy" >/dev/null
docker run --rm --network none --entrypoint cp -v "$run_id-legacy-torrents:/from:ro" -v "$run_id-control-torrents:/to" "$BASE_REF" -a /from/. /to/
KEPT_LIMITS="20 70 10 70 40 100"

# A customer who already updated to 5.3.15.17, then gets this image.
start_app "$run_id-control" "$BASE_REF" "$run_id-control-torrents" "$run_id-control-passwd"
control_hash=$(seed "$run_id-control") || fail "could not add a torrent after the update from 3.10 to $BASE_NAME"
restart_app "$run_id-control"
expect_log "$run_id-control" "$NOTICE" 2
expect_log "$run_id-control" "$LISTING" 1
echo "control: $BASE_NAME repeated the upgrade notice on the next start and listed the session"
docker stop --time 30 "$run_id-control" >/dev/null
start_app "$run_id-after17" "$image_ref" "$run_id-control-torrents" "$run_id-control-passwd"
expect_log "$run_id-after17" "$NOTICE" 0
expect_log "$run_id-after17" "$LISTING" 0
step "the 3.10 limits did not survive the update from $BASE_NAME" limits_check "$run_id-after17" $KEPT_LIMITS
step "runtime checks after the update from 3.10 and $BASE_NAME failed" runtime_check "$run_id-after17" check "$PHP_VERSION" "$control_hash"
echo "the update from $BASE_NAME printed no upgrade notice and kept the 3.10 limits"
docker rm -fv "$run_id-control" "$run_id-after17" >/dev/null

# A customer who goes from 3.10 to this image directly.
start_app "$run_id-from310" "$image_ref" "$run_id-legacy-torrents" "$run_id-legacy-passwd"
expect_log "$run_id-from310" "$NOTICE" 1
step "the update from 3.10 did not keep its limits" limits_check "$run_id-from310" $KEPT_LIMITS
legacy_hash=$(seed "$run_id-from310") || fail "could not add a torrent after the update from 3.10"
step "runtime checks after the update from 3.10 failed" runtime_check "$run_id-from310" check "$PHP_VERSION" "$legacy_hash"
docker exec -w /torrents/config/rtorrent "$run_id-from310" sha256sum .rtorrent.rc.bak .rtorrent.rc.old > "$work_dir/legacy-backups"
[ "$(grep -c "^$legacy_sum " "$work_dir/legacy-backups")" = 2 ] || fail "the update did not back up the 3.10 .rtorrent.rc"
restart_app "$run_id-from310"
expect_log "$run_id-from310" "$NOTICE" 1
expect_log "$run_id-from310" "$LISTING" 0
step "the 3.10 limits did not survive a restart" limits_check "$run_id-from310" $KEPT_LIMITS
echo "the update from 3.10 printed the notice once, kept its limits and backed up the old file"
docker rm -fv "$run_id-legacy" "$run_id-from310" >/dev/null

echo "== Start and stop with 3,200 torrents on a slowed disk"
start_stop_status=0
wait "$start_stop_pid" || start_stop_status=$?
start_stop_pid=""
cat "$work_dir/start-stop"
[ "$start_stop_status" -eq 0 ] || fail "start-stop-check.py failed"

check_registry

if [ "$gate_mode" = release ]; then
    echo "PASS: $image_ref"
else
    echo "TRIAL PASS: $image_ref; not a release approval"
fi
