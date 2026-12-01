#!/bin/bash
# Capture only the PanelSense panel window: scripts/shot.sh docs/screens/name.png
set -euo pipefail
cd "$(dirname "$0")/.."
[ -x /tmp/ps_wl ] || swiftc -o /tmp/ps_wl scripts/winid.swift
ID=$(/tmp/ps_wl "${2:-PanelSense}")
screencapture -x -l "$ID" "$1"
