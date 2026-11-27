#!/usr/bin/env bash
# Shared helpers for the VM-side scripts. Sourced by scripts/*.sh; never run directly.
# shellcheck shell=bash

FAILS=0

log() { printf '[..]   %s\n' "$*"; }
ok() { printf '[OK]   %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
fail() {
  printf '[FAIL] %s\n' "$*" >&2
  FAILS=$((FAILS + 1))
}
die() {
  printf '[FAIL] %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1${2:+ ($2)}"
}

# cd to the repository root (the parent of scripts/)
repo_root() {
  local here
  here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  cd "$here/.." || die "Cannot enter the repository root"
}

# Reads KEY from .env without sourcing it (values are never executed)
env_get() {
  local key="$1" file="${ENV_FILE:-.env}"
  [[ -f "$file" ]] || return 0
  { grep -E "^${key}=" "$file" || true; } | tail -1 | cut -d= -f2- | tr -d '\r'
}

# Sets KEY=VALUE in .env only if the key is missing or empty. Returns 0 if it changed the file.
env_set_if_empty() {
  local key="$1" value="$2" file="${ENV_FILE:-.env}" current escaped
  current="$(env_get "$key")"
  if [[ -n "$current" ]]; then
    return 1
  fi
  if grep -qE "^${key}=" "$file"; then
    escaped=$(printf '%s' "$value" | sed -e 's/[\\&|]/\\&/g')
    sed -i "s|^${key}=.*|${key}=${escaped}|" "$file"
  else
    printf '%s=%s\n' "$key" "$value" >>"$file"
  fi
  return 0
}

node_major() {
  node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0
}

# Prints the octal mode of a path (e.g. 600)
file_mode() { stat -c '%a' "$1"; }

# psql helper against the compose "db" service (honours COMPOSE_FILE / COMPOSE_PROJECT_NAME)
db_psql() {
  docker compose exec -T db psql -U assistente -d "${DB_NAME:-assistente}" -tAc "$1"
}
