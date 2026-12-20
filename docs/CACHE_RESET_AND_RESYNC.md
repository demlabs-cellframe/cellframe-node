# Cache reset and full resync

This guide covers clearing the rebuildable chain and ledger caches on a
cellframe-node host, when each level of reset is appropriate, and how to verify
the result. It applies to a normal package installation at
`/opt/cellframe-node` with the CLI at
`/opt/cellframe-node/bin/cellframe-node-cli`.

Run CLI commands as the node's own user (`cellframe`), not as root: a
unix-socket peer is trusted only when its effective UID matches the node
process UID. Root is untrusted and, when `[cli-server] allowed_cmd` is
configured, is limited by that list (typically answering `Command "chain" is
restricted`). Use:

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"
```

In Docker use `docker exec -u cellframe cellframe-node ./bin/cellframe-node-cli
...`; the same paths exist inside the container under `/opt/cellframe-node`.
The administrative `chain cache` verbs are enabled for the local CLI by
default; remote/RPC callers need `[chain_cache] allow_management=true` and the
`chain` command in `allowed_cmd`.

See [`NODE_RECOVERY_RUNBOOK.md`](NODE_RECOVERY_RUNBOOK.md) for GlobalDB
capacity issues, penalty/stake checks and upgrade/rollback procedures.

A snapshot written by a build older than 5.8-46 can still carry a ledger state
built with the pre-fix 5.7 interoperability bugs (zero-era blocklist, reward
cap, stale penalty hash) and a snapshot from 5.8-47+ is now discarded if the
chain tip moves while its sections are being collected. After upgrading an
affected validator, verify the tip/balance against a healthy peer; if they
differ, reset the ledger cache and rebuild (or transplant a verified canonical
snapshot).

## What is stored where

| State | Location | Rebuild source |
|---|---|---|
| Ledger snapshot | `/opt/cellframe-node/var/lib/network/<net>/main/ledger-snapshot.bin` | Cell files / network sync |
| Ledger GlobalDB groups | `/opt/cellframe-node/var/lib/global_db/` | Ledger replay / network sync |
| Chain-state sidecar | `/opt/cellframe-node/var/lib/network/<net>/main/0.dchaincell.state` | Cell files |
| DAG index (zerochain) | `/opt/cellframe-node/var/lib/network/<net>/zerochain/0.dchaincell.dagindex` | Zerochain cell files |
| In-memory datum index | Process memory | Live block cache or full scan |
| RPC response cache | Process memory | Request handlers |

For Backbone, `<net>` is `scorpion`; for KelVPN it is `kelvpn`. Wallet keys,
certificates and node configuration live outside these files — do not remove
`var/lib/wallet`, `var/lib/ca`, `etc/`, or `var/lib/global_db` unless a
specific recovery procedure calls for it.

## Resetting the ledger cache

Use this when the ledger state looks stale or inconsistent and a full chain
rescan is needed.

```bash
# Clear the ledger snapshot and GlobalDB ledger groups.
# Without -reload the reset is applied on the next start; with -reload the
# network is reloaded immediately.
$CLI ledger cache reset -net Backbone [-reload]

# KelVPN:
$CLI ledger cache reset -net KelVPN [-reload]
```

The reset clears the ledger cache and `ledger-snapshot.bin`. On the next start
the node replays the chain from the cell files (a full scan) and rebuilds the
ledger, consensus state, rewards and a fresh snapshot.

## Resetting the chain cache

```bash
# Inspect and verify the block-index sidecar / datum index.
$CLI chain cache show   -net Backbone -chain main
$CLI chain cache verify -net Backbone -chain main

# Clear the in-memory datum index (it is rebuilt on the next scan or by
# `chain cache rebuild -yes`).
$CLI chain cache drop datums -net Backbone -chain main

# Remove the .dchaincell.state sidecar. On the next start the node rescans the
# chain instead of resuming from the sidecar index.
$CLI chain cache drop state -net Backbone -chain main

# Re-index datums from the live block cache. This requires explicit -yes and
# does not replace a ledger reset.
$CLI chain cache rebuild -yes -net Backbone -chain main
```

`chain cache drop state` removes only the sidecar index; it does not erase the
cell files or the ledger snapshot. Combine it with a ledger reset for a clean
full rebuild.

## Full reset of rebuildable caches (soft reset)

Use this when rewards still cannot be collected, balances look wrong after a
restart, or the chain/ledger indexes are suspect:

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"
$CLI chain cache drop datums -net Backbone -chain main
$CLI chain cache drop state  -net Backbone -chain main
$CLI ledger cache reset -net Backbone
sudo systemctl restart cellframe-node
```

After the restart the node performs a full scan from the cell files and rebuilds
the ledger, sidecar index, reward tables and snapshot.

## Hard file-level reset

Use this if the CLI is unavailable, the node cannot finish loading, or you
explicitly want to remove the state files at the filesystem level. Stop the
node first and keep a backup where disk space permits.

