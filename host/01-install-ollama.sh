#!/usr/bin/env bash
# Installs Ollama from the official release tarball (no ROCm bundle, no official install script).
# Usage: sudo bash host/01-install-ollama.sh [--version v0.40.18] [--yes]
# Honours DRY_RUN=1 (prints the commands, changes nothing).
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

VERSION="v0.40.18"
args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      [[ $# -ge 2 ]] || die "--version needs a value"
      VERSION="$2"
      shift 2
      ;;
    *)
      args+=("$1")
      shift
      ;;
  esac
done
parse_net_flags "${args[@]}"
[[ ${#REMAINING_ARGS[@]} -eq 0 ]] || die "Unknown argument: ${REMAINING_ARGS[0]}"
[[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Invalid --version (expected vX.Y.Z): $VERSION"

PIN_FILE="$HOST_DIR/files/ollama-sha256.txt"
PINNED_SHA=$(awk -v v="$VERSION" '$1 == v { print $2 }' "$PIN_FILE" 2>/dev/null || true)
[[ -n "$PINNED_SHA" ]] ||
  die "No pinned SHA-256 for $VERSION in host/files/ollama-sha256.txt; add it in a reviewed commit"
[[ "$PINNED_SHA" =~ ^[0-9a-f]{64}$ ]] || die "Malformed pinned SHA-256 for $VERSION in host/files/ollama-sha256.txt"

require_root
check_os

cat <<PLAN
Plan:
  1. apt-get install: mesa-vulkan-drivers vulkan-tools zstd ca-certificates curl gettext-base jq
  2. Show the Vulkan devices (note the index of the discrete GPU for 02 --vk-device)
  3. Refuse to continue if a stale /usr/lib/ollama.old exists (checked before any download), then download ollama-linux-amd64.tar.zst ${VERSION} + sha256sum.txt from github.com/ollama/ollama and verify
     the tarball against the SHA-256 pinned in host/files/ollama-sha256.txt (and against the release file)
  4. Check the tarball members (allowlist: bin/ollama and lib/ollama/ only; no hardlinks, no setuid),
     extract into a staging directory under /var/tmp (free space is checked first: about 3x the tarball),
     then swap /usr/lib/ollama first and /usr/bin/ollama last (the previous versions are restored, or the
     new files removed on a fresh install, if the swap fails; the ollama service is NOT restarted then)
  5. Create the system user 'ollama' (no login shell) and add it to render/video if those groups exist
  6. Install /etc/systemd/system/ollama.service only if it does not exist; systemctl enable (NOT started)
Your own account is NOT added to the 'ollama' group (the official installer does that).
PLAN
confirm

run apt-get update
run apt-get install -y mesa-vulkan-drivers vulkan-tools zstd ca-certificates curl gettext-base jq

log "Vulkan devices:"
if is_dry; then
  log "(dry run) would run: vulkaninfo --summary"
elif command -v vulkaninfo >/dev/null 2>&1; then
  summary=$(vulkaninfo --summary 2>&1 || true)
  grep -E 'GPU[0-9]+|deviceName|deviceType' <<<"$summary" || true
  device_names=$(grep -E 'deviceName' <<<"$summary" || true)
  if ! grep -qivE 'llvmpipe' <<<"$device_names"; then
    warn "Only llvmpipe (CPU) was found: no GPU is usable through Vulkan yet."
  fi
  log "Note the index of the discrete GPU (GPUn) - use it with: 02-harden-ollama.sh --vk-device N"
fi

# A leftover from an earlier run must never be restored over good libraries: refuse instead.
# Runs before any download; in a dry run it only warns.
check_stale_lib_old() {
  local advice
  [[ -e /usr/lib/ollama.old ]] || return 0
  if [[ -d /usr/lib/ollama ]] && [[ -n "$(find /usr/lib/ollama -mindepth 1 -print -quit 2>/dev/null)" ]]; then
    advice="Inspect it, remove it (sudo rm -rf /usr/lib/ollama.old) and run again."
  else
    advice="/usr/lib/ollama is missing or empty (a crash between the two renames?): do NOT delete it. Move it back (sudo mv -T /usr/lib/ollama.old /usr/lib/ollama) and run again."
  fi
  if is_dry; then
    warn "(dry run) /usr/lib/ollama.old already exists (left by an earlier run); a real run would stop. $advice"
    return 0
  fi
  die "/usr/lib/ollama.old already exists (left by an earlier run). $advice"
}

# Downloads, verifies, stages and swaps the release tarball (see the plan above)
install_ollama_release() {
  local tarball sums base actual release listing bad stage resolved link vulkan_lib
  TMP_DIR=$(mktemp -d /var/tmp/ass-ollama.XXXXXX) # disk, not tmpfs: the tarball is about 1.6 GB
  SWAP_STARTED=0 LIB_SWAPPED=0 LIB_OLD_CREATED=0 BIN_SWAPPED=0 SERVICE_STOPPED=0
  trap cleanup_install EXIT
  tarball="$TMP_DIR/ollama-linux-amd64.tar.zst"
  sums="$TMP_DIR/sha256sum.txt"
  stage="$TMP_DIR/stage"
  base="https://github.com/ollama/ollama/releases/download/${VERSION}"
  check_stale_lib_old
  preflight_disk_space "$base/ollama-linux-amd64.tar.zst"
  run curl -fL --proto '=https' --tlsv1.2 -o "$tarball" "$base/ollama-linux-amd64.tar.zst"
  run curl -fL --proto '=https' --tlsv1.2 -o "$sums" "$base/sha256sum.txt"
  if is_dry; then
    log "(dry run) would verify the SHA-256 against the pinned hash and sha256sum.txt, check the members, stage and swap"
    return 0
  fi

  actual=$(sha256sum "$tarball" | awk '{print $1}')
  release=$(awk '$2 ~ /^(\.\/)?ollama-linux-amd64\.tar\.zst$/ {print $1}' "$sums")
  [[ "$actual" == "$PINNED_SHA" ]] ||
    die "SHA-256 of the download ($actual) differs from the hash pinned in host/files/ollama-sha256.txt ($PINNED_SHA)."
  [[ "$release" == "$PINNED_SHA" ]] ||
    die "sha256sum.txt of the release lists '${release:-nothing}' but the pinned hash is $PINNED_SHA; the release file disagrees."
  log "SHA-256 OK: the tarball matches the hash pinned in the reviewed commit."

  # Member allowlist, checked before extracting anything (listing captured first: no SIGPIPE)
  listing=$(tar --zstd -tf "$tarball")
  bad=$(grep -vxE '\./|(\./)?bin/|(\./)?bin/ollama|(\./)?lib/|(\./)?lib/ollama/.*|(\./)?lib/ollama' <<<"$listing" || true)
  [[ -z "$bad" ]] || die "Unexpected members in the tarball (only bin/ollama and lib/ollama/ are allowed): $(head -5 <<<"$bad")"
  bad=$(grep -E '(^|/)\.\.(/|$)' <<<"$listing" || true)
  [[ -z "$bad" ]] || die "Tarball member with a '..' path component: $(head -5 <<<"$bad")"
  listing=$(tar --zstd -tvf "$tarball")
  bad=$(awk '$1 ~ /^h/' <<<"$listing")
  [[ -z "$bad" ]] || die "The tarball contains hardlinks; refusing to extract."
  # Only regular files, directories and symlinks: no device nodes, FIFOs or sockets
  bad=$(awk '$1 !~ /^[-dl]/' <<<"$listing")
  [[ -z "$bad" ]] || die "The tarball has members that are not regular files, directories or symlinks: $(head -5 <<<"$bad")"

  mkdir -p "$stage"
  tar --zstd -xf "$tarball" -C "$stage" --no-same-owner
  stage=$(readlink -f "$stage")
  [[ -x "$stage/bin/ollama" && -d "$stage/lib/ollama" ]] || die "The tarball has no bin/ollama or lib/ollama/."
  while IFS= read -r -d '' link; do
    resolved=$(readlink -f "$link")
    case "$resolved" in
      "$stage/lib/ollama" | "$stage/lib/ollama/"* | "$stage/bin" | "$stage/bin/"*) ;;
      *) die "Symlink escapes the allowed directories: ${link#"$stage"/} -> ${resolved:-unresolved}" ;;
    esac
  done < <(find "$stage" -type l -print0)
  bad=$(find "$stage" -perm /6000)
  [[ -z "$bad" ]] || die "The tarball has setuid/setgid entries: $(head -5 <<<"$bad")"

  if systemctl is-active --quiet ollama 2>/dev/null; then
    systemctl stop ollama
    SERVICE_STOPPED=1
  fi
  SWAP_STARTED=1
  if [[ -e /usr/bin/ollama ]]; then
    cp -a /usr/bin/ollama "$TMP_DIR/ollama.bin.old"
  fi
  # Libraries first, binary last: a failure never leaves a new binary without its libraries, and the
  # "already installed" check below also requires /usr/lib/ollama to be non-empty
  rm -rf /usr/lib/ollama.new
  # The extraction ran as root with --no-same-owner, so the staged files are already root-owned.
  # /var/tmp and /usr are usually the same filesystem (rename); otherwise mv copies the data.
  if [[ "$(stat -c %d "$stage/lib/ollama")" != "$(stat -c %d /usr/lib)" ]]; then
    log "/var/tmp and /usr are on different filesystems: moving /usr/lib/ollama will copy the files (slower, needs free space under /usr)."
  fi
  mv "$stage/lib/ollama" /usr/lib/ollama.new ||
    die "Could not move the staged libraries to /usr/lib/ollama.new (free space under /usr? see 'df -h /usr')."
  if [[ -d /usr/lib/ollama ]]; then
    mv /usr/lib/ollama /usr/lib/ollama.old
    LIB_OLD_CREATED=1
  fi
  mv /usr/lib/ollama.new /usr/lib/ollama
  LIB_SWAPPED=1
  install -o root -g root -m 0755 "$stage/bin/ollama" /usr/bin/ollama.new
  mv -f /usr/bin/ollama.new /usr/bin/ollama
  BIN_SWAPPED=1
  SWAP_STARTED=0
  rm -rf /usr/lib/ollama.old || warn "Could not remove /usr/lib/ollama.old; delete it by hand."
  log "Installed ${VERSION}: /usr/bin/ollama and /usr/lib/ollama."

  vulkan_lib=$(find /usr/lib/ollama -iname '*vulkan*' -print -quit 2>/dev/null || true)
  if [[ -z "$vulkan_lib" ]]; then
    warn "No Vulkan library found under /usr/lib/ollama: the tarball may not bundle it (untested assumption)."
  fi
}

# Free space check before downloading: the tarball plus the extracted stage (about 1.3x), so about 2.3x; 3x leaves a margin
preflight_disk_space() {
  local url="$1" size avail need
  if is_dry; then
    log "(dry run) would check that /var/tmp has about 3x the tarball size free"
    return 0
  fi
  size=$(curl -sIL --proto '=https' --tlsv1.2 "$url" | tr -d '\r' | awk 'tolower($1) == "content-length:" {s = $2} END {print s}' || true)
  [[ "$size" =~ ^[0-9]+$ ]] || size=$((2 * 1024 * 1024 * 1024)) # unknown: assume the tarball is up to 2 GiB
  need=$((size * 3))
  avail=$(df --output=avail -B1 /var/tmp | tail -1 | tr -d ' ')
  if [[ ! "$avail" =~ ^[0-9]+$ ]] || ((avail < need)); then
    die "Not enough free space in /var/tmp: need about $((need / 1048576)) MiB (3x the tarball: download + staging + margin), have $((${avail:-0} / 1048576)) MiB."
  fi
  log "Free space in /var/tmp OK ($((avail / 1048576)) MiB available, about $((need / 1048576)) MiB needed)."
}

# EXIT trap of install_ollama_release: undo a half-finished swap, then drop the staging dir
cleanup_install() {
  local rc=$?
  if [[ "${SWAP_STARTED:-0}" == "1" ]]; then
    warn "The install failed during the swap: restoring the previous Ollama files."
    rm -f /usr/bin/ollama.new
    if [[ "${BIN_SWAPPED:-0}" == "1" ]]; then
      if [[ -e "$TMP_DIR/ollama.bin.old" ]]; then
        mv -f "$TMP_DIR/ollama.bin.old" /usr/bin/ollama
      else
        rm -f /usr/bin/ollama # fresh install: no previous binary, do not leave the new one behind
      fi
    fi
    rm -rf /usr/lib/ollama.new
    if [[ "${LIB_OLD_CREATED:-0}" == "1" && -d /usr/lib/ollama.old ]]; then
      rm -rf /usr/lib/ollama
      mv /usr/lib/ollama.old /usr/lib/ollama
    elif [[ "${LIB_SWAPPED:-0}" == "1" ]]; then
      rm -rf /usr/lib/ollama # fresh install: nothing to restore
    fi
  fi
  if [[ "$rc" -ne 0 && "${SERVICE_STOPPED:-0}" == "1" ]]; then
    warn "The ollama service was stopped for the swap and was NOT restarted. Start it again with: sudo systemctl start ollama"
  fi
  rm -rf -- "$TMP_DIR"
}

installed=""
if command -v ollama >/dev/null 2>&1; then
  installed=$(ollama -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -1 || true)
fi

libs_present=0
if [[ -d /usr/lib/ollama ]] && [[ -n "$(find /usr/lib/ollama -mindepth 1 -print -quit 2>/dev/null)" ]]; then
  libs_present=1
fi

if [[ -n "$installed" && "v$installed" == "$VERSION" && "$libs_present" == "1" ]]; then
  log "Ollama $VERSION is already installed; skipping download."
else
  install_ollama_release
fi

# Service account (kept separate from the human account on purpose)
if ! getent passwd ollama >/dev/null 2>&1; then
  run useradd -r -s /bin/false -U -m -d /usr/share/ollama ollama
fi
for grp in render video; do
  if getent group "$grp" >/dev/null 2>&1; then
    run usermod -aG "$grp" ollama
  fi
done

if [[ -e /etc/systemd/system/ollama.service ]]; then
  log "/etc/systemd/system/ollama.service already exists; leaving it. Differences with ours:"
  diff -u /etc/systemd/system/ollama.service "$HOST_DIR/files/ollama.service" || true
else
  install_file "$HOST_DIR/files/ollama.service" /etc/systemd/system/ollama.service 644
fi
run systemctl daemon-reload
run systemctl enable ollama

log "Done. Ollama is enabled but NOT started. Next: sudo bash host/02-harden-ollama.sh [--vk-device N]"
