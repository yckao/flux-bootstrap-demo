# Flux add-on demo

This repository demonstrates a small multi-cluster add-on manager built with
Flux Operator, Flux, Helm, Kustomize, and Ansible. It is intentionally a live
demo, not a production platform framework.

The mental model has four steps:

1. Ansible reads the checked-in Flux manifests and performs the first install.
2. Each cluster reconciles its own flat directory under `clusters/`.
3. A scheduled Flux Operator input provider selects a release and Git commit.
4. One release Kustomization lists complete component snapshots.

```text
ansible/                         Day-1 bootstrap only
platform/flux/                   Flux and operator source of truth
charts/node-problem-detector/    small wrapper chart
components/<name>/               complete HelmRelease snapshots
releases/<type>-<version>/       one Kustomization per release
clusters/<name>/                 flat per-cluster configuration
preview/                         isolated Flate targets for pull requests
demo/                            numbered presenter scripts
docs/                            demo and lifecycle notes
```

## Presenter scripts

The `demo/` directory is a cue card you can execute. It prepares a disposable
`codex/demo-*` branch and draft PR, waits for the existing Flate workflow, runs
the token-safe Ansible bootstrap, promotes the release pointer, forces the
scheduled window for the demonstration, and verifies each result.

```sh
./demo/00-prepare.sh
./demo/10-bootstrap.sh
./demo/10-bootstrap.sh
./demo/20-day2-version.sh
./demo/30-day2-config.sh
```

Use `./demo/90-status.sh --watch` in a second terminal. Component removal is an
alternative final branch from `.1`, exposed as
`./demo/30-day2-remove-instead.sh`; it is intentionally not allowed after the
`.3` configuration update. The scripts never display credentials or read a
Kubernetes Secret.

## Component snapshots and releases

A component snapshot is a complete HelmRelease named
`<VARIANT>-<YY>.<MM>.<PATCH>.yaml`. It contains the chart version and values
together, so understanding a release does not require combining a base with
separate version and settings patches.

| Release | What changes |
| --- | --- |
| `management-26.08.0` | Install cert-manager, Fluent Bit, node-exporter, Prometheus, and NPD |
| `management-26.08.1` | Select upgraded snapshots; node-exporter demonstrates a chart-version update |
| `management-26.08.2` | Alternate successor to `.1` that removes Fluent Bit and NPD |
| `management-26.08.3` | Alternate successor to `.1` that changes only node-exporter memory, not its chart version |
| `workload-26.08.0` | Initial workload add-ons without the central Prometheus server |
| `workload-26.08.1` | Upgraded workload snapshots |

`clusters/local` selects a management release and `clusters/edge` demonstrates
a second cluster selecting a workload release. Prometheus declares its
dependency on node-exporter directly in its HelmRelease.

For the Day-2 demo, follow `.0 → .1 → .3`. On node-exporter, `.0 → .1`
changes chart `4.55.0 → 4.56.1` while memory remains `32Mi`; `.1 → .3`
keeps chart `4.56.1` and changes memory `32Mi → 48Mi`. Release `.2` remains
the independent component-removal branch.

Bootstrap accepts either a GitHub App credential or a token-based basic-auth
credential. Both use the same manifest-derived Secret name and remain outside
Git.

## Node-by-node DaemonSet installation

The NPD wrapper uses Delivery Hero's upstream chart as a remote dependency.
Its `pre-install` hook labels the current Node set before Helm applies the
DaemonSet. Required `DoesNotExist` affinity initially makes every Node
ineligible.

The `post-install` hook sorts the Nodes and removes the gate one Node at a time.
It waits for the NPD Pod only when that Node is currently Ready. A successful
Pod resets the failure counter; one timeout is tolerated, while two consecutive
timeouts stop the rollout. The `pre-delete` hook removes any remaining gates.

Only install uses the hooks. Day-2 changes use the DaemonSet's native
`RollingUpdate` strategy with `maxUnavailable: 1`.

## Pull-request preview

Pull requests use [Flate](https://github.com/home-operations/flate) directly;
there is no repository-specific preview renderer. CI temporarily resolves the
NPD chart dependency, validates each preview target, and renders the base-to-head
diff. The complete output remains in the job summaries and downloadable
artifacts, while a bounded sticky comment keeps the latest result visible in the
pull-request Conversation. Fork pull requests stay read-only and use the
summaries and artifacts only. A small separate job checks the flat-path,
snapshot, and hook contracts without rendering its own preview.

```sh
preview_root="$(mktemp -d)"
cp preview/local/release.yaml "$preview_root/release.yaml"
yq -i '.spec.path = "./source/" + (.spec.path | sub("^\\./"; ""))' "$preview_root/release.yaml"
mkdir "$preview_root/source"
cp -R components releases "$preview_root/source/"
cp -R charts "$preview_root/"
helm dependency build "$preview_root/charts/node-problem-detector/2.4.1-r2"
flate test all --path "$preview_root" --restrict-egress
```

The `preview/` directory is CI-only and is never reconciled by a cluster.
`preview/local` and `preview/edge` follow their cluster release pointers, while
`preview/candidate` can show an unassigned release.

See [the executable cue card](demo/README.md), [the live-demo narration](docs/demo.md),
and [the lifecycle notes](docs/lifecycle.md).
