#!/usr/bin/env bash
# Installs the systemd hardening drop-in for Ollama (loopback-only bind on 127.0.0.1:11435) and starts it.
# Usage: sudo bash host/02-harden-ollama.sh [--vk-device N] [--yes]
# Honours DRY_RUN=1.
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

VK_DEVICE=""
args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --vk-device)
      [[ $# -ge 2 ]] || die "--vk-device needs a value"
      VK_DEVICE="$2"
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
if [[ -n "$VK_DEVICE" && ! "$VK_DEVICE" =~ ^[0-9]+$ ]]; then
  die "--vk-device must be a non-negative integer"
fi

require_root
check_os

DROPIN_DIR=/etc/systemd/system/ollama.service.d
DROPIN="$DROPIN_DIR/10-hardening.conf"

if [[ -n "$VK_DEVICE" ]]; then
  gpu_note="GGML_VK_VISIBLE_DEVICES=${VK_DEVICE}"
else
  gpu_note="not set (all Vulkan devices visible)"
fi

cat <<PLAN
Plan:
  1. Install $DROPIN (mode 644): bind to ${OLLAMA_LOOPBACK}, OLLAMA_NO_CLOUD=1, ProtectHome/ProtectSystem/PrivateTmp/
     NoNewPrivileges plus the kernel/capability/SUID hardening lines (see the file for the optional tier 2),
     IPAddressDeny for private and link-local IPv4 networks and all IPv6 (loopback stays allowed) and
     /mnt, /media hidden from the service (InaccessiblePaths)
  2. systemctl daemon-reload && systemctl restart ollama
  3. Verify the listening sockets and print the systemd exposure score
GPU selection: ${gpu_note}
PLAN

# IPAddressDeny also applies to DNS lookups: a nameserver on a private or IPv6 address breaks 'ollama pull'
if [[ -r /etc/resolv.conf ]]; then
  nameservers=$(awk '$1 == "nameserver" && $2 !~ /^127\./ && $2 != "::1" { printf "%s ", $2 }' /etc/resolv.conf)
  if [[ -n "$nameservers" ]]; then
    warn "Non-loopback nameserver(s) in /etc/resolv.conf: ${nameservers}- if any is on a private or link-local network or is an IPv6 address, IPAddressDeny will make 'ollama pull' fail (see docs/troubleshooting.md)."
  fi
fi
confirm

print_rollback() {
  cat <<'ROLLBACK'

Rollback (if the GPU stops working or the service fails):
  sudo rm /etc/systemd/system/ollama.service.d/10-hardening.conf
  sudo systemctl daemon-reload && sudo systemctl restart ollama
If 'ollama ps' shows CPU after this, roll back the drop-in and re-add its lines one by one.
If only 'ollama pull' fails ("operation not permitted", connect timeouts or DNS errors), the
IPAddressDeny line is the likely cause: a DNS server or proxy on a private network, or an IPv6-only
connection. See docs/troubleshooting.md.
ROLLBACK
}

# Print the rollback commands, then fail (the drop-in is already installed when this is used)
die_with_rollback() {
  print_rollback >&2
  die "$*"
}

make_tmp
if [[ -n "$VK_DEVICE" ]]; then
  vk_line="Environment=\"GGML_VK_VISIBLE_DEVICES=${VK_DEVICE}\""
else
  vk_line="# GGML_VK_VISIBLE_DEVICES not set (pass --vk-device N on iGPU + dGPU hosts)"
fi
awk -v line="$vk_line" '{ if ($0 == "#VK_LINE#") print line; else print }' \
  "$HOST_DIR/files/ollama-hardening.conf" >"$TMP_DIR/10-hardening.conf"

install_file "$TMP_DIR/10-hardening.conf" "$DROPIN" 644
run systemctl daemon-reload
run systemctl restart ollama

if is_dry; then
  log "(dry run) would wait up to 30 s for http://${OLLAMA_LOOPBACK}/api/version and check the sockets"
else
  ready=0
  for _ in $(seq 1 30); do
    if curl -s --max-time 2 "http://${OLLAMA_LOOPBACK}/api/version" >/dev/null; then
      ready=1
      break
    fi
    sleep 1
  done
  [[ "$ready" == "1" ]] ||
    die_with_rollback "Ollama did not answer on ${OLLAMA_LOOPBACK} within 30 s. See: journalctl -u ollama -n 100 --no-pager"
  log "Ollama answers on ${OLLAMA_LOOPBACK}."

  addrs=$(listening_addrs)
  grep -qxF "${OLLAMA_LOOPBACK}" <<<"$addrs" || die_with_rollback "Nothing listening on ${OLLAMA_LOOPBACK}."
  if grep -qE "^(0\.0\.0\.0|\*|\[::\]):${OLLAMA_PORT}\$" <<<"$addrs"; then
    die_with_rollback "Port ${OLLAMA_PORT} is exposed on all interfaces."
  fi
  if grep -qE "^(0\.0\.0\.0|\*|\[::\]):${PROXY_PORT}\$" <<<"$addrs"; then
    die_with_rollback "Port ${PROXY_PORT} is listening on all interfaces; it must only be bound to the bridge IP by nginx."
  fi
  log "Socket check OK: ${OLLAMA_PORT} only on loopback, nothing on *:${PROXY_PORT}."

  log "systemd exposure summary:"
  systemd-analyze security ollama.service --no-pager | tail -1 || true
  log "GPU-related log lines:"
  journalctl -u ollama -n 200 --no-pager | grep -iE 'vulkan|gpu|vram|inference compute' || log "(none found - check GPU use with host/verify.sh)"
fi

print_rollback
echo "Next: sudo bash host/03-setup-proxy.sh --vm-ip <VM_IP>   (then check the GPU with host/05-pull-models.sh and host/verify.sh)"
