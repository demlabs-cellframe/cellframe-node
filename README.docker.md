# Cellframe Node in Docker

The repository provides two images:

- **builder** — a parameterized build/test/debug image (`Dockerfile.build`);
  sources are mounted at runtime, nothing is baked into the image;
- **runtime/deploy** (`Dockerfile`) — a source-less production image with the
  prebuilt binaries, runtime templates and `docker/entrypoint.sh`.

The official runtime image is published as
[`demlabs-cellframe/cellframe-node`](https://hub.docker.com/r/demlabs-cellframe/cellframe-node).
Docker is the recommended deployment method for end users; see also the
quick-start and configuration sections in the root [`README.md`](README.md).

## 1. Published image (recommended)

```bash
docker pull demlabs-cellframe/cellframe-node:latest

docker volume create cellframe-var cellframe-etc
docker run -d --name cellframe-node --restart unless-stopped \
    -p 127.0.0.1:12345:12345 \
    -e CELLFRAME_NETWORKS=Backbone \
    -e CELLFRAME_NODE_ROLE=full \
    -v cellframe-var:/opt/cellframe-node/var \
    -v cellframe-etc:/opt/cellframe-node/etc \
    demlabs-cellframe/cellframe-node:latest
```

Or with `docker compose`:

```bash
docker compose pull
docker compose up -d
docker compose logs -f cellframe-node
```

Pin a version with `CELLFRAME_IMAGE`:

```bash
CELLFRAME_IMAGE=demlabs-cellframe/cellframe-node:5.8-47 docker compose up -d
```

The release workflow [`.github/workflows/docker-image.yml`](.github/workflows/docker-image.yml)
builds the artifacts with `Dockerfile.build`, builds `Dockerfile`, and pushes
`latest`, the `version.mk` tag (for example `5.8-47`) and the git tag to Docker
Hub. Repository secrets `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` must be set
in GitHub Actions; the Docker Hub namespace/org must allow that user to push
`demlabs-cellframe/cellframe-node`.

## 2. Builder image (build, tests, debug)

`Dockerfile.build` is one parameterized file for all supported Debian userlands
and CPU architectures. Sources are read from the `/src` mount; all output goes
to `/out`.

### Debian 13 (trixie, default)

```bash
docker build -t cellframe-node-builder:trixie -f Dockerfile.build .

# Build binaries + deploy payload into ./docker-artifacts/{build,bin,python-lib}
mkdir -p docker-artifacts
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    -e BUILDER_UID=$(id -u) -e BUILDER_GID=$(id -g) cellframe-node-builder:trixie
```

### Debian 11 (bullseye, glibc 2.31 — portable packages)

```bash
docker build --build-arg BASE_IMAGE=debian:bullseye \
    -t cellframe-node-builder:bullseye -f Dockerfile.build .
mkdir -p docker-artifacts-bullseye
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts-bullseye:/out" \
    -e BUILDER_UID=$(id -u) -e BUILDER_GID=$(id -g) cellframe-node-builder:bullseye
```

`Dockerfile` copies the runtime payload from `docker-artifacts/`, so use that
output directory when you intend to build the runtime image locally (or move
the bullseye artifacts into `docker-artifacts/` first).

Bullseye's apt sources are rewritten to `archive.debian.org` inside the image,
and CMake 3.29.6 is installed automatically (bullseye's CMake 3.18 is too old
for libmdbx). Binaries built there run on bullseye, bookworm and trixie alike.

### arm64

The same Dockerfile works for arm64. On an aarch64 host just build normally; on
an x86_64 host register qemu/binfmt first (`docker run --rm --privileged
multiarch/qemu-user-static --reset -p yes`) and pass `--platform`:

```bash
docker build --platform linux/arm64 --build-arg BASE_IMAGE=debian:bullseye \
    -t cellframe-node-builder:bullseye-arm64 -f Dockerfile.build .
```

GCC under emulation is slower and occasionally flaky; prefer a native arm64
host for production builds. `CMAKE_VERSION`, `CMAKE_ARCHIVE_URL` and
`INSTALL_GDB=0` are available as build args.

### Tests, debug node and `.deb`

```bash
# Build + run the SDK test suite (ctest)
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    -e BUILD_TESTS=1 cellframe-node-builder:trixie

# Run a debug node; config is created under ./docker-artifacts/node-base
docker run --rm -it -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    -e RUN_NODE=1 -p 127.0.0.1:12345:12345 cellframe-node-builder:trixie

# Build a Debian package from the builder's build tree
docker run --rm -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" \
    --entrypoint sh cellframe-node-builder:trixie -c 'cd /out/build && cpack -G DEB'
```

The static CPython archive bundled into the package is fetched from
`pub.cellframe.net` with a GitHub mirror as fallback. Pin another source with
`CPYTHON_ARCHIVE_URL`:

```bash
docker run --rm -e CPYTHON_ARCHIVE_URL=https://…/cpython-3.10.19-…-install_only.tar.gz \
    -v "$PWD:/src" -v "$PWD/docker-artifacts:/out" cellframe-node-builder:trixie
```

Sources are never copied into the builder image; rebuilding after a change is
just another `docker run` with the toolchain layer cached. The source tree is
not written to.

## 3. Runtime image from local build (without Docker Hub)

After the builder produced `docker-artifacts/{bin,python-lib}`:

```bash
docker build -t cellframe-node:local .

docker run -d --name cellframe-node --restart unless-stopped \
    -v cellframe-var:/opt/cellframe-node/var \
    -v cellframe-etc:/opt/cellframe-node/etc \
    -p 127.0.0.1:12345:12345 \
    cellframe-node:local
```

or use compose with the local image:

```bash
CELLFRAME_IMAGE=cellframe-node:local CELLFRAME_PULL_POLICY=never \
    docker compose up -d
```

The runtime image contains no sources and no shell build tools, only the
binaries from `docker-artifacts/`, runtime templates from `dist/`, and the
entrypoint. The image runs as the unprivileged `cellframe` user.

## 4. Configuration and state

On first start the entrypoint:

1. populates `/opt/cellframe-node/share/{ca,docs,configs}` from the pristine
   template copy baked into the image;
2. generates `/opt/cellframe-node/etc/cellframe-node.cfg` from the template and
   enables the networks listed in `CELLFRAME_NETWORKS`;
3. installs chain templates from `dist/etc/network/<Net>/` and enables
   `node-role` from `CELLFRAME_NODE_ROLE`;
4. applies `etc/patches.d/*.cfg` into `etc/cellframe-node.cfg.d/` at every
   start.

An existing configuration is never overwritten. To manage configuration fully
by hand, mount your own `etc/` directory or an `etc` volume.

| Variable | Default | Effect |
|---|---|---|
| `CELLFRAME_NETWORKS` | `Backbone` | Built-in networks to enable on first start, comma-separated (`Backbone,KelVPN`) |
| `CELLFRAME_NODE_ROLE` | `full` | Node role: `light`, `full`, `archive`, `master`, `root` |
| `CELLFRAME_DEBUG_MODE` | `false` | Sets `[general] debug_mode` in the generated config |
| `CELLFRAME_RPC_BIND` | `0.0.0.0` | Internal bind address for `[cli-server]` `listen-address`; publish only `127.0.0.1:12345` on the host |

Configuration overlays without editing the base file:

- `etc/cellframe-node.cfg.d/*.cfg` — native drop-ins read on every start
  (alphasort order, later keys override earlier ones);
- `etc/patches.d/*.cfg` — copied into `cfg.d/` at start (same name replaces the
  previous copy).
- Custom networks: put `<Net>.cfg` and chain templates under `etc/network/`.
- Plugins: `var/lib/plugins` (inside the `var` volume).
- Wallets: `var/lib/wallet`; user certificates: `var/lib/ca` (both already in
  `ca_folders`; bind-mount certificates read-only if preferred:
  `-v ./my-certs:/opt/cellframe-node/var/lib/ca:ro`).

Persistent state:

- `cellframe-var` → `/opt/cellframe-node/var` — chain files/indexes, ledger
  snapshots, GlobalDB, wallets, certificates, plugins, logs.
- `cellframe-etc` → `/opt/cellframe-node/etc` — node and network configs.
- Back up `etc/`, `var/lib/wallet` and `var/lib/ca` before upgrades. Do not copy
  `var/lib/global_db` between different nodes.

Networking:

- CLI/RPC: publish `127.0.0.1:12345:12345` for local administration and
  `GET /health`. The generated config listens on `0.0.0.0:12345` inside the
  container so Docker port publishing works; restrict host-side exposure.
- p2p: the template ships `[server] enabled=` disabled. For inbound
  connections enable `[server]` in the config, set the network external
  address/port and publish `8079:8079`. An outbound-only node works behind NAT
  without publishing the port.
- GlobalDB size: add `[global_db] mdbx_upper_limit_of_db_size=4096` to
  `etc/cellframe-node.cfg.d/` for master/busy nodes; default 1024 MiB can hit
  `MDBX_MAP_FULL` and latch write rejection until restart. See the root README
  and `docs/NODE_RECOVERY_RUNBOOK.md`.

## 5. Operations

- CLI must run as the container's `cellframe` user (the unix-socket peer must
  match the node UID):

  ```bash
  docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli version
  docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli net -net Backbone get status
  docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli esbocs status -net Backbone
  docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli block autocollect status -net Backbone -chain main
  ```

- Health: `curl http://127.0.0.1:12345/health` returns 200 when every network
  is ONLINE (and the address index is warm when `wallets_cache=all`), 503 with
  `Retry-After` and a reason otherwise.
- Logs: `docker logs -f cellframe-node` or
  `/opt/cellframe-node/var/log/cellframe-node.log` in the `var` volume.
- Upgrade: pull a new tag and recreate the container with the same volumes;
  keep the previous image tag for rollback. Back up config/wallet/certs first.
- Snapshot restore and compaction can momentarily need several GB of RAM/swap
  and disk; size the host accordingly and avoid killing the container during a
  restore. See `docs/CACHE_RESET_AND_RESYNC.md` and
  `docs/NODE_RECOVERY_RUNBOOK.md` for reset and recovery procedures.
