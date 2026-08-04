# 12-minute live demo

Use a disposable multi-Node cluster. Configure the repository URLs in
`clusters/local`, export the GitHub App values, and keep two terminals open.
Pause Node autoscaling and joins during the initial NPD install because the
pre-install hook gates the Node set that exists at that moment.
The demo assumes Linux Nodes; NPD targets Linux while the deliberately simple
pre-install command labels the complete Node set.

## Before the meeting

```sh
export KUBECONFIG=/path/to/demo.kubeconfig
export CLUSTER_NAME=local
export FLUX_GITHUB_APP_ID=...
export FLUX_GITHUB_APP_INSTALLATION_ID=...
export FLUX_GITHUB_APP_PRIVATE_KEY="$(< /secure/path/github-app.pem)"

cd ansible
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/ansible-galaxy collection install -r collections.yml
cd ..

helm dependency build charts/node-problem-detector/2.4.1-r1
helm lint charts/node-problem-detector/2.4.1-r1
kustomize build --load-restrictor LoadRestrictionsNone \
  releases/management-26.08.0 >/dev/null
```

Prepare release-pointer changes from `management-26.08.0` to `.1`, then `.3`.
Show the Flate results produced by `.github/workflows/preview.yaml`; there is no
custom preview application.

## 0:00–2:00 — repository model

Show these four files:

1. `clusters/local/delivery.yaml` — one release pointer and delivery window.
2. `releases/management-26.08.0/kustomization.yaml` — direct snapshot list.
3. `components/prometheus/demo-26.08.0.yaml` — one complete component snapshot.
4. `components/node-problem-detector/demo-26.08.0.yaml` — one wrapper release.

The component filename is its immutable `VARIANT-YY.MM.PATCH` identifier. Chart
version and values are together; there are no separate version/settings patches.

## 2:00–7:00 — Day 1 and serial DaemonSet install

```sh
cd ansible
.venv/bin/ansible-playbook bootstrap.yml
cd ..
```

Keep this visible in the second terminal:

```sh
watch -n 2 'kubectl get nodes -L platform.example.io/npd-rollout-blocked; \
kubectl -n node-problem-detector get jobs,daemonsets,pods -o wide'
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

## Promotion command

For each next stage, change only `releasePath`, merge after the Flate preview,
and force the time window for the live demonstration:

```sh
flux-operator reconcile rsip release-window -n flux-system --force
flux get kustomizations -n flux-system --watch
```

Normal operation omits `--force`; the provider advances during its configured
window.

## 7:00–9:00 — Day 2 version update

Select:

```yaml
releasePath: ./releases/management-26.08.1
```

The release selects complete upgraded snapshots. For the focused assertion,
node-exporter changes chart `4.55.0 → 4.56.1` while its memory request stays
`32Mi`. NPD's wrapper chart version is unchanged, so install hooks do not run
again; the DaemonSet uses RollingUpdate with `maxUnavailable: 1`.

```sh
flux get helmreleases -A
kubectl -n monitoring get helmrelease node-exporter \
  -o jsonpath='{.spec.chart.spec.version}{" "}{.spec.values.resources.requests.memory}{"\n"}'
kubectl -n node-problem-detector rollout status daemonset/node-problem-detector
```

## 9:00–11:00 — Day 2 config update

Select:

```yaml
releasePath: ./releases/management-26.08.3
```

This release keeps node-exporter chart `4.56.1` and changes only its memory
request from `32Mi` to `48Mi`.

```sh
kubectl -n monitoring get helmrelease node-exporter \
  -o jsonpath='{.spec.chart.spec.version}{" "}{.spec.values.resources.requests.memory}{"\n"}'
kubectl -n monitoring rollout status daemonset/node-exporter
```

## 11:00–12:00 — optional component removal

Select:

```yaml
releasePath: ./releases/management-26.08.2
```

Release `.2` is an alternate successor of `.1`, not the next config stage.
Fluent Bit and the single NPD HelmRelease disappear. NPD's pre-delete hook
clears remaining rollout labels while its normal RBAC still exists; Helm then
removes the DaemonSet and RBAC together.

```sh
flux get helmreleases -A
kubectl get nodes -L platform.example.io/npd-rollout-blocked
```

Cluster decommissioning is deliberately outside this live demo.
