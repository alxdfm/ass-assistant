#!/usr/bin/env bash
# Filters what the VM can reach on the host (input from virbr0).
#  - ufw active:   adds one allow rule for the proxy (ufw's default deny covers the other host ports).
#  - ufw inactive: installs the ass_assistant nftables table (default-drop from virbr0, proxy allowed)
#                  through its own systemd unit. It never enables ufw or nftables.service.
# Usage: sudo bash host/04-firewall.sh --vm-ip <VM_IP> [--bridge-ip IP] [--port N] [--yes]
# Honours DRY_RUN=1.
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

parse_net_flags "$@"
[[ ${#REMAINING_ARGS[@]} -eq 0 ]] || die "Unknown argument: ${REMAINING_ARGS[0]}"
require_vm_ip

require_root

NFT_CONF=/etc/ass-assistant/host-firewall.nft
UNIT=/etc/systemd/system/ass-assistant-firewall.service

ufw_active=0
if command -v ufw >/dev/null 2>&1; then
  ufw_status=$(ufw_c status 2>/dev/null || true)
  if grep -q '^Status: active' <<<"$ufw_status"; then
    ufw_active=1
  fi
fi

if [[ "$ufw_active" == "1" ]]; then
  log "ufw is active. Rule: allow ${VM_IP} -> ${BRIDGE_IP}:${PROXY_PORT}/tcp on virbr0."
  log "ufw's default-deny incoming policy covers the other host ports (SSH etc.) for the VM; check 'ufw status verbose'."
  ufw_verbose=$(ufw_c status verbose 2>/dev/null || true)
  if ! grep -qF 'Default: deny (incoming)' <<<"$ufw_verbose"; then
    warn "ufw's default incoming policy is not 'deny': the VM may reach other host ports. Check 'ufw status verbose' (fix: sudo ufw default deny incoming)."
  fi
  confirm
  run ufw allow in on virbr0 from "$VM_IP" to "$BRIDGE_IP" port "$PROXY_PORT" proto tcp comment 'ass-assistant ollama proxy'
  exit 0
fi

command -v nft >/dev/null 2>&1 || is_dry || die "nft not found (package nftables)."
command -v envsubst >/dev/null 2>&1 || is_dry || die "envsubst not found (package gettext-base)."

cat <<PLAN
ufw is not active (and the kit never enables it: that can break libvirt NAT forwarding).
Plan:
  1. Render $NFT_CONF: default-drop for traffic arriving from virbr0, except DNS/DHCP/ICMP and
     ${VM_IP} -> ${BRIDGE_IP}:${PROXY_PORT}/tcp; also drops ${BRIDGE_IP}:${PROXY_PORT} from other interfaces
  2. Check it with 'nft -c -f', load it with 'nft -f'
  3. Install $UNIT, re-enable and start it (a oneshot that loads the table at boot, BEFORE libvirtd,
     which requires it: a broken .nft file keeps libvirtd and the VMs from starting)
Only the input hook is used; forwarding (libvirt NAT) is not touched. nftables.service is NOT enabled
(Ubuntu's /etc/nftables.conf starts with 'flush ruleset', which would wipe the libvirt rules).
PLAN
confirm

make_tmp
export VM_IP BRIDGE_IP PROXY_PORT
# shellcheck disable=SC2016  # envsubst SHELL-FORMAT must stay literal
render_template '${VM_IP} ${BRIDGE_IP} ${PROXY_PORT}' "$HOST_DIR/files/host-firewall.nft.template" "$TMP_DIR/host-firewall.nft"

run nft -c -f "$TMP_DIR/host-firewall.nft"
install_file "$TMP_DIR/host-firewall.nft" "$NFT_CONF" 644
run nft -f "$NFT_CONF"
install_file "$HOST_DIR/files/ass-assistant-firewall.service" "$UNIT" 644
run systemctl daemon-reload
# reenable: refreshes the [Install] symlinks of a unit installed by an earlier run (older WantedBy)
# Separate start: systemd 255 ignores --now on reenable. Never restart: libvirtd Requires= this unit.
run systemctl reenable ass-assistant-firewall
run systemctl start ass-assistant-firewall

cat <<'ROLLBACK'

The unit loads before libvirtd and is required by it (fail-closed): if /etc/ass-assistant/host-firewall.nft
is broken, libvirtd and the VMs will not start until it is fixed or the unit is disabled.

Rollback:
  sudo systemctl disable --now ass-assistant-firewall
  sudo nft delete table inet ass_assistant 2>/dev/null || true
(the second command only matters if the unit was not active: its ExecStop already deletes the table)
ROLLBACK
log "Done. Check with: bash host/verify.sh --vm-ip <VM_IP>"
