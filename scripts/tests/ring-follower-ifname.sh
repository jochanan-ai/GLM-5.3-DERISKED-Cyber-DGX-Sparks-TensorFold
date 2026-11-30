#!/usr/bin/env bash
# asome fork: a ring without a shared LAN names NCCL's bootstrap netdev with SOCKET_IFNAME (the platform's asfab0).
# With SOCKET_IFNAME set, every rank gets exactly one NCCL_SOCKET_IFNAME (a follower that names one makes the engine
# unset NCCL_COMM_ID, glm/cuda_native.zig); without it only rank 0 gets one, as upstream (the followers find the
# interface by NCCL_COMM_ID's subnet).
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
rank_env_fn=$(source scripts/tp6.sh; declare -f tp6_rank_env)
check() { # check <name> <SOCKET_IFNAME or empty> <rank> <want: number of NCCL_SOCKET_IFNAME entries> [want value]
  local out n
  out=$(env -i PATH="$PATH" HOME="$HOME" GLM_TP6=1 MODEL_FORMAT=exlr8 WORKER=u@a WORKER2=u@b WORKER3=u@c SOCKET_IFNAME="$2" bash -c '
    source scripts/prepare.sh
    TP=4 TP6_RANKS=4
    validate_config
    NODE_DEV=("${SOCKET_IFNAME:-rank0dev}" "${SOCKET_IFNAME:-rank1dev}" "${SOCKET_IFNAME:-rank2dev}" "${SOCKET_IFNAME:-rank3dev}")
    NODE_HCAS=(dummy dummy dummy dummy) NODE_GID=("" "" "" "")
    LINK_HEAD_ADDR=(unused 127.0.0.1) RANK_EXTRA_ENV_ARGS=()
    eval "$1"
    tp6_rank_env "$2"
    printf "%s\n" "${RANK_ENV[@]}"
  ' _ "$rank_env_fn" "$3")
  n=$(grep -c '^NCCL_SOCKET_IFNAME=' <<< "$out" || true)
  [[ "$n" == "$4" ]] || { echo "ring-follower-ifname: $1: FAIL (rank $3 has $n NCCL_SOCKET_IFNAME, want $4)" >&2; exit 1; }
  if [[ -n "${5:-}" ]]; then
    grep -qx "NCCL_SOCKET_IFNAME=$5" <<< "$out" || { echo "ring-follower-ifname: $1: FAIL (rank $3 want NCCL_SOCKET_IFNAME=$5)" >&2; exit 1; }
  fi
  echo "ring-follower-ifname: $1: pass"
}
# upstream behaviour without SOCKET_IFNAME: only rank 0, on its detected netdev
check 'unset: rank 0 has one' '' 0 1 rank0dev
check 'unset: rank 1 has none' '' 1 0
check 'unset: rank 3 has none' '' 3 0
# with SOCKET_IFNAME: every rank has exactly one, on that netdev
check 'set: rank 0 has one' asfab0 0 1 asfab0
check 'set: rank 1 has one' asfab0 1 1 asfab0
check 'set: rank 2 has one' asfab0 2 1 asfab0
check 'set: rank 3 has one' asfab0 3 1 asfab0
