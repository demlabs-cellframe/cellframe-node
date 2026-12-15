# cellframe-node

Cellframe Node is the full node software of the Cellframe networks. It
synchronizes networks and chains, maintains the global database and wallets,
validates transactions and takes part in consensus, and exposes both a local
command-line interface and remote JSON-RPC endpoints.

The up-to-date installation, configuration and command reference lives in the
[Cellframe Node Wiki](https://wiki.cellframe.net/en/soft). This file covers
building the node from this repository, its layouts, its command interfaces
and the operational behaviour that matters when running a node.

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

CPack writes the package next to the build tree:

```text
cellframe-node-<version>-rwd-<arch>.deb     # e.g. cellframe-node-5.8-28-rwd-amd64.deb
```

Install it with `dpkg` (see [Installing](#installing)).

### Building with Docker

The repository ships Dockerfiles that build the node without touching the
host system. Sources are mounted at `/src`, all output goes to `/out`.

Trixie (Debian 13) builder — native packages for Debian 13:

```bash
docker build -t cellframe-node-builder:trixie -f Dockerfile.build .
docker run --rm -v "$PWD:/src" -v "$PWD/build-docker:/out" cellframe-node-builder:trixie
docker run --rm -v "$PWD:/src" -v "$PWD/build-docker:/out" \
    --entrypoint sh cellframe-node-builder:trixie -c 'cd /out/build && cpack -G DEB'
```

Bullseye (Debian 11) builder — its binaries run on bullseye, bookworm **and**
trixie alike (the most portable flavour):

```bash
docker build -t cellframe-node-builder:bullseye -f Dockerfile.build-bullseye .
docker run --rm -v "$PWD:/src" -v "$PWD/build-docker-bullseye:/out" cellframe-node-builder:bullseye
```

arm64: the same recipes work on an aarch64 host; on an x86_64 host register
qemu first (`docker run --rm --privileged multiarch/qemu-user-static --reset
-p yes`) and build with `--platform linux/arm64` against the arm64 images
(`Dockerfile.build` / `Dockerfile.build-bullseye-arm64`). Note that GCC under
emulation is noticeably slower and occasionally flaky.

The static CPython archive that is bundled into the package is fetched from
`pub.cellframe.net` with a GitHub mirror as fallback. To pin another source
(a local mirror or a file), pass `CPYTHON_ARCHIVE_URL` to the build:

```bash
docker run --rm -e CPYTHON_ARCHIVE_URL=https://…/cpython-3.10.19-…-install_only.tar.gz \
    -v "$PWD:/src" -v "$PWD/build-docker:/out" cellframe-node-builder:trixie
```

Test and debug runs are documented at the top of `Dockerfile.build`
(`BUILD_TESTS=1`, `RUN_NODE=1`).

## Installing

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
sudo dpkg -i ./cellframe-node-<version>-rwd-<arch>.deb
sudo apt --fix-broken install   # if dependencies are missing
```

The package creates its own user, a systemd unit and the service directories
under `/opt/cellframe-node`.

### Package questions

During installation debconf asks a few questions; everything can be changed
later in the configuration files:

- **Auto online** — bring the node online right after start and keep it there.
- **Debug mode** — verbose log output. Recommended `false` in production.
- **Debug stream headers** — dump stream headers, for protocol debugging only.
- **Accept connections** — whether the node listens for network connections.
- **Server address / port** — listen address (`0.0.0.0` for all interfaces) and
  port (8079 by default).
- **Networks** — enable Backbone (mainnet), KelVPN, Subzero (testnets), etc.
- **Node type (role)** — `full` for regular nodes; `master`, `root`, `relay`
  for service roles.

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
| `[global_db]` | GlobalDB settings (`mempool_ttl`, size limit, …) |

Network parameters (validators, certificates, consensus switches) live in
`etc/network/<Net>/main.cfg` and its `main.cfg.d/` drop-ins.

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
`X-Forwarded-For` / `X-Real-IP` client address is classified as remote. For all
other callers:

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

`[ledger] hard_reject_list` stays in force over these lists. Every replay
rejection is classified: either this ledger lost something (the snapshot
anchor is paused and the case reported) or the whole network shares the
verdict (reported, the node continues). A deferred retry reports itself as
`Replay retry [chain]: N of M applied…` in the log.

### Consensus era switch

`[esbocs] legacy_5_7_mode` (per network, in `main.cfg`) keeps the 5.7
acceptance rules while the network is mixed — including the rule that lets a
kicked validator announce it is synced again and be lifted instead of sitting
out the full 72-hour penalty. The strict rules return by decree at a chosen
block height:

```bash
cellframe-node-cli esbocs consensus_version -value 2 -activate_in 7d \
    -net Backbone -cert <cert>          # or -activate_block <height>
cellframe-node-cli esbocs consensus_version show -net Backbone
```

`[ledger] blocklist_zero_era_blocks` restores the 5.7 reading of blocklist
entries that have no activation time. `min_validators_count`, the in/out sum
check and the voting index rule apply from the era that introduced them.

### ESBOCS committee metadata requirement

```ini
[esbocs]
#require_signs_meta_since=0
```

Blocks created after the given unix time must carry committee metadata
(`SYNC_ATTEMPT` and friends) or they are rejected. `0` (default) disables the
check — enable it only after every submitter of the network runs a build that
always stamps the metadata.

### Maintenance commands

```bash
# Chain state cache (block-index sidecar + in-memory datum index): inspect,
# verify, save, drop or rebuild. All chain-cache commands, including the
# administrative drop/rebuild verbs, are enabled by default for the local CLI
# like every other CLI command. Remote callers (HTTP/RPC, including requests
# through a reverse proxy) need both the `chain` method exposed by allowed_cmd
# and an explicit [chain_cache] allow_management=true; false disables those
# verbs everywhere.
cellframe-node-cli chain cache show   -net Backbone [-chain main]
cellframe-node-cli chain cache verify -net Backbone [-chain main]
cellframe-node-cli chain cache drop state  -net Backbone -chain main  # remove .dchaincell.state sidecar (restart to rescan)
cellframe-node-cli chain cache drop datums -net Backbone -chain main  # clear in-memory datum index
cellframe-node-cli chain cache rebuild -yes -net Backbone -chain main # re-index datums from the live block cache

# Ledger cache / ledger snapshot / net_params + esbocs_state sections:
# clears the GlobalDB ledger groups and ledger-snapshot.bin. -reload restarts
# the network immediately; without it the reset applies on the next start.
# A full rescan from the cell files rebuilds ledger, consensus state and rewards.
cellframe-node-cli ledger cache reset -net Backbone [-reload]

# Reward/fee candidate tables (net.reward, net.fee): clears and rebuilds them
# from canonical blocks; poisoned or malformed rows are removed. Also repairs
# the payout path after a bad local state. Requires the validator certificate
# and a payout address on the selected network.
cellframe-node-cli block autocollect renew -net Backbone -chain main \
    -cert <validator-cert> -addr <payout-address>

# Stuck/invalid mempool transactions (e.g. an old collect claim):
cellframe-node-cli mempool list -net Backbone -chain main
cellframe-node-cli mempool delete -net Backbone -chain main -datum <datum-hash>

# Full reset of all rebuildable chain/ledger state caches (use when rewards
# still cannot be collected after the commands above):
cellframe-node-cli chain cache drop datums -net Backbone -chain main
cellframe-node-cli chain cache drop state  -net Backbone -chain main
cellframe-node-cli ledger cache reset -net Backbone
systemctl restart cellframe-node   # full scan rebuilds ledger, sidecar, reward tables source and snapshot

# Fork compaction: on the next start the cell file is rewritten keeping the
# main branch and the union-list atoms; the original stays as
# 0.dchaincell.precompact and the index/snapshot are rebuilt from the
# compacted file
cellframe-node-cli block compact -net Backbone -chain main
sudo systemctl restart cellframe-node
```

After compaction the node drops its chain state and ledger snapshot and
rebuilds them, so the first start after the rewrite is a full scan.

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
sudo /opt/cellframe-node/bin/cellframe-node-cli net -net KelVPN get status
```

The output shows the state, the active links and the node address, e.g.
`374C::CEB5::6740::D93B`. Publish it in the network nodelist:

```bash
sudo /opt/cellframe-node/bin/cellframe-node-cli node add -net KelVPN \
    -addr 374C::CEB5::6740::D93B -cell 0x0000000000000001 -ipv4 5.89.17.176
```

`-ipv6` works the same way. The cell ID `0x0000000000000001` is the default
until cell autoselection is complete.

### Publishing a VPN service (master nodes)

A master node can sell VPN service. First look at the market:

```bash
sudo /opt/cellframe-node/bin/cellframe-node-cli net_srv -net KelVPN \
    order find -srv_uid 0x0000000000000001 -direction sell
```

Create your own order (adjust the price to the current market):

```bash
sudo /opt/cellframe-node/bin/cellframe-node-cli net_srv -net KelVPN \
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
  `listen_unix_socket_permissions` if your policy differs.
- Keep debug output off in production (`[general] debug_mode=false`): verbose
  logging multiplies replay time and disk usage.

## Diagnostics

- Logs: `/opt/cellframe-node/var/log/cellframe-node.log`; the service logs to
  the journal as well.
- `GET /health` on the CLI port and on the RPC port: 200 when every network is
  online (and, with `wallets_cache=all`, the address index is warm);
  503 with the reason and `Retry-After` otherwise.
- A replay that found the union lists is visible as `Replay retry [chain]: N of
  M applied, K left rejected`; a rejection classified as local loss pauses
  the snapshot anchor and is reported with its block number.

## Removal

```bash
sudo apt-get remove cellframe-node
```

Configuration and data directories under `/opt/cellframe-node` may remain;
remove them only after a backup and after stopping the service.

## License

See [LICENSE](LICENSE).
