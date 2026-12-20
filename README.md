# cellframe-node

Cellframe Node is the full node software of the Cellframe networks. It
synchronizes networks and chains, maintains the global database and wallets,
validates transactions and takes part in consensus, and exposes both a local
command-line interface and remote JSON-RPC endpoints.

The up-to-date installation, configuration and command reference lives in the
[Cellframe Node Wiki](https://wiki.cellframe.net/en/soft). This file covers
deploying the node, building it from this repository, its layouts, command
interfaces and the operational behaviour that matters when running a node.

## Quick start (Docker, recommended)

The recommended way to run a node is the official Docker image built from this
repository and published to Docker Hub:

- **Docker Hub:** <https://hub.docker.com/r/demlabs-cellframe/cellframe-node>
- **Source / releases:** <https://github.com/demlabs-cellframe/cellframe-node>

```bash
# Download the image (Docker Hub; use :<version> to pin a release)
docker pull demlabs-cellframe/cellframe-node:latest

# Start a full Backbone node with persistent state and config
docker volume create cellframe-var cellframe-etc
docker run -d --name cellframe-node --restart unless-stopped \
    -p 127.0.0.1:12345:12345 \
    -e CELLFRAME_NETWORKS=Backbone \
    -e CELLFRAME_NODE_ROLE=full \
    -v cellframe-var:/opt/cellframe-node/var \
    -v cellframe-etc:/opt/cellframe-node/etc \
    demlabs-cellframe/cellframe-node:latest
```

or, from the checkout where [`docker-compose.yml`](docker-compose.yml) lives:

```bash
docker compose pull
docker compose up -d
```

Check readiness and inspect the node:

```bash
curl -s http://127.0.0.1:12345/health
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli version
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli net list
docker logs -f cellframe-node
```

The container runs as the unprivileged `cellframe` user. Publish the CLI/RPC
port only on loopback (`127.0.0.1:12345`) unless you have a reverse proxy and an
explicit `allowed_cmd` policy. For inbound p2p connections, enable `[server]` in
the mounted config and publish port `8079`. Configuration survives container
replacement through the `cellframe-var` (chain data, wallets, GlobalDB, certs)
and `cellframe-etc` (configuration) volumes.

From source (for development or local image builds):

```bash
git clone --recurse-submodules \
  https://github.com/demlabs-cellframe/cellframe-node.git
cd cellframe-node
```

There is no `docker clone`: use `git clone` for source and `docker pull` for the
prebuilt image. See [Installing](#installing) for the Docker, apt and `.deb`
options.

## Building from source

### Dependencies

Debian/Ubuntu:

```bash
sudo apt-get install \
  build-essential cmake dpkg-dev debconf-utils xsltproc git \
  libsqlite3-dev libz-dev libmagic-dev libpq-dev libcurl4-openssl-dev
```

macOS (Homebrew):

```bash
brew install cmake sqlite zlib
```

Other distributions work too as long as CMake, a C compiler, OpenSSL,
SQLite, zlib and libmagic are available (package names differ).

### Getting the sources

The repository uses submodules, so initialize them:

```bash
git clone --recurse-submodules \
  https://github.com/demlabs-cellframe/cellframe-node.git
cd cellframe-node
```

If the clone already exists without submodules:

```bash
git submodule update --init --recursive
```

### Building and running from the build tree

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
cd build
./cellframe-node
```

By default the node looks for `cellframe-node.cfg` relative to the executable
directory. For a local build use the configuration installed at
`build/etc/cellframe-node.cfg`, or copy the template from
`dist/share/configs/cellframe-node.cfg`. Before going online, review the
enabled networks, listen addresses and data paths.

### Tests

```bash
cmake -S . -B build -DBUILD_CELLFRAME_SDK_TESTS=ON -DCREATE_DEFAULT_CONFIG=ON
cmake --build build --parallel
ctest --test-dir build --output-on-failure
```

### Building a .deb package

```bash
cmake --build build --target package
```

CPack writes the package next to the build tree. The package name depends on
the build flavour:

```text
cellframe-node-<version>-<arch>.deb         # plain optimized Release build
cellframe-node-<version>-rwd-<arch>.deb     # RelWithDebInfo (debug symbols)
cellframe-node-<version>-updtr-<arch>.deb   # ADD_UPDATER=ON (cellframe-updater + update.sh)
cellframe-node-<version>-dbg-<arch>.deb     # Debug
```

- **Release** is the normal production package and has no flavour suffix
  (for example `cellframe-node-5.8-47-amd64.deb`).
- **`rwd`** is `RelWithDebInfo`; add `-DCELLFRAME_NO_OPTIMIZATION=OFF` to get
  the `-rwd-opt` suffix when optimizations are enabled.
- **`updtr`** is `RelWithDebInfo` + `-DADD_UPDATER=ON`; it bundles the updater
  and is what the package update channel uses.
- **`dbg`** is `Debug`; `-tps` and `-asan`/`-ubsan`/`-tsan` are diagnostic
  flavours and are not for production.

Install it with `dpkg` (see [Installing](#installing)). On an upgrade, preserve
your operator configuration with `dpkg --force-confold`:

```bash
sudo systemctl stop cellframe-node
sudo DEBIAN_FRONTEND=noninteractive dpkg --force-confold -i ./cellframe-node-5.8-47-amd64.deb
sudo systemctl start cellframe-node
```

Back up `etc/`, `var/lib/wallet`, `var/lib/ca` and any certificates before
upgrading. If `dpkg` asks about a changed conffile (for example
`etc/network/Backbone/main.cfg`), keep the locally modified version (`N`) or
use `--force-confold`; never blindly accept the maintainer copy on a configured
validator. See the recovery runbook for upgrade/rollback details.

### Building with Docker

One parameterized [`Dockerfile.build`](Dockerfile.build) covers every supported
Debian userland and architecture. Sources are mounted at `/src`; outputs go to
`/out`. The builder writes the binary payload for the deploy image to
`/out/bin` and `/out/python-lib`.

Trixie (Debian 13, default) — native packages for Debian 13:

```bash
docker build -t cellframe-node-builder:trixie -f Dockerfile.build .
mkdir -p docker-artifacts
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    -e BUILDER_UID=$(id -u) -e BUILDER_GID=$(id -g) cellframe-node-builder:trixie
docker build -t cellframe-node:local .
```

Bullseye (Debian 11, glibc 2.31) — its binaries run on bullseye, bookworm
**and** trixie alike (the most portable flavour):

```bash
docker build --build-arg BASE_IMAGE=debian:bullseye \
    -t cellframe-node-builder:bullseye -f Dockerfile.build .
mkdir -p docker-artifacts-bullseye
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts-bullseye:/out" \
    -e BUILDER_UID=$(id -u) -e BUILDER_GID=$(id -g) cellframe-node-builder:bullseye
```

The runtime [`Dockerfile`](Dockerfile) copies its payload from `docker-artifacts/`.
The trixie recipe above uses that directory; when building the runtime image from
a bullseye output, either remount that output as `docker-artifacts` (for example
after moving it) or run the builder with `-v "$PWD/docker-artifacts:/out"`.

arm64: the same single Dockerfile works on an aarch64 host; on an x86_64 host
register qemu first (`docker run --rm --privileged multiarch/qemu-user-static
--reset -p yes`) and add `--platform linux/arm64`:

```bash
docker build --platform linux/arm64 --build-arg BASE_IMAGE=debian:bullseye \
    -t cellframe-node-builder:bullseye-arm64 -f Dockerfile.build .
```

GCC under emulation is noticeably slower and occasionally flaky; building on a
native arm64 host is preferable. The file also accepts `CMAKE_VERSION`,
`CMAKE_ARCHIVE_URL` (for an unusual architecture or a mirror) and
`INSTALL_GDB=0` (smaller/emulated images).

To build a `.deb` from the builder's build tree:

```bash
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    --entrypoint sh cellframe-node-builder:trixie -c 'cd /out/build && cpack -G DEB'
```

The static CPython archive that is bundled into the package is fetched from
`pub.cellframe.net` with a GitHub mirror as fallback. To pin another source
(a local mirror or a file), pass `CPYTHON_ARCHIVE_URL` to the build:

```bash
docker run --rm -e CPYTHON_ARCHIVE_URL=https://…/cpython-3.10.19-…-install_only.tar.gz \
    -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" cellframe-node-builder:trixie
```

Test and debug runs are documented at the top of `Dockerfile.build`
(`BUILD_TESTS=1`, `RUN_NODE=1`).

## Installing

### Docker (recommended)

The official runtime image is `demlabs-cellframe/cellframe-node` on Docker Hub
(<https://hub.docker.com/r/demlabs-cellframe/cellframe-node>). It is built by
the repository workflow [`.github/workflows/docker-image.yml`](.github/workflows/docker-image.yml)
and contains prebuilt binaries and runtime templates, but no sources.

```bash
docker pull demlabs-cellframe/cellframe-node:latest

docker volume create cellframe-var cellframe-etc
docker run -d --name cellframe-node --restart unless-stopped \
    -p 127.0.0.1:12345:12345 \
    -e CELLFRAME_NETWORKS=Backbone \
    -e CELLFRAME_NODE_ROLE=full \
    -e CELLFRAME_DEBUG_MODE=false \
    -v cellframe-var:/opt/cellframe-node/var \
    -v cellframe-etc:/opt/cellframe-node/etc \
    demlabs-cellframe/cellframe-node:latest
```

Or use the shipped [`docker-compose.yml`](docker-compose.yml):

```bash
docker compose pull
docker compose up -d
docker compose logs -f cellframe-node
```

Choose an image/version with `CELLFRAME_IMAGE`:

```bash
CELLFRAME_IMAGE=demlabs-cellframe/cellframe-node:5.8-47 docker compose up -d
```

To build the image locally from this checkout instead, build the binary payload
with `Dockerfile.build` (see [Building with Docker](#building-with-docker)),
then:

```bash
docker build -t cellframe-node:local .
CELLFRAME_IMAGE=cellframe-node:local CELLFRAME_PULL_POLICY=never docker compose up -d
```

Container layout and configuration:

- `/opt/cellframe-node/var` — chain data, `var/lib/wallet`, `var/lib/ca`,
  `var/lib/global_db`, plugins and logs. Mount it on a persistent volume and
  back it up.
- `/opt/cellframe-node/etc` — `cellframe-node.cfg`, `network/<Net>/main.cfg`
  and drop-ins. The entrypoint creates the config from the image template on
  first start and never overwrites an existing one.
- `CELLFRAME_NETWORKS` — comma-separated built-in networks to enable on first
  start (`Backbone` by default; e.g. `Backbone,KelVPN`).
- `CELLFRAME_NODE_ROLE` — `light`, `full`, `archive`, `master` or `root`
  (default `full`).
- `CELLFRAME_DEBUG_MODE` — `true`/`false` (keep `false` in production).
- `CELLFRAME_RPC_BIND` — internal CLI/RPC bind address (default `0.0.0.0`
  inside the container; publish only `127.0.0.1:12345` on the host).
- Config overlays: `etc/cellframe-node.cfg.d/*.cfg` (merged natively) and
  `etc/patches.d/*.cfg` (copied into `cfg.d/` at start). Put custom networks in
  `etc/network/`.
- User certificates: `var/lib/ca` (bind-mount it read-only if you manage certs
  on the host).
- Health: `GET /health` on port `12345` returns 200 when every network is
  ONLINE (and the address index is warm when `wallets_cache=all`), 503 with
  `Retry-After` otherwise.
- Inbound p2p: the shipped template has `[server] enabled=` disabled. Enable
  `[server]` in the mounted config, put your external address/port in the
  network config and publish `8079` when you need inbound connections; an
  outbound-only node works behind NAT without publishing it.

Run CLI commands in the container as the `cellframe` user (the unix socket
peer must have the same UID as the node to be trusted):

```bash
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli version
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli net -net Backbone get status
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli esbocs status -net Backbone
```

See [`README.docker.md`](README.docker.md) for the full builder/deploy image
reference and troubleshooting.

### From the Cellframe apt repository

```bash
# Debian 13 (trixie) — replace the suite with bookworm or bullseye as needed
echo 'deb https://debian.pub.demlabs.net/public trixie main' \
    | sudo tee /etc/apt/sources.list.d/demlabs.list

curl -fsSL https://debian.pub.demlabs.net/public/public-key.gpg \
    | sudo gpg --dearmor -o /usr/share/keyrings/demlabs.gpg

sudo sed -i 's|^deb https://debian.pub.demlabs.net/public|deb [signed-by=/usr/share/keyrings/demlabs.gpg] https://debian.pub.demlabs.net/public|' \
    /etc/apt/sources.list.d/demlabs.list

sudo apt-get update
sudo apt-get install cellframe-node
```

### From a locally built package

```bash
# plain Release package has no flavor suffix; rwd/updtr packages use their suffix
sudo dpkg --force-confold -i ./cellframe-node-<version>-<arch>.deb
sudo apt --fix-broken install   # if dependencies are missing
```

The package creates its own user (`cellframe`), a systemd unit and the service
directories under `/opt/cellframe-node`. Preserve local configuration on
upgrade with `--force-confold`; debconf asks the initial setup questions:

- **Auto online** — bring the node online right after start and keep it there.
- **Debug mode** — verbose log output. Recommended `false` in production.
- **Debug stream headers** — dump stream headers, for protocol debugging only.
- **Accept connections** — whether the node listens for network connections.
- **Server address / port** — listen address (`0.0.0.0` for all interfaces) and
  port (8079 by default).
- **Networks** — enable Backbone (mainnet), KelVPN, Subzero (testnets), etc.
- **Node type (role)** — `full` for regular nodes; `master`, `root`, `relay`
  for service roles.

Before an upgrade or rollback, back up `etc/`, `var/lib/ca`,
`var/lib/wallet` and any certificate/key material. Do not copy a whole
`var/lib/global_db` between different nodes: it contains node-local/cluster
state (penalties, orders, mempool). A `.deb` downgrade is not a complete
rollback by itself; keep the previous package and a configuration backup.

### Service management

```bash
sudo systemctl restart cellframe-node
sudo systemctl status cellframe-node
journalctl -u cellframe-node -f
```

## Layout and configuration

```text
/opt/cellframe-node/etc/cellframe-node.cfg          node configuration
/opt/cellframe-node/etc/cellframe-node.cfg.d/       drop-ins, applied on top
/opt/cellframe-node/etc/network/<Net>/main.cfg      per-network chain config
/opt/cellframe-node/etc/network/<Net>/main.cfg.d/   per-network drop-ins
/opt/cellframe-node/var/lib/network/                chain files and indexes
/opt/cellframe-node/var/lib/global_db/              GlobalDB
/opt/cellframe-node/var/log/                        logs
```

The main sections of `cellframe-node.cfg`:

| Section | Purpose |
|---|---|
| `[server]` | General HTTP server of the node (incl. the signed `/exec_cmd` path) |
| `[cli-server]` | Local command server: unix socket and/or TCP JSON-RPC |
| `[rpc-server]` | Optional standalone plain-HTTP JSON-RPC service |
| `[ledger]` | Replay, cache and union-list behaviour |
| `[esbocs]` | Consensus parameters of a network (`main.cfg` of the network) |
| `[wallets]` | Wallet address cache and cold-start behaviour |
| `[srv_dex]` | DEX order book and history caching |
| `[global_db]` | GlobalDB settings (`mempool_ttl`, MDBX size limit, …) |

Network parameters (validators, certificates, consensus switches) live in
`etc/network/<Net>/main.cfg` and its `main.cfg.d/` drop-ins. On a package
install the node runs as user `cellframe`; use `sudo -u cellframe` for CLI
administration (see below).

### GlobalDB capacity and `MDBX_MAP_FULL`

GlobalDB is an MDBX database at `/opt/cellframe-node/var/lib/global_db`. The
code default upper limit is **1024 MiB** (`[global_db]
mdbx_upper_limit_of_db_size`; the shipped config template documents 1024 and
4096). Busy networks, master nodes and long-lived fleets should set a larger
limit, for example:

```ini
[global_db]
mdbx_upper_limit_of_db_size=4096
```

When MDBX reaches the limit it returns `MDBX_MAP_FULL`; the driver latches
`GlobalDB storage capacity limit reached` and **drops all subsequent writes**
until the process restarts (`GlobalDB write dropped (storage full)` in the
log). Reads continue, so the node may still look online while penalties,
orders, mempool/service state and updates stop persisting. Detection and
response:

```bash
df -h /opt/cellframe-node/var/lib/global_db
ls -lh /opt/cellframe-node/var/lib/global_db/mdbx.dat
grep -aE "MDBX_MAP_FULL|storage capacity limit|GlobalDB write dropped" \
  /opt/cellframe-node/var/log/cellframe-node.log | tail -n 50
```

1. Stop the node, raise `mdbx_upper_limit_of_db_size` (e.g. `4096` or more,
   keeping free disk space) and start it again; the latch is process-lifetime
   only, so a restart clears it.
2. Watch disk usage and the log; a latch cannot be cleared without a restart.
3. Only as a last resort (corrupt database or no way to grow) follow the
   controlled GlobalDB reset procedure in
   [`docs/NODE_RECOVERY_RUNBOOK.md`](docs/NODE_RECOVERY_RUNBOOK.md), backing up
   the directory first. Ledger caches live in the snapshot, but penalty,
   mempool, order and cluster state in GlobalDB must be rebuilt/resynced.

## Command entry points

The node has several entry points over one command set:

1. **CLI** — `cellframe-node-cli`, over the local unix socket (default) or the
   `[cli-server]` TCP listener.
2. **Signed `/exec_cmd`** — JSON-RPC over the `[server]` HTTP port with a
   mandatory body signature (`[server] exec_cmd=[<pkey hash>]`).
3. **Plain HTTP RPC** — the optional `[rpc-server]` listener, cheaper per
   request, meant for crawlers and dashboards behind a load balancer.

### CLI and `[cli-server]`

```ini
[cli-server]
enabled=true
version=1
#listen-path=[../var/run/node_cli]
#listen-address=[127.0.0.1:12345]
http-index-path=../share/docs/rpc
#allowed_cmd=[version,net,node,block,token]
#max_inflight=32
#max_inflight_heavy=4
#rate_limit=false
#rate_limit_rps=20
#rate_limit_burst=40
```

Parameters:

- `enabled` — enable or disable the command server;
- `version` — command protocol version (`1` or `2`);
- `listen-path` — unix socket path(s), e.g. `../var/run/node_cli`;
- `listen-address` — TCP address and port for the JSON-RPC-over-HTTP flavour;
- `unix-only` — serve the unix socket only, no TCP listener;
- `http-index-path` — directory with the built-in RPC documentation;
- `max_inflight` / `max_inflight_heavy` — concurrency caps for regular and
  heavy commands (defaults: 2 × CPU (4…32) and CPU / 4 (1…4));
- `rate_limit`, `rate_limit_rps`, `rate_limit_burst` — per-`/16` token bucket
  for non-loopback callers (default off; 20 rps, burst 40);
- `allowed_cmd` — optional allow-list of commands for non-trusted callers.

**Access model.** Callers arriving over loopback or from a unix-socket peer
running as the node's own user are trusted and may run every command, except
that a request from a local reverse proxy carrying a non-loopback
`X-Forwarded-For` / `X-Real-IP` client address is classified as remote.

For a unix-socket connection the peer is trusted only when the kernel-reported
effective UID equals the node process UID (`SO_PEERCRED` / `getpeereid`). On a
package install the node runs as user `cellframe` (`uid 999` typically), so
`sudo cellframe-node-cli ...` runs as root and is **not** trusted: commands
outside `allowed_cmd` fail with `Command "node" is restricted` (or `chain`,
`global_db`, etc.). Use the node user instead:

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli net -net Backbone get status
# in Docker:
docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli net -net Backbone get status
```

Root can be allowed by listing commands in `[cli-server] allowed_cmd`, but the
template ships `listen_unix_socket_permissions=777` so any local user can reach
the socket; adding privileged commands there weakens that boundary. Restrict
socket permissions if your monitoring policy allows it.

For all callers other than loopback/trusted unix peers:

- with **no** `allowed_cmd` configured the command interface is **open** — the
  historical behaviour, so a fresh install never answers "is restricted";
- with `allowed_cmd` configured only the listed commands are accepted, and
  everything else fails with `Command "…" is restricted`.

The node's self-identification (`version`) always answers. The standalone
`[rpc-server]` service has its **own**, separate access rules and is not
affected by the `[cli-server]` list.

Example requests to the TCP listener:

```bash
curl -s -X POST http://127.0.0.1:12345/ \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","method":"version","params":[],"id":1}'

curl -s -X POST http://127.0.0.1:12345/ \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","method":"wallet","params":["list"],"id":2}'
```

### The `cellframe-node-cli` tool

```bash
cellframe-node-cli version
cellframe-node-cli help
cellframe-node-cli help wallet
cellframe-node-cli wallet info -w my_wallet -net Backbone
cellframe-node-cli net -net Backbone get status
```

The tool talks to the unix socket by default and shares the command set with
the RPC endpoints: every CLI command is available as a JSON-RPC `method`, its
positional arguments passed in `params`.

### Standalone plain-HTTP RPC (`[rpc-server]`)

A separate lightweight JSON-RPC service on plain HTTP — no encryption, no
sessions, no body signatures:

```ini
[rpc-server]
enable=true
listen-address=[0.0.0.0:12400]
#allowed_cmd_control=true
#allowed_cmd=[version,net,node,block,token,global_db]
#max_request_size=1048576
```

Requests are JSON-RPC 2.0 over POST (or PUT) on `/` and `/rpc`:

```bash
curl -s -H 'Content-Type: application/json' \
  -d '{"method":"version","params":[],"id":1}' http://127.0.0.1:12400/
```

`allowed_cmd_control` separates public and private commands:

- `true` (default) — remote callers may run only the commands listed in
  `allowed_cmd` (everything else gets a 403 rendered as a JSON error); direct
  loopback callers may run the whole method set. A reverse proxy on the same
  host also connects from loopback, but its requests carry the client address
  in `X-Forwarded-For` / `X-Real-IP`, so those are classified as remote and
  restricted by `allowed_cmd`; only direct loopback requests without those
  headers stay local. Administrative `chain cache drop`/`rebuild` verbs are
  additionally local-only by default for remote callers even when `chain` is
  in `allowed_cmd` — require an explicit `[chain_cache] allow_management=true`;
- `false` — the whole command set is open to every caller (use only behind
  your own gateway).

`GET /` returns the JSON list of all registered commands with a `public` flag
(whether the command would run for a non-loopback caller under the current
configuration). `GET /health` returns 200, or 503 with `Retry-After` while the
node is still loading networks.

Body size is capped by `max_request_size` (1 MB for `[rpc-server]`, 16 MB for
the `[server]` HTTP listener; larger requests get 413). Concurrent requests
share the `[cli-server]` `max_inflight` / `max_inflight_heavy` counters and the
per-source rate budget with the CLI port and `/exec_cmd`: hitting one entry
point cannot bypass the limits of another. Requests over the limits get
503/429 with `Retry-After` instead of queueing. HTTP keep-alive is enabled.

### Signed `/exec_cmd` (`[server]`)

```ini
[server]
enabled=true
listen-address=[0.0.0.0:8079]
#exec_cmd=[<authorized public-key hash>]
#max_request_size=16777216
```

Requests to `/exec_cmd` must carry a signature of the body; the list of
trusted public-key hashes is set by `exec_cmd`.

### Built-in RPC documentation

The CLI/RPC HTTP listener serves an interactive HTML reference generated from
the docs in `http-index-path` (installed at
`/opt/cellframe-node/share/docs/rpc`):

- `GET /` (or `/index.html`) — the method index grouped per module;
- `/<module>.html` — per-module docs with a *Try-it-out* form;
- `help` on the CLI returns the same information as text.

If `http-index-path` is missing, a minimal stub page (application name,
version, build hash) is served instead of an error.

## Ledger and startup behaviour

### Fast, reproducible restarts

Since 5.8 a restart does not re-read the whole chain:

- **Ledger snapshot cache** (`[ledger] snapshot_cache`, on by default with
  `cache_enabled`) — the ledger state (transactions with spent outputs and
  every balance) is written periodically to a flat file anchored to a chain
  position and restored before the scan. It never goes through GlobalDB, so a
  full replay cannot overflow the node's database limit. `snapshot_full_apply`
  makes the restored state authoritative for the service side (polls, votes,
  events, rewards, notifications) instead of replaying them.
- **Chain-state index** — a persistent sidecar with the block index (and a
  matching DAG event index) lets the loader resume at the chain tail instead
  of walking the cell file; block bodies stay on disk until needed.

If the snapshot or the index is refused (a fork switch, a truncated file),
the node falls back to a regular verified scan of the chain.

### The union ledger (5.7 compatibility)

The 5.7 fleet processed some transactions live that a strict replay of the
same chain rejects. Three configuration lists close the gap, so an upgraded
node reproduces the balances the network actually holds:

- `[ledger] accept_double_spend_list` — historical double spends: listed
  transactions are applied as the 5.7 ledger has them (credit without a
  second deduction);
- `[ledger] replay_retry_list` — transactions rejected only because their
  parent appeared later in the chain file: applied again after the walk, in
  dependency rounds;
- `[ledger] hard_accept_list` — per-chain force-accept of datums the network
  credited while local sum rules rejected them.

`[ledger] hard_reject_list` stays in force over these lists. Block-level
hard-accept entries used by the block verifier live in a separate section,
`[blocks] hard_accept_list` (for Backbone see
`etc/network/Backbone/main.cfg.d/blocks_hal.cfg`); the DAG chain has its own
`[dag-poa] hard_accept_list` in `chain-0.cfg.d/dag_poa_hal.cfg`. Every replay
rejection is classified: either this ledger lost something (the snapshot
anchor is paused and the case reported) or the whole network shares the
verdict (reported, the node continues). A deferred retry reports itself as
`Replay retry [chain]: N of M applied…` in the log.

`[ledger] blocklist_zero_era_blocks` defaults to `true` since 5.8-46: blocklist
entries without an activation time block as they did in 5.7. Setting it to
`false` ignores such entries and is only for explicit debugging.

### Consensus versioning and corrected checks

There is no separate legacy-mode configuration. Consensus rules are versioned
by the `CONSENSUS_VERSION` decree only: **consensus version 2** is the first
version with the corrected checks, and it binds from the activation block (or
timestamp boundary) carried by the decree. Chains with no version decree
(`0`/`1`, the pre-decree era) keep the 5.7-compatible acceptance rules.

Every version-gated check is listed once in the shared rule table
[`cellframe-sdk/modules/common/include/dap_chain_protocol.h`](cellframe-sdk/modules/common/include/dap_chain_protocol.h)
with the consensus version that introduces it; call sites ask for the semantic
rule (`dap_chain_esbocs_rule_in_force_at()` or
`dap_chain_net_protocol_rule_in_force_at()`) instead of comparing version
literals. Adding a new protocol change later means adding one rule entry with
its introduction version — no new constants or mode switches.

Before consensus version 2:

- the reward timestamp cap is not applied;
- an accepted `START_SYNC` from a delegated but inactive validator is
  allowed, and that validator is lifted automatically: the replicated penalty
  GlobalDB record is removed and its stake entry is reactivated without a LIFT
  directive vote. Inactive keys still do not take part in block production.

From consensus version 2 at its activation height (the corrected checks):

- blocks must carry committee metadata and their signers must hold an active
  delegated stake;
- `START_SYNC` from a non-active stake is rejected, automatic penalty lift is
  disabled, and LIFT/KICK use the directive vote with the 72-hour
  `ESBOCS_PENALTY_TTL`;
- the reward timestamp cap, strict in/out ticker-count sum check, voting
  answer-index check and per-chain HAL/HRL scope are enforced.

Check the applied transition and the version in force at the current chain
position:

```bash
sudo -u cellframe cellframe-node-cli esbocs consensus_version show -net Backbone
sudo -u cellframe cellframe-node-cli esbocs consensus_version -value 2 \
    -activate_in 7d -net Backbone -cert <cert>   # or -activate_block <height>
```

The activation height is mandatory for the CLI-issued decree so every node
switches at the same block; the `esbocs consensus_version show` output includes
`Consensus version in force` (evaluated at the current tip).
`min_validators_count`, the in/out sum check and the voting index rule apply
from the era that introduced them.

**Decree approval and rollout threshold.** There is no validator vote and no
code-enforced "percentage of upgraded nodes" check for `CONSENSUS_VERSION`.
A decree datum is approved by the network owners' certificates (the zerochain
DAG-PoA root set): **3 of 5 root certificates on Backbone** and **2 of 3 on
KelVPN** (`auth_certs_number_verify` in `chain-0.cfg`), and the zerochain
event wrapping it needs the same quorum. The anchor that applies the decree to
the main chain is accepted with one authorized owner signature and must be
anchored before the activation height. The ESBOCS CLI signs the decree with
one certificate, so additional root-certificate signatures are added with
`decree sign`.

Because old nodes do not know the new version boundary, issue the decree only
after a supermajority of block-producing validators run 5.8-47+ and are synced
— operationally **more than two thirds (aim for >= 70%) of active validators
by stake/weight**, not merely a majority of nodes. Use a comfortable lead time
(`-activate_in 7d` or an explicit future `-activate_block`) so every upgraded
validator has the activation height before it is reached; otherwise legacy
nodes may keep producing blocks by the old rules and split the network.

### ESBOCS committee metadata requirement

```ini
[esbocs]
#require_signs_meta_since=0
```

Blocks created after the given unix time must carry committee metadata
(`SYNC_ATTEMPT` and friends) or they are rejected. `0` (default) disables the
check — enable it only after every submitter of the network runs a build that
always stamps the metadata.

### Consensus, stake and autocollect checks

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"

$CLI esbocs status -net Backbone                 # banlist/sync/round (safe on 5.8-45+)
$CLI block autocollect status -net Backbone -chain main
$CLI srv_stake list keys -net Backbone -full     # delegated keys and active flags
$CLI global_db get_keys -group esbocs.scorpion.penalty
grep -a "certificate for net Backbone to sign ESBOCS blocks" \
  /opt/cellframe-node/var/log/cellframe-node.log | tail -n 3
```

`block autocollect status` reports `active` only when both the validator
signing certificate (`[esbocs] blocks-sign-cert`) and a payout address
(`[esbocs] fee_addr`) are configured; since 5.8-47 an inactive status names the
missing piece. `esbocs status` on builds older than 5.8-45 could crash a
validator with a non-empty penalty list — upgrade before running it.
`esbocs.scorpion.penalty` is the Backbone penalty group (`esbocs.kelvpn.penalty`
for KelVPN); its keys are validator signing addresses and values are empty.

### Maintenance commands

```bash
# Chain state cache (block-index sidecar + in-memory datum index): inspect,
# verify, save, drop or rebuild. All chain-cache commands, including the
# administrative drop/rebuild verbs, are enabled by default for the local CLI
# like every other CLI command. Remote callers (HTTP/RPC, including requests
# through a reverse proxy) need both the `chain` method exposed by allowed_cmd
# and an explicit [chain_cache] allow_management=true; false disables those
# verbs everywhere.
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"
$CLI chain cache show   -net Backbone [-chain main]
$CLI chain cache verify -net Backbone [-chain main]
$CLI chain cache drop state  -net Backbone -chain main  # remove .dchaincell.state sidecar (restart to rescan)
$CLI chain cache drop datums -net Backbone -chain main  # clear in-memory datum index
$CLI chain cache rebuild -yes -net Backbone -chain main # re-index datums from the live block cache

# Ledger cache / ledger snapshot / net_params + esbocs_state sections:
# clears the GlobalDB ledger groups and ledger-snapshot.bin. -reload restarts
# the network immediately; without it the reset applies on the next start.
# A full rescan from the cell files rebuilds ledger, consensus state and rewards.
$CLI ledger cache reset -net Backbone [-reload]

# Reward/fee candidate tables (net.reward, net.fee): clears and rebuilds them
# from canonical blocks; poisoned or malformed rows are removed. Also repairs
# the payout path after a bad local state. Requires the validator certificate
# and a payout address on the selected network.
$CLI block autocollect renew -net Backbone -chain main \
    -cert <validator-cert> -addr <payout-address>

# Stuck/invalid mempool transactions (e.g. an old collect claim):
$CLI mempool list -net Backbone -chain main
$CLI mempool delete -net Backbone -chain main -datum <datum-hash>

# Full reset of all rebuildable chain/ledger state caches (use when rewards
# still cannot be collected after the commands above):
$CLI chain cache drop datums -net Backbone -chain main
$CLI chain cache drop state  -net Backbone -chain main
$CLI ledger cache reset -net Backbone
sudo systemctl restart cellframe-node   # full scan rebuilds ledger, sidecar, reward tables source and snapshot

# Fork compaction: on the next start the cell file is rewritten keeping the
# main branch and the union-list atoms; the original stays as
# 0.dchaincell.precompact and the index/snapshot are rebuilt from the
# compacted file
$CLI block compact -net Backbone -chain main
sudo systemctl restart cellframe-node
```

After compaction the node drops its chain state and ledger snapshot and
rebuilds them, so the first start after the rewrite is a full scan.

## Hardware, swap and disk sizing

The node holds the chain index, ledger state, GlobalDB and in-memory caches;
snapshot restoration builds large section buffers before writing a snapshot
file. Practical guidance:

- **CPU/RAM:** 4+ vCPU and 8 GB RAM recommended for a full/master validator;
  4 GB may work for a small/light node with swap. Snapshot save/restore is the
  main memory peak.
- **Swap:** 8–16 GB swap on 4–8 GB hosts; do not rely on RAM alone during a
  Backbone restore. Check `free -h`, `swapon --show` and `dmesg -T | grep -i oom`.
- **Disk:** 100–120 GB+ SSD for a Backbone full node. Backbone chain files,
  `0.dchaincell.precompact` after compaction, ledger snapshots (~1–2 GB each)
  and GlobalDB (up to its configured limit) add up; keep free space for a
  second copy during compaction/reset.
- **`/tmp`:** often tmpfs; remove large snapshot copies/archives from `/tmp`
  after restore so they do not consume RAM.
- Keep a few recent backups, not dozens of old snapshots/`.precompact` files;
  remove old ones only after confirming the node matches peers.

## Caches and limiters

All knobs live in `etc/cellframe-node.cfg` or its `cfg.d/` drop-ins. The
defaults below are the code defaults: a commented-out knob behaves exactly
as listed.

| Cache | Knob | Default | Effect |
|---|---|---|---|
| Ledger | `[ledger] cache_enabled` | `true` | Restarts read state (txs, tokens, emissions, balances) from the cache instead of reprocessing every chain; the snapshot file is the fast path. Reset: `ledger cache reset -net <net> [-reload]` |
| DEX book + history | `[srv_dex] cache_enabled` | `true` | Orders and events in RAM; history/orders/orderbook reads don't touch GlobalDB |
| DEX serialized replies | `[srv_dex] history_cache_max_entries` / `history_cache_max_mbytes` / `history_cache_ttl_sec` | 256 / 64 MB / 10 s | Repeated queries return a ready reply (invalidated by book/event version + TTL) |
| Address index | `[wallets] wallets_cache` | `local` | `disable` — no index (slow scans); `local` — local wallets only; `all` — every network address (needed for `wallet outputs` on arbitrary addresses) |
| Cold-start 503 | `[wallets] wallets_cache_cold_reply_unavailable` | `true` | With `wallets_cache=all` and a cold index, answer 503 + Retry-After instead of a slow ledger scan |
| Block dump | (built-in) | 32 replies / 64 MB / 300 s | LRU of serialized replies; dropped on purge/fork |

| Limiter | Section | Default | Effect |
|---|---|---|---|
| `max_inflight` | `[cli-server]` | 2 × CPU (4…32) | Cap on concurrent requests; excess gets HTTP 503 + `Retry-After: 1`. Shared by the CLI port, `/exec_cmd` and the plain RPC service |
| `max_inflight_heavy` | `[cli-server]` | CPU / 4 (1…4) | Separate slot for heavy commands (chain/ledger/address-history walks): `wallet outputs`, `tx_history`, `block/dag list`, `srv_dex history/orders/orderbook` |
| `rate_limit` | `[cli-server]` | `false` | Per-`/16` token bucket for non-loopback callers (also applies to the RPC service); excess gets HTTP 429 |
| `rate_limit_rps` / `rate_limit_burst` | `[cli-server]` | 20 / 40 | Bucket parameters |
| `max_request_size` | `[server]` / `[rpc-server]` | 16 MB / 1 MB | Request body cap per section; excess gets HTTP 413 |

## Running a node

### Get the node address and publish it

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli net -net KelVPN get status
```

The output shows the state, the active links and the node address, e.g.
`374C::CEB5::6740::D93B`.

Asking the network to publish this node (the normal path) sends a request to
authorized root nodes from GlobalDB; if none are known/reachable, 5.8-47 also
falls back to the configured `permanent_nodes_hosts` / `seed_nodes_hosts` /
`bootstrap_hosts`:

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli node add -net KelVPN
```

A direct write into the local nodelist is available on nodes that already hold
the ROOT role in the network's nodes cluster; other nodes get `You have no
access rights`:

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli node add -net KelVPN \
    -addr 374C::CEB5::6740::D93B -host 5.89.17.176:8079 -cell 0x0000000000000001
```

`-ipv4 <address>` and `-ipv6 <address>` are accepted as aliases of `-host`
when the port comes from `-port` or the default node port. The cell ID
`0x0000000000000001` is the default until cell autoselection is complete.
Publishing/removing a node in the network list is an administrative action
performed by network root/certificate holders; the node itself cannot grant
itself ROOT access. `node list` output comes from the local nodes GlobalDB
group; an empty list or `No server` usually means the local node has no
authorized root records and no configured bootstrap host answered — check
`node list -full`, DNS/TCP access to the seed hosts and the log.

### Publishing a VPN service (master nodes)

A master node can sell VPN service. First look at the market:

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli net_srv -net KelVPN \
    order find -srv_uid 0x0000000000000001 -direction sell
```

Create your own order (adjust the price to the current market):

```bash
sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli net_srv -net KelVPN \
    order create -direction sell -srv_uid 1 \
    -price_unit SEC -price_token KEL -price 100 -units 3600 \
    -node_addr 374C::CEB5::6740::D93B -cert my_cert \
    -region Russia -continent Europe
```

Arguments:

- `-direction` — `buy` or `sell`; VPN publishing needs `sell`;
- `-srv_uid` — service ID; `1` is VPN;
- `-price_unit` — `SEC` for seconds;
- `-price_token` — token ticker;
- `-units` — amount of service units per portion (3600 seconds here);
- `-price` — price per portion; `0` shares the service for free;
- `-node_addr` — the node address;
- `-cert` — the master-node certificate;
- `-region`, `-continent` — location of the node.

After the network synchronizes, restart the node and pass the order hash to the
network administrator so the node appears in the server lists of clients.

More: `cellframe-node-cli help net_srv`.

## SubZero testnet

### Create a wallet and request test coins

```bash
cellframe-node-cli wallet new -w subzero_wallet
cellframe-node-cli wallet info -w subzero_wallet -net subzero
```

Send the printed address to the project chat (t.me/cellframe_dev_en) and
request tCELL. After the admin confirms, sync the chains:

```bash
cellframe-node-cli net sync all -net subzero
cellframe-node-cli wallet info -w subzero_wallet -net subzero
```

### Transfer tokens

```bash
cellframe-node-cli tx_create -net subzero -chain support \
    -from_wallet subzero_wallet -to_addr <recipient address> -value 32100000
cellframe-node-cli net sync all -net subzero
```

- `-to_addr` — the recipient's wallet address;
- `-value` — the amount in the token's smallest units.

Do not submit a second balance-changing request until the current one is
confirmed.

## Node notes

- Token declaration operations (`token_decl`) are approved manually.
- Token emission operations (`token_emit`) are processed automatically for
  token owners only.
- Transactions (`tx_create`) are processed automatically as usual.

## Security notes

- Run privileged CLI commands as the node user (`sudo -u cellframe`, or
  `docker exec -u cellframe`), not as root; root is an untrusted unix-socket
  peer and is restricted by `allowed_cmd`.
- Do not expose RPC ports unless you need to. Prefer the unix socket or
  loopback, or put a reverse proxy in front.
- If you enable a TCP listener, review: the `allowed_cmd` list for remote
  callers, the bind interface and firewall, the `max_inflight*` and rate
  limits — and remember that with **no** `allowed_cmd` configured the CLI
  interface is open, while the standalone RPC service defaults to restricted
  for non-loopback callers.
- A reverse proxy on the same host connects from loopback, but the forwarded
  client headers (`X-Forwarded-For` / `X-Real-IP`) let the node classify those
  requests as remote for `allowed_cmd` and administrative gates. Keep the
  proxy setting those headers and never expose the backend port directly.
- Administrative `chain cache drop`/`rebuild` verbs are local-only by default;
  remote/RPC callers additionally require an explicit
  `[chain_cache] allow_management=true`.
- The CLI unix socket uses the historical 777 permissions so that root-run
  monitoring tools can connect; adjust `[cli-server]`
  `listen_unix_socket_permissions` if your policy differs. Remember that any
  local user who can connect is still treated as untrusted by UID and limited
  by `allowed_cmd`; adding administrative commands to `allowed_cmd` exposes
  them to those users too.
- Keep debug output off in production (`[general] debug_mode=false`): verbose
  logging multiplies replay time and disk usage.
- Back up `etc/`, `var/lib/wallet` and `var/lib/ca` before upgrades. Never
  share seed phrases, wallet files, certificates or tokens in logs/tickets.
- Monitor GlobalDB free space and `mdbx.dat`; set
  `[global_db] mdbx_upper_limit_of_db_size` with headroom for your workload.

## Diagnostics

- Logs: `/opt/cellframe-node/var/log/cellframe-node.log`; the service logs to
  the journal as well.
- `GET /health` on the CLI port and on the RPC port: 200 when every network is
  online (and, with `wallets_cache=all`, the address index is warm);
  503 with the reason and `Retry-After` otherwise.
- A replay that found the union lists is visible as `Replay retry [chain]: N of
  M applied, K left rejected`; a rejection classified as local loss pauses
  the snapshot anchor and is reported with its block number.
- Consensus/banlist: `sudo -u cellframe cellframe-node-cli esbocs status -net Backbone`
  (5.8-45+; older builds could crash on a non-empty banlist). Penalty records
  live in GlobalDB group `esbocs.scorpion.penalty`.
- `block autocollect status` names a missing `blocks-sign-cert` or `fee_addr`
  on 5.8-47+.
- `MDBX_MAP_FULL` / `GlobalDB write dropped (storage full)`: see
  [GlobalDB capacity](#globaldb-capacity-and-mdbx_map_full) and the recovery
  runbook; restart after raising the limit.

## Operational runbooks

- [`docs/CACHE_RESET_AND_RESYNC.md`](docs/CACHE_RESET_AND_RESYNC.md) — ledger
  cache resets, chain-state cache resets, full resync and canonical snapshot
  transplant.
- [`docs/NODE_RECOVERY_RUNBOOK.md`](docs/NODE_RECOVERY_RUNBOOK.md) — health
  checks, network/link recovery, signing/consensus/penalty checks, master-node
  commands, GlobalDB capacity, hardware sizing, upgrade/rollback.

## Removal

```bash
sudo apt-get remove cellframe-node
```

Configuration and data directories under `/opt/cellframe-node` may remain;
remove them only after a backup and after stopping the service.

## License

See [LICENSE](LICENSE).
