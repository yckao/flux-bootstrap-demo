#!/usr/bin/env bash

# Shared by the numbered demo steps and tied to the checked-in local objects.

set +x
umask 077

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "${DEMO_DIR}/.." && pwd -P)"
CLUSTER_NAME="${CLUSTER_NAME:-local}"
DEMO_CONTEXT="${DEMO_CONTEXT:-kind-kind}"
DEMO_REMOTE="${DEMO_REMOTE:-origin}"
DEMO_TIMEOUT="${DEMO_TIMEOUT:-30m}"
DEMO_PREVIEW_TIMEOUT_SECONDS="${DEMO_PREVIEW_TIMEOUT_SECONDS:-600}"
DEMO_YES="${DEMO_YES:-0}"
DEMO_DRY_RUN=0
DEMO_SKIP_PREVIEW=0
DEMO_EDIT_ACTIVE=0
DEMO_EDIT_BACKUP=""
DEMO_EDIT_PATH=""
DEMO_DELIVERY_SUSPENDED=0
DEMO_ROOT_SUSPENDED=0

FLUX_NAMESPACE=flux-system
FLUX_INSTANCE=flux
ROOT_SYNC=flux-system
RELEASE_PROVIDER=release-window
RELEASE_SYNC=cluster-release
NPD_GATE_KEY=platform.example.io/npd-rollout-blocked

CLUSTER_DIR="${REPO_ROOT}/clusters/${CLUSTER_NAME}"
FLUX_INSTANCE_FILE="${CLUSTER_DIR}/flux-instance.yaml"
DELIVERY_FILE="${CLUSTER_DIR}/delivery.yaml"

if [ -n "${KUBECONFIG:-}" ]; then
  DEMO_KUBECONFIG="${KUBECONFIG}"
elif [ -n "${HOME:-}" ]; then
  DEMO_KUBECONFIG="${HOME}/.kube/config"
else
  DEMO_KUBECONFIG=""
fi

recover_failed_stage() {
  if [ "${DEMO_EDIT_ACTIVE}" = 1 ]; then
    relative_path=${DEMO_EDIT_PATH#${REPO_ROOT}/}
    git -C "${REPO_ROOT}" restore --staged -- "${relative_path}" >/dev/null 2>&1 || true
    cp "${DEMO_EDIT_BACKUP}" "${DEMO_EDIT_PATH}" 2>/dev/null || true
    rm -f "${DEMO_EDIT_BACKUP}" >/dev/null 2>&1 || true
    DEMO_EDIT_ACTIVE=0
    printf 'The uncommitted release-pointer edit was rolled back.\n' >&2
  fi
  if [ "${DEMO_ROOT_SUSPENDED}" = 1 ] || \
     [ "${DEMO_DELIVERY_SUSPENDED}" = 1 ]; then
    printf 'Root sync and/or release delivery may remain suspended. Inspect status, fix the error, and rerun this same stage.\n' >&2
  fi
}

die() {
  recover_failed_stage
  printf '\nERROR: %s\n' "$*" >&2
  exit 1
}

failed() {
  status=$1
  line=$2
  recover_failed_stage
  printf '\nSTOPPED at line %s (exit %s). No committed change was reset.\n' \
    "${line}" "${status}" >&2
  printf 'Inspect safely with: ./demo/90-status.sh\n' >&2
  printf 'Inspect Git with: git status --short\n' >&2
  exit "${status}"
}

header() {
  printf '\n============================================================\n%s\n' "$1"
  printf '============================================================\n'
}

step() {
  printf '\n[%s] %s\n' "$1" "$2"
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

git_demo() {
  git -C "${REPO_ROOT}" "$@"
}

kube() {
  kubectl --kubeconfig "${DEMO_KUBECONFIG}" --context "${DEMO_CONTEXT}" "$@"
}

parse_stage_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) DEMO_YES=1 ;;
      --dry-run) DEMO_DRY_RUN=1 ;;
      --skip-preview) DEMO_SKIP_PREVIEW=1 ;;
      -h|--help)
        printf 'Options: --yes --dry-run --skip-preview\n'
        exit 0
        ;;
      *) die "Unknown option: $1" ;;
    esac
    shift
  done
}

