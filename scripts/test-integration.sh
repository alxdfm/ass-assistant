#!/usr/bin/env bash
# Runs the integration tests against a throwaway database (docker-compose.test.yml, port 5434, tmpfs).
# Env: KEEP_TEST_DB=1 keeps the test database afterwards. Exits with the test exit code.
# Usage: bash scripts/test-integration.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

require_cmd docker
[[ -f docker-compose.test.yml ]] || die "docker-compose.test.yml not found."

# Safety: never let the caller's environment redirect this script to the dev stack
unset COMPOSE_FILE COMPOSE_PROJECT_NAME
compose=(docker compose -p ass-assistant-test -f docker-compose.test.yml)

if [[ ! -f src/main.ts ]]; then
  echo "Note: src/ is not implemented yet - these tests are expected to fail until the modules are written."
fi

# shellcheck disable=SC2317  # invoked via trap
cleanup() {
  if [[ "${KEEP_TEST_DB:-0}" == "1" ]]; then
    echo "KEEP_TEST_DB=1: leaving the test database up (stop it with: docker compose -p ass-assistant-test -f docker-compose.test.yml down -v)"
  else
    "${compose[@]}" down -v >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

"${compose[@]}" up -d --wait

# This script deliberately does not read .env
export DATABASE_URL="postgres://assistente:test@127.0.0.1:5434/assistente_test"
export OLLAMA_URL="http://127.0.0.1:9"
export CHAT_MODEL="fake-chat"
export EMBED_MODEL="fake-embed"
export TIMEZONE="America/Sao_Paulo"
export MAX_DISTANCE="0.55"
export LLM_TIMEOUT_MS="10000"

rc=0
npx tsx --test --test-concurrency=1 "src/**/__tests__/integration.test.ts" || rc=$?
exit "$rc"
