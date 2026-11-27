#!/usr/bin/env bash
# Checks the host Ollama proxy: the two allowed routes work and everything else is denied (403).
# Usage: bash scripts/check-ollama-proxy.sh [--quick]     (--quick: embed only, no policy checks)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

quick=0
for arg in "$@"; do
  case "$arg" in
    --quick) quick=1 ;;
    *) die "Unknown argument: $arg (usage: check-ollama-proxy.sh [--quick])" ;;
  esac
done

require_cmd curl
require_cmd jq
[[ -f "${ENV_FILE:-.env}" ]] || die ".env not found. Run: bash scripts/bootstrap.sh"

url="$(env_get OLLAMA_URL)"
chat_model="$(env_get CHAT_MODEL)"
embed_model="$(env_get EMBED_MODEL)"
[[ -n "$url" && -n "$chat_model" && -n "$embed_model" ]] || die "OLLAMA_URL, CHAT_MODEL and EMBED_MODEL must be set in .env"
url="${url%/}"

body="$(mktemp)"
trap 'rm -f "$body"' EXIT

# req MAX_TIME METHOD PATH [curl args...] -> prints the HTTP code (000 on connection failure)
req() {
  local max="$1" method="$2" path="$3"
  shift 3
  curl -s -o "$body" -w '%{http_code}' --connect-timeout 3 --max-time "$max" -X "$method" "$@" "${url}${path}" || true
}

unreachable_hint() {
  fail "Cannot reach the Ollama proxy at ${url} (connection refused, timeout or network problem)."
  echo "      The host side may not be set up yet: see docs/runbooks/host-setup.md and docs/troubleshooting.md" >&2
  exit 1
}

start=$(date +%s)
code="$(req 60 POST /api/embed -H 'Content-Type: application/json' \
  -d "{\"model\":\"${embed_model}\",\"input\":[\"ping\"],\"options\":{\"num_gpu\":0}}")"
elapsed=$(($(date +%s) - start))
[[ "$code" != "000" ]] || unreachable_hint
if [[ "$code" == "200" ]]; then
  dims="$(jq '.embeddings[0]|length' "$body" 2>/dev/null || echo 0)"
  if [[ "$dims" == "1024" ]]; then
    ok "POST /api/embed -> 200, 1024 dimensions (${elapsed}s)"
  else
    fail "POST /api/embed returned ${dims} dimensions (expected 1024; model ${embed_model})"
  fi
else
  fail "POST /api/embed -> HTTP ${code} (expected 200). See docs/troubleshooting.md"
fi

if [[ "$quick" == "0" ]]; then
  start=$(date +%s)
  code="$(req 180 POST /api/chat -H 'Content-Type: application/json' \
    -d "{\"model\":\"${chat_model}\",\"messages\":[{\"role\":\"user\",\"content\":\"Responda só: ok\"}],\"stream\":false,\"think\":false,\"options\":{\"num_predict\":8}}")"
  elapsed=$(($(date +%s) - start))
  if [[ "$code" == "200" ]]; then
    content="$(jq -r '.message.content // empty' "$body" 2>/dev/null || true)"
    if [[ -n "$content" ]]; then
      ok "POST /api/chat -> 200 with a non-empty answer (${elapsed}s)"
    else
      fail "POST /api/chat -> 200 but the answer is empty (model ${chat_model})"
    fi
  else
    fail "POST /api/chat -> HTTP ${code} (expected 200). Is ${chat_model} pulled on the host? See docs/troubleshooting.md"
  fi

  # Policy: everything else must be denied by the proxy
  deny() {
    local label="$1" got
    shift
    got="$(req 5 "$@")"
    if [[ "$got" == "403" ]]; then
      ok "${label} -> 403 (denied)"
    else
      fail "${label} -> HTTP ${got} (expected 403)"
    fi
  }
  deny "GET /api/tags" GET /api/tags
  deny "POST /api/pull" POST /api/pull -d '{}'
  deny "POST /api/create" POST /api/create -d '{}'
  deny "DELETE /api/delete" DELETE /api/delete -d '{}'
  deny "GET /api/chat" GET /api/chat
  deny "GET /" GET /
  deny "POST /api/version" POST /api/version -d '{}'
  deny "POST /api/chat/../pull" POST /api/chat/../pull --path-as-is -d '{}'
fi

if [[ "$FAILS" -gt 0 ]]; then
  echo "${FAILS} check(s) failed." >&2
  exit 1
fi
echo "All proxy checks passed."
