#!/usr/bin/env bash
# =============================================================================
# bootstrap-vm.sh — base prerequisites for run-scanners-on-vm.sh
#
# Run ONCE on a fresh Ubuntu 22.04/24.04 VM (as root, e.g. a DigitalOcean
# droplet) before running the scanner orchestrator. Installs git, build tools,
# python3, Node 22, and Docker. Idempotent — safe to re-run.
# =============================================================================
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "[bootstrap] apt base packages..."
apt-get update -y
apt-get install -y git curl ca-certificates build-essential make \
                   python3 python3-pip strace software-properties-common

echo "[bootstrap] Node.js 22..."
if ! command -v node >/dev/null 2>&1 || ! node -v | grep -qE '^v2[2-9]'; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi

echo "[bootstrap] Docker..."
command -v docker >/dev/null 2>&1 || apt-get install -y docker.io
systemctl enable --now docker 2>/dev/null || true

echo
echo "[bootstrap] done:"
echo "   node $(node -v)  |  npm $(npm -v)  |  $(docker --version 2>/dev/null || echo 'docker: not running')"
echo
echo "Next — run the scanners ONE AT A TIME the first time, e.g.:"
echo "   SCANNERS=openssf    ./scripts/run-scanners-on-vm.sh"
echo "   SCANNERS=latch      ./scripts/run-scanners-on-vm.sh"
echo "   SCANNERS=pack-a-mal ./scripts/run-scanners-on-vm.sh"
echo "Then: zip the out/ folder and send it back."
