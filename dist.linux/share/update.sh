#! /bin/bash
set -e
STORAGE_URL=https://pub.cellframe.net/linux/cellframe-node/master
# Public Demlabs release key, shipped in /opt/cellframe-node/share/apt/demlabskey.gpg
GPG_KEY=/opt/cellframe-node/share/apt/demlabskey.gpg

MACHINE=$(uname -m)

POSTFIX="amd64"

if [[ $MACHINE = "aarch64" ]]; then
    POSTFIX="arm64"
fi
if [[ $MACHINE = "armv7l" ]]; then
    POSTFIX="armhf"
fi

REGEXP="href=\"cellframe-node-([0-9].[0-9]-[0-9]+)-updtr-${POSTFIX}.deb"

echo "Looking for regexp: $REGEXP"

INSTALLED_VERSION=$(dpkg -l | awk '$2=="cellframe-node" { print $3 }')

echo "Cellframe-node installed: $INSTALLED_VERSION"


AVAILABLE_VERSIONS=()
for l in $(wget -qO- $STORAGE_URL)
do
    if [[ $l =~ $REGEXP ]]
    then
        AVAILABLE_VERSIONS+=(${BASH_REMATCH[1]})
    fi
done

echo "Available versions: ${AVAILABLE_VERSIONS[@]}"

# Compare FULL Debian versions, not the trailing digits: a package control
# version carries a build flavor ("5.8-36-rwd"), and the old
# `grep -Po "[0-9]+$"` read it as rebuild 0, while "5.8-36" alone sorts BELOW
# "5.8-35-rwd" in dpkg. The installed version is authoritative - a candidate is
# used only when dpkg agrees it is an upgrade.
BEST_VERSION=""
BEST_BASE=""
for ver in "${AVAILABLE_VERSIONS[@]}"
do
    [ -n "$ver" ] || continue
    candidate="$ver-updtr"
    if [ -z "$BEST_VERSION" ] || dpkg --compare-versions "$candidate" gt "$BEST_VERSION"; then
        BEST_VERSION="$candidate"
        BEST_BASE="$ver"
    fi
done

echo "Best available: ${BEST_VERSION:-none} | Installed: ${INSTALLED_VERSION:-none}"

if [ -n "$BEST_VERSION" ] && [ -n "$INSTALLED_VERSION" ] \
        && dpkg --compare-versions "$BEST_VERSION" gt "$INSTALLED_VERSION"; then
    NEW_VERSION="$BEST_BASE"
    echo "Need update cellframe-node to $NEW_VERSION..."
else
    echo "No need to update cellframe-node"
    exit 0
fi

PACKAGE_NAME="cellframe-node-$NEW_VERSION-updtr-${POSTFIX}.deb"
echo "wget"
mkdir -p /tmp/cfupd/
wget $STORAGE_URL/$PACKAGE_NAME -O /tmp/cfupd/$PACKAGE_NAME
echo "wgot"

# Integrity: the package is installed as root — verify the publisher's
# detached signature when it is published. Transitional mode: without a
# signature file we proceed with a loud warning; once pub.cellframe.net
# publishes .sig for every .deb this branch must be removed (fail closed).
if wget -q $STORAGE_URL/$PACKAGE_NAME.sig -O /tmp/cfupd/$PACKAGE_NAME.sig; then
    if [ ! -r "$GPG_KEY" ]; then
        echo "[!] FATAL: publisher key $GPG_KEY is missing, refusing unsigned-in-fact update" >&2
        exit 1
    fi
    if ! gpg --no-default-keyring --keyring "$GPG_KEY" --verify /tmp/cfupd/$PACKAGE_NAME.sig /tmp/cfupd/$PACKAGE_NAME; then
        echo "[!] FATAL: GPG signature verification failed for $PACKAGE_NAME" >&2
        exit 1
    fi
    echo "[+] Package signature verified"
else
    echo "[!] WARNING: no detached signature published for $PACKAGE_NAME;" >&2
    echo "[!] WARNING: installing the package WITHOUT cryptographic verification." >&2
    echo "[!] WARNING: this transitional behavior is removed once all builds publish .sig" >&2
fi

# Architecture and version are checked on the DOWNLOADED file, before the
# service is stopped: a mirror that serves the wrong arch or a downgrade must
# not take the node offline.
PKG_ARCH=$(dpkg-deb -f /tmp/cfupd/$PACKAGE_NAME Architecture 2>/dev/null || true)
if [ -n "$PKG_ARCH" ] && [ "$PKG_ARCH" != "$(dpkg --print-architecture)" ]; then
    echo "[!] FATAL: $PACKAGE_NAME is for $PKG_ARCH, this host is $(dpkg --print-architecture)" >&2
    exit 1
fi
PKG_VERSION=$(dpkg-deb -f /tmp/cfupd/$PACKAGE_NAME Version 2>/dev/null || true)
if [ -n "$PKG_VERSION" ] && ! dpkg --compare-versions "$PKG_VERSION" gt "$INSTALLED_VERSION"; then
    echo "[!] FATAL: $PACKAGE_NAME version $PKG_VERSION is not an upgrade over $INSTALLED_VERSION" >&2
    exit 1
fi

service cellframe-node stop

#for shure, "service stop" not olways stops the node...
kill -9 `cat /opt/cellframe-node/var/run/cellframe-node.pid` 2>/dev/null || true

# The server-triggered "patch 250 wipes global_db" branch is removed on
# purpose: a compromised pub host must not be able to erase node databases.

if ! dpkg --refuse-downgrade -i /tmp/cfupd/$PACKAGE_NAME; then
    echo "[!] FATAL: package installation failed; bringing the previous version back up" >&2
    service cellframe-node restart || true
    exit 1
fi
service cellframe-node restart
