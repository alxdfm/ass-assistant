#!/usr/bin/env bash
# Read-only health check of the host side. Run as a NORMAL user (the nftables table and syntax checks need sudo).
# Usage: bash host/verify.sh --vm-ip <VM_IP> [--bridge-ip IP] [--port N]
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

parse_net_flags "$@"
[[ ${#REMAINING_ARGS[@]} -eq 0 ]] || die "Unknown argument: ${REMAINING_ARGS[0]}"
require_vm_ip

FAILS=0
ok() { printf '[OK]   %s\n' "$*"; }
bad() {
  printf '[FAIL] %s\n' "$*"
  FAILS=$((FAILS + 1))
}

http_code() {
  curl -s -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 10 "$@" || true
}

for svc in ollama nginx; do
  if systemctl is-active --quiet "$svc"; then ok "$svc is active"; else bad "$svc is not active"; fi
done

addrs=$(listening_addrs)
if grep -qxF "${OLLAMA_LOOPBACK}" <<<"$addrs"; then ok "Ollama listens on ${OLLAMA_LOOPBACK}"; else bad "Nothing on ${OLLAMA_LOOPBACK}"; fi
if grep -qE "^(0\\.0\\.0\\.0|\\*|\\[::\\]):(${OLLAMA_PORT}|${PROXY_PORT})\$" <<<"$addrs"; then
  bad "Ollama/proxy port exposed on all interfaces"
else
  ok "No Ollama/proxy port exposed on all interfaces"
fi
if grep -qxF "${BRIDGE_IP}:${PROXY_PORT}" <<<"$addrs"; then ok "Proxy listens on ${BRIDGE_IP}:${PROXY_PORT}"; else bad "Nothing on ${BRIDGE_IP}:${PROXY_PORT}"; fi

props=$(systemctl show ollama -p ProtectHome -p ProtectSystem -p NoNewPrivileges -p PrivateTmp \
  -p ProtectKernelTunables -p ProtectKernelModules -p ProtectControlGroups -p RestrictSUIDSGID \
  -p LockPersonality -p CapabilityBoundingSet -p Environment \
  -p IPAddressAllow -p IPAddressDeny -p InaccessiblePaths 2>/dev/null || true)
for expected in ProtectHome=yes ProtectSystem=strict NoNewPrivileges=yes PrivateTmp=yes \
  ProtectKernelTunables=yes ProtectKernelModules=yes ProtectControlGroups=yes RestrictSUIDSGID=yes \
  LockPersonality=yes; do
  if grep -qxF "$expected" <<<"$props"; then ok "systemd: $expected"; else bad "systemd: expected $expected"; fi
done
if grep -qxF 'CapabilityBoundingSet=' <<<"$props"; then ok "systemd: CapabilityBoundingSet is empty"; else bad "systemd: expected an empty CapabilityBoundingSet"; fi
if grep -qE '^Environment=.*OLLAMA_NO_CLOUD=1' <<<"$props"; then ok "systemd: OLLAMA_NO_CLOUD=1"; else bad "systemd: expected OLLAMA_NO_CLOUD=1 in Environment"; fi

# The expected deny list comes from the shipped drop-in; systemd may print the prefixes in any order
read -ra deny_expected <<<"$(sed -n 's/^IPAddressDeny=//p' "$HOST_DIR/files/ollama-hardening.conf" 2>/dev/null | tr '\n' ' ' || true)"
deny_actual=" $(sed -n 's/^IPAddressDeny=//p' <<<"$props") "
if [[ ${#deny_expected[@]} -eq 0 ]]; then
  bad "systemd: no IPAddressDeny line found in $HOST_DIR/files/ollama-hardening.conf"
else
  missing=""
  for prefix in "${deny_expected[@]}"; do
    [[ "$deny_actual" == *" ${prefix} "* ]] || missing+=" ${prefix}"
  done
  if [[ -z "$missing" ]]; then ok "systemd: IPAddressDeny covers the private networks"; else bad "systemd: IPAddressDeny is missing:${missing}"; fi
fi
allow_actual=" $(sed -n 's/^IPAddressAllow=//p' <<<"$props") "
if [[ "$allow_actual" == *" 127.0.0.0/8 "* ]]; then ok "systemd: IPAddressAllow includes loopback"; else bad "systemd: expected 127.0.0.0/8 in IPAddressAllow"; fi
if grep -qxF 'InaccessiblePaths=-/mnt -/media' <<<"$props"; then ok "systemd: InaccessiblePaths=-/mnt -/media"; else bad "systemd: expected InaccessiblePaths=-/mnt -/media"; fi

code=$(http_code -X POST "http://${BRIDGE_IP}:${PROXY_PORT}/api/chat")
if [[ "$code" == "403" ]]; then ok "Proxy denies the host itself on POST /api/chat (403)"; else bad "Proxy POST /api/chat from the host returned '${code}' (expected 403)"; fi
code=$(http_code "http://${BRIDGE_IP}:${PROXY_PORT}/api/tags")
if [[ "$code" == "403" ]]; then ok "Proxy denies GET /api/tags (403)"; else bad "Proxy GET /api/tags returned '${code}' (expected 403)"; fi
code=$(http_code "http://${OLLAMA_LOOPBACK}/api/tags")
if [[ "$code" == "200" ]]; then ok "Direct loopback access works (200)"; else bad "Direct GET http://${OLLAMA_LOOPBACK}/api/tags returned '${code}' (expected 200)"; fi

# Host input filter for traffic coming from the VM (virbr0): ufw active or the shipped nftables table
fw=""
if command -v ufw >/dev/null 2>&1 && ufw_status=$(ufw_c status 2>/dev/null) && grep -q '^Status: active' <<<"$ufw_status"; then
  fw="ufw"
elif command -v nft >/dev/null 2>&1 && nft list table inet ass_assistant >/dev/null 2>&1; then
  fw="nftables table ass_assistant"
elif systemctl is-active --quiet ass-assistant-firewall 2>/dev/null; then
  fw="nftables table ass_assistant (unit active; the table itself needs root to read)"
elif grep -qi '^ENABLED=yes' /etc/ufw/ufw.conf 2>/dev/null && systemctl is-active --quiet ufw 2>/dev/null; then
  fw="ufw (enabled; its rules need root to read)"
fi
if [[ "$fw" == nftables* ]]; then
  nft_unit=ass-assistant-firewall
  nft_conf=/etc/ass-assistant/host-firewall.nft
  enabled=$(systemctl is-enabled "$nft_unit" 2>/dev/null || true)
  active=$(systemctl is-active "$nft_unit" 2>/dev/null || true)
  result=$(systemctl show "$nft_unit" -p Result --value 2>/dev/null || true)
  if [[ "$enabled" == "enabled" && "$active" == "active" && "$result" == "success" ]]; then
    ok "$nft_unit: enabled, active, Result=success"
  else
    bad "$nft_unit: is-enabled='${enabled}' is-active='${active}' Result='${result}' (expected enabled/active/success)"
  fi
  before=$(systemctl show "$nft_unit" -p Before --value 2>/dev/null || true)
  if grep -qw 'network-pre.target' <<<"$before" && grep -qw 'libvirtd.service' <<<"$before"; then
    ok "$nft_unit is ordered before network-pre.target and libvirtd.service"
  else
    bad "$nft_unit is not ordered before network-pre.target and libvirtd.service: unit not re-enabled; run 04 again"
  fi
  requires=$(systemctl show libvirtd -p Requires --value 2>/dev/null || true)
  if grep -qw "${nft_unit}.service" <<<"$requires"; then
    ok "libvirtd requires ${nft_unit}.service"
  else
    bad "libvirtd does not require ${nft_unit}.service: unit not re-enabled; run 04 again"
  fi
  if [[ ${EUID} -eq 0 ]]; then
    chain=$(nft list chain inet ass_assistant from_vm 2>/dev/null || true)
    if grep -qF "ip saddr ${VM_IP} " <<<"$chain"; then
      ok "Loaded from_vm chain allows ${VM_IP}"
    else
      bad "Loaded from_vm chain has no 'ip saddr ${VM_IP} ' rule (stale VM IP? run 04 again)"
    fi
    if nft -c -f "$nft_conf" >/dev/null 2>&1; then
      ok "$nft_conf passes 'nft -c -f'"
    else
      bad "$nft_conf does not pass 'nft -c -f' (libvirtd would not start after a reboot)"
    fi
  else
    printf '[INFO] run verify.sh with sudo to check the loaded table and file syntax\n'
  fi
fi
if [[ -n "$fw" ]]; then ok "Host input filter active: $fw"; else bad "No host input filter (neither ufw nor the ass_assistant nftables table): run host/04-firewall.sh"; fi

# Listeners the VM can reach unless a filter drops them (all interfaces, or the bridge IP)
exposed=$(ss -ltnuH 2>/dev/null | awk -v bridge="$BRIDGE_IP" -v proxy="$PROXY_PORT" '
  { n = split($5, a, ":"); port = a[n]; addr = substr($5, 1, length($5) - length(port) - 1) }
  addr == "0.0.0.0" || addr == "[::]" || addr == "*" || addr == bridge {
    if (addr == bridge && port == proxy) next
    if ((addr == bridge || addr == "0.0.0.0") && (port == 53 || port == 67)) next
    print $1 " " $5
  }' | sort -u || true)
if [[ -n "$exposed" ]]; then
  while IFS= read -r line; do
    if [[ -n "$fw" ]]; then
      printf '[INFO] listener %s (a host filter is active)\n' "$line"
    else
      warn "listener $line is reachable from the VM unless filtered"
    fi
  done <<<"$exposed"
fi

if command -v ollama >/dev/null 2>&1; then
  listing=$(OLLAMA_HOST="$OLLAMA_LOOPBACK" ollama list 2>&1 || true)
  if grep -qi 'cloud' <<<"$listing"; then bad "A model with 'cloud' in its name is installed"; else ok "No cloud models installed"; fi
  log "ollama ps:"
  OLLAMA_HOST="$OLLAMA_LOOPBACK" ollama ps 2>&1 || true
else
  bad "ollama command not found"
fi

my_groups=" $(id -nG) "
if [[ "$my_groups" == *" ollama "* ]]; then bad "Your account is in the 'ollama' group"; else ok "Your account is not in the 'ollama' group"; fi

installed=""
if command -v ollama >/dev/null 2>&1; then
  installed=$(ollama -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -1 || true)
fi
latest=$(curl -s --connect-timeout 3 --max-time 10 https://api.github.com/repos/ollama/ollama/releases/latest | jq -r '.tag_name // empty' 2>/dev/null || true)
if [[ -z "$latest" ]]; then
  warn "Could not query the latest Ollama release (offline or rate limited)."
elif [[ "v${installed}" == "$latest" ]]; then
  ok "Ollama is up to date (${latest})"
else
  warn "Installed Ollama '${installed:-unknown}' differs from the latest release ${latest}. Keep it updated (Ollama has a CVE history): pin its hash in host/files/ollama-sha256.txt (reviewed commit), then host/01-install-ollama.sh --version ${latest}"
fi

if [[ "$FAILS" -gt 0 ]]; then
  printf '\n%d check(s) failed.\n' "$FAILS"
  exit 1
fi
printf '\nAll checks passed.\n'
