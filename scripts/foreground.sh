#!/usr/bin/env bash
# FOREGROUND=1 (asome fork): for a supervisor (systemd Type=simple, asome-recipe-run). After the start succeeded,
# stay attached to rank 0's log and exit when the server ends; any rank ending takes the others down (a lone rank
# waits for its peers forever). Sourced by start-tp6-main.sh; nothing here runs unless FOREGROUND=1.
#
#   exit code   rank 0's own code (143, and 137 unless OOM-killed, count as a requested stop: 0); 1 when a worker's rank ended first or rank 0's code cannot be read;
#               0 when rank 0's container is gone (./stop.sh removed it: a stop someone asked for)
#   SIGINT/TERM (and a failed start) run ./stop.sh, so a supervisor's stop or retry never leaves a rank behind
#   FOREGROUND_POLL  seconds between the checks of ranks 1..TP-1 (default 30); "down" must be seen on two polls,
#   FOREGROUND_UNREACHABLE  polls without any answer from a worker before rank 0 is stopped (default 10)
#
# Derived from the same feature in jochanan-ai/DeepSeek-V4.1-Flash-1017-4x-DGX-Sparks-TensorFold (start.sh).
# Kept in its own file so merges from MiaAI-Lab/GLM-5.3-DERISKED-Cyber-DGX-Sparks-TensorFold stay free of conflicts.

FOREGROUND="${FOREGROUND:-0}"
FOREGROUND_POLL="${FOREGROUND_POLL:-30}"
[[ "$FOREGROUND" =~ ^[01]$ ]] || { printf '[E_CONFIG] FOREGROUND is 0 or 1, not %s\n' "$FOREGROUND" >&2; exit 1; }
[[ "$FOREGROUND_POLL" =~ ^[1-9][0-9]*$ ]] || { printf '[E_CONFIG] FOREGROUND_POLL is a positive count of seconds, not %s\n' "$FOREGROUND_POLL" >&2; exit 1; }
FOREGROUND_UNREACHABLE="${FOREGROUND_UNREACHABLE:-10}"
[[ "$FOREGROUND_UNREACHABLE" =~ ^[1-9][0-9]*$ ]] || { printf '[E_CONFIG] FOREGROUND_UNREACHABLE is a positive count of polls, not %s\n' "$FOREGROUND_UNREACHABLE" >&2; exit 1; }
FG_WATCH=""; FG_LOGS=""

# Every rank down (rank 0 first), without taking start.lock again: this script holds it.
# FG_LOCK_HELD=1 until glm_foreground releases start.lock (fd 8): from then on an external ./stop.sh and the memory guard
# can take it, and so must our own stop (retried while one of them holds it).
FG_LOCK_HELD=1
# One attempt: stop.sh also fails when a worker does not answer, and retrying that only waits on a dead Spark. Only a
# busy start.lock (an external stop or the memory guard at work; impossible while we hold it) is waited out and retried.
glm_fg_stop_all() {
  local n out
  for (( n = 0; n < 10; n++ )); do
    out=$(GLM_STOP_LOCK_HELD=$FG_LOCK_HELD MEMGUARD=0 "$REPO_ROOT/stop.sh" 2>&1) && return 0
    [[ "$FG_LOCK_HELD" == 0 && "$out" == *E_LOCK* ]] || break
    sleep 3
  done
  warn W_STOP './stop.sh could not stop every rank: check docker ps on every Spark.'
}

glm_fg_signal() {   # glm_fg_signal <name> <exit code>: the INT and TERM trap
  trap '' INT TERM
  [[ -z "$FG_WATCH" ]] || kill "$FG_WATCH" 2>/dev/null || true
  [[ -z "$FG_LOGS" ]] || kill "$FG_LOGS" 2>/dev/null || true
  warn W_FOREGROUND "$1: stopping every rank (./stop.sh)"
  glm_fg_stop_all
  exit "$2"
}

# glm_fg_init: from the launch on; a failed start (fail) leaves no rank behind either.
glm_fg_init() {
  [[ "$FOREGROUND" == 1 && "${DRY_RUN:-0}" != 1 ]] || return 0
  trap 'glm_fg_signal SIGINT 130' INT
  trap 'glm_fg_signal SIGTERM 143' TERM
  fail() { trap '' INT TERM; printf '[%s] %s\n' "$1" "$2" >&2; glm_fg_stop_all; exit 1; }
}

# A rank's container as docker ps sees it: up, down (exited or absent) or unknown (no answer).
glm_fg_state() {   # glm_fg_state <rank>   (0 = here)
  local out rc=0
  if (( $1 == 0 )); then out=$(timeout 20 docker ps -a --filter "name=^/?${CONTAINER_NAME}\$" --format '{{.State}}' 2>/dev/null) || rc=$?
  else out=$(wssh_n "$1" timeout 20 docker ps -a --filter "name=^/?${CONTAINER_NAME}\$" --format '{{.State}}' 2>/dev/null) || rc=$?
  fi
  (( rc == 0 )) || { echo unknown; return 0; }
  case "$out" in running|restarting|paused) echo up ;; *) echo down ;; esac
}

