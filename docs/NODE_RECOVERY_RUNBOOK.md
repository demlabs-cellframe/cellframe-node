# Node operations and recovery runbook

Operational actions for a cellframe-node host, with emphasis on master nodes
and common failure modes. For cache clearing and full resync details, see
[`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md).

## Conventions

```bash
CLI=/opt/cellframe-node/bin/cellframe-node-cli
LOG=/opt/cellframe-node/var/log/cellframe-node.log
DATA=/opt/cellframe-node/var/lib/network
```

- Run commands locally on the node, as root or via `sudo -n`.
- `Backbone` network data lives under `$DATA/scorpion`; `KelVPN` under
  `$DATA/kelvpn`.
- Avoid pasting tokens, private keys, certificates or wallet material into
  logs, tickets or chat.
- When restarting or rebuilding validators, prefer one at a time unless the
  network has plenty of other active validators. Watch the chain tip and
  signature count while working.
- Keep backups of `ledger-snapshot.bin`, `0.dchaincell.state`, and
  `0.dchaincell.dagindex` before deleting or replacing them.

## First response: quick health check

```bash
systemctl is-active cellframe-node
dpkg-query -W -f='${Version}\n' cellframe-node

free -h
df -h / /tmp
swapon --show
dmesg -T | grep -iE 'oom|killed process' | tail -n 10

sudo -n $CLI net -net Backbone get status
sudo -n $CLI block last -net Backbone -chain main
sudo -n $CLI ledger list balance -net Backbone -chain main | md5sum
sudo -n $CLI chain cache show -net Backbone -chain main
```

Useful log slice:

```bash
tail -n 200 "$LOG"
journalctl -u cellframe-node -n 100 --no-pager
grep -aE "NET_STATE|NET_LOAD|Ledger snapshot|restored|ERROR|ERR|CRITICAL|SEGV|OOM|out of memory" \
  "$LOG" | tail -n 80
```

Healthy node signs: `systemctl` shows `active`; `net -net Backbone get status`
shows `current: NET_STATE_ONLINE` and active links >= 1; `block last` advances;
the balance MD5 at the same block height matches another healthy node.

## Service control and logs

```bash
systemctl status cellframe-node --no-pager
systemctl start cellframe-node
systemctl stop cellframe-node
systemctl restart cellframe-node
systemctl reset-failed cellframe-node   # after crash-loop/failed state

journalctl -u cellframe-node -n 200 --no-pager
tail -f "$LOG"
```

If a node refuses to stop because it is busy restoring a snapshot, wait for the
restore to finish or use `systemctl stop --no-block` followed by a bounded wait;
force-kill only when the process is unrecoverably stuck, and keep the snapshot
and sidecar backups.

## Network state and link recovery

Check network state:

```bash
sudo -n $CLI net -net Backbone get status
```

Bring the network online/offline:

```bash
sudo -n $CLI net -net Backbone go online
sudo -n $CLI net -net Backbone go offline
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
sudo -n $CLI net -net Backbone go offline
# wait until status reports NET_STATE_OFFLINE
sudo -n $CLI net -net Backbone go online
```

After a few seconds the link manager should log `Stream connection ... established`
and the state should move through `NET_STATE_LINKS_CONNECTING`/`ESTABLISHED` to
`NET_STATE_ONLINE`. If there are still no links, check:

- `getent hosts` / DNS for the seed hosts in `etc/network/Backbone.cfg`;
- connectivity to TCP port 8079 on the seed/peer hosts;
- recent `dap_link_manager` warnings in `$LOG` (for example, stale node records
  in the local database).

### Node was online but is now `NET_STATE_RESYNC_CHAINS`

A short resync state while catching up the tail is normal after a restart,
new block, or missed round. Wait for `NET_STATE_ONLINE` and compare the block
number with peers. If it stays in resync with no progress, check links and the
log for repeated sync rejection or missing blocks.

## Consensus and block signing checks

Inspect the latest block and its signatures:

```bash
sudo -n $CLI block last -net Backbone -chain main
sudo -n $CLI block dump -net Backbone -chain main -num <block_number> \
  | grep -E "block_num:|ts_created:|signatures count|pkey_hash"
```

Expected: `signatures count` is at least `min_validators_count` (5 on
Backbone). Recent log errors to treat as serious:

```text
Corrupted block
not enough authorized signs
Unknown PoS signer
```

Consensus status (safe on 5.8-45 and newer):

```bash
sudo -n $CLI esbocs status -net Backbone
```

On builds older than 5.8-45, `esbocs status` could crash a validator with a
non-empty penalty list; upgrade to 5.8-45+ before running it on a validator.

### `START_SYNC hash mismatch ... local_hash=...`

ESBOCS embeds a hash of the GlobalDB penalty group in `START_SYNC`. A brief
mismatch when a restored node joins, or while the penalty group replicates,
can cause rounds to be skipped. Normal recovery is to let GlobalDB sync finish
and let a new round recalculate the hash. If a node keeps an old
`local_hash` after the penalty group has converged, toggle its network
offline/online to recreate the ESBOCS session:

```bash
sudo -n $CLI net -net Backbone go offline
# wait for NET_STATE_OFFLINE
sudo -n $CLI net -net Backbone go online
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

## Ledger, snapshot and chain-state problems

### Balance divergence between nodes

Compare tip, block hash and normalized balance output at the same height:

```bash
sudo -n $CLI block last -net Backbone -chain main
sudo -n $CLI ledger list balance -net Backbone -chain main | md5sum
```

If one node has a stale or different balance hash while others agree:

1. Try the next block or wait for the node to sync; verify it is `ONLINE`.
2. Follow the reset/resync guide in
   [`CACHE_RESET_AND_RESYNC.md`](CACHE_RESET_AND_RESYNC.md).
3. For a single diverged node, fast canonical snapshot transplant is usually
   faster than a multi-hour full scan; follow the snapshot transplant procedure
   in that guide.

Never copy a whole `global_db` directory between nodes as a shortcut: it
contains node-local state and can overwrite cluster/penalty state needed by
consensus.

### Slow startup after snapshot restore

A complete snapshot restore logs phases such as `Ledger snapshot: header v4`,
`restored ... tx items and ... balances`, `section '...' restored`, then
`NET_LOAD ... loading completed`. On 5.8-44/5.8-45 a restore can also
re-populate missing emission records into GlobalDB; this may take many minutes
and can delay link establishment and consensus session startup. Watch the log
and wait for the node to reach `NET_STATE_OFFLINE`/`NET_STATE_LINKS_PREPARE`
and then `NET_STATE_ONLINE`; avoid killing it during the restore.

If startup loops or repeatedly fails before `NET_LOAD`:

- check free memory/swap and OOM messages;
- check disk space (`df -h`) and size of `$LOG`;
- keep the snapshot/state backups, reset caches per the reset guide, or restore
  a known-good canonical snapshot.

### Crash-loop/OOM

```bash
free -h
df -h / /tmp
dmesg -T | grep -iE 'oom|killed process' | tail -n 10
systemctl show cellframe-node -p NRestarts -p ExecMainStatus
```

Check whether `/tmp` holds large snapshot archives (it is often tmpfs): remove
temporary copies after restore. Confirm swap is active (`swapon --show`); if the
host has no swap, add a swap file before retrying a large restore. Do not
delete wallet keys, certificates or the active `global_db` directory while
freeing space.

### Fork compaction

On the next start the cell file is rewritten keeping only the main branch and
union-list atoms; the original stays as `0.dchaincell.precompact` and the
index/snapshot are rebuilt from the compacted file:

```bash
sudo -n $CLI block compact -net Backbone -chain main
```

Ensure enough disk space for the old and new cell files before running it.

## Master-node command sheet

Common read-only checks:

```bash
CLI=/opt/cellframe-node/bin/cellframe-node-cli

# Node address, links and network state
sudo -n $CLI net -net Backbone get status

# Chain tip and block details
sudo -n $CLI block last -net Backbone -chain main
sudo -n $CLI block dump -net Backbone -chain main -num <num>

# Balances and stake/ledger views
sudo -n $CLI ledger list balance -net Backbone -chain main

# Chain cache state
sudo -n $CLI chain cache show -net Backbone -chain main
sudo -n $CLI chain cache verify -net Backbone -chain main

# Consensus status (5.8-45+)
sudo -n $CLI esbocs status -net Backbone
```

Confirmation that the validator certificate was loaded is in the log:

```bash
grep -a "certificate for net Backbone to sign ESBOCS blocks" "$LOG" | tail -n 3
```

Reward/fee repair (requires the validator certificate and payout address on
the selected network):

```bash
sudo -n $CLI block autocollect renew -net Backbone -chain main \
  -cert <validator-cert> -addr <payout-address>
```

Stuck or invalid mempool entries:

```bash
sudo -n $CLI mempool list -net Backbone -chain main
sudo -n $CLI mempool delete -net Backbone -chain main -datum <datum-hash>
```

Network maintenance:

```bash
sudo -n $CLI net -net Backbone go online
sudo -n $CLI net -net Backbone go offline
sudo -n $CLI chain cache drop datums -net Backbone -chain main
sudo -n $CLI chain cache drop state  -net Backbone -chain main
sudo -n $CLI ledger cache reset -net Backbone [-reload]
```

## Package upgrade and rollback

### Upgrade

1. Record current version, tip, block hash and balance MD5.
2. Copy the `.deb` package to the host and verify its checksum/version.
3. Stop the service, install with `dpkg --force-confold` to keep operator
   configuration, then start the service:

   ```bash
   sudo systemctl stop cellframe-node
   sudo DEBIAN_FRONTEND=noninteractive dpkg --force-confold -i /tmp/cellframe-node-<version>-rwd-amd64.deb
   sudo systemctl start cellframe-node
   ```

4. Wait for `NET_STATE_ONLINE` and a synced tip; compare block hash and balance
   MD5 with another healthy node.
5. Remove the temporary `.deb` from `/tmp`.

### Rollback

Rollback needs both the previous package and a matching state/config backup.
Back up `/opt/cellframe-node` before an upgrade if rollback is a possibility.
Old packages may ship `etc` files without conffile semantics, so merely running
`dpkg -i old.deb` can overwrite operator configuration and is not a complete
rollback. Keep the old package, restore the pre-upgrade `/opt/cellframe-node`
copy if needed, and then install the old package with
`dpkg -i --force-downgrade`.

## Quick symptom index

| Symptom | First action |
|---|---|
| Service inactive / failed | Check logs/OOM/disk; `systemctl reset-failed`; restart |
| `NET_STATE_OFFLINE` after restore | `net -net Backbone go online` |
| `LINKS_PREPARE`, `active: 0` | Toggle `go offline` -> `go online`; check DNS/8079/logs |
| Balance MD5 differs | Compare tip; reset caches / canonical snapshot transplant |
| Snapshot restore takes long | Wait; check log phases, RAM/swap, `/tmp` size |
| `START_SYNC hash mismatch` | Let penalty GlobalDB sync/new round; toggle net offline/online if stale |
| Directive voting failures | Normal noisy slowdown; verify tip and signatures |
| Rewards not claimable | Reset caches sequence; `block autocollect renew`; clean mempool |
| Disk/OOM issues | Check `df`, tmpfs, swap, old backups; clean temp files only |
