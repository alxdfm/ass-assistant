#!/usr/bin/env bash
# Records a few seconds from the default audio input and transcribes them with whisper.cpp.
# Usage: bash scripts/test-voice.sh [seconds]     (default 5)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

seconds="${1:-5}"
[[ "$seconds" =~ ^[1-9][0-9]*$ ]] || die "seconds must be a positive integer"

require_cmd arecord "run: bash scripts/setup-system.sh"
bin="$(env_get WHISPER_BIN)"
model="$(env_get WHISPER_MODEL)"
[[ -n "$bin" && -n "$model" ]] || die "WHISPER_BIN / WHISPER_MODEL are not set in .env. Run: bash scripts/install-whisper.sh"
[[ -x "$bin" ]] || die "WHISPER_BIN is not executable: $bin"
[[ -f "$model" ]] || die "WHISPER_MODEL not found: $model"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Recording ${seconds}s - speak now..."
arecord -q -f S16_LE -r 16000 -c 1 -d "$seconds" "$tmp/fala.wav"

text="$("$bin" -m "$model" -f "$tmp/fala.wav" -l pt -ng -nt -np)"
echo "Transcription:"
echo "$text"

if [[ -z "${text//[[:space:]]/}" ]]; then
  warn "Empty transcription. A headless VM often has a silent audio input; see docs/troubleshooting.md (arecord silent)."
else
  ok "Voice pipeline works"
fi
