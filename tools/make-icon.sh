#!/bin/bash
# Rebuilds Resources/AppIcon.icns from Resources/mark.png.
#
# The mark is light strokes on transparency, so it is made for a dark ground:
# the icon puts it on one. The source has wide empty margins, so the generator
# crops to the ink first -- otherwise the flower comes out tiny.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swiftc -O -o "$WORK/make-icon" tools/make-icon.swift
"$WORK/make-icon" Resources/mark.png "$WORK"
iconutil -c icns "$WORK/AppIcon.iconset" -o Resources/AppIcon.icns
echo "==> Resources/AppIcon.icns"
