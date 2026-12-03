#!/bin/bash
# Rebuilds Resources/AppIcon.icns from Resources/mark.png.
#
# The mark is drawn in light strokes on transparency. The icon repaints it in
# dark ink on a near-white ground, which reads far better than the mark left
# pale on a dark ground. Pass "dark" to get that other way round instead.
#
# The source has wide empty margins, so the generator crops to the ink first --
# otherwise the flower comes out tiny in the middle of the icon.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swiftc -O -o "$WORK/make-icon" tools/make-icon.swift
"$WORK/make-icon" Resources/mark.png "$WORK" "${1:-ink}"
iconutil -c icns "$WORK/AppIcon.iconset" -o Resources/AppIcon.icns
echo "==> Resources/AppIcon.icns"