parse_prepare_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) DEMO_YES=1 ;;
      --skip-preview) DEMO_SKIP_PREVIEW=1 ;;
      -h|--help)
        printf 'Options: --yes --skip-preview\n'
        exit 0
        ;;
      *) die "Unknown option: $1" ;;
    esac
    shift
  done
}

parse_bootstrap_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) DEMO_YES=1 ;;
      --dry-run) DEMO_DRY_RUN=1 ;;
      -h|--help)
        printf 'Options: --yes --dry-run\n'
        exit 0
        ;;
      *) die "Unknown option: $1" ;;
    esac
    shift
  done
}

require_repo() {
  need git
  [ "${CLUSTER_NAME}" = local ] || \
    die "The numbered presenter flow targets clusters/local"
  [ -f "${FLUX_INSTANCE_FILE}" ] || die "Unknown cluster: ${CLUSTER_NAME}"
  [ -f "${DELIVERY_FILE}" ] || die "Missing ${DELIVERY_FILE#${REPO_ROOT}/}"
  [ "$(git_demo rev-parse --show-toplevel 2>/dev/null || true)" = "${REPO_ROOT}" ] || \
    die "Run this from the flux-bootstrap-demo working tree"
}

require_clean_git() {
  [ -z "$(git_demo status --porcelain=v1 --untracked-files=all)" ] || \
    die "The Git worktree is not clean. Commit or move those changes first."
}

sync_branch() {
  sed -n 's/^    ref: refs\/heads\///p' "${FLUX_INSTANCE_FILE}"
}

provider_branch() {
  value="$(sed -n 's/^    includeBranch: //p' "${DELIVERY_FILE}")"
  value=${value#^}
  value=${value%$}
  printf '%s\n' "${value}"
}

current_release() {
  sed -n 's/^    releasePath: //p' "${DELIVERY_FILE}"
}

repo_slug() {
  sed -n 's#^    url: https://github.com/##p' "${FLUX_INSTANCE_FILE}"
}

remote_slug() {
  remote_url="$(git_demo remote get-url "${DEMO_REMOTE}" 2>/dev/null || true)"
  case "${remote_url}" in
    git@github.com:*) slug=${remote_url#git@github.com:} ;;
    ssh://git@github.com/*) slug=${remote_url#ssh://git@github.com/} ;;
    https://github.com/*) slug=${remote_url#https://github.com/} ;;
    *) return 1 ;;
  esac
  slug=${slug%/}
  slug=${slug%.git}
  printf '%s\n' "${slug}"
}

require_prepared_branch() {
  branch="$(sync_branch)"
  [ -n "${branch}" ] || die "FluxInstance must select refs/heads/<branch>"
  case "${branch}" in
    codex/demo-*) ;;
    *) die "Run ./demo/00-prepare.sh to create a disposable codex/demo-* branch" ;;
  esac
  git_demo check-ref-format --branch "${branch}" >/dev/null 2>&1 || \
    die "Invalid sync branch: ${branch}"
  [ "$(provider_branch)" = "${branch}" ] || \
    die "FluxInstance ref and release-window branch filter do not agree"
  [ "$(git_demo branch --show-current)" = "${branch}" ] || \
    die "Checkout the prepared branch '${branch}' first"
  git_demo remote get-url "${DEMO_REMOTE}" >/dev/null 2>&1 || \
    die "Git remote '${DEMO_REMOTE}' does not exist"
  [ "$(remote_slug)" = "$(repo_slug)" ] || \
    die "Git remote '${DEMO_REMOTE}' does not match $(repo_slug)"
  printf '%s\n' "${branch}"
}

require_kube_target() {
  need kubectl
  [ -n "${DEMO_KUBECONFIG}" ] && [ -f "${DEMO_KUBECONFIG}" ] || \
    die "Set KUBECONFIG to one readable demo kubeconfig"
  current_context="$(kubectl --kubeconfig "${DEMO_KUBECONFIG}" \
    config current-context 2>/dev/null || true)"
  [ "${current_context}" = "${DEMO_CONTEXT}" ] || \
    die "Current context is '${current_context}', expected '${DEMO_CONTEXT}'. No context was changed."
  case "${DEMO_CONTEXT}" in
    kind-*) ;;
    *)
      [ "${DEMO_ALLOW_NON_KIND:-0}" = 1 ] || \
        die "Refusing non-Kind context '${DEMO_CONTEXT}'"
      ;;
  esac
  kube --request-timeout=10s get --raw=/readyz >/dev/null || \
    die "Cannot reach the Kubernetes API for '${DEMO_CONTEXT}'"
}

