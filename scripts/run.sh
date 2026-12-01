#!/bin/bash
# Build and launch PanelSense. Any args are passed to the app (e.g. --show).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
pkill -x PanelSense 2>/dev/null || true
sleep 0.3
open -n build/PanelSense.app --args "$@"
echo "PanelSense running. Push the cursor against the screen edge (or press ctrl-opt-space)."