glm_foreground() {
  [[ "$FOREGROUND" == 1 && "${DRY_RUN:-0}" != 1 ]] || return 0
  local code
  flock -u 8 2>/dev/null || true; exec 8>&-; FG_LOCK_HELD=0   # an external ./stop.sh (and the memory guard) need start.lock
  log "FOREGROUND=1: attached to rank 0; ranks 1-$((TP - 1)) are checked every ${FOREGROUND_POLL}s. ./stop.sh (or SIGTERM to this script) stops it."
  ( exec 8>&-                                        # not holding start.lock in the background
    trap 'exit 0' TERM
    declare -A down=() unk=()
    while :; do
      sleep "$FOREGROUND_POLL" & wait $!
      for i in $(worker_ids); do
        case "$(glm_fg_state "$i")" in
          up) down[$i]=0; unk[$i]=0 ;;
          down) unk[$i]=0; down[$i]=$(( ${down[$i]:-0} + 1 ))
                if (( ${down[$i]} >= 2 )); then
                  warn W_RANK "rank $i on $(whost "$i") is not running (two polls ${FOREGROUND_POLL}s apart): stopping rank 0"
                  docker stop -t "${STOP_TIMEOUT:-45}" "$CONTAINER_NAME" >/dev/null 2>&1 || true
                  exit 1
                fi ;;
          *) down[$i]=0; unk[$i]=$(( ${unk[$i]:-0} + 1 ))     # out of reach: nothing about its rank ... for a while
             if (( ${unk[$i]} >= FOREGROUND_UNREACHABLE )); then
               warn W_RANK "rank $i on $(whost "$i") has not answered for ${unk[$i]} polls: stopping rank 0"
               docker stop -t "${STOP_TIMEOUT:-45}" "$CONTAINER_NAME" >/dev/null 2>&1 || true
               exit 1
             fi ;;
        esac
      done
    done ) &
  FG_WATCH=$!
  while :; do
    docker logs -f --since "$(date +%s)" "$CONTAINER_NAME" 8>&- 2>&1 &
    FG_LOGS=$!
    while kill -0 "$FG_LOGS" 2>/dev/null && kill -0 "$FG_WATCH" 2>/dev/null; do sleep 1 & wait $! || true; done
    kill -0 "$FG_WATCH" 2>/dev/null || break                          # the watchdog ended: a worker's rank is gone
    [[ "$(timeout 20 docker inspect -f '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || true)" == true ]] || break
    sleep 1 & wait $! || true                                                         # the log stream broke, rank 0 runs: attach again
  done
  local wrc=0 n
  # rank 0 ended: a watchdog that stopped it (a worker's rank is gone) is finishing its docker stop; let it say so
  for (( n = 0; n < 5; n++ )); do kill -0 "$FG_WATCH" 2>/dev/null || break; sleep 1; done
  if kill -0 "$FG_WATCH" 2>/dev/null; then kill "$FG_WATCH" 2>/dev/null || true; else wait "$FG_WATCH" 2>/dev/null || wrc=$?; fi
  kill "$FG_LOGS" 2>/dev/null || true
  trap '' INT TERM
  if timeout 20 docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
    code=$(timeout 20 docker inspect -f '{{.State.ExitCode}}' "$CONTAINER_NAME" 2>/dev/null) || code=1
    [[ "$code" =~ ^[0-9]+$ ]] || code=1
    # SIGTERM from docker stop (an external ./stop.sh, the memory guard) is a stop someone asked for, not a crash; an
    # OOM kill (137 with OOMKilled) stays a failure
    case "$code" in
      143) code=0 ;;
      137) [[ "$(timeout 20 docker inspect -f '{{.State.OOMKilled}}' "$CONTAINER_NAME" 2>/dev/null)" == true ]] || code=0 ;;
    esac
  else
    code=0                                             # removed by ./stop.sh: a stop someone asked for
  fi
  (( wrc == 0 )) || code=1                             # a worker's rank ended first
  glm_fg_stop_all
  exit "$code"
}

# --allowed-host NAME (repeatable, before or after `restart`): a name under which a proxy in front of the server reaches
# it, given to every rank as the engine's own `--allowed-host NAME` (its loopback bind refuses any other Host header with
# a 403). asome-recipe-run passes the node's name and LAN address. Without it nothing changes.
# glm_parse_args "$@" sets GLM_ARGS (the arguments that are left) and appends each flag to SERVE_EXTRA_ARGS, which already
# reaches every rank and is part of the request a running server is compared with (tf.request), so a changed host list restarts it.
GLM_ARGS=()
glm_parse_args() {
  GLM_ARGS=()
  while (( $# )); do
    case "$1" in
      --allowed-host)
        (( $# >= 2 )) || fail E_CONFIG '--allowed-host needs a host name or address.'
        [[ "$2" =~ ^[a-z0-9][a-z0-9.-]{0,62}$ ]] || fail E_CONFIG "--allowed-host takes a host name or address (lower case), not $2."
        SERVE_EXTRA_ARGS+="${SERVE_EXTRA_ARGS:+ }--allowed-host $2"; shift 2 ;;
      *) GLM_ARGS+=("$1"); shift ;;
    esac
  done
}
