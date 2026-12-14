#!/usr/bin/env bash
#
# Rollback drill: a package that fails its configure step must not leave the
# node dead. The documented recovery is:
#   1. take a copy of /opt/cellframe-node before the upgrade attempt;
#   2. if configure fails, stop the node, reinstall the previous package so
#      dpkg is consistent again, and only then overlay the saved copy (older
#      builds ship etc files as ordinary payload and would overwrite edits);
#   3. check that the node still starts and the operator's config and data are
#      intact.
# This script performs exactly that against a deliberately broken copy of the
# candidate (its postinst exits 1), then checks that the node still starts and
# that the operator's config edit and local data are intact.
#
# Usage:
#   tools/verify-upgrade-rollback.sh --candidate cellframe-node-...deb \
#       --predecessor old.deb [--image cf-node:debug-review35-release] [--keep]
#
# Exit code: 0 only when the restored node starts twice with the old version.

set -uo pipefail

CANDIDATE=""
OLD=""
IMAGE="${UPGRADE_MATRIX_IMAGE:-cf-node:debug-review35-release}"
KEEP=0
NODE_BIN=/opt/cellframe-node/bin/cellframe-node
SHIPPED_CONFFILE=/opt/cellframe-node/etc/network/Backbone/main.cfg.d/ledger_retry.cfg
WALLET_MARKER=/opt/cellframe-node/var/lib/wallet/upgrade-rollback.marker
GDB_DIR=/opt/cellframe-node/var/lib/global_db

while [ $# -gt 0 ]; do
    case "$1" in
        --candidate) CANDIDATE="$2"; shift 2 ;;
        --predecessor) OLD="$2"; shift 2 ;;
        --image) IMAGE="$2"; shift 2 ;;
        --keep) KEEP=1; shift ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -n "$CANDIDATE" ] && [ -f "$CANDIDATE" ] || { echo "missing --candidate package" >&2; exit 2; }
[ -n "$OLD" ] && [ -f "$OLD" ] || { echo "missing --predecessor package" >&2; exit 2; }
command -v docker >/dev/null || { echo "docker is required" >&2; exit 2; }
command -v dpkg-deb >/dev/null || { echo "dpkg-deb is required" >&2; exit 2; }

ctrl_field() { dpkg-deb -f "$1" "$2" 2>/dev/null; }
stop_node() {
    docker exec -w / "$1" sh -c 'pkill -9 -x cellframe-node 2>/dev/null; rm -f /opt/cellframe-node/var/run/*.pid' >/dev/null 2>&1
}

CAND_VER=$(ctrl_field "$CANDIDATE" Version)
OLD_VER=$(ctrl_field "$OLD" Version)
OLD_ARCH=$(ctrl_field "$OLD" Architecture)
CAND_ARCH=$(ctrl_field "$CANDIDATE" Architecture)
CAND_PKG=$(ctrl_field "$CANDIDATE" Package)
OLD_PKG=$(ctrl_field "$OLD" Package)

