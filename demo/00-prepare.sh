#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"
trap 'failed "$?" "$LINENO"' ERR
trap 'failed 130 "$LINENO"' INT TERM
parse_prepare_flags "$@"

header 'PREPARE — disposable branch, draft PR, and local tools'
require_repo
need gh
need helm
need kustomize
need python3
require_clean_git
require_kube_target
gh auth status >/dev/null

base_branch="${DEMO_BASE_BRANCH:-main}"
current_branch="$(git_demo branch --show-current)"
new_branch=0

case "${current_branch}" in
  codex/demo-*)
    demo_branch="${current_branch}"
    [ "$(sync_branch)" = "${demo_branch}" ] && \
      [ "$(provider_branch)" = "${demo_branch}" ] || \
      die "The current demo branch is not selected by the local cluster manifests"
    [ "$(current_release)" = './releases/management-26.08.0' ] || \
      die "Preparation is complete, but this branch has already advanced past the baseline"
    ;;
  *)
    [ "${current_branch}" = "${base_branch}" ] || \
      die "Start from '${base_branch}', or return to an already prepared codex/demo-* branch"
    git_demo fetch "${DEMO_REMOTE}" "${base_branch}"
    [ "$(git_demo rev-parse HEAD)" = "$(git_demo rev-parse "${DEMO_REMOTE}/${base_branch}")" ] || \
      die "Local ${base_branch} is not up to date; run git pull --ff-only first"
    demo_branch="${DEMO_BRANCH:-codex/demo-$(date -u +%Y%m%d-%H%M%S)}"
    case "${demo_branch}" in
      codex/demo-*) ;;
      *) die "DEMO_BRANCH must start with codex/demo-" ;;
    esac
    git_demo check-ref-format --branch "${demo_branch}" >/dev/null 2>&1 || \
      die "Invalid DEMO_BRANCH: ${demo_branch}"
    [ "${demo_branch}" != "${base_branch}" ] && \
      [ "${demo_branch}" != main ] && [ "${demo_branch}" != master ] || \
      die "The live demo must use a disposable branch, not ${demo_branch}"
    ! git_demo show-ref --verify --quiet "refs/heads/${demo_branch}" || \
      die "Local branch already exists: ${demo_branch}"
    remote_branch="$(git_demo ls-remote --heads "${DEMO_REMOTE}" \
      "refs/heads/${demo_branch}")"
    [ -z "${remote_branch}" ] || die "Remote branch already exists: ${demo_branch}"
    new_branch=1
    ;;
esac

expected_slug="$(repo_slug)"
actual_slug="$(remote_slug 2>/dev/null || true)"
[ "${actual_slug}" = "${expected_slug}" ] || \
  die "Git remote '${DEMO_REMOTE}' does not match ${expected_slug}"

live_ref="$(json_value "${FLUX_NAMESPACE}" "fluxinstance/${FLUX_INSTANCE}" \
  '.spec.sync.ref' || true)"
if [ -n "${live_ref}" ] && [ "${live_ref}" != "refs/heads/${demo_branch}" ]; then
  die "This Kind cluster already has Flux watching '${live_ref}'. Use a fresh disposable Kind cluster for Day 1."
fi

linux_nodes="$(kube get nodes -l kubernetes.io/os=linux -o name | wc -l | tr -d ' ')"
show_target "${demo_branch}"
printf 'Base branch: %s\nLinux Nodes: %s\n' "${base_branch}" "${linux_nodes}"
if [ "${linux_nodes}" -lt 2 ]; then
  printf 'NOTE: the flow works, but use 2+ Linux Nodes to make serial NPD rollout visible.\n'
fi
confirm

tmp_dir=""
cleanup_prepare() {
  if [ -n "${tmp_dir}" ] && [ -d "${tmp_dir}" ]; then
    rm -r "${tmp_dir}"
  fi
}
trap cleanup_prepare EXIT

step '1/4' 'Build and lint the remote-dependency wrapper in a temporary directory'
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/flux-demo-chart.XXXXXX")"
cp -R "${REPO_ROOT}/charts/node-problem-detector/2.4.1-r2" "${tmp_dir}/chart"
helm dependency build "${tmp_dir}/chart"
helm lint "${tmp_dir}/chart"
kustomize build --load-restrictor LoadRestrictionsNone \
  "${REPO_ROOT}/releases/management-26.08.0" >/dev/null

step '2/4' 'Prepare the local Ansible environment'
venv="${REPO_ROOT}/ansible/.venv"
if [ ! -x "${venv}/bin/ansible-playbook" ]; then
  python3 -m venv "${venv}"
fi
PIP_DISABLE_PIP_VERSION_CHECK=1 "${venv}/bin/pip" install -r \
  "${REPO_ROOT}/ansible/requirements.txt"
(
  cd "${REPO_ROOT}/ansible"
  "${venv}/bin/ansible-galaxy" collection install -r collections.yml
  "${venv}/bin/ansible-playbook" bootstrap.yml --syntax-check
)

step '3/4' 'Prepare and push the disposable demo branch'
if [ "${new_branch}" = 1 ]; then
  git_demo switch -c "${demo_branch}"
  replace_yaml_value "${FLUX_INSTANCE_FILE}" ref "refs/heads/${demo_branch}"
  replace_yaml_value "${DELIVERY_FILE}" includeBranch "^${demo_branch}$"
  replace_yaml_value "${DELIVERY_FILE}" releasePath './releases/management-26.08.0'

  git_demo diff --check
  changed="$(git_demo diff --name-only)"
  while IFS= read -r path; do
    case "${path}" in
      "clusters/${CLUSTER_NAME}/flux-instance.yaml"|"clusters/${CLUSTER_NAME}/delivery.yaml") ;;
      *) die "Preparation changed an unexpected file: ${path}" ;;
    esac
  done <<EOF
${changed}
EOF
  git_demo add -- "clusters/${CLUSTER_NAME}/flux-instance.yaml" \
    "clusters/${CLUSTER_NAME}/delivery.yaml"
  git_demo commit -m "demo: prepare ${CLUSTER_NAME} live branch"
  git_demo push -u "${DEMO_REMOTE}" "HEAD:refs/heads/${demo_branch}"
else
  git_demo push "${DEMO_REMOTE}" "HEAD:refs/heads/${demo_branch}"
fi
require_clean_git

step '4/4' 'Create the draft PR and wait for its Flate preview'
url="$(pr_url "${demo_branch}")"
if [ -z "${url}" ]; then
  url="$(gh pr create -R "${expected_slug}" --base "${base_branch}" \
    --head "${demo_branch}" --draft \
    --title "DO NOT MERGE: ${CLUSTER_NAME} live GitOps demo" \
    --body 'Disposable draft PR for the live GitOps demo. Do not merge it while the demo cluster is watching this branch.')"
fi
printf 'Draft PR: %s\n' "${url}"
sha="$(git_demo rev-parse HEAD)"
wait_for_preview "${sha}" "${demo_branch}"

printf '\nPREPARE PASS\nNext: ./demo/10-bootstrap.sh\n'
