# lunarismaker_a16_miatoll — Kernel CI

Builds **Erabous_Kernel** (`Nihal-live/Erabous_Kernel`, branch `a16_base` by default)
as a bare/normal kernel (no KernelSU / SukiSU / SUSFS / KPM) with an **all-free,
multi-layer persistent ccache**.

## Workflow
- `.github/workflows/build-kernel.yml` — **Build Custom Kernel (ccache vault)**
- Manual: Actions → Build Custom Kernel (ccache vault) → Run workflow
- Default runner: `blacksmith-16vcpu-ubuntu-2404` → 16 vCPU / 64 GB RAM / **750 GB disk**
  (fits LunarisOS A16 ROM-scale builds; ≥400 GB requirement).
  Set `runner_label=ubuntu-24.04` to fall back to GitHub-hosted (14 GB free disk only).
- Artifact: `Erabous-Bare-<version>-miatoll` (AnyKernel3 flashable zip)

## All-free ccache layers
| Layer | Where | Cost | Notes |
|---|---|---|---|
| L1 | `actions/cache` → **Blacksmith colocated cache** on Blacksmith runners | **Free** (25 GB/repo/week, ~400 MB/s) | Restores/saves automatically |
| L2 | **GitHub Release `ccache-vault`** (1.8 GB split parts, newest 2 gens) | **Free** | Saved every run (`if: always()`), survives failures/evictions |
| L3 | **Cloudflare R2 / S3 via rclone** (optional) | **Free 10 GB** tier, 0 egress | Auto-enabled when secrets `R2_ENDPOINT`, `R2_BUCKET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` exist |

Not used: Blacksmith Sticky Disk ($0.50/GB-month, not free).

## Blacksmith free tier note
3,000 free 2-vCPU minutes per month; a 16-vCPU runner consumes 8× (≈375 min/month).

> Do not delete the `ccache-vault` release while a run is active.
