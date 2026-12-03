#!/bin/bash
# Builds Rosace.app into dist/. No Xcode project needed: SwiftPM + a hand-rolled bundle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

APP="$ROOT/dist/Rosace.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp ".build/$CONFIG/Rosace" "$APP/Contents/MacOS/Rosace"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"

# The interface is translated by a Swift table, but the permission dialogs are
# drawn by the system from the bundle, so those strings need real .lproj files.
for lproj in Resources/*.lproj; do
  [ -d "$lproj" ] || continue
  mkdir -p "$APP/Contents/Resources/$(basename "$lproj")"
  cp "$lproj"/* "$APP/Contents/Resources/$(basename "$lproj")/"
done

# Drop an ffmpeg binary in vendor/ to enable WEBP (and later video/audio).
if [ -x "vendor/ffmpeg" ]; then
  cp "vendor/ffmpeg" "$APP/Contents/Resources/ffmpeg"
  echo "==> ffmpeg bundled"
fi

# Signing. With a certificate, macOS keys the Accessibility grant to the
# certificate, so it survives rebuilds. Ad-hoc has no certificate, so the grant
# is keyed to the binary's cdhash instead and dies on every rebuild -- while the
# System Settings toggle stays on, which looks exactly like a bug in the app.
# tools/make-signing-identity.sh creates the certificate once and for all.
IDENTITY="Rosace Dev"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
  codesign --force --sign "$IDENTITY" --identifier dev.local.rosace "$APP"
  echo "==> signé avec « $IDENTITY » : autorisation conservée"
else
  codesign --force --sign - --identifier dev.local.rosace "$APP" >/dev/null 2>&1 || true
  # The previous grant no longer matches this binary. Clear it, so the app asks
  # again instead of showing a ticked box that does nothing.
  tccutil reset Accessibility dev.local.rosace >/dev/null 2>&1 || true
  echo "==> signé ad-hoc : il faut recocher Rosace dans Accessibilité"
fi

echo "==> $APP"
