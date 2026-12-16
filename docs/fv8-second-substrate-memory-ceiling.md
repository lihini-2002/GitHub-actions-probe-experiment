# FV8 second-substrate (VM) collection: memory ceiling (documented partial)

**Date:** 2026-12-16 · **Substrate:** self-managed cloud VM (DigitalOcean, Ubuntu 24.04,
2 vCPU / 16 GB RAM) · **Scanner:** FV8 (custom V8/Node force-execution runtime).

## Outcome

FV8's second-substrate run (ENV005-vm) was **not collected**. The runtime builds and
instruments correctly, but force-executing a full `npm install` exhausts memory and aborts
with `std::bad_alloc` before a trace is produced — even with 8 GB and then 31 GB of swap
added (≈46 GB total virtual) on a 16 GB host.

FV8 on the GitHub Actions substrate (ENV005, v2, Oct 2026) was collected successfully, so
the scanner is not fundamentally incompatible with the probe; this is specifically the
v3 second-substrate run hitting a memory ceiling.

## Evidence it builds and instruments correctly

- Build provenance recorded a successful build: node commit 07f481cf, bundled V8 12.2.281.27,
  FV8 patch applied, researcher fixes `property-case` + `parser-reset`, `--without-node-snapshot`,
  `node_binary_sha256` present, bundled npm 10.5.2.
- `node --version` on the built runtime returns `v22.0.0-pre` (matches the Oct ENV005 build).
- At run time the FV8 instrumentation is clearly active before the abort, e.g.:
  ```
  Found match for API: setInterval and varproxy name: #setInterval on position: 4820
  Found match for API: setTimeout  ... Found match for API: fetch ...
  terminate called after throwing an instance of 'std::bad_alloc'
  npm exit status: 134
  ```

## Build sequence and the two fixes that were required

1. **Build-time crash (fixed).** FV8's patch *exactly as released* (`fv8_fixes=none`,
   `node_snapshot=snapshot`) segfaults in `node_mksnapshot`. Fixed by building with
   `--without-node-snapshot` (`node_snapshot=no-snapshot`), which skips the crashing step and
   does not change any environment property the probe observes.
2. **Run-time crash (fixed).** With the released patch the runtime segfaults immediately on
   `npm install` (exit 139). Fixed by the researcher patches `property-case` +
   `parser-reset` (matches the config behind the Oct ENV005 traces).
3. **Memory ceiling (not resolved).** With both fixes the runtime runs and instruments, but
   force-executing npm's full codebase (`--v8-options=--no-lazy`, which forces eager
   compilation of all functions) allocates past ~46 GB and aborts (`std::bad_alloc`, exit 134).

## Why we stopped here

Each build is a ~90-minute V8 compile on 2 cores, and the account is capped at 16 GB per
instance. The one untried lead is a lazier build (`--v8-options=none` instead of `--no-lazy`),
which would reduce force-execution coverage and memory — but it changes FV8's instrumentation
scope and is unverified, so it is left as future work rather than a blocker. FV8 is recorded
in the manifest for the VM substrate as a documented memory-bound partial (0 traces); its
GHA trace (ENV005, v2) stands.
