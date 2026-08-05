#!/usr/bin/env bash
set -u
set +x

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"

watch_mode=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --watch) watch_mode=1 ;;
    -h|--help)
      printf 'Usage: ./demo/90-status.sh [--watch]\n'
      exit 0
      ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

require_repo
require_kube_target

safe_get() {
  title=$1
  shift
  printf '\n-- %s --\n' "${title}"
  if output="$(kube "$@" 2>&1)"; then
    printf '%s\n' "${output}"
    return 0
  fi
  case "${output}" in
    *'(NotFound)'*|*"doesn't have a resource type"*)
      printf '(not installed yet)\n'
      ;;
    *) die "Status query failed for '${title}': ${output}" ;;
  esac
}

render_status() {
  printf 'Time:        %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'Context:     %s\n' "${DEMO_CONTEXT}"
  printf 'Git branch:  %s\n' "$(git_demo branch --show-current)"
  printf 'Sync branch: %s\n' "$(sync_branch)"
  printf 'Git release: %s\n' "$(current_release)"
  printf 'Live release: %s\n' "$(json_value "${FLUX_NAMESPACE}" \
    "resourcesetinputprovider/${RELEASE_PROVIDER}" '.spec.defaultValues.releasePath')"
  printf 'Child path:  %s\n' "$(json_value "${FLUX_NAMESPACE}" \
    "kustomization/${RELEASE_SYNC}" '.spec.path')"

  safe_get 'Nodes and NPD rollout gate' get nodes -L "${NPD_GATE_KEY}"
  safe_get 'Flux Operator resources' -n "${FLUX_NAMESPACE}" get \
    fluxinstances,resourcesetinputproviders,resourcesets
  safe_get 'Flux sources and Kustomizations' -n "${FLUX_NAMESPACE}" get \
    gitrepositories,kustomizations
  safe_get 'Helm releases' get helmreleases -A
  safe_get 'NPD hook / DaemonSet / Pods' -n node-problem-detector get \
    jobs,daemonsets,pods -o wide
  safe_get 'Monitoring DaemonSets / Pods' -n monitoring get daemonsets,pods -o wide
}

if [ "${watch_mode}" = 1 ]; then
  trap 'exit 0' INT TERM
  while :; do
    printf '\033[2J\033[H'
    render_status
    printf '\nCtrl-C stops this view.\n'
    sleep 2
  done
else
  render_status
fi
