#!/usr/bin/env bash
#
# In-place upgrade gate for the Debian package.
#
# The release promise is one package that installs over every supported older
# build AND keeps the node working. A clean-install smoke test proves neither:
# dpkg can return 0 while the service never comes up, a conffile can be
# reverted, a database can be recreated, and Debian version ordering can turn
# the "newer" package into a downgrade.
#
# For each predecessor this script:
#   1. checks control Package/Architecture compatibility and that the candidate
#      really is newer according to dpkg (not by build number);
#   2. installs the predecessor in an isolated container and seeds state
#      (node start, operator edit of a shipped config, wallet/DB markers);
#   3. upgrades IN PLACE to the candidate, refusing downgrades;
#   4. verifies the installed version, that the process starts, that the
#      operator's config edits survived, and that local data is still there;
#   5. restarts once and checks the node still starts.
#
# Usage:
#   tools/verify-upgrade-matrix.sh --candidate cellframe-node-...deb \
#       --predecessor old1.deb [--predecessor old2.deb ...] \
#       [--image cf-node:debug-review35-release] [--keep]
#
# Exit code: 0 only when every predecessor row passes.

set -uo pipefail

CANDIDATE=""
PREDECESSORS=()
IMAGE="${UPGRADE_MATRIX_IMAGE:-cf-node:debug-review35-release}"
KEEP=0
NODE_BIN=/opt/cellframe-node/bin/cellframe-node
SHIPPED_CONFFILE=/opt/cellframe-node/etc/network/Backbone/main.cfg.d/ledger_retry.cfg
WALLET_MARKER=/opt/cellframe-node/var/lib/wallet/upgrade-matrix.marker
GDB_DIR=/opt/cellframe-node/var/lib/global_db

while [ $# -gt 0 ]; do
    case "$1" in
        --candidate) CANDIDATE="$2"; shift 2 ;;
        --predecessor) PREDECESSORS+=("$2"); shift 2 ;;
        --image) IMAGE="$2"; shift 2 ;;
        --keep) KEEP=1; shift ;;
        -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -n "$CANDIDATE" ] && [ -f "$CANDIDATE" ] || { echo "missing --candidate package" >&2; exit 2; }
[ "${#PREDECESSORS[@]}" -gt 0 ] || { echo "give at least one --predecessor package" >&2; exit 2; }
command -v docker >/dev/null || { echo "docker is required" >&2; exit 2; }
command -v dpkg-deb >/dev/null || { echo "dpkg-deb is required" >&2; exit 2; }

ctrl_field() { dpkg-deb -f "$1" "$2" 2>/dev/null; }

# The container has no init: prerm's `systemctl stop` is a stub there, so the
# predecessor's process survives an in-place dpkg. Kill it explicitly (a real
# host stops it through systemd) before installing and before the start check.
stop_node() {
    docker exec -w / "$1" sh -c 'pkill -9 -x cellframe-node 2>/dev/null; rm -f /opt/cellframe-node/var/run/*.pid' >/dev/null 2>&1
}

CAND_PKG=$(ctrl_field "$CANDIDATE" Package)
CAND_VER=$(ctrl_field "$CANDIDATE" Version)
CAND_ARCH=$(ctrl_field "$CANDIDATE" Architecture)
CAND_SHA=$(sha256sum "$CANDIDATE" | awk '{print $1}')

echo "candidate: $CANDIDATE"
echo "  package=$CAND_PKG version=$CAND_VER arch=$CAND_ARCH sha256=$CAND_SHA"

FAILED=0
ROW=0

