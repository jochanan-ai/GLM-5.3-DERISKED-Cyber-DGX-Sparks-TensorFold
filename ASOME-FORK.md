# asome fork of MiaAI-Lab/GLM-5.3-DERISKED-Cyber-DGX-Sparks-TensorFold

Branch `asome` = upstream `main` + the changes below. `main` of this fork stays a pure mirror of upstream.

| Change | Where | Origin |
|---|---|---|
| Four Sparks on a ring without a switch: `./start-switchless.sh` (`FABRIC_EXPECT=ring`), ring NCCL graphs, `ROCE_RING=on` (engine patch 0108) | `start-switchless.sh`, `scripts/tp6.sh`, `scripts/config.sh`, `start-tp6-main.sh`, `stop.sh` | Streamline-Analytics/switchless-ring (Luke D'Anastasi), cherry-picked, README/CHANGELOG left out |
| `PREFILL_REDUCE=ring` accepted (unmeasured here; default stays `gather`) | `scripts/prepare.sh` | idea from jgavinray/ring-fabric |
| `FOREGROUND=1` for a supervisor (asome-recipe-run) | `scripts/foreground.sh` + 4 hook lines in `start-tp6-main.sh` | derived from our DeepSeek TP4 fork |

Weights: NFS from the head (upstream default `WORKER_WEIGHTS=nfs`); on the ring the rank across it reaches the head
through a neighbour (`LINK_HEAD_ADDR[2]`), `NFS_SERVER2` overrides the address. ring-fabric refuses NFS on a ring; this
branch does not.

## Syncing with upstream
    git fetch upstream && git checkout main && git merge --ff-only upstream/main   # mirror (or "Sync fork" on GitHub)
    git checkout asome && git merge main                                          # no rebase, no force push
Conflicts are expected only in `scripts/tp6.sh`, `scripts/config.sh`, `scripts/prepare.sh`, `stop.sh` and `start-tp6-main.sh` (the ring hooks).
The platform pins a commit SHA on `asome`.

## Running under a supervisor
- `FOREGROUND=1` releases `start.lock` once attached, so `./stop.sh` and the memory guard work; call `TP=4 ./stop.sh`
  (stop.sh reads TP from rank 0's container label and falls back to 6 when that container is gone).
- A stop takes up to STOP_TIMEOUT per rank plus log archiving: give the unit `TimeoutStopSec` of 300 s or more and
  `KillMode=mixed`, so the trap's stop.sh is not killed with the cgroup.
