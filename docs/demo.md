# Live demo

Use a fresh disposable multi-Node Kind cluster and keep two terminals open.
Pause Node autoscaling and joins during the initial NPD install because the
pre-install hook gates the Node set that exists at that moment.
The demo assumes Linux Nodes; NPD targets Linux while the deliberately simple
pre-install command labels the complete Node set.

The numbered scripts provide the commands and safety checks. They show the
context, branch, and transition before changing anything, and wait for the
existing Flate PR workflow before delivering a Day-2 change. They never read a
Kubernetes Secret or print the Git credential.

Creating the base Kind cluster remains outside this repository. Before running
the scripts, make sure a fresh multi-Node cluster exists and its current context
is `kind-kind` (or export `DEMO_CONTEXT` once for a differently named Kind
context). Preparation exits without changing context when this prerequisite is
not met.

## Before the meeting

```sh
git switch main
git pull --ff-only
./demo/00-prepare.sh
```

Preparation builds the chart dependency only in a temporary directory, creates
the local Ansible environment, creates a disposable `codex/demo-*` branch and
draft PR, and waits for the Flate preview. Do not merge or delete this branch
while the demo cluster is using it. If `KUBECONFIG` is unset, the scripts use
the normal user kubeconfig; its current context must be `kind-kind` by default.

## Act 1 — repository model

Show these four files:

1. `clusters/local/delivery.yaml` — one release pointer and delivery window.
2. `releases/management-26.08.0/kustomization.yaml` — direct snapshot list.
3. `components/prometheus/demo-26.08.0.yaml` — one complete component snapshot.
4. `components/node-problem-detector/demo-26.08.0.yaml` — one wrapper release.

The component filename is its immutable `VARIANT-YY.MM.PATCH` identifier. Chart
version and values are together; there are no separate version/settings patches.

## Act 2 — Day 1 and serial DaemonSet install

```sh
./demo/10-bootstrap.sh
```

Keep this visible in the second terminal:

```sh
./demo/90-status.sh --watch
```

Narrate the sequence:

1. Ansible reads the checked-in operator and cluster manifests.
2. Temporary hook RBAC lets the pre-install Job label every current Node.
3. Required `DoesNotExist` affinity makes the DaemonSet desired count zero.
4. The post-install Job sorts Nodes and removes one label at a time.
5. For a Ready Node it waits for that Node's NPD Pod before continuing.
6. A NotReady Node is unlocked without waiting and can start NPD after recovery.
7. One consecutive Pod timeout is tolerated; a successful Node resets the
   counter, while a second consecutive timeout stops the rollout.

The temporary RBAC is necessary because Helm runs pre-install hooks before
normal chart resources. The normal RBAC remains part of the same Helm release
for post-install; pre-delete recreates the temporary identity so cleanup also
works after an interrupted installation.

Run `./demo/10-bootstrap.sh` once more. It verifies that an existing release is
not forced again and ends with `IDEMPOTENT RERUN PASS`.

## Act 3 — Day 2 version update

Each Day-2 script temporarily suspends the root Kustomization and release
delivery, changes only `releasePath`, pushes the open draft PR, waits for its
Flate workflow, resumes both reconciliation paths, and then forces the time
window for the live demo. Normal operation simply waits for the declared
schedule.

```sh
./demo/20-day2-version.sh
```

The release selects complete upgraded snapshots. For the focused assertion,
node-exporter changes chart `4.55.0 → 4.56.1` while its memory request stays
`32Mi`. NPD's wrapper chart version is unchanged, so install hooks do not run
again; the DaemonSet uses RollingUpdate with `maxUnavailable: 1`.

The script verifies the HelmRelease, the live DaemonSet, NPD readiness, and that
no rollout gate remains.

## Act 4 — Day 2 config update

```sh
./demo/30-day2-config.sh
```

This release keeps node-exporter chart `4.56.1` and changes only its memory
request from `32Mi` to `48Mi`.

The single long-lived draft PR compares its current head with `main`, so its
Flate output is cumulative from `.0` at this point. The script's runtime checks
isolate the actual `.1 → .3` transition by verifying that the chart stays at
`4.56.1` while the live DaemonSet memory becomes `48Mi`.

## Alternative final stage — component removal

Run this after `.1` **instead of** the `.3` configuration stage:

```sh
./demo/30-day2-remove-instead.sh
```

Release `.2` is an alternate successor of `.1`, not the next config stage.
Fluent Bit and the single NPD HelmRelease disappear. NPD's pre-delete hook
clears remaining rollout labels while its normal RBAC still exists; Helm then
removes the DaemonSet and RBAC together.

The script refuses `.3 → .2`, because that would also hide a node-exporter
configuration rollback inside the removal demonstration.

Cluster decommissioning is deliberately outside this live demo.
