#!/bin/bash
# Builds Myosotis.app into dist/. No Xcode project needed: SwiftPM + a hand-rolled bundle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

APP="$ROOT/dist/Myosotis.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp ".build/$CONFIG/Myosotis" "$APP/Contents/MacOS/Myosotis"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# La page d'animation, affichée dans la fenêtre « Comment ça marche ».
# Elle vit dans tools/ parce qu'elle sert aussi à l'enregistrement pour les
# réseaux ; c'est le même fichier, copié, pas un second à tenir à jour.
cp "tools/motion/myosotis.html" "$APP/Contents/Resources/motion.html"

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
# Two names are accepted. The certificate on this machine is still called
# "Rosace Dev", from before the app was renamed, and re-minting one needs the
# session and admin passwords -- which only a person can type. The updater pins
# the certificate's SHA-1, not its name, so the old certificate is still the
# right one; tools/release.sh fails loudly if it ever stops matching.
# Hardened runtime, même sans notarisation. Ce n'est pas Gatekeeper qu'on vise :
# le drapeau active la validation des bibliothèques, donc une autre app ne peut
# plus faire charger son code dans ce processus-ci. Pour une app qui porte
# l'autorisation d'Accessibilité, c'est exactement la porte qu'il faut fermer.
# L'exigence que vérifie le moteur de mise à jour porte sur l'identifiant et le
# certificat, pas sur les drapeaux : elle est inchangée.
HARDENED="--options runtime"

IDENTITY=""
for candidate in "Myosotis Dev" "Rosace Dev"; do
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "$candidate"; then
    IDENTITY="$candidate"; break
  fi
done
if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" $HARDENED --identifier dev.local.myosotis "$APP"
  echo "==> signé avec « $IDENTITY » : autorisation conservée"
else
  codesign --force --sign - $HARDENED --identifier dev.local.myosotis "$APP" >/dev/null 2>&1 || true
  # The previous grant no longer matches this binary. Clear it, so the app asks
  # again instead of showing a ticked box that does nothing.
  tccutil reset Accessibility dev.local.myosotis >/dev/null 2>&1 || true
  echo "==> signé ad-hoc : il faut recocher Myosotis dans Accessibilité"
fi

echo "==> $APP"
