#!/usr/bin/env bash
# =============================================================================
# run-scanners-on-vm.sh  —  "second substrate" collection
#
# Runs the five package-analysis scanners (OpenSSF, Packj trace, Packj sandbox,
# LATCH, FV8, Pack-A-Mal) against the v3 three-phase probe ON THIS MACHINE (a
# plain Linux VM, NOT GitHub Actions), 5 runs each, and collects every probe
# trace into  out/<scanner>-vm-substrate-run-NN/ .
#
# It is a faithful port of the per-scanner GitHub Actions workflows
# (.github/workflows/*.yml) and reuses their own build/run scripts under
# experiments/<scanner>/ — which fall back to /tmp off GitHub, so they run here.
#
# IMPORTANT, PLEASE READ:
#   * This was written from your workflows but COULD NOT be tested end-to-end
#     (no gVisor / apptainer / V8 build in the authoring environment). Run it
#     ONE SCANNER AT A TIME the first time to shake out VM-vs-GitHub differences:
#         SCANNERS="packj-trace" ./scripts/run-scanners-on-vm.sh
#     Each scanner logs to out/<scanner>.log and failures are isolated.
#   * Requires: Ubuntu 22.04/24.04, sudo, Docker, ~50 GB disk, ≥8 GB RAM.
#     FV8 compiles V8 (30–60 min). LATCH/Packj-sandbox build images/tools.
#   * Run from the root of the GitHub-actions-probe-experiment checkout.
# =============================================================================
set -uo pipefail

# ---- config ---------------------------------------------------------------
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"
RUNS="${RUNS:-5}"
OUT="${OUT:-$REPO/out}"
WORK="${WORK:-${TMPDIR:-/tmp}/scanner-substrate}"
PROBE_SRC="${PROBE_SRC:-$REPO/../environment-fingerprinting}"   # v3 probe source
SCANNERS="${SCANNERS:-openssf packj-trace packj-sandbox latch fv8 pack-a-mal}"
mkdir -p "$OUT" "$WORK"

log()  { echo "[$(date -u +%H:%M:%S)] $*"; }
fail() { echo "::warn:: $*" >&2; }

# ---- build the v3 probe tarball once --------------------------------------
build_probe() {
  if [ -d "$PROBE_SRC" ]; then
    ( cd "$PROBE_SRC" && rm -f npm-probing-package-*.tgz && npm pack >/dev/null )
    PROBE_TGZ="$(ls "$PROBE_SRC"/npm-probing-package-0.2.0.tgz)"
  else
    PROBE_TGZ="$REPO/packages/npm-probing-package-0.2.0.tgz"   # committed v3 tarball
  fi
  [ -f "$PROBE_TGZ" ] || { echo "FATAL: v3 probe tarball not found"; exit 1; }
  # sanity: schemaVersion 3
  node -e "const t=require('child_process').execSync('tar -xzO -f \"$PROBE_TGZ\" package/src/collect.js').toString();process.exit(t.includes('schemaVersion: 3')?0:1)" \
    && log "probe OK (v3): $PROBE_TGZ" || { echo "FATAL: tarball is not schemaVersion 3"; exit 1; }
}

# harvest every install-*.json found under $1 into a labelled run folder
harvest() { # <search-dir> <scanner> <run-nn>
  local dir="$1" scn="$2" nn="$3"; local dest="$OUT/$scn-vm-substrate-run-$nn"
  mkdir -p "$dest"
  find "$dir" -type f -name 'install-*.json' ! -name '*.tmp' -exec cp {} "$dest/" \; 2>/dev/null || true
  local n; n=$(ls "$dest"/install-*.json 2>/dev/null | wc -l)
  log "  $scn run $nn: collected $n trace(s) -> $dest"
}

# gVisor scanners (OpenSSF, Pack-A-Mal) discard the sandbox FS and keep only
# stdout + write-buffers, so they need the stdout-emitting probe variant, not
# the main probe (whose on-disk trace is thrown away). Shared by both.
build_openssf_probe() {
  ( cd "$REPO/openssf-probe" && npm pack >/dev/null 2>&1 )
  OPENSSF_PROBE="$(ls "$REPO"/openssf-probe/openssf-env-probe-*.tgz | head -1)"
}

