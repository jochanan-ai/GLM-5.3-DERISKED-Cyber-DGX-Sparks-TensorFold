# asome fork of MiaAI-Lab/GLM-5.3-DERISKED-Cyber-DGX-Sparks-TensorFold

`main` of this fork = upstream `main` + the changes below (the platform pins a commit SHA on `main`). Branch `asome` is where they were prepared and is kept as is.

| Change | Where | Origin |
|---|---|---|
| Four Sparks on a ring without a switch: `./start-switchless.sh` (`FABRIC_EXPECT=ring`), ring NCCL graphs, `ROCE_RING=on` (engine patch 0108) | `start-switchless.sh`, `scripts/tp6.sh`, `scripts/config.sh`, `start-tp6-main.sh`, `stop.sh` | Streamline-Analytics/switchless-ring (Luke D'Anastasi), cherry-picked, README/CHANGELOG left out |
| Preparation for the platform: `scripts/prepare.sh` without an argument = `PREPARE_ONLY=1 ./start-switchless.sh` (DERISKED unless the caller names a checkpoint; needs an idle ring; `GLM_PREPARE_LEGACY=1` = upstream's), `PREPARE=0` never builds or downloads (image, checkpoint, drafter must exist), `COMPACT_MEMORY=0` also on the workers, an interrupted download (`.downloading`) is resumed, not served | `scripts/prepare.sh`, `start-tp6-main.sh`, `scripts/config.sh` | ours |
| `DERISKED_REVISION` default `8e123f2f`: upstream's `48aee9fb` is not on the Hub (the repo has two commits, `b61758ec` and `8e123f2f`, same 49 shards by size and LFS oid); drop this row when upstream pins an existing revision | `scripts/config.sh` | ours |
| `PREFILL_REDUCE=ring` accepted (unmeasured here; default stays `gather`) | `scripts/prepare.sh` | idea from jgavinray/ring-fabric |
| `FOREGROUND=1` for a supervisor (asome-recipe-run) | `scripts/foreground.sh` + 4 hook lines in `start-tp6-main.sh` | derived from our DeepSeek TP4 fork |
| With `SOCKET_IFNAME` set explicitly (the platform writes `asfab0` into `scripts/local.sh` on a ring), every rank gets `NCCL_SOCKET_IFNAME`, not only rank 0: on a ring the node addresses are /32 on a dummy netdev, so a follower finds no interface in the subnet of `NCCL_COMM_ID` (`NET/Socket : No usable listening interface found`). Unset: upstream's behaviour. Engine side: `glm/cuda_native.zig` unsets `NCCL_COMM_ID` on a follower that names a netdev (its id comes over the watch line). Upstream's comment in `tp6_rank_env` warns this path stops at the first stderr lock: not reproduced here, first live start decides. Applies to any explicit `SOCKET_IFNAME`, also on a shared LAN. If upstream changes how followers bootstrap, take its version and drop our line | `scripts/tp6.sh` (one line after `NCCL_SOCKET_IFNAME` of rank 0), test `scripts/tests/ring-follower-ifname.sh` | ours |

Weights: NFS from the head (upstream default `WORKER_WEIGHTS=nfs`); on the ring the rank across it reaches the head
through a neighbour (`LINK_HEAD_ADDR[2]`), `NFS_SERVER2` overrides the address. ring-fabric refuses NFS on a ring; this
branch does not.

## Syncing with upstream
    git remote add upstream https://github.com/MiaAI-Lab/GLM-5.3-DERISKED-Cyber-DGX-Sparks-TensorFold   # once
    git fetch upstream && git checkout main && git merge upstream/main     # no rebase, no force push
Then pin the new commit SHA in the platform. Conflicts are expected only where we touch upstream files:
`scripts/tp6.sh`, `scripts/config.sh`, `scripts/prepare.sh`, `stop.sh`, `start-tp6-main.sh`. `scripts/foreground.sh` and
`start-switchless.sh` are ours alone. If upstream adopts the ring itself, take its version and drop ours.

## Running under a supervisor
- `FOREGROUND=1` releases `start.lock` once attached, so `./stop.sh` and the memory guard work; call `TP=4 ./stop.sh`
  (stop.sh reads TP from rank 0's container label and falls back to 6 when that container is gone).
- A stop takes up to STOP_TIMEOUT per rank plus log archiving: give the unit `TimeoutStopSec` of 300 s or more and
  `KillMode=mixed`, so the trap's stop.sh is not killed with the cgroup.
