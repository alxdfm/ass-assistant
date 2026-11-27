#!/usr/bin/env bash
# Fails closed if any non-ignored file, the git index, the commit history (authors, messages and the file contents of every commit) or the git identity matches
# the local-only denylist (docs/private/public-text-denylist.txt). The denylist itself is never part of
# the repository. There is no skip path: a missing or empty denylist is an error.
# Exit codes: 0 clean, 1 leak or missing/empty denylist, 2 tool or pattern error.
# Usage: bash scripts/check-public-text.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
  echo "[FAIL] Not inside a git work tree: public-text check cannot run" >&2
  exit 2
}

denylist="docs/private/public-text-denylist.txt"
if [[ ! -f "$denylist" ]]; then
  echo "[FAIL] Denylist missing/empty: public-text check cannot run ($denylist)" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Drop blank lines and comments: an empty pattern would match every line
grep -vE '^[[:space:]]*(#|$)' "$denylist" >"$tmp/patterns" || true
if [[ ! -s "$tmp/patterns" ]]; then
  echo "[FAIL] Denylist missing/empty: public-text check cannot run ($denylist)" >&2
  exit 1
fi

# From here on every search exit code is mapped explicitly
set +e

# Validate the patterns first: grep exits 2 on an invalid regex even with empty input
grep -iE -f "$tmp/patterns" </dev/null >/dev/null 2>"$tmp/pattern-error"
rc=$?
if [[ "$rc" -ge 2 ]]; then
  echo "[FAIL] invalid pattern in denylist ($denylist): $(head -1 "$tmp/pattern-error")" >&2
  exit 2
fi

leaks=0

# search LABEL CMD...: runs a search whose output is the matching lines (0 found, 1 clean, >=2 error)
search() {
  local label="$1" rc
  shift
  "$@"
  rc=$?
  case "$rc" in
    0)
      echo "[FAIL] Public-text match in: $label" >&2
      leaks=1
      ;;
    1) ;;
    *)
      echo "[FAIL] git grep failed (exit $rc) while searching: $label" >&2
      exit 2
      ;;
  esac
}

search "working tree" git grep --untracked -nIiE -f "$tmp/patterns" -- .
search "git index" git grep --cached -nIiE -f "$tmp/patterns" -- .

# package-lock.json is scanned like any other file above; additionally every "resolved" URL must be the
# public npm registry, and no file:/link:/workspace: entry is allowed (a local path would publish it)
lock_pathspec=':(glob)**/package-lock.json'
lock_scan() {
  local label="$1" rc
  shift
  "$@" >"$tmp/lock-lines" 2>"$tmp/lock-error"
  rc=$?
  if [[ "$rc" -ge 2 ]]; then
    echo "[FAIL] git grep failed (exit $rc) while searching: $label: $(head -1 "$tmp/lock-error")" >&2
    exit 2
  fi
  awk '
    /"resolved"/ && !/"resolved": *"https:\/\/registry\.npmjs\.org\// { print; next }
    /"link": *true/ { print; next }
    /"(file|link|workspace):/ { print }
  ' "$tmp/lock-lines" >"$tmp/lock-bad"
  if [[ -s "$tmp/lock-bad" ]]; then
    echo "[FAIL] Non-registry lockfile entry in: $label (allowed: https://registry.npmjs.org/ only)" >&2
    head -5 "$tmp/lock-bad" >&2
    leaks=1
  fi
}
lock_re='"resolved"|"link": *true|"(file|link|workspace):'
lock_scan "package-lock.json (working tree)" git grep --untracked -nIE "$lock_re" -- "$lock_pathspec"
lock_scan "package-lock.json (git index)" git grep --cached -nIE "$lock_re" -- "$lock_pathspec"

if git rev-parse --verify -q HEAD >/dev/null 2>&1; then
  git log --all --format='%an%n%ae%n%cn%n%ce%n%B' >"$tmp/history" 2>"$tmp/history-error"
  rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "[FAIL] git log failed (exit $rc): $(head -1 "$tmp/history-error")" >&2
    exit 2
  fi
  search "commit history (authors and messages)" grep -niE -f "$tmp/patterns" "$tmp/history"

  # File contents of every commit: a leak added and later removed is still public in the history
  mapfile -t commits < <(git rev-list --all 2>"$tmp/revlist-error")
  if [[ "${#commits[@]}" -eq 0 ]]; then
    echo "[FAIL] git rev-list returned no commits although HEAD exists: $(head -1 "$tmp/revlist-error")" >&2
    exit 2
  fi
  # Batches keep the argument list small on long histories
  for ((i = 0; i < ${#commits[@]}; i += 100)); do
    search "commit history (file contents)" \
      git grep -nIiE -f "$tmp/patterns" "${commits[@]:i:100}" -- .
    lock_scan "package-lock.json (commit history)" \
      git grep -nIE "$lock_re" "${commits[@]:i:100}" -- "$lock_pathspec"
  done
fi

# Identity used for commits
git_name="$(git config user.name)"
git_email="$(git config user.email)"
if [[ -z "$git_name" || -z "$git_email" ]]; then
  echo "[FAIL] git user.name / user.email are not set" >&2
  leaks=1
else
  printf '%s\n%s\n' "$git_name" "$git_email" >"$tmp/identity"
  search "git identity (user.name / user.email)" grep -niE -f "$tmp/patterns" "$tmp/identity"
  if [[ "$git_email" != *@users.noreply.github.com ]]; then
    echo "[WARN] git user.email is not a GitHub noreply address: commits will publish it" >&2
  fi
fi

if [[ "$leaks" -ne 0 ]]; then
  echo "Public-text check FAILED: see the messages and matching lines above." >&2
  exit 1
fi
ok "Public-text check passed"
