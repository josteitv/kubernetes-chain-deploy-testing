# Runbook: Kubernetes node upgrades

Goal: upgrade the nodes of the `chain` pool without the live slot ever having
fewer than 2 Ready chains, although each replacement chain needs ~4 minutes
before it is Ready.

## How the protection works

- Each pod is one complete chain (service-a, b and c). Each slot has a PDB with
  `maxUnavailable: 1`, so with 3 replicas, evictions stop at 2 Ready chains.
- When a chain is evicted, its replacement starts on another node. Until it is
  Ready (~4 min), the PDB refuses the next eviction. A drain therefore simply
  waits; it does not fail, as long as its timeout is long enough.
- Unready pods (still loading or stuck) can always be evicted
  (`unhealthyPodEvictionPolicy: AlwaysAllow`), so they never block a drain.

The PDB only covers voluntary evictions. If a node crashes during an upgrade,
the slot is at 2 chains (or 1 if a drain is also in progress) until the
replacement is Ready. If two chains must hold even then, run 4 replicas.

## Before you start

1. **No release in progress.** Run `scripts/slot.sh status`. Ideally
   the idle slot is retired (0 chains). A warm idle slot is fine; it has its
   own PDB but needs its own spare capacity.
2. **The live slot is complete:**
   `kubectl -n chain get deploy chain-blue chain-green` shows 3/3 Ready on
   the live slot.
3. **Spare capacity:** the pool must be able to run at least one chain more
   than it currently runs (live 3 + idle + 1). Otherwise an evicted chain has
   nowhere to start, stays Pending, and the slot runs on 2 chains with no
   margin for the rest of the upgrade.
4. **Drain timeout per node of at least 10 min.** Managed upgrades only
   wait for PDBs for a limited time and then fail or force the eviction.
   Check the setting on your platform and raise it if needed.
5. **No automatic disruption from autoscalers during the upgrade** other than
   one node at a time (see "Autoscalers" below).

## Recommended: blue-green node pool upgrade

Replacement chains must land on NEW nodes. If they land on an old node that
is drained later, they are evicted while loading and the upgrade gets slower.
The safest way is to cordon all old nodes before draining any of them.

1. Create a new node pool with the new Kubernetes version and the same label
   and taint as the old one (`pool=chain`, `pool=chain:NoSchedule`), with at
   least as many nodes as the old pool plus one.
2. Wait until the new nodes are Ready.
3. Cordon **all** old chain nodes, so nothing new is scheduled there:

   ```bash
   kubectl cordon -l pool=chain,<label that identifies the old pool>
   ```

4. Drain the old nodes **one at a time**. `kubectl drain` respects the PDB and
   retries until the timeout:

   ```bash
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data --timeout=10m
   ```

5. Before the next node, wait until the live slot is back to 3 Ready chains
   (not strictly needed, since the PDB blocks anyway, but it makes progress
   visible and catches problems early):

   ```bash
   kubectl -n chain wait deploy/chain-<live slot> \
     --for=jsonpath='{.status.readyReplicas}'=3 --timeout=10m
   ```

6. When all old nodes are empty, delete the old pool.

Expect roughly 4-5 minutes per old node.

Several managed platforms offer this as a built-in upgrade strategy, or as
"create new node group, then migrate". Whichever you use, check that it
drains one node at a time and that its per-node wait is long enough.

## Alternative: in-place surge upgrade

If you upgrade the existing pool node by node, configure it as a surge
upgrade: **max surge 1, max unavailable 0**. Each step then adds a new node
before draining an old one, so the evicted chain has a free node to start on.

Downside: the evicted chain may be scheduled onto an old node that hasn't
been upgraded yet, and be evicted again later while it is loading. That
doesn't break the 2-chain minimum, but it makes the upgrade longer.

## Autoscalers

- **Cluster Autoscaler:** respects PDBs when scaling down. Keep the chain
  pool's minimum size at `live replicas + 1`.
- **Karpenter:** don't use the `karpenter.sh/do-not-disrupt` annotation on
  chain pods; it blocks Karpenter-driven node upgrades (drift). Instead, on the
  chain NodePool:
  - disruption budget of 1 node (`disruption.budgets: [{nodes: "1"}]`), so it
    replaces one node at a time and the PDB sets the pace;
  - `consolidationPolicy: WhenEmpty`, so it doesn't move chains around just to
    save cost (every move costs ~4 min of capacity);
  - leave `terminationGracePeriod` unset, or set it well above the time a
    drain can take: when it expires, Karpenter removes pods regardless of the
    PDB.

## Don't combine with a release

During a release both slots run, which doubles the nodes needed, and a sync
waits for the new slot to load. Each slot keeps its own 2-chain minimum, but
the upgrade and the release slow each other down. Do them in separate windows.
