#!/usr/bin/env bash
# Builds whisper.cpp (CPU) at a pinned tag, downloads a model and records the paths in .env.
# Env: WHISPER_DIR (default $HOME/whisper.cpp), WHISPER_REF (default v1.9.6), WHISPER_MODEL_NAME (default small).
# Usage: bash scripts/install-whisper.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

WHISPER_DIR="${WHISPER_DIR:-$HOME/whisper.cpp}"
WHISPER_REF="${WHISPER_REF:-v1.9.6}"
WHISPER_MODEL_NAME="${WHISPER_MODEL_NAME:-small}"

for c in git cmake make g++; do
  command -v "$c" >/dev/null 2>&1 || die "Required command not found: $c. Run: bash scripts/setup-system.sh"
done

if [[ -d "$WHISPER_DIR/.git" ]]; then
  if [[ -z "$(git -C "$WHISPER_DIR" status --porcelain)" ]]; then
    git -C "$WHISPER_DIR" fetch --depth 1 origin tag "$WHISPER_REF"
    git -C "$WHISPER_DIR" checkout "$WHISPER_REF"
  else
    warn "$WHISPER_DIR has local changes: using it as is."
  fi
elif [[ -e "$WHISPER_DIR" ]]; then
  die "$WHISPER_DIR exists but is not a git checkout."
else
  git clone --depth 1 --branch "$WHISPER_REF" https://github.com/ggml-org/whisper.cpp "$WHISPER_DIR"
fi

(
  cd "$WHISPER_DIR"
  cmake -B build -DCMAKE_BUILD_TYPE=Release
  cmake --build build -j"$(nproc)" --config Release
  model_file="models/ggml-${WHISPER_MODEL_NAME}.bin"
  if [[ -f "$model_file" ]]; then
    echo "Model already present: $model_file"
  else
    bash ./models/download-ggml-model.sh "$WHISPER_MODEL_NAME"
  fi
)

bin="$WHISPER_DIR/build/bin/whisper-cli"
model="$WHISPER_DIR/models/ggml-${WHISPER_MODEL_NAME}.bin"
[[ -x "$bin" ]] || die "Build finished but $bin was not produced."
[[ -f "$model" ]] || die "Model file not found: $model"

# Pinned SHA-256 of the ggml models (Hugging Face LFS object ids of ggerganov/whisper.cpp, 2026-11-26).
# To re-pin (upstream republished a model): verify the new file against the upstream source first
# (Hugging Face LFS object id of ggerganov/whisper.cpp), then update this table in a reviewed commit.
# Never re-pin just to make the check pass.
declare -A MODEL_SHA256=(
  [small]="1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"
  [small-q5_1]="ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"
  [base]="60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
)
if [[ -n "${MODEL_SHA256[$WHISPER_MODEL_NAME]:-}" ]]; then
  actual="$(sha256sum "$model" | cut -d' ' -f1)"
  [[ "$actual" == "${MODEL_SHA256[$WHISPER_MODEL_NAME]}" ]] ||
    die "SHA-256 of $model ($actual) does not match the pinned value (${MODEL_SHA256[$WHISPER_MODEL_NAME]}). Deleting the file and retrying only helps if the download was corrupted; if the same hash comes back, upstream changed the model: verify it against the upstream LFS object id, then update the MODEL_SHA256 table in scripts/install-whisper.sh in a reviewed commit."
  ok "Model SHA-256 matches the pinned value"
else
  warn "No pinned SHA-256 for model '$WHISPER_MODEL_NAME': its integrity was not verified (known gap)."
fi

if [[ -f .env ]]; then
  for pair in "WHISPER_BIN=$bin" "WHISPER_MODEL=$model"; do
    key="${pair%%=*}"
    value="${pair#*=}"
    if env_set_if_empty "$key" "$value"; then
      ok "$key written to .env"
    else
      echo "$key is already set in .env; installed value: $value"
    fi
  done
else
  warn ".env not found; set these values manually after running bootstrap:"
  echo "WHISPER_BIN=$bin"
  echo "WHISPER_MODEL=$model"
fi
ok "whisper.cpp ${WHISPER_REF} ready. Next: npm run voice:test"