# ---- OpenSSF (verified recipe: run_analysis.sh + stdout probe) -------------
setup_openssf() {
  command -v docker >/dev/null || { sudo apt-get update && sudo apt-get install -y docker.io; }
  [ -d "$WORK/package-analysis" ] || git clone --depth 1 https://github.com/ossf/package-analysis "$WORK/package-analysis"
  build_openssf_probe
}
run_openssf() { # <nn>
  local nn="$1"; local rd="$WORK/openssf-$nn"; rm -rf "$rd"; mkdir -p "$rd/results"
  ( cd "$WORK/package-analysis"
    RESULTS_DIR="$rd/results" LOGS_DIR="$rd/logs" STATIC_RESULTS_DIR="$rd/static" FILE_WRITE_RESULTS_DIR="$rd/writes" \
    bash scripts/run_analysis.sh -ecosystem npm -package openssf-env-probe -version 0.2.0 \
      -local "$OPENSSF_PROBE" -nointeractive </dev/null >"$rd/run.log" 2>&1 ) || fail "openssf run $nn nonzero"
  mkdir -p "$OUT/openssf-vm-substrate-run-$nn"
  for f in $(find "$rd" -type f 2>/dev/null); do
    python3 "$REPO/openssf-probe/extract_trace.py" "$f" "$OUT/openssf-vm-substrate-run-$nn" "vm-$nn" >/dev/null 2>&1 || true
  done
  local n; n=$(ls "$OUT/openssf-vm-substrate-run-$nn"/install-*.json 2>/dev/null | wc -l); log "  openssf run $nn: $n trace(s)"
}

# ---- Packj trace -----------------------------------------------------------
PACKJ_BUILD="$WORK/packj-build"
install_python310() {
  command -v python3.10 >/dev/null && return 0
  sudo add-apt-repository -y ppa:deadsnakes/ppa
  sudo apt-get update && sudo apt-get install -y python3.10 python3.10-venv python3.10-dev
}
setup_packj() {
  git submodule update --init --depth 1 tools/packj
  install_python310
  sudo apt-get install -y strace libmagic1t64
  [ -d "$PACKJ_BUILD/venv" ] || bash experiments/packj/install-packj.sh "$(command -v python3.10)" "$PACKJ_BUILD"
}
run_packj_trace() { # <nn>
  local nn="$1"; local od="$WORK/packj-trace-out-$nn"; rm -rf "$od"; mkdir -p "$od"
  export RUNNER_TEMP="$od/rt"; mkdir -p "$RUNNER_TEMP"; rm -rf /tmp/packj-input   # per-run isolation (STAGE=$RUNNER_TEMP/packj-input)
  bash experiments/packj/run-packj-trace.sh "$PACKJ_BUILD" "$PROBE_TGZ" "$od" >"$WORK/packj-trace-$nn.log" 2>&1 || fail "packj-trace run $nn nonzero"
  harvest "$od" packj-trace "$nn"
}

# ---- Packj sandbox ---------------------------------------------------------
setup_packj_sandbox() {
  setup_packj
  sudo apt-get install -y autoconf automake build-essential gawk
  [ -f "$PACKJ_BUILD/packj/sandbox/libsbox.so" ] || bash experiments/packj-sandbox/build-sandbox.sh "$PACKJ_BUILD" "$WORK/packj-sandbox-build.log"
}
run_packj_sandbox() { # <nn>
  local nn="$1"; local od="$WORK/packj-sandbox-out-$nn"; rm -rf "$od"; mkdir -p "$od"
  export RUNNER_TEMP="$od/rt"; mkdir -p "$RUNNER_TEMP"; rm -rf /tmp/packj-sandbox-input /tmp/npm-probing-package-results /tmp/packj_sandbox_*   # per-run isolation
  # v3 probe ships a `bin`; npm's .bin symlink fails inside Packj's COW sandbox layer
  # and aborts the install before postinstall runs. Bin-linking is irrelevant to the
  # install-phase trace (only the execute phase uses the bin), so skip it here.
  export npm_config_bin_links=false
  bash experiments/packj-sandbox/run-packj-sandbox.sh "$PACKJ_BUILD" "$(dirname "$(command -v node)")" "$PROBE_TGZ" "$od" >"$WORK/packj-sandbox-$nn.log" 2>&1 || fail "packj-sandbox run $nn nonzero"
  harvest "$od" packj-sandbox "$nn"
}

