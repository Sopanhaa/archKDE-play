#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/lib/common.sh"
source "$ROOT_DIR/config/packages.conf"

log INFO "Updating official packages and installing base tools."
if ! confirm_legacy_nvidia_upgrade; then
    die "System upgrade stopped to protect the installed NVIDIA driver; nothing was upgraded."
fi
sudo_run pacman -Syu
install_available_packages "${SYSTEM_PACKAGES[@]}"
