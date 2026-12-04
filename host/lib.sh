#!/usr/bin/env bash
# Shared helpers for the host kit. Sourced by host/*.sh; never run directly.
# shellcheck shell=bash

# Defaults (overridable by flags, see parse_net_flags). VM_IP has no default: it is the VM's
# static DHCP lease address, specific to each setup (see require_vm_ip).
VM_IP=""
BRIDGE_IP="192.168.122.1"
PROXY_PORT="11434"
OLLAMA_LOOPBACK="127.0.0.1:11435"
# shellcheck disable=SC2034  # used by scripts that source this file
OLLAMA_PORT="${OLLAMA_LOOPBACK##*:}"
ASSUME_YES=0
# Arguments not consumed by parse_net_flags end up here
REMAINING_ARGS=()

# Rollback bookkeeping for install_file (parallel arrays)
INSTALLED_DST=()
INSTALLED_BAK=()

log() { printf '[host] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die() {
  printf '[FAIL] %s\n' "$*" >&2
  exit 1
}

is_dry() { [[ "${DRY_RUN:-0}" == "1" ]]; }

# Echo the command; execute it unless DRY_RUN=1
run() {
  printf '+ %s\n' "$*"
  if is_dry; then
    return 0
  fi
  "$@"
}

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    if is_dry; then
      warn "Not running as root; continuing because DRY_RUN=1 (nothing is changed)."
      return 0
    fi
    die "This script must run as root (use: sudo bash $0)."
  fi
}

require_non_root() {
  if [[ ${EUID} -eq 0 ]]; then
    die "This script must NOT run as root. Run it as your normal user."
  fi
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

check_os() {
  local id="" version=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091  # system file, not part of the repo
    id=$(. /etc/os-release && printf '%s' "${ID:-}")
    # shellcheck disable=SC1091  # system file, not part of the repo
    version=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
  fi
  if [[ "$id" != "ubuntu" || "$version" != "24.04" ]]; then
    warn "This kit was written for Ubuntu 24.04; detected: ${id:-unknown} ${version:-unknown}."
  fi
}

# Ask for confirmation unless --yes was given (DRY_RUN never prompts)
confirm() {
  if [[ "$ASSUME_YES" == "1" ]] || is_dry; then
    return 0
  fi
  local answer
  read -r -p "Proceed? [y/N] " answer
  [[ "$answer" == "y" || "$answer" == "Y" ]] || die "Aborted by the user."
}

# Create a temp dir (default: under /tmp), removed on exit. Sets TMP_DIR.
# shellcheck disable=SC2120  # args are optional mktemp flags
make_tmp() {
  TMP_DIR=$(mktemp -d "$@")
  # shellcheck disable=SC2064
  trap "rm -rf -- '${TMP_DIR}'" EXIT
}

# render_template SHELL_FORMAT SRC DST: envsubst SRC into DST. Without envsubst (package gettext-base)
# a dry run only reports what would be rendered; a real run fails.
render_template() {
  local format="$1" src="$2" dst="$3"
  if command -v envsubst >/dev/null 2>&1; then
    envsubst "$format" <"$src" >"$dst"
  elif is_dry; then
    log "(dry run) envsubst not found (package gettext-base): would render $src into $dst with $format"
  else
    die "envsubst not found (package gettext-base)."
  fi
}

# install_file SRC DST MODE
# Idempotent: skips identical files, backs up a different existing file first.
install_file() {
  local src="$1" dst="$2" mode="$3" bak=""
  if [[ -e "$dst" ]] && cmp -s "$src" "$dst"; then
    log "Unchanged: $dst"
    return 0
  fi
  if [[ -e "$dst" ]]; then
    bak="${dst}.bak.$(date +%Y%m%d-%H%M%S)"
    run cp -p -- "$dst" "$bak"
  fi
  run install -D -m "$mode" -o root -g root -- "$src" "$dst"
  INSTALLED_DST+=("$dst")
  INSTALLED_BAK+=("$bak")
}

# Undo everything install_file changed in this run
rollback_installed() {
  local i
  for i in "${!INSTALLED_DST[@]}"; do
    if [[ -n "${INSTALLED_BAK[$i]}" ]]; then
      run mv -f -- "${INSTALLED_BAK[$i]}" "${INSTALLED_DST[$i]}"
    else
      run rm -f -- "${INSTALLED_DST[$i]}"
    fi
  done
}

valid_ipv4() {
  local ip="$1" octet
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  local IFS=.
  for octet in $ip; do
    ((10#$octet <= 255)) || return 1
  done
}

# Scripts that need the VM address (03, 04, verify) call this after parse_net_flags
require_vm_ip() {
  [[ -n "$VM_IP" ]] || die "--vm-ip is required (the VM's static DHCP lease address)"
}

# Parses --vm-ip, --bridge-ip, --port, --yes; everything else goes to REMAINING_ARGS
parse_net_flags() {
  REMAINING_ARGS=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --vm-ip)
        [[ $# -ge 2 ]] || die "--vm-ip needs a value"
        VM_IP="$2"
        shift 2
        ;;
      --bridge-ip)
        [[ $# -ge 2 ]] || die "--bridge-ip needs a value"
        BRIDGE_IP="$2"
        shift 2
        ;;
      --port)
        [[ $# -ge 2 ]] || die "--port needs a value"
        PROXY_PORT="$2"
        shift 2
        ;;
      --yes)
        ASSUME_YES=1
        shift
        ;;
      *)
        REMAINING_ARGS+=("$1")
        shift
        ;;
    esac
  done
  if [[ -n "$VM_IP" ]]; then
    valid_ipv4 "$VM_IP" || die "Invalid --vm-ip: $VM_IP"
  fi
  valid_ipv4 "$BRIDGE_IP" || die "Invalid --bridge-ip: $BRIDGE_IP"
  # shellcheck disable=SC2015  # die when either check fails is intended
  [[ "$PROXY_PORT" =~ ^[0-9]+$ ]] && ((PROXY_PORT >= 1 && PROXY_PORT <= 65535)) ||
    die "Invalid --port: $PROXY_PORT"
}

# Untranslated ufw, for output that is parsed. LANGUAGE too: Ubuntu's gettext reads it before
# LC_ALL, and a pt_BR host prints "Estado: ativo" instead of "Status: active".
ufw_c() { LC_ALL=C LANGUAGE=C ufw "$@"; }

# Addresses of listening TCP sockets, one per line (e.g. 127.0.0.1:11435)
listening_addrs() {
  ss -ltnH | awk '{print $4}'
}
