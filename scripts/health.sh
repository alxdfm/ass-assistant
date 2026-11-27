#!/usr/bin/env bash
# Overall health report of the VM side. Prints OK/WARN/FAIL lines; exits 1 if any FAIL.
# Usage: bash scripts/health.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

# Node and dependencies
if command -v node >/dev/null 2>&1 && (($(node_major) >= 24)); then ok "Node $(node -v)"; else fail "Node >= 24 required"; fi
if [[ -d node_modules ]]; then ok "node_modules present"; else fail "node_modules missing (run: bash scripts/bootstrap.sh)"; fi

# .env
required_keys=(POSTGRES_PASSWORD DATABASE_URL OLLAMA_URL CHAT_MODEL EMBED_MODEL TIMEZONE MAX_DISTANCE LLM_TIMEOUT_MS GOOGLE_OAUTH_PORT)
if [[ -f .env ]]; then
  ok ".env exists"
  if [[ "$(file_mode .env)" == "600" ]]; then ok ".env mode 600"; else fail ".env mode is $(file_mode .env) (expected 600)"; fi
  for key in "${required_keys[@]}"; do
    if [[ -n "$(env_get "$key")" ]]; then ok "$key is set"; else fail "$key is missing or empty in .env"; fi
  done
else
  fail ".env missing (run: bash scripts/bootstrap.sh)"
fi

# Secret files
for f in credentials.json token.json; do
  if [[ -f "$f" ]]; then
    if [[ "$(file_mode "$f")" == "600" ]]; then ok "$f mode 600"; else fail "$f mode is $(file_mode "$f") (expected 600)"; fi
  fi
done

# Ignore rules
if git rev-parse --git-dir >/dev/null 2>&1; then
  for p in .env credentials.json token.json client_secret_x.json backups/x knowledge/x.md docs/private/x; do
    if git check-ignore -q "$p"; then ok "git ignores $p"; else fail "git does NOT ignore $p"; fi
  done
else
  warn "Not a git repository: ignore rules not checked"
fi

# Database
if command -v docker >/dev/null 2>&1; then
  health="$(docker compose ps db --format '{{.Health}}' 2>/dev/null | head -1 || true)"
  if [[ "$health" == "healthy" ]]; then
    ok "Database container is healthy"
    ext="$(db_psql "select extversion from pg_extension where extname='vector'" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ -n "$ext" ]]; then ok "pgvector extension $ext"; else fail "pgvector extension not installed"; fi
    for t in anotacoes trechos; do
      count="$(db_psql "select count(*) from ${t}" 2>/dev/null | tr -d '[:space:]' || true)"
      if [[ -n "$count" ]]; then ok "table ${t}: ${count} rows"; else fail "table ${t} not found"; fi
    done
  else
    fail "Database container is not healthy (state: '${health:-not running}'). Run: npm run db:up"
  fi
else
  fail "docker not found"
fi

# Ollama proxy (expected to fail until the host runbook is done)
if bash scripts/check-ollama-proxy.sh --quick; then
  ok "Ollama proxy reachable"
else
  fail "Ollama proxy check failed (expected until docs/runbooks/host-setup.md is done)"
fi

# Voice
whisper_bin="$(env_get WHISPER_BIN)"
whisper_model="$(env_get WHISPER_MODEL)"
if [[ -z "$whisper_bin" || -z "$whisper_model" ]]; then
  warn "WHISPER_BIN / WHISPER_MODEL not set (run: bash scripts/install-whisper.sh)"
else
  if [[ -x "$whisper_bin" ]]; then ok "WHISPER_BIN is executable"; else fail "WHISPER_BIN is not executable: $whisper_bin"; fi
  if [[ -f "$whisper_model" ]]; then ok "WHISPER_MODEL exists"; else fail "WHISPER_MODEL not found: $whisper_model"; fi
fi
if command -v arecord >/dev/null 2>&1; then ok "arecord present"; else warn "arecord not found (run: bash scripts/setup-system.sh)"; fi

# Application code
if [[ -f src/main.ts ]]; then ok "src/main.ts present"; else warn "src/ not implemented yet - the tests in src/__tests__/ are the spec"; fi

# Disk
avail_kb="$(df -Pk / | awk 'NR==2 {print $4}')"
if ((avail_kb < 5 * 1024 * 1024)); then
  warn "Less than 5 GB free on / ($((avail_kb / 1024 / 1024)) GB)"
else
  ok "Free disk on /: $((avail_kb / 1024 / 1024)) GB"
fi

if [[ "$FAILS" -gt 0 ]]; then
  echo "${FAILS} check(s) failed." >&2
  exit 1
fi
echo "All checks passed."
