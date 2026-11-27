#!/usr/bin/env bash
# Creates .env (with a generated database password), installs npm dependencies and starts the dev database.
# Idempotent: an existing .env is never modified. Does NOT run the tests (they are red until src/ exists).
# Usage: bash scripts/bootstrap.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

require_cmd node
require_cmd docker
require_cmd openssl
docker compose version >/dev/null 2>&1 || die "'docker compose' is not available."
if (($(node_major) < 24)); then
  die "Node >= 24 is required (found $(node -v))."
fi

if [[ ! -f .env ]]; then
  if docker volume inspect ass-assistant_dados >/dev/null 2>&1; then
    die "Existing database volume 'ass-assistant_dados' found but .env is missing. Restore your .env instead of generating a new password, or remove the volume deliberately (this deletes all notes)."
  fi
  [[ -f .env.example ]] || die ".env.example not found."
  (
    umask 077
    cp .env.example .env
  )
  pw="$(openssl rand -hex 24)"
  sed -i "s/change-me/${pw}/g" .env
  chmod 600 .env
  if grep -q 'change-me' .env; then
    die "Placeholder 'change-me' is still present in .env."
  fi
  ok ".env created with a generated password (mode 600)"
else
  ok ".env already exists (left untouched)"
  mode="$(file_mode .env)"
  if [[ "$mode" != "600" ]]; then
    warn ".env has mode $mode; run: chmod 600 .env"
  fi
fi

mkdir -p knowledge backups
chmod 700 backups

if [[ -f package-lock.json ]]; then
  npm ci
else
  npm install
fi

docker compose up -d --wait

tables="$(docker compose exec -T db psql -U assistente -d assistente -tAc "select to_regclass('anotacoes') is not null and to_regclass('trechos') is not null" | tr -d '[:space:]')"
if [[ "$tables" != "t" ]]; then
  die "Tables 'anotacoes'/'trechos' not found. The init SQL only runs on an empty volume; see docs/runbooks/vm-setup.md (schema changes)."
fi
ok "Database is healthy and the schema is present"

cat <<'NEXT'

Next steps:
  1. Host side: follow docs/runbooks/host-setup.md, then: npm run proxy:check
  2. bash scripts/install-whisper.sh
  3. npm run voice:test
  4. docs/runbooks/google-calendar.md
  5. npm run verify   (red until src/ is written: the tests are the spec)
NEXT