show_target() {
  branch=$1
  printf 'Cluster:    %s\nContext:    %s\nRepository: %s\nBranch:     %s\n' \
    "${CLUSTER_NAME}" "${DEMO_CONTEXT}" "$(repo_slug)" "${branch}"
}

confirm() {
  [ "${DEMO_YES}" = 1 ] && return 0
  [ -r /dev/tty ] || die "Re-run with --yes after reviewing the target"
  printf '\nPress Enter to continue, or Ctrl-C to stop: ' >/dev/tty
  IFS= read -r reply </dev/tty || die "Confirmation cancelled"
}

replace_yaml_value() {
  file=$1
  key=$2
  value=$3
  tmp="$(mktemp "${TMPDIR:-/tmp}/flux-demo-edit.XXXXXX")"
  if ! awk -v key="${key}" -v value="${value}" '
    $1 == key ":" {
      print substr($0, 1, index($0, key) - 1) key ": " value
      count++
      next
    }
    { print }
    END { if (count != 1) exit 42 }
  ' "${file}" >"${tmp}"; then
    rm -f "${tmp}"
    die "Expected exactly one '${key}' in ${file#${REPO_ROOT}/}"
  fi
  if ! cmp -s "${file}" "${tmp}"; then
    cp "${tmp}" "${file}"
  fi
  rm -f "${tmp}"
}

begin_delivery_edit() {
  DEMO_EDIT_PATH="${DELIVERY_FILE}"
  DEMO_EDIT_BACKUP="$(mktemp "${TMPDIR:-/tmp}/flux-demo-backup.XXXXXX")"
  cp "${DEMO_EDIT_PATH}" "${DEMO_EDIT_BACKUP}"
  DEMO_EDIT_ACTIVE=1
}

finish_delivery_edit() {
  rm -f "${DEMO_EDIT_BACKUP}"
  DEMO_EDIT_ACTIVE=0
  DEMO_EDIT_BACKUP=""
  DEMO_EDIT_PATH=""
}

