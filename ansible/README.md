# Ansible bootstrap boundary

Ansible is used only for the first Flux installation and Git credential
rotation. It expects `helm` and a working `KUBECONFIG` on the runner.

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/ansible-galaxy collection install -r collections.yml

CLUSTER_NAME=local .venv/bin/ansible-playbook bootstrap.yml
```

For a local demo, set `FLUX_GITHUB_TOKEN` to a read-only repository token. The
same role also accepts the three `FLUX_GITHUB_APP_*` variables. Token values are
used only in the Kubernetes Secret and are protected by `no_log`. Match the
credential to the selected FluxInstance: `local` uses `provider: generic` with a
token, while `edge` demonstrates `provider: github` with a GitHub App.

The checked-in manifests are the source of truth. The bootstrap role reads the
operator chart, version, release identity, namespace, and values from
`platform/flux`; it reads the FluxInstance, credential, delivery provider, and
generated release names from the selected cluster and the shared ResourceSet.
Conflicting manifests fail validation rather than being overridden by Ansible.

On the first run, Ansible installs the declared Flux Operator release, creates
the Git credential Secret, creates the declared FluxInstance, and forces initial
delivery if the generated release Kustomization has never appeared. On reruns,
it may rotate the credential, but it does not upgrade the operator, replace the
FluxInstance, or force an existing Day-2 release. The provider's exported
revision and handled-force status make that one-time guard durable even if a
generated object is later removed. Flux owns those changes.
