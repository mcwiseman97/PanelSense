#!/bin/bash
# Build PanelSense (Release) and install it to /Applications, replacing any existing copy.
# Signs with a Developer ID identity if one is in the keychain (hardened runtime), otherwise ad-hoc.
set -euo pipefail
cd "$(dirname "$0")/.."
BUNDLE_ID=com.panelsense.app ./scripts/build.sh
pkill -x PanelSense 2>/dev/null || true
sleep 0.5
rm -rf /Applications/PanelSense.app
cp -R build/PanelSense.app /Applications/PanelSense.app
ID=$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)".*/\1/' || true)
if [ -n "${ID:-}" ]; then
  codesign --force --deep --options runtime --sign "$ID" /Applications/PanelSense.app
  echo "Signed with: $ID"
else
  codesign --force --deep --sign - --identifier com.panelsense.app /Applications/PanelSense.app
  echo "Signed ad-hoc (no Developer ID identity found)"
fi
xattr -dr com.apple.quarantine /Applications/PanelSense.app 2>/dev/null || true
open /Applications/PanelSense.app
echo "Installed /Applications/PanelSense.app"
