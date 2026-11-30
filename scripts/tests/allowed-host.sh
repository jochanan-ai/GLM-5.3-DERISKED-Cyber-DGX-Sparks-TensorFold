#!/usr/bin/env bash
# `--allowed-host NAME` on the start command (asome fork): every name is appended to SERVE_EXTRA_ARGS as the engine's own
# `--allowed-host NAME` (so it reaches the ranks and the tf.request comparison), the mode (`restart`) survives next to it, and a name that is no host name is refused.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
fails=0
check() { # check <name> <want: serve flags|refused> <arguments...>
  local name=$1 want=$2 out err rc got
  shift 2
  err=$(mktemp)
  out=$(env -i PATH="$PATH" HOME="$HOME" PRESET="${PRESET-}" bash -c '
    source scripts/prepare.sh
    source scripts/foreground.sh
    SERVE_EXTRA_ARGS=${PRESET-}
    glm_parse_args "$@"
    printf "%s|%s" "${SERVE_EXTRA_ARGS-}" "${GLM_ARGS[*]-}"' _ "$@" 2>"$err") && rc=0 || rc=$?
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
PRESET='--foo 1' check 'existing extra args are kept, ours after' '--foo 1 --allowed-host spark1|' --allowed-host spark1
check 'the = form is refused as usage' '|--allowed-host=spark1' --allowed-host=spark1
check '64 characters are refused' refused --allowed-host "$(printf 'a%.0s' {1..64})"
check 'a name instead of the value is refused' refused --allowed-host --allowed-host
check 'a missing name is refused' refused --allowed-host
check 'shell text is refused' refused --allowed-host 'a;b'
check 'upper case is refused' refused --allowed-host Spark1
# the wiring: start-tp6-main.sh parses the arguments before it validates the config and reads $1
parse=$(grep -n '^glm_parse_args "\$@"' start-tp6-main.sh | head -1 | cut -d: -f1)
validate=$(grep -n '^validate_config$' start-tp6-main.sh | head -1 | cut -d: -f1)
mode=$(grep -n '^case "\${1:-}" in' start-tp6-main.sh | head -1 | cut -d: -f1)
if [[ -n "$parse" && -n "$validate" && -n "$mode" ]] && (( parse < mode && mode < validate )); then echo "allowed-host: wiring in start-tp6-main.sh: pass"
else echo "allowed-host: wiring in start-tp6-main.sh: FAIL (glm_parse_args must come before the mode case and validate_config)" >&2; fails=1; fi
exit $fails
