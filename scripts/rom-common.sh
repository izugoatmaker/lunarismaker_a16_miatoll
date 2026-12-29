#!/usr/bin/env bash
# Shared helpers for LunarisOS A16 miatoll ROM builds.
# Sourced by workflow steps. Functions return non-zero on failure instead of exiting.

set -o pipefail

ROM_ROOT="${ROM_ROOT:-/home/runner/work/lunaris}"
ROM_DIR="${ROM_DIR:-$ROM_ROOT/lunaris}"
STAGE_DIR="${STAGE_DIR:-$ROM_ROOT/stage}"
CCACHE_DIR="${CCACHE_DIR:-/home/runner/.ccache}"
GHCR_IMAGE="${GHCR_IMAGE:-ghcr.io/izugoatmaker/lunarismaker-a16-miatoll-rom-cache}"
RELEASE_TAG="${RELEASE_TAG:-rom-cache-vault}"
HF_REPO="${HF_REPO:-izuna11/lunaris-ccache}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HF_PY="$SCRIPT_DIR/hf_cache.py"

DEVICE_BRANCH="${DEVICE_BRANCH:-16.2-lunaris}"
DEVICE_REPO="${DEVICE_REPO:-izunamaker/android_device_xiaomi_miatoll}"
KERNEL_REF="${KERNEL_REF:-a16_base}"
KERNEL_REPO="${KERNEL_REPO:-Nihal-live/Erabous_Kernel}"

log() { echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $*"; }

write_local_manifest() {
  mkdir -p "$ROM_DIR/.repo/local_manifests" || return 1
  cat > "$ROM_DIR/.repo/local_manifests/miatoll.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <remote name="izgithub" fetch="https://github.com/" sync-c="true" />
  <project path="device/xiaomi/miatoll" name="${DEVICE_REPO}" revision="${DEVICE_BRANCH}" remote="izgithub" />
  <project path="vendor/xiaomi/miatoll" name="izunamaker/android_vendor_xiaomi_miatoll" revision="16.2" remote="izgithub" />
  <project path="device/xiaomi/miuicamera-miatoll" name="izunamaker/android_device_xiaomi_miuicamera-miatoll" revision="17" remote="izgithub" />
  <project path="vendor/xiaomi/miuicamera-miatoll" name="izunamaker/android_vendor_xiaomi_miuicamera-miatoll" revision="17" remote="izgithub" />
  <project path="hardware/xiaomi" name="izunamaker/android_hardware_xiaomi" revision="lineage-24.0" remote="izgithub" />
  <project path="hardware/sony/timekeep" name="izunamaker/android_hardware_sony_timekeep" revision="lineage-24.0" remote="izgithub" />
  <project path="vendor/dolby" name="izunamaker/vendor_dolby" revision="v1.3" remote="izgithub" />
  <project path="kernel/xiaomi/sm6250" name="${KERNEL_REPO}" revision="${KERNEL_REF}" remote="izgithub" />
</manifest>
XML
}

repo_sync_with_retry() {
  # Extra repo sync args may be passed (e.g. --force-sync).
  # android.googlesource.com rate-limits anonymous IPs (HTTP 429) during big syncs,
  # so retry with backoff and fewer parallel jobs each time.
  local jobs attempt delay
  jobs="$(nproc --all)"
  for attempt in 1 2 3 4 5 6; do
    if ( cd "$ROM_DIR" && repo sync -c -j"$jobs" --no-clone-bundle --no-tags "$@" ); then
      return 0
    fi
    if [ "$attempt" -ge 6 ]; then
      log "repo sync failed after $attempt attempts"
      return 1
    fi
    delay=$(( attempt * 30 ))
    log "repo sync failed (attempt $attempt); retrying in ${delay}s with -j$jobs"
    sleep "$delay"
    if [ "$jobs" -gt 4 ]; then
      jobs=$(( jobs / 2 ))
      [ "$jobs" -ge 4 ] || jobs=4
    fi
  done
}

init_repo_fresh() {
  mkdir -p "$ROM_ROOT" || return 1
  rm -rf "$ROM_DIR" || return 1
  mkdir -p "$ROM_DIR" || return 1
  ( cd "$ROM_DIR" && repo init -u https://github.com/Lunaris-AOSP/android -b 16.2 --git-lfs --depth=1 ) || return 1
  write_local_manifest || return 1
  repo_sync_with_retry --force-sync || return 1
}

sync_repo_incremental() {
  [ -d "$ROM_DIR/.repo" ] || return 1
  ( cd "$ROM_DIR" && repo init -u https://github.com/Lunaris-AOSP/android -b 16.2 --git-lfs --depth=1 ) || return 1
  write_local_manifest || return 1
  # Restored source snapshots can carry stale .repo/projects hooks/worktree metadata
  # (e.g. "hooks is different ... Cannot fetch --force-sync not enabled").
  # The restored tree is a disposable cache, so allow repo to overwrite work trees.
  repo_sync_with_retry --force-sync || return 1
}

manifest_parts() {
  awk 'NF==2 && length($1)==64 && $1 ~ /^[0-9a-f]+$/ {print $2}' "$1"
}

manifest_gen() {
  local kind="$1" mf="$2" first
  first="$(manifest_parts "$mf" | head -1)"
  [ -n "$first" ] || return 1
  echo "$first" | sed -E "s/^${kind}-(.+)-part-[0-9]+$/\1/"
}

extract_parts() {
  local kind="$1" dir="$2"
  shift 2
  local files=("$@")
  [ "${#files[@]}" -gt 0 ] || return 1
  if [ "$kind" = "ccache" ]; then
    mkdir -p "$CCACHE_DIR" || return 1
    ( cd "$dir" && cat "${files[@]}" | zstd -dc -T0 | tar -C "$CCACHE_DIR" -xf - ) || return 1
  elif [ "$kind" = "source" ]; then
    mkdir -p "$ROM_DIR" || return 1
    ( cd "$dir" && cat "${files[@]}" | zstd -dc -T0 | tar -C "$ROM_DIR" -xf - ) || return 1
  else
    return 1
  fi
}

restore_kind_from_ghcr() {
  local kind="$1" tmp mf gen p num tag ok=0
  local parts=()
  mkdir -p "$ROM_ROOT" || return 1
  tmp="$(mktemp -d "$ROM_ROOT/restore-${kind}-ghcr.XXXXXX")" || return 1
  log "Trying GHCR for $kind"
  if ! oras pull "$GHCR_IMAGE:${kind}-latest" -o "$tmp" >/dev/null 2>&1; then
    rm -rf "$tmp"; return 1
  fi
  mf="$tmp/${kind}-manifest.txt"
  if [ ! -f "$mf" ]; then rm -rf "$tmp"; return 1; fi
  mapfile -t parts < <(manifest_parts "$mf")
  if [ "${#parts[@]}" -eq 0 ]; then rm -rf "$tmp"; return 1; fi
  gen="$(manifest_gen "$kind" "$mf")" || { rm -rf "$tmp"; return 1; }
  log "GHCR $kind gen=$gen parts=${#parts[@]}"
  for p in "${parts[@]}"; do
    num="${p##*-part-}"
    tag="${kind}-${gen}-p${num}"
    if ! oras pull "$GHCR_IMAGE:$tag" -o "$tmp" >/dev/null 2>&1 || [ ! -f "$tmp/$p" ]; then
      rm -rf "$tmp"; return 1
    fi
  done
  if ( cd "$tmp" && sha256sum -c "${kind}-manifest.txt" >/dev/null 2>&1 ) && extract_parts "$kind" "$tmp" "${parts[@]}"; then
    ok=1
  fi
  rm -rf "$tmp"
  [ "$ok" = 1 ]
}

restore_kind_from_hf() {
  local kind="$1" tmp mf gen p ok=0
  local parts=()
  mkdir -p "$ROM_ROOT" || return 1
  tmp="$(mktemp -d "$ROM_ROOT/restore-${kind}-hf.XXXXXX")" || return 1
  log "Trying Hugging Face for $kind"
  gen="$(python3 "$HF_PY" latest "$kind" 2>/dev/null)" || { rm -rf "$tmp"; return 1; }
  if [ -z "$gen" ]; then rm -rf "$tmp"; return 1; fi
  mf="$tmp/${kind}-manifest.txt"
  if ! python3 "$HF_PY" download "rom/${kind}/${gen}/${kind}-manifest.txt" "$mf" >/dev/null 2>&1; then
    rm -rf "$tmp"; return 1
  fi
  mapfile -t parts < <(manifest_parts "$mf")
  if [ "${#parts[@]}" -eq 0 ]; then rm -rf "$tmp"; return 1; fi
  log "HF $kind gen=$gen parts=${#parts[@]}"
  for p in "${parts[@]}"; do
    if ! python3 "$HF_PY" download "rom/${kind}/${gen}/$p" "$tmp/$p" >/dev/null 2>&1; then
      rm -rf "$tmp"; return 1
    fi
  done
  if ( cd "$tmp" && sha256sum -c "${kind}-manifest.txt" >/dev/null 2>&1 ) && extract_parts "$kind" "$tmp" "${parts[@]}"; then
    ok=1
  fi
  rm -rf "$tmp"
  [ "$ok" = 1 ]
}

restore_kind_from_release() {
  local kind="$1" tmp assets gen mf mfdir p ok dlok=1
  local parts=() candidates=()
  mkdir -p "$ROM_ROOT" || return 1
  tmp="$(mktemp -d "$ROM_ROOT/restore-${kind}-rel.XXXXXX")" || return 1
  log "Trying Release vault for $kind"
  if ! gh release view "$RELEASE_TAG" --json assets --jq '.assets[].name' > "$tmp/assets.txt" 2>/dev/null; then
    rm -rf "$tmp"; return 1
  fi
  mapfile -t candidates < <(grep -E "^${kind}-[a-z0-9]+-manifest\\.txt$" "$tmp/assets.txt" | sed -E "s/^${kind}-(.*)-manifest\\.txt$/\\1/" | sort -ru)
  for gen in "${candidates[@]}"; do
    mfdir="$tmp/$gen"
    mkdir -p "$mfdir" || continue
    if ! gh release download "$RELEASE_TAG" -p "${kind}-${gen}-manifest.txt" -D "$mfdir" >/dev/null 2>&1; then
      rm -rf "$mfdir"; continue
    fi
    mf="$mfdir/${kind}-${gen}-manifest.txt"
    mapfile -t parts < <(manifest_parts "$mf")
    if [ "${#parts[@]}" -eq 0 ]; then rm -rf "$mfdir"; continue; fi
    ok=1
    for p in "${parts[@]}"; do
      if ! grep -qxF "$p" "$tmp/assets.txt"; then ok=0; break; fi
    done
    if [ "$ok" != 1 ]; then rm -rf "$mfdir"; continue; fi
    log "Release $kind gen=$gen parts=${#parts[@]}"
    dlok=1
    for p in "${parts[@]}"; do
      if ! gh release download "$RELEASE_TAG" -p "$p" -D "$mfdir" >/dev/null 2>&1; then
        dlok=0; break
      fi
    done
    if [ "$dlok" = 1 ] && ( cd "$mfdir" && sha256sum -c "${kind}-${gen}-manifest.txt" >/dev/null 2>&1 ) && extract_parts "$kind" "$mfdir" "${parts[@]}"; then
      rm -rf "$tmp"; return 0
    fi
    rm -rf "$mfdir"
  done
  rm -rf "$tmp"
  return 1
}

restore_kind() {
  local kind="$1" method
  local order="${RESTORE_ORDER:-hf,ghcr,release}"
  for method in ${order//,/ }; do
    case "$method" in
      ghcr)
        if restore_kind_from_ghcr "$kind"; then log "Restored $kind from GHCR"; return 0; fi ;;
      hf)
        if restore_kind_from_hf "$kind"; then log "Restored $kind from Hugging Face"; return 0; fi ;;
      release)
        if restore_kind_from_release "$kind"; then log "Restored $kind from Release vault"; return 0; fi ;;
    esac
    log "Restore $kind from $method failed"
  done
  return 1
}

save_kind() {
  local kind="$1"
  local gen="${GEN:-}"
  local dir
  [ -n "$gen" ] || { log "GEN is not set"; return 1; }
  dir="$STAGE_DIR/${kind}-${gen}"
  rm -rf "$dir" || return 1
  mkdir -p "$dir" || return 1

  if [ "$kind" = "ccache" ]; then
    if [ ! -d "$CCACHE_DIR" ] || [ -z "$(find "$CCACHE_DIR" -type f -print -quit 2>/dev/null)" ]; then
      log "ccache dir is empty; nothing to save"
      rm -rf "$dir"; return 1
    fi
    if ! ( cd "$CCACHE_DIR" && tar --exclude=./tmp -I 'zstd -T0 -1' -cf - . ) | split -b 1500M -d -a 3 - "$dir/${kind}-${gen}-part-"; then
      log "Failed to archive ccache"
      rm -rf "$dir"; return 1
    fi
  elif [ "$kind" = "source" ]; then
    if [ ! -f "$ROM_DIR/build/envsetup.sh" ]; then
      log "ROM source tree missing; nothing to save"
      rm -rf "$dir"; return 1
    fi
    if ! ( cd "$ROM_DIR" && tar --exclude=./out -I 'zstd -T0 -1' -cf - . ) | split -b 1500M -d -a 3 - "$dir/${kind}-${gen}-part-"; then
      log "Failed to archive source"
      rm -rf "$dir"; return 1
    fi
  else
    log "Unknown kind: $kind"
    rm -rf "$dir"; return 1
  fi

  if ! ( cd "$dir" && sha256sum "${kind}-${gen}-part-"* > "${kind}-manifest.txt" ); then
    log "Failed to checksum $kind parts"
    rm -rf "$dir"; return 1
  fi
  log "Archived $kind: $(du -sh "$dir" | cut -f1) in $(ls "$dir/${kind}-${gen}-part-"* | wc -l) parts"

  if ! python3 "$HF_PY" upload-gen "$kind" "$gen" "$dir"; then
    log "Hugging Face upload failed for $kind"
    rm -rf "$dir"; return 1
  fi
  if ! python3 "$HF_PY" set-latest "$kind" "$gen"; then
    log "Failed to update latest.txt for $kind"
    rm -rf "$dir"; return 1
  fi
  python3 "$HF_PY" prune "$kind" 2 || log "HF prune warning for $kind"
  rm -rf "$dir"
  return 0
}