echo "rollback drill: $OLD_VER -> broken $CAND_VER -> back to $OLD_VER"
[ "$CAND_PKG" = "$OLD_PKG" ] || { echo "FAIL: package name changed" >&2; exit 1; }
[ "$CAND_ARCH" = "$OLD_ARCH" ] || { echo "FAIL: architecture differs" >&2; exit 1; }
dpkg --compare-versions "$CAND_VER" gt "$OLD_VER" || { echo "FAIL: candidate is not newer" >&2; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Build a candidate copy whose configure step always fails. This is the exact
# situation the recovery procedure exists for: the payload is unpacked, the
# service is down, and dpkg reports a configuration error.
dpkg-deb -R "$CANDIDATE" "$WORK/pkg" >/dev/null 2>&1 || { echo "FAIL: cannot unpack candidate" >&2; exit 1; }
printf '#!/bin/sh\nexit 1\n' > "$WORK/pkg/DEBIAN/postinst"
chmod 755 "$WORK/pkg/DEBIAN/postinst"
dpkg-deb --build --root-owner-group "$WORK/pkg" "$WORK/broken.deb" >/dev/null 2>&1 \
    || { echo "FAIL: cannot build broken candidate" >&2; exit 1; }

NAME="cf-rb-$$"
docker rm -f "$NAME" >/dev/null 2>&1
docker run -d --name "$NAME" --entrypoint sleep "$IMAGE" infinity >/dev/null || { echo "FAIL: cannot start container"; exit 1; }
cleanup() { if [ "$KEEP" -eq 0 ]; then docker rm -f "$NAME" >/dev/null 2>&1; fi; }
FAILED=0

docker exec -w / "$NAME" sh -c "dpkg --purge cellframe-node >/dev/null 2>&1; rm -rf /opt/cellframe-node; mkdir -p /opt/cellframe-node" >/dev/null 2>&1
docker cp "$OLD" "$NAME:/tmp/old.deb" >/dev/null || { echo "FAIL: copy old deb"; cleanup; exit 1; }
docker cp "$WORK/broken.deb" "$NAME:/tmp/broken.deb" >/dev/null || { echo "FAIL: copy broken deb"; cleanup; exit 1; }

docker exec "$NAME" env DEBIAN_FRONTEND=noninteractive dpkg -i --force-confold /tmp/old.deb >/tmp/cf-rb-install-old.log 2>&1 \
    || { echo "FAIL: predecessor did not install (see /tmp/cf-rb-install-old.log)"; cleanup; exit 1; }

# Seed state and take the pre-upgrade copy, as an operator would before an
# upgrade.
docker exec "$NAME" sh -c "timeout -s KILL 12 $NODE_BIN >/dev/null 2>&1 || true" >/dev/null 2>&1
stop_node "$NAME"
docker exec "$NAME" sh -c "printf '\n# rollback-marker\n' >> $SHIPPED_CONFFILE" >/dev/null 2>&1
docker exec "$NAME" sh -c "mkdir -p $(dirname $WALLET_MARKER) && printf 'kept\n' > $WALLET_MARKER" >/dev/null 2>&1
OLD_CONF_SHA=$(docker exec "$NAME" sha256sum "$SHIPPED_CONFFILE" 2>/dev/null | awk '{print $1}')
OLD_GDB_COUNT=$(docker exec "$NAME" sh -c "find $GDB_DIR -type f 2>/dev/null | wc -l" | tr -d ' ')
stop_node "$NAME"
docker exec "$NAME" sh -c "rm -rf /tmp/pre-upgrade && cp -a /opt/cellframe-node /tmp/pre-upgrade" >/dev/null 2>&1 \
    || { echo "FAIL: cannot take the pre-upgrade copy"; cleanup; exit 1; }

# The broken candidate must fail. If it succeeds, the drill proves nothing.
if docker exec "$NAME" env DEBIAN_FRONTEND=noninteractive dpkg -i --force-confold /tmp/broken.deb >/tmp/cf-rb-install-broken.log 2>&1; then
    echo "FAIL: broken candidate configured successfully; the drill is invalid"
    cleanup; exit 1
fi
echo "  broken candidate failed as expected"

# Recovery: first put dpkg back to a consistent state with the previous
# package, then overlay the pre-upgrade tree. The order matters: older builds
# ship their etc files as ordinary payload (no conffiles), so reinstalling the
# old package AFTER restoring the copy would overwrite the operator's edits.
stop_node "$NAME"
if ! docker exec "$NAME" env DEBIAN_FRONTEND=noninteractive \
        dpkg -i --force-downgrade --force-overwrite --force-confold /tmp/old.deb >/tmp/cf-rb-reinstall-old.log 2>&1; then
    echo "FAIL: cannot reinstall the previous package after failed configure (see /tmp/cf-rb-reinstall-old.log)"
    cleanup; exit 1
fi
docker exec "$NAME" sh -c "rm -rf /opt/cellframe-node && cp -a /tmp/pre-upgrade /opt/cellframe-node" >/dev/null 2>&1 \
    || { echo "FAIL: cannot restore the pre-upgrade copy"; cleanup; exit 1; }

INSTALLED_VER=$(docker exec "$NAME" dpkg-query -W -f='${Version}' cellframe-node 2>/dev/null)
NEW_CONF_SHA=$(docker exec "$NAME" sha256sum "$SHIPPED_CONFFILE" 2>/dev/null | awk '{print $1}')
NEW_GDB_COUNT=$(docker exec "$NAME" sh -c "find $GDB_DIR -type f 2>/dev/null | wc -l" | tr -d ' ')
MARKER_OK=0
docker exec "$NAME" test -f "$WALLET_MARKER" && MARKER_OK=1

[ "$INSTALLED_VER" = "$OLD_VER" ] || { echo "FAIL: installed version is '$INSTALLED_VER', expected '$OLD_VER'"; FAILED=1; }
[ -n "$OLD_CONF_SHA" ] && [ "$NEW_CONF_SHA" = "$OLD_CONF_SHA" ] || { echo "FAIL: operator config edit was lost in recovery"; FAILED=1; }
[ "$MARKER_OK" -eq 1 ] || { echo "FAIL: local wallet marker disappeared"; FAILED=1; }
if [ "$OLD_GDB_COUNT" -gt 0 ] && [ "$NEW_GDB_COUNT" -eq 0 ]; then
    echo "FAIL: GlobalDB files are gone after recovery ($OLD_GDB_COUNT -> $NEW_GDB_COUNT)"; FAILED=1
fi

START_OUT=$(docker exec "$NAME" sh -c "timeout -s KILL 20 $NODE_BIN 2>&1" || true)
grep -q 'CellFrame Node version' <<<"$START_OUT" || { echo "FAIL: restored node did not report its version"; FAILED=1; }
stop_node "$NAME"
START_OUT=$(docker exec "$NAME" sh -c "timeout -s KILL 20 $NODE_BIN 2>&1" || true)
grep -q 'CellFrame Node version' <<<"$START_OUT" || { echo "FAIL: restored node did not start on the second run"; FAILED=1; }
stop_node "$NAME"

if [ "$FAILED" -eq 0 ]; then
    echo "PASS: failed configure recovered to $OLD_VER (config kept, data kept, node starts twice)"
else
    echo "rollback drill: FAIL"
fi
cleanup
exit "$FAILED"
