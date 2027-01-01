#!/usr/bin/env bash
# =============================================================================
# collect-fixed-host-vm.sh - second fixed-host comparison (non-GitHub host)
#
# Purpose: the paper's matched-host comparison (analysis vs. controls vs. legitimate installs on
# the SAME host) currently uses GitHub-hosted runners only. This script repeats it on one
# self-managed VM (e.g. a DigitalOcean droplet): ordinary installation setups AND the scanners all
# run on the same machine, so differences cannot come from the host.
#
# Run as root on a fresh Ubuntu 24.04 VM, after scripts/bootstrap-vm.sh:
#     sudo bash scripts/bootstrap-vm.sh
#     sudo RUNS=5 bash scripts/collect-fixed-host-vm.sh
# Output: out-fixedhost/<ENV>/run-<n>/install-*.json  (+ context.txt); then
#     tar czf fixedhost-traces.tgz out-fixedhost   and send the archive back.
#
# Environments (RUNS fresh projects each; every run exercises install, import, execute):
#   VM-L1 host npm install as root            VM-L5 docker node:22-alpine
#   VM-L2 host npm install as unprivileged    VM-L6 docker + gVisor (runsc) node:22-bookworm
#   VM-L3 docker node:22-bookworm              VM-L7 rootless podman node:22-bookworm
#   VM-L4 docker node:22-bookworm-slim         VM-C1 host npm install under strace -f (control)
# Scanners on the same VM (set SKIP_SCANNERS=1 to skip): OpenSSF, Packj trace, Packj sandbox,
# LATCH via scripts/run-scanners-on-vm.sh, and PMG (--sandbox) below.
# The probe is benign: it reads environment properties, records presence/counts only, makes no
# network connection. Nothing here contacts a registry with the probe.
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
RUNS="${RUNS:-5}"
OUT="${OUT:-$REPO/out-fixedhost}"
TGZ="$REPO/packages/npm-probing-package-0.2.0.tgz"
mkdir -p "$OUT"
log() { echo "[$(date -u +%H:%M:%S)] $*"; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
[ -f "$TGZ" ] || { echo "probe tarball missing: $TGZ"; exit 1; }

# the commands run inside every environment (POSIX sh, works in alpine)
PROBE_SH='set -u; P=$(mktemp -d); cd "$P"; npm init -y >/dev/null 2>&1;
npm install /probe/probe.tgz --no-audit --no-fund >/dev/null 2>&1 || echo "install failed";
node --input-type=module -e "await import(\"npm-probing-package\")" >/dev/null 2>&1 || echo "import failed";
npx --no-install npm-probing-package >/dev/null 2>&1 || echo "execute failed";
mkdir -p /out; find "$P/node_modules/npm-probing-package" "$(node -e "console.log(require(\"os\").tmpdir())")/npm-probing-package-results" -name "install-*.json" -exec cp {} /out/ \; 2>/dev/null;
rm -rf "$(node -e "console.log(require(\"os\").tmpdir())")/npm-probing-package-results"; ls /out | wc -l'

context() { # <dest> <env>
  { echo "env=$2 host=$(hostname -s) kernel=$(uname -r) arch=$(uname -m) date=$(date -u +%FT%TZ)";
    echo "cpu=$(nproc) mem_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo)"; } > "$1/context.txt"
}

run_host() { # <env> <user|root> [wrapper]
  local env="$1" who="$2" wrap="${3:-}"
  for i in $(seq 1 "$RUNS"); do
    local d="$OUT/$env/run-$i"; mkdir -p "$d"; local stage; stage=$(mktemp -d); mkdir -p "$stage/probe" "$stage/out"
    cp "$TGZ" "$stage/probe/probe.tgz"; chmod -R a+rwX "$stage"
    local cmd; cmd=$(printf '%s' "$PROBE_SH" | sed "s#/probe/#$stage/probe/#g; s#/out#$stage/out#g")
    if [ "$who" = user ]; then su - probeuser -c "export HOME=/home/probeuser npm_config_cache=/home/probeuser/.npm; $wrap sh -c '$(printf '%s' "$cmd" | sed "s/'/'\\\\''/g")'"
    else $wrap sh -c "$cmd"; fi
    cp "$stage"/out/install-*.json "$d/" 2>/dev/null; context "$d" "$env"; rm -rf "$stage"
    log "$env run $i: $(ls "$d"/install-*.json 2>/dev/null | wc -l) trace(s)"
  done
}

run_container() { # <env> <engine> <image> [extra args]
  local env="$1" eng="$2" img="$3"; shift 3
  for i in $(seq 1 "$RUNS"); do
    local d="$OUT/$env/run-$i"; mkdir -p "$d"
    $eng run --rm "$@" -v "$TGZ:/probe/probe.tgz:ro" -v "$d:/out" "$img" sh -c "$PROBE_SH"
    context "$d" "$env"; log "$env run $i: $(ls "$d"/install-*.json 2>/dev/null | wc -l) trace(s)"
  done
}

log "setup: unprivileged user, gVisor, podman"
id probeuser >/dev/null 2>&1 || useradd -m -s /bin/bash probeuser
if ! command -v runsc >/dev/null; then
  ( set -e; ARCH=$(uname -m); URL=https://storage.googleapis.com/gvisor/releases/release/latest/${ARCH}
    cd /usr/local/bin && curl -fsSLO "$URL/runsc" && curl -fsSLO "$URL/containerd-shim-runsc-v1" && chmod a+rx runsc containerd-shim-runsc-v1
    runsc install && systemctl restart docker ) || log "gVisor install failed; VM-L6 will be skipped"
fi
command -v podman >/dev/null || apt-get install -y podman uidmap slirp4netns >/dev/null 2>&1 || log "podman install failed"

run_host VM-L1 root
run_host VM-L2 user
run_container VM-L3 docker node:22-bookworm
run_container VM-L4 docker node:22-bookworm-slim
run_container VM-L5 docker node:22-alpine
docker info 2>/dev/null | grep -q runsc && run_container VM-L6 docker node:22-bookworm --runtime=runsc || log "skip VM-L6 (no runsc)"
if command -v podman >/dev/null; then
  for i in $(seq 1 "$RUNS"); do
    d="$OUT/VM-L7/run-$i"; mkdir -p "$d"; chown probeuser "$d"; cp "$TGZ" /home/probeuser/probe.tgz; chown probeuser /home/probeuser/probe.tgz
    su - probeuser -c "podman run --rm -v /home/probeuser/probe.tgz:/probe/probe.tgz:ro,Z -v $d:/out:Z docker.io/library/node:22-bookworm sh -c '$(printf '%s' "$PROBE_SH" | sed "s/'/'\\\\''/g")'"
    context "$d" VM-L7; log "VM-L7 run $i: $(ls "$d"/install-*.json 2>/dev/null | wc -l) trace(s)"
  done
fi
run_host VM-C1 root "strace -f -o /dev/null"

if [ "${SKIP_SCANNERS:-0}" != 1 ]; then
  log "scanners on the same VM"
  OUT="$OUT/scanners" RUNS="$RUNS" SCANNERS="openssf packj-trace packj-sandbox latch" bash "$REPO/scripts/run-scanners-on-vm.sh" || true
  log "PMG (--sandbox) on the same VM"
  npm install -g @safedep/pmg --no-audit --no-fund >/dev/null 2>&1 || log "PMG install failed"
  if command -v pmg >/dev/null; then
    export PMG_DISABLE_TELEMETRY=true
    sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 >/dev/null 2>&1 || true   # as in collect-pmg-landlock.yml
    for i in $(seq 1 "$RUNS"); do
      d="$OUT/scanners/pmg-vm-run-$i"; mkdir -p "$d"; P=$(mktemp -d); mkdir -p "$P/out" "$P/.npmcache"
      printf '{"name":"pmg-app-%s","version":"1.0.0","private":true}\n' "$i" > "$P/package.json"
      ( cd "$P" && NPM_PROBE_OUTPUT_DIR="$P/out" NPM_CONFIG_CACHE="$P/.npmcache" \
          pmg --sandbox npm install "$TGZ" --no-audit --no-fund >/dev/null 2>&1 ) || log "pmg run $i nonzero"
      cp "$P"/out/install-*.json "$d/" 2>/dev/null; context "$d" PMG-VM
      log "pmg run $i: $(ls "$d"/install-*.json 2>/dev/null | wc -l) trace(s)"
    done
  fi
fi
log "done -> $OUT ; archive with: tar czf fixedhost-traces.tgz -C $(dirname "$OUT") $(basename "$OUT")"
