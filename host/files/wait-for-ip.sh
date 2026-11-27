#!/usr/bin/env bash
# Waits (up to 30 s) until the given IPv4 address is assigned to a local interface.
# Installed to /usr/local/libexec/ass-assistant/wait-for-ip and used by the nginx drop-in.
set -euo pipefail

ip_wanted="${1:?usage: wait-for-ip <ipv4>}"

for _ in $(seq 1 30); do
  addrs=$(ip -4 -o addr show)
  if grep -qF " ${ip_wanted}/" <<<"$addrs"; then
    exit 0
  fi
  sleep 1
done

echo "bridge IP ${ip_wanted} not present" >&2
exit 1
