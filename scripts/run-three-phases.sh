#!/bin/sh
# Run the probe across all three lifecycle phases inside a container.
# Copies the read-only project to a writable dir, installs (install phase via
# postinstall), imports the package (import phase), and runs its bin (execute phase).
# Output goes to NPM_PROBE_OUTPUT_DIR (set by the caller, e.g. a /pout host mount).
set -e
mkdir -p /tmp/app
cp -r /src/. /tmp/app
cd /tmp/app
npm ci
node --input-type=module -e 'await import("npm-probing-package")' || echo "import phase skipped"
node node_modules/npm-probing-package/bin/probe.js || echo "execute phase skipped"
