#!/bin/bash
# Cuts a GitHub release from the version in Info.plist.
#
# Releases are built here, not on a runner: the app is signed with the local
# "Myosotis Dev" certificate, and that certificate is what the in-app updater
# checks before replacing anything. A runner has no access to it, so a release
# built there could never install.
set -euo pipefail
cd "$(dirname "$0")/.."

PLIST="Resources/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
TAG="v$VERSION"
APP="dist/Myosotis.app"
ZIP="dist/Myosotis-$VERSION.zip"

NOTES="docs/release-$VERSION.md"

if [ ! -f "$NOTES" ]; then
  echo "!! $NOTES manque." >&2
  echo "   Les notes sont le corps de la release : c'est ce que lit quelqu'un" >&2
  echo "   qui vient de télécharger le zip et ne connaît pas le projet." >&2
  exit 1
fi
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "!! $TAG existe déjà. Monte la version dans $PLIST d'abord." >&2
  exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "!! des modifications ne sont pas commitées." >&2
  git status --short >&2
  exit 1
fi

echo "==> build"
./build.sh release >/dev/null

echo "==> autotest"
"$APP/Contents/MacOS/Myosotis" --selftest | tail -1

echo "==> la signature doit être celle que le moteur de mise à jour exige"
REQ='identifier "dev.local.myosotis" and certificate leaf = H"c48bc5fcf1751ef5348f839d7ae4a643ae5a2380"'
codesign --verify --deep --strict -R="$REQ" "$APP"
echo "    ok"

echo "==> zip"
rm -f "$ZIP"
# ditto, not zip: it is the one that keeps the bundle's signature intact.
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> release $TAG"
git tag -a "$TAG" -m "Myosotis $VERSION"
git push origin "$TAG"
# Le corps vient du fichier, pas d'une ligne écrite ici : les notes se relisent
# et se commitent comme le reste, au lieu d'être tapées une fois dans un
# formulaire.
gh release create "$TAG" "$ZIP" \
  --title "Myosotis $VERSION" \
  --notes-file "$NOTES"

echo "==> fait : $(gh release view "$TAG" --json url -q .url)"
