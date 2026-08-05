# Lifecycle

## Day 1 — bootstrap

Ansible assumes the Kubernetes API, CNI, and DNS already work. The checked-in
platform and cluster manifests are its source of truth: the role reads the
operator chart coordinates, Helm release identity, FluxInstance identity,
credential name, and delivery object names from those files.

On the first run Ansible installs Flux Operator, creates the Git credential
Secret, and applies the cluster's exact FluxInstance. The credential may use a
GitHub App or token-based basic auth and is never stored in Git. The
Git-managed HelmRelease uses
the same Helm identity and adopts the operator release. If the generated release
Kustomization does not yet exist, Ansible forces the scheduled provider once.

Reruns may rotate the GitHub App credential, but do not upgrade Helm, replace an
existing FluxInstance, or force another release. Flux and the operator own all
later reconciliation.

## Day 2 — release change

A cluster selects one flat release path:

```yaml
releasePath: ./releases/management-26.08.1
```

The scheduled provider exports this path together with the current `main`
commit. That commit is runtime delivery state, not a hand-maintained pin.

Each release is one Kustomization containing direct references such as:

```yaml
resources:
  - ../../components/prerequisites.yaml
  - ../../components/cert-manager/ha-26.08.1.yaml
  - ../../components/node-exporter/default-26.08.1.yaml
```

Every component file is a complete HelmRelease snapshot: chart version, values,
timeouts, and remediation are readable in one place. Rollback means selecting
the prior release path in Git. Components still reconcile independently, so a
multi-component release is not transactional.

Pull requests are rendered by Flate through `preview/`. CI resolves the remote
NPD dependency temporarily, reads the base and head cluster pointers, and shows
the resulting object diff in a sticky pull-request comment, job summary, and
downloadable artifact without Kubernetes credentials.

The focused Day-2 test uses node-exporter:

1. `management-26.08.0 → management-26.08.1` changes its chart from `4.55.0`
   to `4.56.1` while retaining the `32Mi` memory request.
2. `management-26.08.1 → management-26.08.3` keeps chart `4.56.1` and changes
   only the memory request from `32Mi` to `48Mi`.

`management-26.08.2` and `.3` are alternative successors of `.1`: `.2` is the
removal example, while `.3` is the config-only example.

## Node-problem-detector first installation

NPD uses a small wrapper around the upstream Delivery Hero chart:

1. Temporary pre-install RBAC is created for the hook Job.
2. The Job labels the current Node set with
   `platform.example.io/npd-rollout-blocked=true`.
3. Required `DoesNotExist` affinity gives the DaemonSet zero eligible Nodes.
4. Helm installs normal NPD resources and rollout RBAC.
5. The post-install Job removes the label from sorted Nodes one by one.
6. A NotReady Node is unlocked without waiting; a Ready Node waits up to two
   minutes for its NPD Pod.
7. A successful Pod resets the consecutive-failure count. One timeout is
   tolerated; a second consecutive timeout stops the hook with later Nodes
   still gated.

There is no recovery controller or CronJob. A pre-delete hook recreates the
temporary hook identity and removes every remaining gate with `kubectl label`,
so cleanup still works if installation failed before normal resources existed.
Kubernetes RBAC still requires the `patch` verb because that is the API
operation used by `kubectl label`.

Day-2 NPD changes do not rerun install hooks. The DaemonSet uses RollingUpdate
with `maxUnavailable: 1`.

## Component removal

Removal is another release selection. `management-26.08.2` omits Fluent Bit and
NPD. Flux prunes their HelmReleases; NPD's pre-delete hook clears any remaining
Node labels before Helm removes the DaemonSet and its RBAC as one release.

Cert-manager CRDs retain the chart's keep policy. Destructive CRD, PVC,
infrastructure, and cluster decommission workflows are intentionally outside
this live demo.

If hooks must be bypassed during an approved break-glass uninstall, clear the
dedicated gate manually:

```sh
kubectl label nodes --all platform.example.io/npd-rollout-blocked-
```

## Demo smoke checklist

Before presenting changes to bootstrap or NPD, use a disposable multi-Node,
Linux-only cluster and check this short lifecycle once:

1. Bootstrap an empty cluster, rerun Ansible, and confirm the operator release
   and FluxInstance were not replaced and delivery was not forced again.
2. Observe the initial labels disappear in Node-name order and each Ready
   Node's NPD Pod become Ready before the next Ready Node is unlocked.
3. Start with one NotReady Node and confirm it is unlocked without a Pod wait.
4. Exercise the hook failure budget: one Pod timeout may be followed by a
   success, which resets the counter; two consecutive timeouts stop with later
   Nodes still gated.
5. Select `management-26.08.1` and confirm node-exporter changes chart version
   while its `32Mi` memory request is unchanged.
6. Select `management-26.08.3` and confirm node-exporter keeps the same chart
   version while its memory request changes to `48Mi`.
7. Select `management-26.08.2` and confirm no gate label, NPD Helm release, or
   NPD rollout RBAC remains.

This remains an operator-run smoke check for the live demo rather than a second
test framework in the repository.
