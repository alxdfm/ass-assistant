#!/usr/bin/env bash
# Restores a dump made by backup-db.sh, REPLACING the current contents of the database.
# Env: DB_NAME (default assistente); honours COMPOSE_FILE and COMPOSE_PROJECT_NAME.
# Usage: bash scripts/restore-db.sh <file> --yes
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"

# Resolve the dump path before changing directory
file=""
yes=0
for arg in "$@"; do
  case "$arg" in
    --yes) yes=1 ;;
    -*) die "Unknown option: $arg (usage: restore-db.sh <file> --yes)" ;;
    *)
      [[ -z "$file" ]] || die "Only one dump file may be given."
      file="$arg"
      ;;
  esac
done
[[ -n "$file" ]] || die "Usage: restore-db.sh <file> --yes"
[[ "$yes" == "1" ]] || die "Refusing to restore without --yes: this REPLACES the contents of the database."
[[ -f "$file" ]] || die "File not found: $file"
file="$(readlink -f "$file")"

repo_root
require_cmd docker
db="${DB_NAME:-assistente}"
[[ "$db" =~ ^[A-Za-z0-9_]+$ ]] || die "Invalid DB_NAME '$db' (allowed: letters, digits, underscore)."
export DB_NAME="$db"

# Validate the dump before touching the database
docker compose exec -T db pg_restore --list <"$file" >/dev/null ||
  die "'$file' is not a valid pg_dump custom-format file; the database was not touched."

print_counts() {
  local t count
  for t in anotacoes trechos; do
    count="$(db_psql "select count(*) from ${t}" 2>/dev/null | tr -d '[:space:]' || true)"
    echo "  ${t}: ${count:-n/a} rows"
  done
}

# Resolved compose project name (COMPOSE_PROJECT_NAME, the file's top-level name:, or the directory)
project="$(docker compose config 2>/dev/null | awk '/^name:/ {print $2; exit}' || true)"
echo "Target database: '$db' (compose project: ${project:-unknown}, file: ${COMPOSE_FILE:-docker-compose.yml})"
echo "Current contents (about to be replaced):"
print_counts

# Safety backup of the current contents; abort if it cannot be made
log "Writing a safety backup of the current database first"
bash scripts/backup-db.sh || die "The safety backup failed; the database was not touched."

# One transaction, stop at the first error: a failed restore leaves the previous data in place
docker compose exec -T db pg_restore -U assistente -d "$db" --clean --if-exists --no-owner \
  --single-transaction --exit-on-error <"$file" ||
  die "pg_restore failed; the transaction was rolled back and the previous data is intact."
ok "Restore finished into database '$db'"
echo "Contents after the restore:"
print_counts
