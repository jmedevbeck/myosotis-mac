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
if ! grep -q "^## $VERSION " CHANGELOG.md; then
  echo "!! CHANGELOG.md n'a pas de section « ## $VERSION — … »." >&2
  echo "   L'app la lit au moment de proposer la mise à jour : c'est ce qui dit" >&2
  echo "   à l'utilisateur ce que la version apporte. Renomme « Pas encore publié »." >&2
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

# De quoi vérifier soi-même, sans me croire sur parole. Les deux empreintes
# répondent à deux questions différentes : le SHA-256 dit que le fichier
# téléchargé est bien celui que j'ai publié, l'exigence codesign dit qu'il est
# bien signé par ce projet. Ni l'un ni l'autre ne remplace une notarisation, et
# c'est écrit tel quel.
SUM=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
BODY=$(mktemp -t myosotis-notes)
trap 'rm -f "$BODY"' EXIT
{
  cat "$NOTES"
  cat <<EOF

---

## Vérifier ce que vous venez de télécharger

Myosotis n'est pas notarisée par Apple. Vous n'avez donc que ma parole — sauf
si vous vérifiez vous-même, ce qui prend dix secondes.

**1. Le fichier est bien celui que j'ai publié.**

\`\`\`bash
shasum -a 256 Myosotis-$VERSION.zip
\`\`\`

Doit répondre exactement :

\`\`\`
$SUM
\`\`\`

**2. L'app est bien signée par ce projet.** Une fois décompressée :

\`\`\`bash
codesign --verify --deep --strict \\
  -R='identifier "dev.local.myosotis" and certificate leaf = H"c48bc5fcf1751ef5348f839d7ae4a643ae5a2380"' \\
  Myosotis.app
\`\`\`

Pas de réponse = tout va bien. C'est exactement l'exigence que l'app applique à
elle-même avant d'installer une mise à jour : une version qui ne la satisfait
pas est jetée sans être installée.

Cette empreinte est celle d'un certificat **auto-signé**, le mien, que personne
ne peut révoquer. Elle prouve que deux fichiers viennent de la même clé, pas
qu'on peut faire confiance à cette clé. Si ça vous gêne — c'est une position
raisonnable — le code est ouvert et \`./build.sh\` le compile en trois minutes
sans aucune dépendance à installer.
EOF
} > "$BODY"

echo "==> release $TAG"
git tag -a "$TAG" -m "Myosotis $VERSION"
git push origin "$TAG"
# Le corps vient du fichier, pas d'une ligne écrite ici : les notes se relisent
# et se commitent comme le reste, au lieu d'être tapées une fois dans un
# formulaire.
gh release create "$TAG" "$ZIP" \
  --title "Myosotis $VERSION" \
  --notes-file "$BODY"

echo "==> sha256 : $SUM"
echo "==> fait : $(gh release view "$TAG" --json url -q .url)"
