#!/usr/bin/env bash
# `--allowed-host NAME` on the start command (asome fork): every name becomes the engine's own `--allowed-host NAME` for
# the ranks, the mode (`restart`) survives next to it, and a name that is no host name is refused.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
fails=0
check() { # check <name> <want: serve flags|refused> <arguments...>
  local name=$1 want=$2 out err rc got
  shift 2
  err=$(mktemp)
  out=$(env -i PATH="$PATH" HOME="$HOME" bash -c '
    source scripts/prepare.sh
    source scripts/foreground.sh
    glm_parse_args "$@"
    printf "%s|%s" "${ALLOWED_HOST_ARGS[*]-}" "${GLM_ARGS[*]-}"' _ "$@" 2>"$err") && rc=0 || rc=$?
  if (( rc != 0 )) && grep -q 'E_CONFIG.*allowed-host' "$err"; then got=refused
  elif (( rc != 0 )); then got="error $rc: $(head -1 "$err")"
  else got=$out; fi
  rm -f -- "$err"
  if [[ "$got" == "$want" ]]; then echo "allowed-host: $name: pass"; else echo "allowed-host: $name: FAIL (got $got, want $want)" >&2; fails=1; fi
}
check 'no argument changes nothing' '|'
check 'one name' '--allowed-host spark1|' --allowed-host spark1
check 'a name and an address, in order' '--allowed-host spark1 --allowed-host 192.168.30.41|' --allowed-host spark1 --allowed-host 192.168.30.41
check 'restart is kept' '--allowed-host spark1|restart' restart --allowed-host spark1
check 'restart after the names is kept' '--allowed-host spark1|restart' --allowed-host spark1 restart
check 'a missing name is refused' refused --allowed-host
check 'shell text is refused' refused --allowed-host 'a;b'
check 'upper case is refused' refused --allowed-host Spark1
exit $fails
