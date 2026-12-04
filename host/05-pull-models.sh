#!/usr/bin/env bash
# Pulls the local models on the host (the VM can never pull) and smoke-tests them.
# Usage: bash host/05-pull-models.sh [--yes] [model ...]     (default: qwen3.5:4b bge-m3)
# Runs as a NORMAL user. Honours DRY_RUN=1.
set -euo pipefail

HOST_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=host/lib.sh
source "$HOST_DIR/lib.sh"

require_non_root

CHAT_MODEL="qwen3.5:4b"
EMBED_MODEL="bge-m3"
models=()
for arg in "$@"; do
  case "$arg" in
    --yes) ASSUME_YES=1 ;;
    -*) die "Unknown option: $arg (usage: 05-pull-models.sh [--yes] [model ...])" ;;
    *) models+=("$arg") ;;
  esac
done
if [[ ${#models[@]} -eq 0 ]]; then
  models=("$CHAT_MODEL" "$EMBED_MODEL")
fi

for m in "${models[@]}"; do
  lower="${m,,}"
  if [[ "$lower" == *cloud* ]]; then
    die "Refusing '$m': cloud model tags send data off-machine; use a local model."
  fi
done

export OLLAMA_HOST="$OLLAMA_LOOPBACK"
if is_dry; then
  command -v ollama >/dev/null 2>&1 || warn "ollama is not installed on this host; continuing because DRY_RUN=1 (nothing is pulled)."
else
  require_cmd ollama
  require_cmd curl
  require_cmd jq
  ollama list >/dev/null 2>&1 || die "Cannot reach Ollama on ${OLLAMA_HOST}. Did you run 01 and 02? (systemctl status ollama)"
fi

has_model() {
  local wanted="$1" m
  for m in "${models[@]}"; do
    [[ "$m" == "$wanted" ]] && return 0
  done
  return 1
}

log "Models to pull: ${models[*]}"
confirm

for m in "${models[@]}"; do
  run ollama pull "$m" ||
    die "ollama pull '$m' failed. On 'operation not permitted', connect timeouts or DNS errors, the service's IPAddressDeny may be blocking a DNS server or proxy on a private network, or an IPv6-only connection: see docs/troubleshooting.md."
done

if is_dry; then
  log "(dry run) would smoke-test the chat/embed models and check 'ollama ps'"
  exit 0
fi

if has_model "$CHAT_MODEL"; then
  log "Chat smoke test:"
  ollama run "$CHAT_MODEL" "Responda em uma frase: o que é uma API?"
fi

if has_model "$EMBED_MODEL"; then
  dims=""
  if embed_json=$(curl -sf --max-time 120 "http://${OLLAMA_HOST}/api/embed" \
    -d "{\"model\":\"${EMBED_MODEL}\",\"input\":[\"ping\"],\"options\":{\"num_gpu\":0}}"); then
    dims=$(jq '.embeddings[0]|length' <<<"$embed_json" 2>/dev/null || true)
  fi
  if [[ "$dims" == "1024" ]]; then
    log "Embedding smoke test OK (1024 dimensions)."
  else
    warn "Embedding smoke test failed or returned an unexpected size: '${dims}' (expected 1024). Is Ollama still running?"
  fi
fi

log "Loaded models (ollama ps):"
ps_out=$(ollama ps)
printf '%s\n' "$ps_out"
if has_model "$CHAT_MODEL"; then
  chat_line=$(grep -F "$CHAT_MODEL" <<<"$ps_out" || true)
  if ! grep -qF '100% GPU' <<<"$chat_line"; then
    warn "$CHAT_MODEL is not running 100% on the GPU. See docs/troubleshooting.md (iGPU index, render group, hardening rollback)."
  fi
fi
