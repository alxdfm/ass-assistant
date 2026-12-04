#!/usr/bin/env bash
# Tests the nginx proxy TEMPLATE (host/files/nginx-ollama.conf.template), not the deployed host.
# Starts a throwaway nginx container (host network, port 18434) in front of a Node stub (port 18435).
# Usage: bash scripts/test-proxy-policy.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

echo "Note: this validates the proxy template shipped in host/files/, not the configuration deployed on the host."

require_cmd docker
require_cmd node
require_cmd curl

PROXY_PORT=18434
UPSTREAM_PORT=18435
container="ass-proxy-policy-$$"
tmp="$(mktemp -d)"
stub_pid=""
# Unique per run: lets the readiness checks prove they talk to OUR stub and OUR nginx
stub_token="ass-stub-$$-${RANDOM}${RANDOM}"

cleanup() {
  docker stop "$container" >/dev/null 2>&1 || true
  if [[ -n "$stub_pid" ]]; then kill "$stub_pid" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT

# render VM_IP -> $tmp/conf.d/default.conf
render() {
  mkdir -p "$tmp/conf.d"
  export BRIDGE_IP=127.0.0.1 PROXY_PORT VM_IP="$1" OLLAMA_UPSTREAM="127.0.0.1:${UPSTREAM_PORT}"
  if command -v envsubst >/dev/null 2>&1; then
    # shellcheck disable=SC2016  # envsubst SHELL-FORMAT must stay literal
    envsubst '${BRIDGE_IP} ${PROXY_PORT} ${VM_IP} ${OLLAMA_UPSTREAM}' \
      <host/files/nginx-ollama.conf.template >"$tmp/conf.d/default.conf"
  else
    sed -e "s|\${BRIDGE_IP}|${BRIDGE_IP}|g" -e "s|\${PROXY_PORT}|${PROXY_PORT}|g" \
      -e "s|\${VM_IP}|${VM_IP}|g" -e "s|\${OLLAMA_UPSTREAM}|${OLLAMA_UPSTREAM}|g" \
      host/files/nginx-ollama.conf.template >"$tmp/conf.d/default.conf"
  fi
}

# port_in_use PORT: succeeds if something already accepts connections on 127.0.0.1:PORT
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

# wait_ready URL HEADER-REGEX [curl args...]: polls until the response headers match
wait_ready() {
  local url="$1" pattern="$2" headers
  shift 2
  for _ in $(seq 1 30); do
    headers="$(curl -s -D - -o /dev/null --max-time 1 "$@" "$url" 2>/dev/null || true)"
    if grep -qiE "$pattern" <<<"$headers"; then return 0; fi
    sleep 0.5
  done
  return 1
}

for port in "$PROXY_PORT" "$UPSTREAM_PORT"; do
  if port_in_use "$port"; then die "Port ${port} is already in use: refusing to run against a foreign service"; fi
done

# Upstream stub: 200 "upstream" only when the Host header is the loopback upstream (as Ollama requires)
# shellcheck disable=SC2016  # JS source must not expand in the shell
UPSTREAM_PORT="$UPSTREAM_PORT" STUB_TOKEN="$stub_token" node -e '
const http = require("node:http");
const port = Number(process.env.UPSTREAM_PORT);
http.createServer((req, res) => {
  res.setHeader("X-Stub-Token", process.env.STUB_TOKEN);
  res.setHeader("X-Stub-Uri", req.url);
  if (req.headers.host !== `127.0.0.1:${port}`) { res.statusCode = 421; res.end("bad-host"); return; }
  req.resume();
  req.on("end", () => { res.statusCode = 200; res.end("upstream"); });
}).listen(port, "127.0.0.1");
' &
stub_pid=$!
wait_ready "http://127.0.0.1:${UPSTREAM_PORT}/" "^x-stub-token: ${stub_token}" ||
  die "Our upstream stub did not start on port ${UPSTREAM_PORT}"

render 127.0.0.1
docker run --rm -d --name "$container" --network host \
  -v "$tmp/conf.d:/etc/nginx/conf.d:ro" nginx:stable-alpine >/dev/null
# Our nginx: the container is running, and a POST to an allowed route comes back with our stub token
[[ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true)" == "true" ]] || die "The nginx container is not running"
wait_ready "http://127.0.0.1:${PROXY_PORT}/api/chat" "^x-stub-token: ${stub_token}" -X POST -d '{}' || {
  docker logs "$container" >&2 || true
  die "Our nginx did not start on port ${PROXY_PORT} (no response carrying the stub token)"
}

base="http://127.0.0.1:${PROXY_PORT}"
body="$tmp/body"

# expect_code LABEL EXPECTED [curl args...]
expect_code() {
  local label="$1" expected="$2" got
  shift 2
  got="$(curl -s -o "$body" -w '%{http_code}' --max-time 10 "$@" || true)"
  if [[ "$got" == "$expected" ]]; then ok "$label -> $got"; else fail "$label -> $got (expected $expected)"; fi
}

# expect_upstream LABEL EXPECTED_URI [curl args...]: HTTP 200 and the upstream received exactly EXPECTED_URI
expect_upstream() {
  local label="$1" expected="$2" got uri
  shift 2
  : >"$tmp/headers"
  got="$(curl -s -D "$tmp/headers" -o "$body" -w '%{http_code}' --max-time 10 "$@" || true)"
  uri="$(sed -n 's/^[Xx]-[Ss]tub-[Uu]ri: //p' "$tmp/headers" | tr -d '\r')"
  if [[ "$got" == "200" && "$uri" == "$expected" ]]; then
    ok "$label -> upstream got $uri"
  else
    fail "$label -> $got, upstream got '${uri}' (expected 200 and '${expected}')"
  fi
}

expect_code "POST /api/chat" 200 -X POST -d '{}' "$base/api/chat"
if [[ "$(cat "$body")" == "upstream" ]]; then ok "POST /api/chat body reached the upstream with the loopback Host header"; else fail "POST /api/chat body was '$(cat "$body")' (expected 'upstream')"; fi
expect_code "POST /api/embed" 200 -X POST -d '{}' "$base/api/embed"
# The upstream must only ever see the two fixed URIs: no query string, no client spelling of the path
expect_upstream "POST /api/chat URI" /api/chat -X POST -d '{}' "$base/api/chat"
expect_upstream "POST /api/embed URI" /api/embed -X POST -d '{}' "$base/api/embed"
expect_upstream "POST /api/chat?x=1 (query dropped)" /api/chat -X POST -d '{}' "$base/api/chat?x=1"
expect_upstream "POST /api/embed?model=x (query dropped)" /api/embed -X POST -d '{}' "$base/api/embed?model=x"
expect_upstream "POST /api/%63hat (encoded letter)" /api/chat --path-as-is -X POST -d '{}' "$base/api/%63hat"
expect_upstream "POST /api/./chat (dot segment)" /api/chat --path-as-is -X POST -d '{}' "$base/api/./chat"
expect_upstream "POST /api/pull/../chat (parent segment)" /api/chat --path-as-is -X POST -d '{}' "$base/api/pull/../chat"
expect_code "GET /api/chat" 403 "$base/api/chat"
expect_code "GET /api/tags" 403 "$base/api/tags"
expect_code "POST /api/pull" 403 -X POST -d '{}' "$base/api/pull"
expect_code "POST /api/create" 403 -X POST -d '{}' "$base/api/create"
expect_code "DELETE /api/delete" 403 -X DELETE -d '{}' "$base/api/delete"
expect_code "POST /api/blobs/sha256:00" 403 -X POST -d '{}' "$base/api/blobs/sha256:00"
expect_code "GET /" 403 "$base/"
expect_code "POST /api/chat/" 403 -X POST -d '{}' "$base/api/chat/"
expect_code "POST /api/chat/../pull (path as is)" 403 --path-as-is -X POST -d '{}' "$base/api/chat/../pull"
expect_code "POST //api/chat (double slash)" 403 --path-as-is -X POST -d '{}' "$base//api/chat"
expect_code "POST /api/embed/ (trailing slash)" 403 -X POST -d '{}' "$base/api/embed/"
expect_code "POST /api/chat%2f..%2fpull (encoded)" 403 --path-as-is -X POST -d '{}' "$base/api/chat%2f..%2fpull"
expect_code "HEAD /api/chat" 403 -I "$base/api/chat"
expect_code "PUT /api/chat" 403 -X PUT -d '{}' "$base/api/chat"
expect_code "OPTIONS /api/chat" 403 -X OPTIONS "$base/api/chat"
expect_code "OPTIONS /api/embed" 403 -X OPTIONS "$base/api/embed"

head -c 9437184 /dev/zero >"$tmp/big.bin"
expect_code "9 MB POST /api/chat" 413 -X POST -H 'Content-Type: application/json' --data-binary "@$tmp/big.bin" "$base/api/chat"

# Source-IP deny: re-render with a different allowed IP
render 10.255.255.1
docker restart "$container" >/dev/null
wait_ready "$base/" '^server: nginx' || die "nginx did not come back after the restart"
expect_code "POST /api/chat from a non-allowed source" 403 -X POST -d '{}' "$base/api/chat"

if [[ "$FAILS" -gt 0 ]]; then
  echo "${FAILS} proxy policy check(s) failed." >&2
  exit 1
fi
echo "All proxy policy checks passed."