# ---- LATCH (apptainer image) ----------------------------------------------
LATCH_SIF="$WORK/latch.sif"
setup_latch() {
  git submodule update --init --depth 1 tools/latch tools/npm-cli
  sudo apt-get install -y strace debootstrap
  if ! command -v apptainer >/dev/null; then
    ver=1.3.6
    case "$(uname -m)" in aarch64|arm64) deb_arch=arm64;; *) deb_arch=amd64;; esac
    deb="$WORK/apptainer_${ver}_${deb_arch}.deb"
    curl -fsSL -o "$deb" "https://github.com/apptainer/apptainer/releases/download/v${ver}/apptainer_${ver}_${deb_arch}.deb"
    sudo apt-get install -y "$deb"
    [ -f /etc/apparmor.d/apptainer ] && sudo apparmor_parser -r /etc/apparmor.d/apptainer || true
  fi
  if [ ! -f "$LATCH_SIF" ]; then
    sudo mkdir -p /mnt/apptainer-tmp && sudo chown "$(id -u):$(id -g)" /mnt/apptainer-tmp || true
    APPTAINER_TMPDIR=/mnt/apptainer-tmp bash experiments/latch/build-image.sh \
      "$WORK/latch-build" "$LATCH_SIF" 22.23.3 df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de
  fi
}
run_latch() { # <nn>
  local nn="$1"; local lo="$WORK/latch-out-$nn" po="$WORK/latch-probe-$nn"; rm -rf "$lo" "$po"
  export RUNNER_TEMP="$WORK/latch-rt-$nn"; rm -rf "$RUNNER_TEMP"; mkdir -p "$RUNNER_TEMP"
  bash experiments/latch/run-latch-single.sh "$LATCH_SIF" "$PROBE_TGZ" \
    npm-probing-package "npm-probing-package@0.2.0" "vm-run-$nn" "$lo" "$po" >"$WORK/latch-$nn.log" 2>&1 || fail "latch run $nn nonzero"
  harvest "$po" latch "$nn"
}

# ---- FV8 (builds a custom Node/V8 — heavy; confirm inputs vs fv8-probe.yml) -
FV8_RT="$WORK/fv8-runtime"
setup_fv8() {
  git submodule update --init --depth 1 tools/fv8
  # variant=fv8, v8-options=--no-lazy, fv8_fixes=none (FV8's patch EXACTLY as released).
  # node_snapshot=no-snapshot: builds with --without-node-snapshot, skipping the
  # node_mksnapshot step that segfaults under FV8's released patch (documented crash).
  # The snapshot setting doesn't change any environment property the probe observes.
  # If the probe later crashes at RUN time (not build), escalate fv8_fixes to
  # property-case or property-case+parser-reset (see fv8-probe.yml).
  # fv8_fixes=property-case+parser-reset: the released FV8 patch segfaults at RUN
  # time (dangling-pointer crash, exit 139 during `npm install`); these researcher
  # patches fix it. This matches the config that produced the Oct ENV005 traces
  # (node 22.0.0-pre, npm 10.5.2). Kept no-snapshot so the build also skips mksnapshot.
  [ -x "$FV8_RT/bin/node" ] || bash experiments/fv8/build-node-runtime.sh \
    fv8 "$WORK/fv8-build" "$FV8_RT" "--no-lazy" no-snapshot property-case+parser-reset 2>&1 | tee "$WORK/fv8-build.log"
}
run_fv8() { # <nn>
  local nn="$1"; local id="$WORK/fv8-install-$nn" od="$WORK/fv8-out-$nn"; rm -rf "$id" "$od"; mkdir -p "$od"
  export RUNNER_TEMP="$WORK/fv8-rt-$nn"; rm -rf "$RUNNER_TEMP"; mkdir -p "$RUNNER_TEMP"
  # run-npm-install.sh <runtime> <fv8-node|system-node> <tarball> <work> <out> <pkg> <report-dest>
  bash experiments/fv8/run-npm-install.sh "$FV8_RT" fv8-node "$PROBE_TGZ" "$id" "$od" npm-probing-package "$od/probe" >"$WORK/fv8-$nn.log" 2>&1 || fail "fv8 run $nn nonzero"
  harvest "$od" fv8 "$nn"
}

