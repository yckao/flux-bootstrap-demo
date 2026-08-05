#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"
trap 'failed "$?" "$LINENO"' ERR
trap 'failed 130 "$LINENO"' INT TERM
parse_stage_flags "$@"

header 'DAY 2 — configuration-only update (.1 -> .3)'
printf 'NOTE: the long-lived PR diff is cumulative from .0; the final assertion isolates .1 -> .3.\n'
promote_release \
  './releases/management-26.08.1' \
  './releases/management-26.08.3' \
  'demo: tune local node-exporter memory'
[ "${DEMO_DRY_RUN}" = 0 ] || exit 0

assert_node_exporter 4.56.1 48Mi tuned-26.08.3
assert_npd_ready
printf '\nCONFIG UPDATE PASS: chart stayed 4.56.1; memory changed 32Mi -> 48Mi.\n'
printf 'Demo complete. Keep the draft branch while the cluster is running.\n'
