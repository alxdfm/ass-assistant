#!/usr/bin/env bash
# Dumps the database to backups/<db>-YYYYmmdd-HHMMSS.dump (pg_dump -Fc, mode 600).
# Env: DB_NAME (default assistente); honours COMPOSE_FILE and COMPOSE_PROJECT_NAME.
# Usage: bash scripts/backup-db.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

require_cmd docker
umask 077
mkdir -p backups
chmod 700 backups

db="${DB_NAME:-assistente}"
[[ "$db" =~ ^[A-Za-z0-9_]+$ ]] || die "Invalid DB_NAME '$db' (allowed: letters, digits, underscore)."
file="backups/${db}-$(date +%Y%m%d-%H%M%S).dump"
# Written to a .tmp file and renamed only after validation: a failed dump never looks like a backup
tmp_file="${file}.tmp"
trap 'rm -f "$tmp_file"' EXIT

if ! docker compose exec -T db pg_dump -U assistente -d "$db" -Fc >"$tmp_file"; then
  die "pg_dump failed for database '$db'"
fi
if [[ ! -s "$tmp_file" ]]; then
  die "The dump is empty; removed."
fi
if ! docker compose exec -T db pg_restore --list <"$tmp_file" >/dev/null; then
  die "The dump could not be validated with pg_restore --list; removed."
fi
mv -- "$tmp_file" "$file"

ok "Backup written: $file ($(du -h "$file" | cut -f1))"
echo "It contains personal notes: store it encrypted and off the VM; never commit it."