# ---- Pack-A-Mal (OpenSSF-derived, gVisor) ----------------------------------
setup_pack_a_mal() {
  command -v docker >/dev/null || sudo apt-get install -y docker.io
  git submodule update --init --depth 1 tools/pack-a-mal
  bash experiments/pack-a-mal/restore-npm-support.sh tools/pack-a-mal "$WORK/pam-upstream"
  ( cd tools/pack-a-mal && make build/image/analysis ) 2>&1 | tee "$WORK/pam-build.log"
  docker pull gcr.io/ossf-malware-analysis/dynamic-analysis:latest >/dev/null 2>&1 || true
  build_openssf_probe   # same gVisor capture as OpenSSF -> needs the stdout probe variant
}
run_pack_a_mal() { # <nn>
  local nn="$1"; local rd="$WORK/pam-$nn"; rm -rf "$rd"
  mkdir -p "$rd"/{dynamic,static,writes,pkg,logs,strace}
  RESULTS_DIR="$rd/dynamic" STATIC_RESULTS_DIR="$rd/static" FILE_WRITE_RESULTS_DIR="$rd/writes" \
  ANALYZED_PACKAGES_DIR="$rd/pkg" LOGS_DIR="$rd/logs" STRACE_LOGS_DIR="$rd/strace" \
  bash tools/pack-a-mal/scripts/run_analysis.sh -nointeractive -mode dynamic -ecosystem npm \
    -sandbox-image gcr.io/ossf-malware-analysis/dynamic-analysis \
    -analysis-command /usr/local/bin/analyze-node.js \
    -package openssf-env-probe -local "$OPENSSF_PROBE" >"$rd/run.log" 2>&1 || fail "pack-a-mal run $nn nonzero"
  mkdir -p "$OUT/pack-a-mal-vm-substrate-run-$nn"
  for f in $(find "$rd" -type f 2>/dev/null); do
    python3 "$REPO/openssf-probe/extract_trace.py" "$f" "$OUT/pack-a-mal-vm-substrate-run-$nn" "vm-$nn" >/dev/null 2>&1 || true
  done
  harvest "$rd" pack-a-mal "$nn"   # also catch any raw install-*.json
}

# ---- driver ----------------------------------------------------------------
build_probe
sudo apt-get update -y >/dev/null 2>&1 || true
for scn in $SCANNERS; do
  log "==================== $scn ===================="
  ( set -e
    case "$scn" in
      openssf)       setup_openssf;       for i in $(seq 1 "$RUNS"); do run_openssf "$(printf %02d "$i")"; done ;;
      packj-trace)   setup_packj;         for i in $(seq 1 "$RUNS"); do run_packj_trace "$(printf %02d "$i")"; done ;;
      packj-sandbox) setup_packj_sandbox; for i in $(seq 1 "$RUNS"); do run_packj_sandbox "$(printf %02d "$i")"; done ;;
      latch)         setup_latch;         for i in $(seq 1 "$RUNS"); do run_latch "$(printf %02d "$i")"; done ;;
      fv8)           setup_fv8;           for i in $(seq 1 "$RUNS"); do run_fv8 "$(printf %02d "$i")"; done ;;
      pack-a-mal)    setup_pack_a_mal;    for i in $(seq 1 "$RUNS"); do run_pack_a_mal "$(printf %02d "$i")"; done ;;
      *) fail "unknown scanner: $scn" ;;
    esac
  ) 2>&1 | tee "$OUT/$scn.log" || fail "$scn failed — see $OUT/$scn.log"
done

echo; log "=== SUMMARY (traces per scanner) ==="
for scn in $SCANNERS; do
  n=$(find "$OUT"/$scn-vm-substrate-run-* -name 'install-*.json' 2>/dev/null | wc -l)
  printf "  %-14s %s traces across run folders\n" "$scn" "$n"
done
echo "Zip the out/ folder and send it back to fold into the dataset."
