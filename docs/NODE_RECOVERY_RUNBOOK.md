# Node operations and recovery runbook

Operational actions for a cellframe-node host, with emphasis on master and
validator nodes and the failure modes seen on the Backbone/KelVPN fleets. For
cache clearing and full resync details, see
[`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md). For Docker
deployment, see [`../README.docker.md`](../README.docker.md).

## Conventions

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"
LOG=/opt/cellframe-node/var/log/cellframe-node.log
DATA=/opt/cellframe-node/var/lib/network
```

- On a package installation the node runs as user `cellframe`. Run CLI
  administration as that user (`sudo -u cellframe ...`). Root is an untrusted
  unix-socket peer (UID differs from the node); when `[cli-server] allowed_cmd`
  is configured (the usual production/fleet setup), `sudo cellframe-node-cli
  node ...` or `chain ...` answers `Command "node" is restricted`. With no
  `allowed_cmd` configured the historical open CLI applies; `version` always
  answers.
- In Docker the CLI is `docker exec -u cellframe cellframe-node
  ./bin/cellframe-node-cli ...`; paths below are inside the container at the
  same `/opt/cellframe-node` location.
- `Backbone` network data lives under `$DATA/scorpion`; `KelVPN` under
  `$DATA/kelvpn`. The GlobalDB group prefix is `scorpion` for Backbone and
  `kelvpn` for KelVPN (for example `esbocs.scorpion.penalty`).
- Avoid pasting tokens, private keys, certificates, seed phrases or wallet
  material into logs, tickets or chat.
- Before restarting/rebuilding validators, prefer one at a time unless the
  network has plenty of active validators. Watch the chain tip and signature
  count while working.
- Back up `etc/`, `var/lib/wallet`, `var/lib/ca`, and `ledger-snapshot.bin`,
  `0.dchaincell.state`, `0.dchaincell.dagindex` before deleting or replacing
  them. Never copy `var/lib/global_db` between different nodes.
- Commands marked `5.8-45+` / `5.8-47+` require that build or newer. In
  particular do not run `esbocs status` on a validator older than 5.8-45: a
  non-empty penalty group crashed the node before that fix.

## First response: quick health check

```bash
systemctl is-active cellframe-node
dpkg-query -W -f='${Version}\n' cellframe-node

free -h
df -h / /opt/cellframe-node /tmp
swapon --show
dmesg -T | grep -iE 'oom|killed process' | tail -n 10

$CLI net -net Backbone get status
$CLI block last -net Backbone -chain main
$CLI ledger list balance -net Backbone -chain main | md5sum
$CLI chain cache show -net Backbone -chain main
$CLI block autocollect status -net Backbone -chain main
```

Useful log slice:

```bash
tail -n 200 "$LOG"
journalctl -u cellframe-node -n 100 --no-pager
grep -aE "NET_STATE|NET_LOAD|Ledger snapshot|restored|ERROR|ERR|CRITICAL|SEGV|OOM|out of memory|MDBX_MAP_FULL|storage full|GlobalDB write dropped" \
  "$LOG" | tail -n 80
```

Healthy node signs: `systemctl` shows `active`; `net -net Backbone get status`
shows `current: NET_STATE_ONLINE` and active links >= 1; `block last` advances;
the balance MD5 at the same block height matches another healthy node; the
latest block has at least `min_validators_count` signatures (5 on Backbone).

## Service control and logs

```bash
systemctl status cellframe-node --no-pager
sudo systemctl start cellframe-node
sudo systemctl stop cellframe-node
sudo systemctl restart cellframe-node
sudo systemctl reset-failed cellframe-node   # after crash-loop/failed state

journalctl -u cellframe-node -n 200 --no-pager
tail -f "$LOG"
```

If a node refuses to stop because it is busy restoring a snapshot, wait for the
restore to finish or use `systemctl stop --no-block` followed by a bounded wait;
force-kill only when the process is unrecoverably stuck, and keep the snapshot
and sidecar backups. On Docker: `docker restart cellframe-node`,
`docker logs -f cellframe-node`.

## CLI access and permissions

The local unix socket is trusted only for a peer whose kernel-reported
effective UID equals the node process UID (`SO_PEERCRED` / `getpeereid`). Root
is not that user on a package install. Two options:

1. Run as the node user (recommended):

   ```bash
   sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli net -net Backbone get status
   docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli net -net Backbone get status
   ```

2. Add the command to `[cli-server] allowed_cmd` if root tooling must connect.
   Be aware the shipped socket is mode `777` (`listen_unix_socket_permissions`),
   so any local user can connect; `allowed_cmd` applies to all untrusted local
   peers, not only root. `version` always answers. The standalone
   `[rpc-server]` has separate `allowed_cmd` / `allowed_cmd_control` rules.

`sudo -n` does not make them trusted; it only avoids a password prompt. Use
`sudo -u cellframe -n` for scripts if needed.

## Network state and link recovery

```bash
$CLI net -net Backbone get status
$CLI net -net Backbone go online
$CLI net -net Backbone go offline
```

For KelVPN, replace `Backbone` with `KelVPN`.

### Node stays `NET_STATE_OFFLINE` after restore/upgrade

Issue `go online`. If the node is still loading, the command is rejected with
`Can't change state of loading network` — wait for loading to finish, then
retry.

### Node is stuck in `NET_STATE_LINKS_PREPARE` with `active: 0`

Sometimes after a restore the network state has already transitioned to
`LINKS_PREPARE` without enabling the link manager. Toggle the network state:

```bash
$CLI net -net Backbone go offline
# wait until status reports NET_STATE_OFFLINE
$CLI net -net Backbone go online
```

After a few seconds the link manager should log `Stream connection ... established`
and the state should move through `NET_STATE_LINKS_CONNECTING`/`ESTABLISHED` to
`NET_STATE_ONLINE`. If there are still no links, check:

- `getent hosts` / DNS for the seed hosts in `etc/network/Backbone.cfg`
  (`seed_nodes_hosts`, `bootstrap_hosts`, `permanent_nodes_hosts`);
- connectivity to TCP port `8079` on seed/peer hosts (firewall, NAT);
- recent `dap_link_manager` warnings in `$LOG` (for example, stale node records
  in the local database);
- `node list -net Backbone` (see the next section).

### Node was online but is now `NET_STATE_RESYNC_CHAINS`

A short resync state while catching up the tail is normal after a restart, new
block, or missed round. Wait for `NET_STATE_ONLINE` and compare the block
number with peers. If it stays in resync with no progress, check links and the
log for repeated sync rejection or missing blocks.

## Node publication, approval and nodelist

```bash
# Ask authorized root nodes to add/publish this node (falls back to configured
# permanent/seed hosts if GlobalDB has no authorized roots)
$CLI node add -net KelVPN

# Direct local write: only when this node already has ROOT role in the network
$CLI node add -net KelVPN -addr 374C::CEB5::6740::D93B \
    -host 5.89.17.176:8079 -cell 0x0000000000000001

$CLI node list -net Backbone [-full]
```

Important behaviour:

- A direct `node add -addr ... -host ...` is rejected with `You have no access
  rights` unless this node is already authorized (ROOT) in the network nodelist.
  A node cannot approve itself; approval/revocation is a manual administrative
  action performed by network root/certificate holders.
- Without `-addr`, `node add` asks authorized root nodes from GlobalDB. Since
  5.8-47 it falls back to configured `permanent_nodes_hosts`,
  `seed_nodes_hosts` and `bootstrap_hosts` when the root list is empty or no
  root answers. If all fail, the CLI reports `No server` with a hint.
- `node list` reads the local nodes GlobalDB group. `No records` means the
  local node has not received any node-list records; check `node list -full`,
  links, seed DNS/TCP and the log.
- `-ipv4 <ip>` / `-ipv6 <ip>` are aliases of `-host` when the port comes from
  `-port` or the default node port.
- Never send wallet/certificate secrets to request approval; administrators
  should only need the node address and host/port.

## Consensus, block signing and penalty

Inspect the latest block and its signatures:

```bash
$CLI block last -net Backbone -chain main
$CLI block dump -net Backbone -chain main -num <block_number> \
  | grep -E "block_num:|ts_created:|signatures count|pkey_hash"
```

Expected: `signatures count` is at least `min_validators_count` (5 on
Backbone). Serious log errors:

```text
Corrupted block
not enough authorized signs
Unknown PoS signer
```

Consensus status (safe on 5.8-45+):

```bash
$CLI esbocs status -net Backbone
$CLI esbocs consensus_version show -net Backbone
$CLI srv_stake list keys -net Backbone -full
$CLI global_db get_keys -group esbocs.scorpion.penalty
```

- `esbocs status` shows `ban_list_count`, `BANLIST` with `signing_addr` keys,
  round/sync state and timestamps. On builds older than 5.8-45 it could
  segfault a validator with a non-empty penalty list; upgrade first.
- Penalty records live in GlobalDB group `esbocs.<prefix>.penalty` (keys are
  validator signing addresses, values are empty). `ESBOCS_PENALTY_TTL` is 72
  hours; a missed-round counter reaching `DAP_CHAIN_ESBOCS_PENALTY_KICK=3`
  triggers KICK.
- **Pre-v2 penalty simplification (5.8-47):** before consensus version 2 is in
  force, an inactive delegated validator that comes back online and sends an
  accepted `START_SYNC` is lifted automatically: the penalty record is removed
  from GlobalDB and its stake entry is reactivated without a LIFT directive
  vote. A restarted validator session may start with an inactive delegated
  stake in this era. Inactive keys still do not produce blocks.
- **Consensus version 2 return to strict checks:** a `consensus_version`
  decree (version >= 2 with `-activate_block`/`-activate_in`, anchored before
  its activation height) switches the network to the corrected checks at that
  height; the auto-lift then turns off automatically, `START_SYNC` requires an
  active stake, and the LIFT/KICK directive voting plus 72h penalty apply
  again. There is no separate `legacy_5_7_mode` config switch; check
  `esbocs consensus_version show` (including `Consensus version in force`).
- **Who approves the consensus-version decree / when to switch:** there is no
  validator vote and no code check of an upgraded-node percentage. The decree
  datum needs owner/root certificate signatures from the zerochain DAG-PoA
  set (`auth_certs_number_verify`: Backbone 3 of 5 root certs, KelVPN 2 of 3)
  and the zerochain DAG event needs the same quorum; the main-chain anchor is
  accepted with one authorized owner signature. The ESBOCS CLI signs with one
  certificate, so co-sign the datum with `decree sign` using the remaining
  root certs. Operationally wait until **more than two thirds (target >= 70%)
  of active block-producing validators by stake/weight** are on 5.8-47+ and
  synced, then issue the decree with `-activate_in 7d` (or a future
  `-activate_block`) and anchor it well before the activation height. Old
  nodes cannot evaluate the new boundary once it activates.
- **LIFT gap:** in strict mode LIFT needs a directive vote reaching 2/3 of all
  validators (`s_session_directive_ready` also requires 2/3 synced); with
  partially offline validators it may not gather a quorum, leaving the
  validator in penalty until the TTL expires. Do not confuse that with ledger
  failure; keep validators online and let the network converge.
- **`round skipped (9/5)` was misleading:** ESBOCS selects up to
  `min_validators_count*2-1` (9) validators per round from all active stake. A
  node not chosen for the round skips it; 5.8-47 logs this separately as
  `local signer is not in this round's validators list, round skipped` and
  reserves `All validators decided but not enough synced (x/y)` for a real
  quorum failure. A skip for a non-member of the round is normal.

### `START_SYNC hash mismatch ... local_hash=...`

ESBOCS embeds a canonical hash of the GlobalDB penalty group in `START_SYNC`
(legacy peers compare a legacy hash). A brief mismatch while a restored node
joins or while the penalty group replicates can skip rounds. Let GlobalDB sync
finish; a new round recalculates the hash. Since 5.8-46 the penalty DB change
notifier invalidates the cached hash when the group changes. If a node keeps a
stale `local_hash` after convergence, toggle its network offline/online to
recreate the ESBOCS session:

```bash
$CLI net -net Backbone go offline
# wait for NET_STATE_OFFLINE
$CLI net -net Backbone go online
```

Do not reset the ledger for this symptom.

### Directive voting failures

Periodic log lines such as:

```text
Voting finished by reason: cant't collect minimum number of validator's votes for directive ...
```

are noisy and commonly occur on the current network. They slow rounds and make
block intervals irregular, but they are not ledger corruption and do not by
themselves require a reset. Check the chain tip and signature count instead of
restarting solely for these messages.

## Stake, reward collection and autocollect

```bash
$CLI srv_stake list keys -net Backbone -full
$CLI srv_stake list tx -net Backbone -full
$CLI block autocollect status -net Backbone -chain main
$CLI block autocollect renew -net Backbone -chain main \
    -cert <validator-cert> -addr <payout-address>
```

- `srv_stake list keys` shows stake records and `active` flags. `active: false`
  can mean the delegated stake was deactivated by an applied ESBOCS KICK
  (penalty record present) or the restored state is stale; check the penalty
  group and snapshot/rebuild state.
- `block autocollect status` is `active` only when the validator signing
  certificate is loaded (`[esbocs] blocks-sign-cert` in
  `etc/network/<Net>/main.cfg`, certificate in `var/lib/ca` or built-in
  `share/ca`) and a non-blank payout address is configured (`[esbocs]
  fee_addr`). Since 5.8-47 an inactive status names the missing piece:
  `validator signing certificate is not loaded` or `payout address is not
  configured`; on older 5.8 it only said "network config or consensus starting
  problems".
- Confirm certificate loading in the log:

  ```bash
  grep -a "certificate for net Backbone to sign ESBOCS blocks" "$LOG" | tail -n 3
  grep -a "No sign certificate provided\|Certificate .* has no private key\|Can't load sign certificate" "$LOG" | tail -n 10
  ```

- `block autocollect renew` rebuilds reward/fee candidate tables from canonical
  blocks (requires the validator certificate and payout address). Stuck
  collect claims can be removed from the mempool:

  ```bash
  $CLI mempool list -net Backbone -chain main
  $CLI mempool delete -net Backbone -chain main -datum <datum-hash>
  ```

- If rewards still cannot be collected after `autocollect renew`, follow the
  reset sequence in [`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md).

## Ledger, snapshot and chain-state problems

### Balance divergence between nodes

Compare tip, block hash and normalized balance output at the same height:

```bash
$CLI block last -net Backbone -chain main
$CLI ledger list balance -net Backbone -chain main | md5sum
```

If one node has a stale or different balance hash while others agree:

1. Try the next block or wait for the node to sync; verify it is `ONLINE`.
2. Follow the reset/resync guide in
   [`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md).
3. For a single diverged node, fast canonical snapshot transplant is usually
   faster than a multi-hour full scan; follow the snapshot transplant procedure
   in that guide (matching anchor, strip `blocks_index`, keep the target's own
   sidecar index, verify CRCs, fix owner `cellframe:cellframe` and mode `600`).

Snapshots saved by builds older than 5.8-46 may contain pre-fix 5.7
interoperability state; snapshots from 5.8-47+ are discarded and rewritten if
the chain tip moves during save. If a node restored an old infected snapshot
and its balances/stake disagree, a reset/rebuild is required.

### Slow startup after snapshot restore

A complete snapshot restore logs phases such as `Ledger snapshot: header v4`,
`restored ... tx items and ... balances`, `section '...' restored`, then
`NET_LOAD ... loading completed`. On 5.8-44+ a restore can also re-populate
missing emission records into GlobalDB; this may take many minutes and delay
link establishment and consensus session startup. Watch the log and wait for
`NET_STATE_OFFLINE`/`NET_STATE_LINKS_PREPARE` and then `NET_STATE_ONLINE`; avoid
killing it during the restore.

If startup loops or repeatedly fails before `NET_LOAD`:

- check free memory/swap and OOM messages;
- check disk space (`df -h`) and size of `$LOG`;
- keep snapshot/state backups, reset caches per the reset guide, or restore a
  known-good canonical snapshot;
- check for `Ledger snapshot section 'stake' load failed` / `only partially
  restored; chain state must be rebuilt`: an empty stake section next to a
  ledger holding stake transactions is refused by design; the node needs a
  full rebuild from the cell files or a matching snapshot.

### Crash-loop/OOM

```bash
free -h
df -h / /opt/cellframe-node /tmp
dmesg -T | grep -iE 'oom|killed process' | tail -n 10
systemctl show cellframe-node -p NRestarts -p ExecMainStatus
```

Check whether `/tmp` holds large snapshot archives (it is often tmpfs): remove
temporary copies after restore. Confirm swap is active (`swapon --show`); if the
host has no swap, add a swap file before retrying a large restore. Do not delete
wallet keys, certificates or the active `global_db` directory while freeing
space. See hardware sizing below.

### Fork compaction

On the next start the cell file is rewritten keeping only the main branch and
union-list atoms; the original stays as `0.dchaincell.precompact` and the
index/snapshot are rebuilt from the compacted file:

```bash
$CLI block compact -net Backbone -chain main
sudo systemctl restart cellframe-node
```

Ensure enough disk space for the old and new cell files before running it;
remove the `.precompact` copy only after the node has verified healthy.

## GlobalDB capacity and `MDBX_MAP_FULL`

GlobalDB is MDBX at `/opt/cellframe-node/var/lib/global_db`. The code default
`[global_db] mdbx_upper_limit_of_db_size` is 1024 MiB. When MDBX reaches the
limit it logs `MDBX_MAP_FULL` / `storage capacity limit reached` and latches
**dropping every GlobalDB write** (`GlobalDB write dropped (storage full)`)
until restart; reads continue. This can look like "node is online but reward
claims/mempool/orders/penalties stop working".

Detection:

```bash
df -h /opt/cellframe-node/var/lib/global_db
ls -lh /opt/cellframe-node/var/lib/global_db/mdbx.dat
grep -aE "MDBX_MAP_FULL|storage capacity limit|GlobalDB write dropped" "$LOG" | tail -n 50
```

Recovery:

1. Create a drop-in, e.g. `/opt/cellframe-node/etc/cellframe-node.cfg.d/global_db.cfg`:

   ```ini
   [global_db]
   mdbx_upper_limit_of_db_size=4096
   ```

   Keep enough free disk space (the database is sparse-growing toward the map
   limit). Restart the node; the latch is process-lifetime only.
2. Watch `mdbx.dat`, disk free space and the log. If it grows toward 4096 MiB
   on a very busy node, raise further (e.g. 8192) or clean old groups.
3. Ledger snapshots hold ledger caches and are not the cause of the GlobalDB
   latch; resetting the ledger does not fix GlobalDB write drops.

**Controlled GlobalDB reset (last resort):** only if the database is corrupt or
there is no way to grow it. It loses node-local/cluster state that is not in
the ledger snapshot (penalty/orders/mempool/cluster sync records may need to be
resynced):

```bash
# Optional clean rebuild of rebuildable chain/ledger state. Run this WHILE the
# node is still up; without -reload it takes effect on the next start. If the
# node is already unhealthy, skip this step and handle snapshot/state files as
# described in docs/CACHE_RESET_AND_RESYNC.md.
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"
$CLI ledger cache reset -net Backbone
$CLI ledger cache reset -net KelVPN

sudo systemctl stop cellframe-node
sudo cp -a /opt/cellframe-node/var/lib/global_db \
    /opt/cellframe-node/var/lib/global_db.bak-$(date +%s)
sudo mv /opt/cellframe-node/var/lib/global_db \
    /opt/cellframe-node/var/lib/global_db.old-$(date +%s)
sudo -u cellframe mkdir -p /opt/cellframe-node/var/lib/global_db
sudo systemctl start cellframe-node
```

Keep the backup until the node syncs and is verified; never copy a
`global_db` directory from another node as a shortcut (it holds node-specific
cluster/penalty/mempool state and can overwrite consensus data). Wallet keys,
certificates and `etc/` must not be removed.

## Hardware, swap and disk sizing

- Full/master validator: 4+ vCPU, 8 GB RAM recommended; 4 GB can work for a
  light node with swap. Snapshot save/restore is the memory peak.
- Swap: 8–16 GB on 4–8 GB hosts. Check `free -h`, `swapon --show`; add a swap
  file before large restores if absent.
- Disk: 100–120 GB+ SSD for Backbone full node (chain files, precompact copy,
  ledger snapshots ~1–2 GB, GlobalDB up to its map limit); leave room for a
  second copy during compaction/reset.
- `/tmp` is often tmpfs: remove snapshot copies/archives after restore.
- Clean old backups/snapshots/`.precompact` files only after verification.

## Master-node command sheet

Common read-only checks:

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"

# Node address, links and network state
$CLI net -net Backbone get status

# Chain tip and block details
$CLI block last -net Backbone -chain main
$CLI block dump -net Backbone -chain main -num <num>

# Balances and stake/ledger views
$CLI ledger list balance -net Backbone -chain main
$CLI srv_stake list keys -net Backbone -full
$CLI srv_stake list tx -net Backbone -full

# Chain cache state
$CLI chain cache show -net Backbone -chain main
$CLI chain cache verify -net Backbone -chain main

# Consensus / penalty (5.8-45+)
$CLI esbocs status -net Backbone
$CLI esbocs consensus_version show -net Backbone
$CLI global_db get_keys -group esbocs.scorpion.penalty

# Reward/fee collection
$CLI block autocollect status -net Backbone -chain main
$CLI block autocollect renew -net Backbone -chain main \
    -cert <validator-cert> -addr <payout-address>
```

Confirmation that the validator certificate was loaded is in the log:

```bash
grep -a "certificate for net Backbone to sign ESBOCS blocks" "$LOG" | tail -n 3
```

Stuck or invalid mempool entries:

```bash
$CLI mempool list -net Backbone -chain main
$CLI mempool delete -net Backbone -chain main -datum <datum-hash>
```

Network maintenance:

```bash
$CLI net -net Backbone go online
$CLI net -net Backbone go offline
$CLI chain cache drop datums -net Backbone -chain main
$CLI chain cache drop state  -net Backbone -chain main
$CLI ledger cache reset -net Backbone [-reload]
```

CLI access reminder: if `$CLI` answers `Command "esbocs" is restricted` or
similar, you are running as a non-node user (for example root); use
`sudo -u cellframe` (or `docker exec -u cellframe`). `version` always answers.
For remote monitoring use a reverse proxy with `X-Forwarded-For`/`X-Real-IP`,
an explicit `allowed_cmd`, and never expose the backend port directly.

## Package upgrade, backup and rollback

### Pre-upgrade backup and notes

Record current version, tip, block hash and balance MD5, and back up:

```bash
sudo tar -C /opt/cellframe-node -czf /root/cellframe-node-etc-$(date +%F).tgz \
    etc var/lib/ca var/lib/wallet
```

Do not include `var/lib/global_db` in cross-node copies; a local backup before
upgrade is fine. Keep the previous `.deb`/image tag for rollback.

### Upgrade

1. Record current version, tip, block hash and balance MD5.
2. Verify the package/checksum and version (`dpkg-deb -I`, `sha256sum`).
3. Stop the service, install with `dpkg --force-confold` to keep operator
   configuration, then start the service:

   ```bash
   sudo systemctl stop cellframe-node
   sudo DEBIAN_FRONTEND=noninteractive dpkg --force-confold -i /tmp/cellframe-node-<version>-<arch>.deb
   sudo systemctl start cellframe-node
   ```

   If installing interactively and `dpkg` asks about a changed conffile (for
   example `etc/network/Backbone/main.cfg`), choose to keep the locally
   modified version (`N`) unless you have reviewed the new file. The 5.8-46
   legacy fixes ship in the network config templates; merge any new keys into
   your `main.cfg`/`main.cfg.d/` instead of blindly replacing a configured
   validator file.
4. If an old snapshot was restored after upgrade and balance/stake diverges,
   reset ledger cache / rebuild or transplant a canonical snapshot as described
   in [`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md).