for OLD in "${PREDECESSORS[@]}"; do
    ROW=$((ROW + 1))
    [ -f "$OLD" ] || { echo "FAIL[$ROW] missing predecessor $OLD"; FAILED=1; continue; }
    OLD_PKG=$(ctrl_field "$OLD" Package)
    OLD_VER=$(ctrl_field "$OLD" Version)
    OLD_ARCH=$(ctrl_field "$OLD" Architecture)
    OLD_SHA=$(sha256sum "$OLD" | awk '{print $1}')
    echo "------------------------------------------------------------"
    echo "row $ROW: $OLD"
    echo "  package=$OLD_PKG version=$OLD_VER arch=$OLD_ARCH sha256=$OLD_SHA"

    if [ "$OLD_PKG" != "$CAND_PKG" ]; then
        echo "FAIL[$ROW] package name changed ($OLD_PKG -> $CAND_PKG): not an in-place upgrade"
        FAILED=1; continue
    fi
    if [ "$OLD_ARCH" != "$CAND_ARCH" ]; then
        echo "FAIL[$ROW] architecture differs ($OLD_ARCH -> $CAND_ARCH)"
        FAILED=1; continue
    fi
    if ! dpkg --compare-versions "$CAND_VER" gt "$OLD_VER"; then
        echo "FAIL[$ROW] candidate $CAND_VER is not greater than $OLD_VER by dpkg ordering"
        FAILED=1; continue
    fi

    NAME="cf-upg-$ROW-$$"
    docker rm -f "$NAME" >/dev/null 2>&1
    if ! docker run -d --name "$NAME" --entrypoint sleep "$IMAGE" infinity >/dev/null; then
        echo "FAIL[$ROW] cannot start container from $IMAGE"
        FAILED=1; continue
    fi

    cleanup() {
        if [ "$KEEP" -eq 0 ]; then docker rm -f "$NAME" >/dev/null 2>&1; fi
    }

    # Clean slate inside the image: the image itself may carry a node.
    # Keep the directory itself: images used for CI may set it as WORKDIR, and
    # docker refuses to exec in a missing cwd.
    docker exec -w / "$NAME" sh -c "dpkg --purge cellframe-node >/dev/null 2>&1; rm -rf /opt/cellframe-node; mkdir -p /opt/cellframe-node" >/dev/null 2>&1
    docker cp "$OLD" "$NAME:/tmp/old.deb" >/dev/null || { echo "FAIL[$ROW] copy old deb"; cleanup; FAILED=1; continue; }
    docker cp "$CANDIDATE" "$NAME:/tmp/new.deb" >/dev/null || { echo "FAIL[$ROW] copy candidate"; cleanup; FAILED=1; continue; }

    if ! docker exec "$NAME" env DEBIAN_FRONTEND=noninteractive dpkg -i --force-confold /tmp/old.deb >/tmp/cf-upg-$ROW-install-old.log 2>&1; then
        echo "FAIL[$ROW] predecessor did not install (see /tmp/cf-upg-$ROW-install-old.log)"
        cleanup; FAILED=1; continue
    fi

    # Seed state the way an operator's node has it: run once so certs, config
    # and the DB exist, edit a SHIPPED configuration file, leave local data.
    docker exec "$NAME" sh -c "timeout -s KILL 12 $NODE_BIN >/dev/null 2>&1 || true" >/dev/null 2>&1
    stop_node "$NAME"
    docker exec "$NAME" sh -c "printf '\n# operator-marker-%s\n' '$$' >> $SHIPPED_CONFFILE" >/dev/null 2>&1
    docker exec "$NAME" sh -c "mkdir -p $(dirname $WALLET_MARKER) && printf 'kept\n' > $WALLET_MARKER" >/dev/null 2>&1
    OLD_CONF_SHA=$(docker exec "$NAME" sha256sum "$SHIPPED_CONFFILE" 2>/dev/null | awk '{print $1}')
    OLD_GDB_COUNT=$(docker exec "$NAME" sh -c "find $GDB_DIR -type f 2>/dev/null | wc -l" | tr -d ' ')
    OLD_BIN_SUM=$(docker exec "$NAME" sha256sum "$NODE_BIN" 2>/dev/null | awk '{print $1}')
    stop_node "$NAME"

    if ! docker exec "$NAME" env DEBIAN_FRONTEND=noninteractive dpkg --refuse-downgrade -i --force-confold /tmp/new.deb >/tmp/cf-upg-$ROW-install-new.log 2>&1; then
        echo "FAIL[$ROW] in-place upgrade failed (see /tmp/cf-upg-$ROW-install-new.log)"
        cleanup; FAILED=1; continue
    fi

    INSTALLED_VER=$(docker exec "$NAME" dpkg-query -W -f='${Version}' cellframe-node 2>/dev/null)
    NEW_BIN_SUM=$(docker exec "$NAME" sha256sum "$NODE_BIN" 2>/dev/null | awk '{print $1}')
    NEW_CONF_SHA=$(docker exec "$NAME" sha256sum "$SHIPPED_CONFFILE" 2>/dev/null | awk '{print $1}')
    NEW_GDB_COUNT=$(docker exec "$NAME" sh -c "find $GDB_DIR -type f 2>/dev/null | wc -l" | tr -d ' ')
    MARKER_OK=0
    docker exec "$NAME" test -f "$WALLET_MARKER" && MARKER_OK=1

    ROW_OK=1
    [ "$INSTALLED_VER" = "$CAND_VER" ] || { echo "FAIL[$ROW] installed version is '$INSTALLED_VER', expected '$CAND_VER'"; ROW_OK=0; }
    [ -n "$NEW_BIN_SUM" ] && [ "$NEW_BIN_SUM" != "$OLD_BIN_SUM" ] || { echo "FAIL[$ROW] binary did not change after upgrade"; ROW_OK=0; }
    [ -n "$OLD_CONF_SHA" ] && [ "$NEW_CONF_SHA" = "$OLD_CONF_SHA" ] || { echo "FAIL[$ROW] operator edit of a shipped config was reverted"; ROW_OK=0; }
    [ "$MARKER_OK" -eq 1 ] || { echo "FAIL[$ROW] local wallet marker disappeared"; ROW_OK=0; }
    if [ "$OLD_GDB_COUNT" -gt 0 ] && [ "$NEW_GDB_COUNT" -eq 0 ]; then
        echo "FAIL[$ROW] GlobalDB files are gone after upgrade ($OLD_GDB_COUNT -> $NEW_GDB_COUNT)"; ROW_OK=0
    fi

    # A package that installs but whose process cannot start is not an upgrade.
    # The runner kills the node after the observation window, so its exit status
    # is 137; collect the output first and judge only on the banner (pipefail
    # would otherwise turn a successful match into a failure).
    START_OUT=$(docker exec "$NAME" sh -c "timeout -s KILL 20 $NODE_BIN 2>&1" || true)
    if ! grep -q 'CellFrame Node version' <<<"$START_OUT"; then
        echo "FAIL[$ROW] upgraded node did not report its version on start"
        ROW_OK=0
    fi
    stop_node "$NAME"
    # Restart parity: the state written by the new build must still open.
    START_OUT=$(docker exec "$NAME" sh -c "timeout -s KILL 20 $NODE_BIN 2>&1" || true)
    if ! grep -q 'CellFrame Node version' <<<"$START_OUT"; then
        echo "FAIL[$ROW] upgraded node did not start on the second run"
        ROW_OK=0
    fi
    stop_node "$NAME"

    if [ "$ROW_OK" -eq 1 ]; then
        echo "PASS[$ROW] $OLD_VER -> $CAND_VER (config kept, data kept, node starts twice)"
    else
        FAILED=1
    fi
    cleanup
done

echo "============================================================"
if [ "$FAILED" -eq 0 ]; then
    echo "upgrade matrix: PASS (${#PREDECESSORS[@]} predecessor(s), candidate sha256 $CAND_SHA)"
else
    echo "upgrade matrix: FAIL"
fi
exit "$FAILED"
