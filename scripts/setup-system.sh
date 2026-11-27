#!/usr/bin/env bash
# Installs the system packages the VM needs. Uses sudo for apt only.
# Usage: bash scripts/setup-system.sh [--with-ffmpeg]
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$(readlink -f "$0")")/lib.sh"
repo_root

with_ffmpeg=0
for arg in "$@"; do
  case "$arg" in
    --with-ffmpeg) with_ffmpeg=1 ;;
    *) die "Unknown argument: $arg (usage: setup-system.sh [--with-ffmpeg])" ;;
  esac
done

packages=(build-essential cmake git alsa-utils shellcheck)
if [[ "$with_ffmpeg" == "1" ]]; then
  packages+=(ffmpeg)
fi

echo "This script runs 'sudo apt-get update' and 'sudo apt-get install -y ${packages[*]}'."
echo "Nothing else uses sudo. You may be asked for your password."

sudo apt-get update
sudo apt-get install -y "${packages[@]}"

require_cmd node
if (($(node_major) < 24)); then
  die "Node >= 24 is required (found $(node -v)). See .nvmrc."
fi
ok "Node $(node -v)"

docker compose version >/dev/null 2>&1 || die "'docker compose' is not available. Install Docker Engine with the Compose plugin."
ok "$(docker compose version)"

echo
echo "Next step: bash scripts/bootstrap.sh"
