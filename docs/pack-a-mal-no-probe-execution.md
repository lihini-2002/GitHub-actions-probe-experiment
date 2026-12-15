# Pack-A-Mal: why it contributes no probe trace (documented null result)

**Date:** 2026-12-15 · **Substrate:** self-managed cloud VM (Ubuntu 24.04, EC2)
**Scanner:** Pack-A-Mal (`github.com/lyvd/Pack-A-Mal`, submodule pinned at
`9af1cfb8868512021317b8a1901adea53db3d28b`), an OpenSSF package-analysis fork.

## What happened

Running the v3 stdout probe (`openssf-env-probe@0.2.0`) through Pack-A-Mal's
dynamic analysis produced **0 probe traces** across 5 runs, although each run
completed successfully ("Analysis completed successfully", `last_phase: install`).
The probe's postinstall never executed, so it emitted nothing.

## Why — two independent causes, both as-shipped behaviour

1. **No import phase, install-only for npm.** Pack-A-Mal's fork removed the
   import phase from its analysis model entirely. In
   `pkg/api/analysisrun/phase.go`:

   ```go
   const (
       DynamicPhaseExecute DynamicPhase = "execute"
       DynamicPhaseInstall DynamicPhase = "install"
   )   // no DynamicPhaseImport exists
   func DefaultDynamicPhases() []DynamicPhase { return []DynamicPhase{DynamicPhaseInstall} }
   func AllDynamicPhases()     []DynamicPhase { return []DynamicPhase{DynamicPhaseInstall, DynamicPhaseExecute} }
   ```

   The execute phase is gated to wolfi-apk analysis only
   (`internal/worker/rundynamic.go`, `executePhaseSupported`), not npm. So for
   npm, Pack-A-Mal runs **only the install phase** — it never imports or
   executes the package. Upstream OpenSSF, by contrast, runs the import phase,
   which is where our probe fires (and did, in the OpenSSF run on the same
   substrate and same sandbox image).

2. **Sandbox npm blocks install scripts.** In the install phase, the sandbox's
   npm refused to run the postinstall by default (observed in the run log):

   ```
   npm warn install-scripts 1 package has install scripts not yet covered by allowScripts:
   npm warn install-scripts   openssf-env-probe@0.2.0 (postinstall: node postinstall.js)
   Install succeeded.
   ```

   The install "succeeds" without ever running the script.

With no import/execute phase and the install-phase script blocked, there is **no
point in the npm lifecycle at which a benign probe can execute** under
Pack-A-Mal.

## Why we do not force a trace

Adding an import phase (or allowing install scripts) would require modifying
Pack-A-Mal away from how it ships — i.e. measuring a tool we changed, not the
real one. The null result is the correct measurement and is reported as such.

## Security-relevant implication (for the paper)

By the same mechanism, Pack-A-Mal would **not observe a malicious npm postinstall
or import payload** either: a package whose malicious behaviour triggers on
install-script execution or on import is invisible to Pack-A-Mal's npm dynamic
analysis as configured. This is a detection-coverage gap, not merely an artefact
of our benign probe. Pack-A-Mal is a named academic tool; if this appears in the
paper, state it factually as scope/coverage and give the authors a
responsible-disclosure heads-up before publication.

## Dataset handling

Pack-A-Mal is recorded in the manifest as a **documented null result** (0 probe
traces, reason = install-only phase model + install-script blocking), not as
missing or failed data.
