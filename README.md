# lunarismaker_a16_miatoll — Kernel CI

Builds **Erabous_Kernel** (`Nihal-live/Erabous_Kernel`, branch `a16_base` by default)
as a bare/normal kernel (no KernelSU / SukiSU / SUSFS / KPM) with a **multi-layer
massive persistent ccache**.

## Workflow
- `.github/workflows/build-kernel.yml` — **Build Custom Kernel (ccache vault)**
- Manual: Actions → Build Custom Kernel (ccache vault) → Run workflow
- Runner: `blacksmith-16vcpu-ubuntu-2404` by default (16 vCPU / 64 GB RAM / 750 GB disk).
  Set `runner_label` to `ubuntu-24.04` to fall back to GitHub-hosted.
- Artifact: `Erabous-Bare-<version>-miatoll` (AnyKernel3 flashable zip)

## Multi-layer ccache (fastest + biggest)
| Layer | Where | Speed / role |
|---|---|---|
| L1 | **Blacksmith Sticky Disk** mounted at `~/.ccache` | Hot-loaded NVMe/Ceph, auto-committed every job (even failed builds) |
| L2 | **actions/cache** → transparently redirected to Blacksmith colocated cache on Blacksmith runners | ~400 MB/s, backup for L1 |
| L3 | **GitHub Release `ccache-vault`** (1.8 GB split parts, newest 2 generations kept) | Persistent mass storage, survives cache eviction; restored if L1/L2 miss |
| L4 | **Cloudflare R2 / S3 via rclone** (optional, incremental sync) | Activates automatically when repo secrets `R2_ENDPOINT`, `R2_BUCKET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` exist |

Every run saves to L2/L3/L4 even when the kernel build fails (`if: always()`), and runs are
serialized (not cancelled) so the cache is never left half-written.

> Do not delete the `ccache-vault` release or sticky disk `erabous-ccache-a16-base-v1` while a run is active.
