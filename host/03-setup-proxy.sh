#!/usr/bin/env bash
# Installs the nginx allowlist proxy in front of Ollama: only POST /api/chat and POST /api/embed,
# only from the VM IP, listening on the libvirt bridge IP.
# Usage: sudo bash host/03-setup-proxy.sh --vm-ip <VM_IP> [--bridge-ip 192.168.122.1] [--port 11434] [--yes]
# Honours DRY_RUN=1.
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

parse_net_flags "$@"
[[ ${#REMAINING_ARGS[@]} -eq 0 ]] || die "Unknown argument: ${REMAINING_ARGS[0]}"
require_vm_ip

require_root
check_os

CONF=/etc/nginx/conf.d/ass-ollama-proxy.conf
WAIT_BIN=/usr/local/libexec/ass-assistant/wait-for-ip
DROPIN=/etc/systemd/system/nginx.service.d/10-wait-libvirt-bridge.conf

fresh_install=0
nginx_note="nginx is already installed: other sites are left untouched"
if ! command -v nginx >/dev/null 2>&1; then
  fresh_install=1
  nginx_note="install nginx (fresh install), stop it right away and remove its default site"
fi

cat <<PLAN
Plan:
  1. ${nginx_note}
  2. Render $CONF: listen ${BRIDGE_IP}:${PROXY_PORT}, allow only ${VM_IP}, upstream ${OLLAMA_LOOPBACK}
  3. Install $WAIT_BIN and $DROPIN (nginx waits for the bridge IP at boot)
  4. nginx -t; on failure the config files written by this run are restored (apt packages installed
     by this run stay installed) and, on a fresh install, nginx is left STOPPED (its default site is never
     brought back). Then enable + reload (start) nginx
  5. Verify the socket and that the host itself is denied (403)
PLAN
if [[ "$fresh_install" == "0" ]]; then
  warn "nginx already exists: the drop-in ties its start to the libvirt bridge ${BRIDGE_IP} for ALL sites on this host."
fi
confirm

if [[ "$fresh_install" == "1" ]]; then
  run apt-get update
  run apt-get install -y nginx gettext-base
  # apt starts nginx with the packaged default site on 0.0.0.0:80: stop it before anything else.
  # It is started again (without that site) by the reload-or-restart below.
  run systemctl stop nginx
  run rm -f /etc/nginx/sites-enabled/default
fi
command -v envsubst >/dev/null 2>&1 || is_dry || die "envsubst not found (package gettext-base)."

make_tmp
export BRIDGE_IP PROXY_PORT VM_IP
export OLLAMA_UPSTREAM="$OLLAMA_LOOPBACK"
# shellcheck disable=SC2016  # envsubst SHELL-FORMAT must stay literal
render_template '${BRIDGE_IP} ${PROXY_PORT} ${VM_IP} ${OLLAMA_UPSTREAM}' \
  "$HOST_DIR/files/nginx-ollama.conf.template" "$TMP_DIR/ass-ollama-proxy.conf"
# shellcheck disable=SC2016  # envsubst SHELL-FORMAT must stay literal
render_template '${BRIDGE_IP}' "$HOST_DIR/files/nginx-wait-bridge.conf" "$TMP_DIR/10-wait-libvirt-bridge.conf"

install_file "$TMP_DIR/ass-ollama-proxy.conf" "$CONF" 644
install_file "$HOST_DIR/files/wait-for-ip.sh" "$WAIT_BIN" 755
install_file "$TMP_DIR/10-wait-libvirt-bridge.conf" "$DROPIN" 644

if is_dry; then
  log "(dry run) would run nginx -t, enable and reload nginx, then verify the socket"
else
  if ! nginx -t; then
    warn "nginx -t failed: restoring the previous files."
    rollback_installed
    # The default site is deliberately NOT re-created: it would listen on 0.0.0.0:80
    if [[ "$fresh_install" == "1" ]]; then
      systemctl stop nginx || true
      die "Proxy configuration rejected by nginx; config files were restored and nginx is stopped."
    fi
    die "Proxy configuration rejected by nginx; config files were restored."
  fi
  systemctl daemon-reload
  systemctl enable nginx
  systemctl reload-or-restart nginx

  addrs=$(listening_addrs)
  grep -qxF "${BRIDGE_IP}:${PROXY_PORT}" <<<"$addrs" ||
    die "Nothing listening on ${BRIDGE_IP}:${PROXY_PORT}. See: journalctl -u nginx -n 50 --no-pager"
  log "nginx is listening on ${BRIDGE_IP}:${PROXY_PORT}."

  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -X POST "http://${BRIDGE_IP}:${PROXY_PORT}/api/chat" || true)
  if [[ "$code" == "403" ]]; then
    log "Host-side request denied with 403 (expected: only ${VM_IP} is allowed)."
  else
    warn "Expected 403 from the host itself, got '${code}'. Review ${CONF}."
  fi
fi

log "Done. From the VM run: npm run proxy:check"
