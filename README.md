# lunarismaker_a16_miatoll — Kernel CI

This repo builds the custom **Erabous_Kernel** (`Nihal-live/Erabous_Kernel`, branch `a16_base` by default)
as a bare/normal kernel (no KernelSU / SukiSU / SUSFS / KPM) and keeps a **massive persistent ccache**
online so builds stay fast.

## Workflow
- `.github/workflows/build-kernel.yml` — **Build Custom Kernel (ccache vault)**
- Manual run: Actions → Build Custom Kernel (ccache vault) → Run workflow
- Output: artifact `Erabous-Bare-<version>-miatoll` (flashable AnyKernel3 zip)

## Massive ccache storage (3 layers)
1. **GitHub Actions cache** — fast restore path (10 GB repo quota).
2. **Release `ccache-vault`** — every run packs `~/.ccache` into 1.8 GB parts and
   uploads them to the `ccache-vault` release; saved even when a build fails,
   kept across the 7-day Actions-cache eviction, newest 2 generations retained.
3. **Optional external** — Cloudflare R2 / Backblaze B2 via rclone if ever needed.

> Do not delete the `ccache-vault` release manually while a run is restoring.
