#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"
trap 'failed "$?" "$LINENO"' ERR
trap 'failed 130 "$LINENO"' INT TERM
parse_stage_flags "$@"

header 'DAY 2 ALTERNATIVE — remove Fluent Bit and NPD (.1 -> .2)'
promote_release \
  './releases/management-26.08.1' \
  './releases/management-26.08.2' \
  'demo: remove local Fluent Bit and NPD'
[ "${DEMO_DRY_RUN}" = 0 ] || exit 0

printf 'Waiting for removed component objects...\n'
wait_absent node-problem-detector helmrelease/node-problem-detector
wait_absent fluent-bit helmrelease/fluent-bit
wait_absent node-problem-detector daemonset/node-problem-detector
wait_absent fluent-bit daemonset/fluent-bit
wait_absent node-problem-detector serviceaccount/node-problem-detector
wait_absent node-problem-detector serviceaccount/node-problem-detector-rollout
wait_absent node-problem-detector serviceaccount/node-problem-detector-bootstrap
wait_absent '' clusterrole/node-problem-detector
wait_absent '' clusterrolebinding/node-problem-detector
wait_absent '' clusterrole/node-problem-detector-rollout
wait_absent '' clusterrolebinding/node-problem-detector-rollout
wait_absent '' clusterrole/node-problem-detector-bootstrap
wait_absent '' clusterrolebinding/node-problem-detector-bootstrap
assert_no_npd_gates
assert_node_exporter 4.56.1 32Mi default-26.08.1

printf '\nCOMPONENT REMOVAL PASS: Fluent Bit, NPD, rollout RBAC, and gate labels are gone.\n'
printf 'This is an alternative to the .3 config stage, not a step after it.\n'