```bash
systemctl stop cellframe-node

NET_DIR=/opt/cellframe-node/var/lib/network/scorpion
TS=$(date +%s)

# Back up the rebuildable files instead of deleting them outright where possible:
for f in \
  "$NET_DIR/main/ledger-snapshot.bin" \
  "$NET_DIR/main/0.dchaincell.state" \
  "$NET_DIR/zerochain/0.dchaincell.dagindex"
do
  [ -f "$f" ] && mv "$f" "$f.reset-$TS"
done

systemctl start cellframe-node
```

If disk space is tight, remove those files with `rm -f` instead of `mv`. For
KelVPN, use `/opt/cellframe-node/var/lib/network/kelvpn` and the matching
network name in CLI commands.

If the node is running and the CLI is still responsive, the soft reset above is
preferred: it also clears the corresponding GlobalDB ledger groups.

## Fast recovery from a known-good snapshot

A full Backbone rescan can take hours. When a single node has diverged and a
clean canonical snapshot is available, a snapshot transplant is usually much
faster than a full scan:

1. Use a canonical snapshot whose anchor matches the target node's
   `.dchaincell.state` sidecar (same anchor block number and hash).
2. Strip the `blocks_index` section from the donor snapshot so the target node
   uses its own existing sidecar index, and verify the snapshot CRCs after
   stripping.
3. Stop the target node (`systemctl stop` followed by `pkill -9 -x
   cellframe-node` if it does not exit), back up its current
   `ledger-snapshot.bin`, and place the stripped snapshot at the snapshot path
   with `chown cellframe:cellframe` and `chmod 600`. Verify that the donor
   anchor (block number and hash) matches the target sidecar `0.dchaincell.state`
   and that `blocks_index` was actually removed from the donor snapshot (the
   target keeps its own sidecar index and must not import another node's block
   index).
4. Remove any temporary copy from `/tmp` (especially when `/tmp` is tmpfs) to
   free RAM, then start the node and wait for the snapshot restore to finish.
5. If the network stays `NET_STATE_OFFLINE` or `NET_STATE_LINKS_PREPARE`,
   bring it online:

   ```bash
   $CLI net -net Backbone go online
   ```

   If it remains in `NET_STATE_LINKS_PREPARE` with zero active links after
   commands were issued during loading, toggle offline/online:

   ```bash
   $CLI net -net Backbone go offline
   # wait for NET_STATE_OFFLINE
   $CLI net -net Backbone go online
   ```

6. Verify the restored node matches a canonical peer at the same tip (see the
   next section).

Note: with complete ledger snapshots (5.8-44 and newer), restoring the snapshot
can re-populate missing emission records into GlobalDB; the node may take many
minutes before links and consensus become active. Let it finish and watch the
log/status rather than restarting it repeatedly. Since 5.8-47, snapshots are
only written when the chain tip stayed constant during the whole dump; if the
log reports `chain tip moved during save ... discarding this snapshot attempt`,
the next interval writes a fresh one.

## Verification after reset or restore

```bash
CLI="sudo -u cellframe /opt/cellframe-node/bin/cellframe-node-cli"

systemctl is-active cellframe-node
dpkg-query -W -f='${Version}\n' cellframe-node

$CLI net -net Backbone get status
$CLI block last -net Backbone -chain main
$CLI ledger list balance -net Backbone -chain main | md5sum
$CLI chain cache verify -net Backbone -chain main
```

Compare `block last` and the balance MD5 hash against another healthy node at
the same block height. A matching tip, block hash and balance MD5 is the
practical confirmation that the node has the canonical ledger state.

Useful log checks:

```bash
tail -n 200 /opt/cellframe-node/var/log/cellframe-node.log
grep -aE "Ledger snapshot|NET_LOAD|Backbone.state|NET_STATE_ONLINE|full scan|restored" \
  /opt/cellframe-node/var/log/cellframe-node.log | tail -n 50
```

## Cautions

- A full scan reads the cell files and can take a long time on a large
  Backbone chain. Do not run full rescans on many validators at once unless the
  rest of the network has enough active validators to keep producing blocks.
- Prefer `mv` backups over `rm` until the node is verified healthy.
- Do not delete wallet keys, certificates, node configuration, or the whole
  GlobalDB directory as part of a cache reset. GlobalDB carries penalties,
  mempool, orders and cluster state; see the GlobalDB section in the recovery
  runbook if MDBX reports `storage full` / `MDBX_MAP_FULL`.
- `ledger cache reset` without `-reload` takes effect only on the next start;
  remember to restart the service.
- If the node is low on RAM, check swap and `/tmp` usage before restarting
  during a restore; a large snapshot may temporarily need both memory and
  temporary disk space.
- For incident-specific actions (offline node, consensus checks, master-node
  commands, package rollback), see
  [`NODE_RECOVERY_RUNBOOK.md`](NODE_RECOVERY_RUNBOOK.md).