5. Wait for `NET_STATE_ONLINE` and a synced tip; compare block hash and balance
   MD5 with another healthy node.
6. Remove the temporary `.deb` from `/tmp`.

On Docker, pull the new image tag and recreate the container with the same
`cellframe-var`/`cellframe-etc` volumes; rollback by starting the previous image
tag with the same volumes.

### Rollback

Rollback needs both the previous package and a matching state/config backup.
Old packages may ship `etc` files without conffile semantics, so merely running
`dpkg -i old.deb` can overwrite operator configuration and is not a complete
rollback. Keep the old package, restore the pre-upgrade `etc/` (and wallet/cert
backup if changed), then install the old package with
`dpkg -i --force-downgrade --force-confold`. After a downgrade across package
ownership changes (for example 5.8 → 5.7), check permissions under
`/opt/cellframe-node` (`chown -R cellframe:cellframe` where the old package
expects it; older packages may use `root`), clean stale `var/run` files, and
restart once more after sync if the node address is not populated. Do not
downgrade a validator without a plan to keep the network above quorum.

## Quick symptom index

| Symptom | First action |
|---|---|
| `Command "node"/"chain"/"global_db" is restricted` | Run CLI as `sudo -u cellframe` or `docker exec -u cellframe`; root is untrusted; check `allowed_cmd` |
| Service inactive / failed | Check logs/OOM/disk; `systemctl reset-failed`; restart |
| `NET_STATE_OFFLINE` after restore | `net -net Backbone go online` |
| `LINKS_PREPARE`, `active: 0` | Toggle `go offline` -> `go online`; check DNS/8079/logs |
| `node list` empty / `node add` -> `No server` | Check seed/permanent hosts config and DNS/TCP; check authorized roots; ask admin for approval; 5.8-47 falls back to bootstrap hosts |
| `You have no access rights` on `node add -addr` | Node not ROOT in nodelist; approval is manual by network admins |
| Balance MD5 differs | Compare tip; reset caches / canonical snapshot transplant; old snapshots pre-5.8-47 may need full rebuild |
| Snapshot restore takes long | Wait; check log phases, RAM/swap, `/tmp` size; emission backfill may take minutes |
| `Ledger snapshot section 'stake' load failed` / partial restore | Empty stake section with stake transactions; rebuild state/reset or restore matching snapshot |
| `START_SYNC hash mismatch` | Let penalty GlobalDB sync/new round; toggle net offline/online if stale; notifier fix in 5.8-46 |
| `round skipped (9/5)` log | Check 5.8-47+ wording: local signer not in round committee; not quorum failure |
| Validator kicked / 72h penalty | Check `esbocs status` and penalty group; 5.8-47 auto-lifts a returning delegated validator before consensus version 2 is in force; from version 2 at its activation height the directive vote/72h path applies |
| `block autocollect status` inactive / rewards empty | Check `[esbocs] blocks-sign-cert`, `fee_addr`; 5.8-47 prints exact reason; `block autocollect renew` |
| `Wrong TOTAL_SUPPLY TSD size 308` | 5.8-47 logs payload size; historical replay warning; verify token state/tip, not necessarily fatal |
| `MDBX_MAP_FULL` / `GlobalDB write dropped` | Raise `[global_db] mdbx_upper_limit_of_db_size`, restart; see GlobalDB section above |
| `Net ID ... is not registered` log flood | Pre-5.8-47 noise before net registration; check link state and upgrade |
| Disk/OOM issues | Check `df`, tmpfs, swap, old backups; clean temp files only; resize host/swap |
