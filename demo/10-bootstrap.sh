#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"
trap 'failed "$?" "$LINENO"' ERR
trap 'failed 130 "$LINENO"' INT TERM
parse_bootstrap_flags "$@"

header 'DAY 1 — Ansible bootstrap and serial NPD install'
require_repo
require_clean_git
branch="$(require_prepared_branch)"
require_kube_target
[ "$(current_release)" = './releases/management-26.08.0' ] || \
  die "Day 1 requires the management-26.08.0 baseline"

venv="${REPO_ROOT}/ansible/.venv"
[ -x "${venv}/bin/ansible-playbook" ] || die "Run ./demo/00-prepare.sh first"

live_ref="$(json_value "${FLUX_NAMESPACE}" "fluxinstance/${FLUX_INSTANCE}" \
  '.spec.sync.ref' || true)"
if [ -n "${live_ref}" ] && [ "${live_ref}" != "refs/heads/${branch}" ]; then
  die "Existing FluxInstance watches ${live_ref}, not refs/heads/${branch}"
fi

show_target "${branch}"
printf 'Release:    %s\n' "$(current_release)"
if [ "${DEMO_DRY_RUN}" = 1 ]; then
  (cd "${REPO_ROOT}/ansible" && "${venv}/bin/ansible-playbook" bootstrap.yml --syntax-check)
  printf 'DRY RUN PASS: bootstrap syntax is valid; the cluster was not changed.\n'
  exit 0
fi
confirm

had_release=0
before_force=""
before_exported_revision=""
before_flux_uid=""
before_flux_generation=""
before_operator_uid=""
before_operator_generation=""
if kube -n "${FLUX_NAMESPACE}" get "kustomization/${RELEASE_SYNC}" >/dev/null 2>&1; then
  had_release=1
  before_force="$(json_value "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" '.status.lastHandledForceAt')"
  before_exported_revision="$(json_value "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" '.status.lastExportedRevision')"
  before_flux_uid="$(json_value "${FLUX_NAMESPACE}" \
    "fluxinstance/${FLUX_INSTANCE}" '.metadata.uid')"
  before_flux_generation="$(json_value "${FLUX_NAMESPACE}" \
    "fluxinstance/${FLUX_INSTANCE}" '.metadata.generation')"
  before_operator_uid="$(json_value "${FLUX_NAMESPACE}" \
    deployment/flux-operator '.metadata.uid')"
  before_operator_generation="$(json_value "${FLUX_NAMESPACE}" \
    deployment/flux-operator '.metadata.generation')"
  { [ -n "${before_force}" ] || [ -n "${before_exported_revision}" ]; } && \
    [ -n "${before_flux_uid}" ] && \
    [ -n "${before_flux_generation}" ] && [ -n "${before_operator_uid}" ] && \
    [ -n "${before_operator_generation}" ] || \
    die "Could not capture the existing Flux objects for the idempotence check"
fi

step '1/3' 'Run the manifest-derived Ansible bootstrap'
run_bootstrap() {
  if [ -n "${FLUX_GITHUB_TOKEN:-}" ]; then
    (
      cd "${REPO_ROOT}/ansible"
      CLUSTER_NAME="${CLUSTER_NAME}" KUBECONFIG="${DEMO_KUBECONFIG}" \
        FLUX_GITHUB_TOKEN="${FLUX_GITHUB_TOKEN}" \
        "${venv}/bin/ansible-playbook" bootstrap.yml
    )
  else
    need gh
    token="$(gh auth token 2>/dev/null)"
    [ -n "${token}" ] || die "gh is logged in but did not return a token"
    (
      cd "${REPO_ROOT}/ansible"
      CLUSTER_NAME="${CLUSTER_NAME}" KUBECONFIG="${DEMO_KUBECONFIG}" \
        FLUX_GITHUB_TOKEN="${token}" \
        "${venv}/bin/ansible-playbook" bootstrap.yml
    )
    token=''
    unset token
  fi
}
run_bootstrap

step '2/3' 'Wait for the exact baseline commit and release'
sha="$(git_demo rev-parse HEAD)"
wait_ready 'FluxInstance' "${FLUX_NAMESPACE}" "fluxinstance/${FLUX_INSTANCE}"
wait_jsonpath 'generated baseline path' "${FLUX_NAMESPACE}" \
  "kustomization/${RELEASE_SYNC}" '.spec.path' './releases/management-26.08.0'
wait_contains 'baseline applied commit' "${FLUX_NAMESPACE}" \
  "kustomization/${RELEASE_SYNC}" '.status.lastAppliedRevision' "${sha}"
wait_ready 'baseline release' "${FLUX_NAMESPACE}" "kustomization/${RELEASE_SYNC}"

step '3/3' 'Verify node-exporter and the serial NPD rollout'
assert_node_exporter 4.55.0 32Mi default-26.08.0
assert_npd_ready

if [ "${had_release}" = 1 ]; then
  after_force="$(json_value "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" '.status.lastHandledForceAt')"
  [ "${after_force}" = "${before_force}" ] || \
    die "An idempotent bootstrap unexpectedly forced Day-2 delivery"
  [ "$(json_value "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.status.lastExportedRevision')" = "${before_exported_revision}" ] || \
    die "An idempotent bootstrap unexpectedly changed the exported release"
  [ "$(json_value "${FLUX_NAMESPACE}" "fluxinstance/${FLUX_INSTANCE}" \
    '.metadata.uid')" = "${before_flux_uid}" ] || \
    die "An idempotent bootstrap replaced the FluxInstance"
  [ "$(json_value "${FLUX_NAMESPACE}" "fluxinstance/${FLUX_INSTANCE}" \
    '.metadata.generation')" = "${before_flux_generation}" ] || \
    die "An idempotent bootstrap changed the FluxInstance"
  [ "$(json_value "${FLUX_NAMESPACE}" deployment/flux-operator \
    '.metadata.uid')" = "${before_operator_uid}" ] || \
    die "An idempotent bootstrap replaced the Flux Operator Deployment"
  [ "$(json_value "${FLUX_NAMESPACE}" deployment/flux-operator \
    '.metadata.generation')" = "${before_operator_generation}" ] || \
    die "An idempotent bootstrap changed the Flux Operator Deployment"
  printf '\nIDEMPOTENT RERUN PASS\n'
  printf 'Next: ./demo/20-day2-version.sh\n'
else
  printf '\nBOOTSTRAP PASS\n'
  printf 'Run this script once more to show idempotence.\n'
fi
