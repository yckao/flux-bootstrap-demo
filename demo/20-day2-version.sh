#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_lib.sh"
trap 'failed "$?" "$LINENO"' ERR
trap 'failed 130 "$LINENO"' INT TERM
parse_stage_flags "$@"

header 'DAY 2 — component version update (.0 -> .1)'
promote_release \
  './releases/management-26.08.0' \
  './releases/management-26.08.1' \
  'demo: upgrade local component versions'
[ "${DEMO_DRY_RUN}" = 0 ] || exit 0

assert_node_exporter 4.56.1 32Mi default-26.08.1
assert_npd_ready
printf '\nVERSION UPDATE PASS: chart 4.55.0 -> 4.56.1; memory stayed 32Mi.\n'
printf 'Next: ./demo/30-day2-config.sh\n'
printf 'Alternative removal fork: ./demo/30-day2-remove-instead.sh\n'
