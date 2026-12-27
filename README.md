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

## LunarisOS Android 16 ROM (miatoll)

Workflows:
- `.github/workflows/warm-ccache.yml` — one-time / refresh: fresh `repo sync` + cold build on Blacksmith 16vcpu (750 GB), saves ccache + source snapshot to Hugging Face, then replicates to GHCR + GitHub Release vault via a free GitHub-hosted job.
- `.github/workflows/build-rom.yml` — normal cached build: restores ccache/source snapshot, incremental `repo sync`, builds `m bacon`, updates ccache generation, uploads ROM zip artifact.
- `.github/workflows/replicate-cache.yml` — reusable / manual mirror: `HF -> GHCR (OCI tags) + GitHub Release rom-cache-vault`, keeps newest 2 generations.
- `.github/workflows/rom-build.yml` — shared reusable build pipeline used by both wrappers.

ROM source config (generated local manifest per run):
- LunarisOS: `Lunaris-AOSP/android` branch `16.2`
- device: `izunamaker/android_device_xiaomi_miatoll@16.2-lunaris`
- kernel: `Nihal-live/Erabous_Kernel@a16_base` -> `kernel/xiaomi/sm6250`
- lunch: `lineage_miatoll-bp4a-user`, build: `m bacon`

ROM cache layers (all free):
1. Hugging Face dataset `izuna11/lunaris-ccache` (`HF_TOKEN`, `HF_REPO` repo secrets) — primary big store for ccache + source snapshot
2. GHCR OCI artifacts `ghcr.io/izugoatmaker/lunarismaker-a16-miatoll-rom-cache` — fast restore mirror
3. GitHub Release `rom-cache-vault` — durable split-part fallback (keep 2 gens)
4. Blacksmith colocated Actions cache — kernel workflow

Fixed environment for deterministic ccache hits: fixed path `/home/runner/work/lunaris/lunaris`, `KBUILD_BUILD_TIMESTAMP="Sat Dec 26 00:00:00 UTC 2026"`, `SOURCE_DATE_EPOCH=1798243200`, `CCACHE_MAXSIZE=80G`, fixed sloppiness.

## Optional / alternate runners

Every ROM workflow takes a free-form `runner_label` input, so switching providers is a one-line label change (the cache stack HF/GHCR/Release is runner-independent):

| Provider | `runner_label` | Specs | Notes |
|---|---|---|---|
| Blacksmith (default) | `blacksmith-16vcpu-ubuntu-2404` | 16 vCPU / 64 GB / 750 GB SSD | Free 3000 2-vCPU-min/mo; new org needs manual approval via Blacksmith support |
| Blacksmith larger | `blacksmith-32vcpu-ubuntu-2404` | 32 vCPU / 128 GB / 1.5 TB | Same free vCPU-min quota, ~2x faster cold build |
| Namespace (30-day trial, no card) | `nscloud-ubuntu-24.04-amd64-16x64` | 16 vCPU / 64 GB / 288 GB | Install Namespace GitHub App first; trial has no recurring free tier |
| WarpBuild (signup credit, no card to start) | `warp-ubuntu-latest-x64-16x-xfast` | 26 vCPU / 64 GB / 256 GB | $10 signup credit (~200 min on this label), then card; 150/256 GB disk is tight |
| Self-hosted | `self-hosted` | Your machine (x86_64 Linux, >=16 GB RAM, >=300 GB free disk) | Truly free if you own the hardware |

Smaller-disk runners are handled automatically:
- The build job frees preinstalled runner bloat (Android SDK, .NET, GHC, CodeQL, Chrome/Edge, Docker images, swap) before installing dependencies.
- `CCACHE_MAXSIZE` is set dynamically: `150G` on >=450 GB disks, `24G` on smaller (256-288 GB) runners.
- Full ROM source/out still needs ~200+ GB, so `ubuntu-24.04` (14-70 GB) remains unsupported.