validate_release() {
  release=$1
  case "${release}" in
    ./releases/*) ;;
    *) die "Invalid release path: ${release}" ;;
  esac
  case "${release}" in
    *..*) die "Invalid release path: ${release}" ;;
  esac
  release_dir="${REPO_ROOT}/${release#./}"
  [ -f "${release_dir}/kustomization.yaml" ] || die "Missing release: ${release}"
  kustomize build --load-restrictor LoadRestrictionsNone "${release_dir}" >/dev/null
}

pr_url() {
  gh pr list -R "$(repo_slug)" --head "$1" --state open \
    --json url --jq '.[0].url' 2>/dev/null || true
}

delivery_annotation() {
  json_value "${FLUX_NAMESPACE}" "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.metadata.annotations.fluxcd\.controlplane\.io/reconcile'
}

suspend_delivery() {
  suspend_root
  kube -n "${FLUX_NAMESPACE}" annotate \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    'fluxcd.controlplane.io/reconcile=disabled' --overwrite >/dev/null
  DEMO_DELIVERY_SUSPENDED=1
  wait_jsonpath 'release delivery suspended for preview' "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.metadata.annotations.fluxcd\.controlplane\.io/reconcile' 'disabled'
}

suspend_root() {
  kube -n "${FLUX_NAMESPACE}" patch "kustomization/${ROOT_SYNC}" \
    --type=merge --patch '{"spec":{"suspend":true}}' >/dev/null
  DEMO_ROOT_SUSPENDED=1
  wait_jsonpath 'root reconciliation suspended for preview' "${FLUX_NAMESPACE}" \
    "kustomization/${ROOT_SYNC}" '.spec.suspend' 'true'
}

resume_root() {
  kube -n "${FLUX_NAMESPACE}" patch "kustomization/${ROOT_SYNC}" \
    --type=merge --patch '{"spec":{"suspend":false}}' >/dev/null
  wait_jsonpath 'root reconciliation resumed after preview' "${FLUX_NAMESPACE}" \
    "kustomization/${ROOT_SYNC}" '.spec.suspend' 'false'
  DEMO_ROOT_SUSPENDED=0
}

resume_delivery() {
  kube -n "${FLUX_NAMESPACE}" annotate \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    'fluxcd.controlplane.io/reconcile=enabled' --overwrite >/dev/null
  wait_jsonpath 'release delivery resumed after preview' "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.metadata.annotations.fluxcd\.controlplane\.io/reconcile' 'enabled'
  DEMO_DELIVERY_SUSPENDED=0
}

assert_preview_suspended() {
  if [ "${DEMO_ROOT_SUSPENDED}" = 1 ] && \
     [ "$(json_value "${FLUX_NAMESPACE}" \
       "kustomization/${ROOT_SYNC}" '.spec.suspend')" != true ]; then
    DEMO_ROOT_SUSPENDED=0
    die "Root reconciliation resumed before preview completed"
  fi
  if [ "${DEMO_DELIVERY_SUSPENDED}" = 1 ] && \
     [ "$(delivery_annotation)" != disabled ]; then
    DEMO_DELIVERY_SUSPENDED=0
    die "Release delivery suspension was removed before preview completed"
  fi
}

wait_for_preview() {
  sha=$1
  branch=$2
  [ "${DEMO_SKIP_PREVIEW}" = 1 ] && {
    printf 'Preview wait skipped by request.\n'
    return 0
  }

  case "${DEMO_PREVIEW_TIMEOUT_SECONDS}" in
    ''|*[!0-9]*) die "DEMO_PREVIEW_TIMEOUT_SECONDS must be an integer" ;;
  esac
  deadline=$((SECONDS + DEMO_PREVIEW_TIMEOUT_SECONDS))
  run_id=""
  printf 'Waiting for Flate Preview %.12s' "${sha}"
  while [ -z "${run_id}" ]; do
    assert_preview_suspended
    run_id="$(gh run list -R "$(repo_slug)" --workflow Preview \
      --branch "${branch}" --commit "${sha}" --event pull_request --limit 1 \
      --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
    [ -n "${run_id}" ] && break
    [ "${SECONDS}" -lt "${deadline}" ] || die "Preview workflow did not start"
    printf '.'
    sleep 3
  done
  printf '\n'
  run_url="$(gh run view "${run_id}" -R "$(repo_slug)" --json url --jq .url)"
  printf 'Preview run: %s\nWaiting for completion' "${run_url}"
  while :; do
    assert_preview_suspended
    run_status="$(gh run view "${run_id}" -R "$(repo_slug)" \
      --json status --jq .status)"
    if [ "${run_status}" = completed ]; then
      conclusion="$(gh run view "${run_id}" -R "$(repo_slug)" \
        --json conclusion --jq .conclusion)"
      [ "${conclusion}" = success ] || die "Preview ${conclusion}: ${run_url}"
      assert_preview_suspended
      printf ' passed\n'
      return 0
    fi
    [ "${SECONDS}" -lt "${deadline}" ] || die "Preview timed out: ${run_url}"
    printf '.'
    sleep 5
  done
}

json_value() {
  namespace=$1
  resource=$2
  path=$3
  if [ -n "${namespace}" ]; then
    kube -n "${namespace}" get "${resource}" -o "jsonpath={${path}}" 2>/dev/null || true
  else
    kube get "${resource}" -o "jsonpath={${path}}" 2>/dev/null || true
  fi
}

wait_contains() {
  description=$1
  namespace=$2
  resource=$3
  path=$4
  wanted=$5
  deadline=$((SECONDS + 1800))
  printf 'Waiting: %s' "${description}"
  while :; do
    actual="$(json_value "${namespace}" "${resource}" "${path}")"
    case "${actual}" in
      *"${wanted}"*) printf ' ready\n'; return 0 ;;
    esac
    [ "${SECONDS}" -lt "${deadline}" ] || \
      die "Timed out waiting for ${description}; last value '${actual}'"
    printf '.'
    sleep 5
  done
}

wait_jsonpath() {
  description=$1
  namespace=$2
  resource=$3
  path=$4
  wanted=$5
  printf 'Waiting: %s\n' "${description}"
  kube -n "${namespace}" wait "${resource}" \
    --for="jsonpath={${path}}=${wanted}" --timeout="${DEMO_TIMEOUT}"
}

wait_ready() {
  description=$1
  namespace=$2
  resource=$3
  printf 'Waiting: %s\n' "${description}"
  kube -n "${namespace}" wait "${resource}" \
    --for=condition=ready --timeout="${DEMO_TIMEOUT}"
}

wait_absent() {
  namespace=$1
  resource=$2
  if [ -n "${namespace}" ]; then
    found="$(kube -n "${namespace}" get "${resource}" \
      --ignore-not-found -o name)"
    [ -n "${found}" ] || return 0
    kube -n "${namespace}" wait "${resource}" --for=delete --timeout="${DEMO_TIMEOUT}"
  else
    found="$(kube get "${resource}" --ignore-not-found -o name)"
    [ -n "${found}" ] || return 0
    kube wait "${resource}" --for=delete --timeout="${DEMO_TIMEOUT}"
  fi
}

reconcile_release() {
  sha=$1
  target=$2
  token="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  assert_preview_suspended
  kube -n "${FLUX_NAMESPACE}" annotate "gitrepository/${ROOT_SYNC}" \
    "reconcile.fluxcd.io/requestedAt=${token}" --overwrite >/dev/null
  wait_contains "root source commit" "${FLUX_NAMESPACE}" \
    "gitrepository/${ROOT_SYNC}" '.status.artifact.revision' "${sha}"

  resume_root
  kube -n "${FLUX_NAMESPACE}" annotate "kustomization/${ROOT_SYNC}" \
    "reconcile.fluxcd.io/requestedAt=${token}" --overwrite >/dev/null
  wait_contains "root applied commit" "${FLUX_NAMESPACE}" \
    "kustomization/${ROOT_SYNC}" '.status.lastAppliedRevision' "${sha}"
  wait_ready "root Kustomization" "${FLUX_NAMESPACE}" "kustomization/${ROOT_SYNC}"
  wait_jsonpath "live release pointer" "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.spec.defaultValues.releasePath' "${target}"

  resume_delivery
  token="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  kube -n "${FLUX_NAMESPACE}" annotate \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    "reconcile.fluxcd.io/requestedAt=${token}" \
    "reconcile.fluxcd.io/forceAt=${token}" --overwrite >/dev/null
  wait_jsonpath "forced demo delivery" "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" \
    '.status.lastHandledForceAt' "${token}"
  wait_jsonpath "commit-pinned release source" "${FLUX_NAMESPACE}" \
    "gitrepository/${RELEASE_SYNC}" '.spec.ref.commit' "${sha}"

  kube -n "${FLUX_NAMESPACE}" annotate "gitrepository/${RELEASE_SYNC}" \
    "reconcile.fluxcd.io/requestedAt=${token}" --overwrite >/dev/null
  wait_contains "release source artifact" "${FLUX_NAMESPACE}" \
    "gitrepository/${RELEASE_SYNC}" '.status.artifact.revision' "${sha}"
  wait_jsonpath "generated release path" "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}" '.spec.path' "${target}"
  generation="$(json_value "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}" '.metadata.generation')"
  [ -n "${generation}" ] || die "Generated release Kustomization has no generation"
  kube -n "${FLUX_NAMESPACE}" annotate "kustomization/${RELEASE_SYNC}" \
    "reconcile.fluxcd.io/requestedAt=${token}" --overwrite >/dev/null
  wait_jsonpath "release generation observed" "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}" '.status.observedGeneration' "${generation}"
  wait_contains "release applied commit" "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}" '.status.lastAppliedRevision' "${sha}"
  wait_ready "release Kustomization" "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}"
}

promote_release() {
  expected=$1
  target=$2
  message=$3

  require_repo
  need gh
  need kustomize
  require_clean_git
  branch="$(require_prepared_branch)"
  require_kube_target
  preview="$(pr_url "${branch}")"
  if [ -z "${preview}" ]; then
    [ "${DEMO_DRY_RUN}" = 1 ] || \
      die "No open PR for '${branch}'; run ./demo/00-prepare.sh"
    preview='(not created; dry-run only)'
  fi

  current="$(current_release)"
  if [ "${current}" != "${expected}" ] && [ "${current}" != "${target}" ]; then
    die "Expected ${expected}, but ${CLUSTER_NAME} selects ${current}"
  fi
  validate_release "${target}"
  show_target "${branch}"
  printf 'Release:    %s -> %s\nPreview:    %s\n' "${current}" "${target}" "${preview}"

  [ "${DEMO_DRY_RUN}" = 0 ] || {
    printf 'DRY RUN PASS: nothing was changed.\n'
    return 0
  }
  confirm

  step '1/4' 'Suspend root and release delivery, then commit and push the one-line pointer'
  suspend_delivery
  if [ "${current}" != "${target}" ]; then
    begin_delivery_edit
    replace_yaml_value "${DELIVERY_FILE}" releasePath "${target}"
    git_demo diff --check
    [ "$(git_demo diff --name-only)" = "clusters/${CLUSTER_NAME}/delivery.yaml" ] || \
      die "The promotion changed an unexpected file"
    git_demo diff -- "clusters/${CLUSTER_NAME}/delivery.yaml"
    git_demo add -- "clusters/${CLUSTER_NAME}/delivery.yaml"
    [ "$(git_demo diff --cached --name-only)" = "clusters/${CLUSTER_NAME}/delivery.yaml" ] || \
      die "An unexpected file is staged"
    git_demo commit -m "${message}"
    finish_delivery_edit
  else
    printf 'The target is already committed; continuing the verification.\n'
  fi
  git_demo push "${DEMO_REMOTE}" "HEAD:refs/heads/${branch}"
  sha="$(git_demo rev-parse HEAD)"
  require_clean_git

  step '2/4' 'Wait for the existing Flate PR preview'
  wait_for_preview "${sha}" "${branch}"
  step '3/4' 'Apply the passed commit, resume delivery, and force the window'
  reconcile_release "${sha}" "${target}"
  step '4/4' 'Verify the stage-specific result'
}

assert_node_exporter() {
  expected_chart=$1
  expected_memory=$2
  expected_snapshot=$3
  wait_ready 'node-exporter HelmRelease' monitoring helmrelease/node-exporter
  chart="$(json_value monitoring helmrelease/node-exporter '.spec.chart.spec.version')"
  memory="$(json_value monitoring helmrelease/node-exporter '.spec.values.resources.requests.memory')"
  snapshot="$(json_value monitoring helmrelease/node-exporter \
    '.metadata.annotations.demo\.example\.io/config')"
  [ "${chart}" = "${expected_chart}" ] || die "Unexpected node-exporter chart: ${chart}"
  [ "${memory}" = "${expected_memory}" ] || die "Unexpected node-exporter memory: ${memory}"
  [ "${snapshot}" = "${expected_snapshot}" ] || die "Unexpected node-exporter snapshot: ${snapshot}"
  kube -n monitoring rollout status daemonset/node-exporter --timeout="${DEMO_TIMEOUT}"
  actual_memory="$(json_value monitoring daemonset/node-exporter \
    '.spec.template.spec.containers[0].resources.requests.memory')"
  [ "${actual_memory}" = "${expected_memory}" ] || \
    die "DaemonSet memory is ${actual_memory}, expected ${expected_memory}"
  printf 'node-exporter: chart=%s memory=%s snapshot=%s\n' \
    "${chart}" "${memory}" "${snapshot}"
}

assert_no_npd_gates() {
  gated="$(kube get nodes -l "${NPD_GATE_KEY}" -o name)"
  [ -z "${gated}" ] || die "NPD rollout labels remain on Nodes"
  printf 'NPD gate labels: 0\n'
}

assert_npd_ready() {
  wait_ready 'NPD HelmRelease' node-problem-detector helmrelease/node-problem-detector
  kube -n node-problem-detector rollout status daemonset/node-problem-detector \
    --timeout="${DEMO_TIMEOUT}"
  assert_no_npd_gates
}
