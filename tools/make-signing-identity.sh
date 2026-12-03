#!/bin/bash
# Creates a self-signed code-signing certificate called "Myosotis Dev", once.
#
# Why: without a certificate, build.sh signs ad-hoc, and macOS keys the
# Accessibility grant to the binary's cdhash -- so every rebuild silently
# invalidates it while the System Settings toggle stays on. With a certificate,
# the grant is keyed to the certificate and survives rebuilds.
#
# It asks for two passwords: the admin one (to trust the certificate for code
# signing) and the login keychain one (to let codesign use the key unattended).
set -euo pipefail

NAME="Myosotis Dev"

# macOS's own openssl is LibreSSL, and it writes a PKCS12 that
# Security.framework reads. Homebrew's OpenSSL 4 writes one it refuses --
# "MAC verification failed during PKCS12 import" -- so the path is pinned here
# instead of being taken from PATH, where Homebrew comes first.
OPENSSL=/usr/bin/openssl

# A throwaway password rather than an empty one: an empty PKCS12 password is a
# known source of MAC-verification failures. The file lives in $WORK and dies
# with it, and it never reaches the keychain.
P12PASS="myosotis-$RANDOM$RANDOM$RANDOM"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$NAME"; then
  echo "« $NAME » existe déjà. Rien à faire."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions    = ext
prompt             = no
[dn]
CN = $NAME
[ext]
basicConstraints   = critical,CA:false
keyUsage           = critical,digitalSignature
extendedKeyUsage   = critical,codeSigning
CNF

echo "==> génération du certificat"
"$OPENSSL" req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/id.p12" -passout "pass:$P12PASS" -name "$NAME"

echo "==> import dans le trousseau de session"
security import "$WORK/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
  -P "$P12PASS" -T /usr/bin/codesign

echo "==> autorisation de codesign à utiliser la clé (mot de passe de session)"
# Read into a variable first. Reading inside a command substitution puts the
# `read` in a subshell and sticks a newline in front of the value, which makes
# the password wrong every time.
#
# `security` has no way to take this password on stdin, so it goes on the
# command line, where `ps` can see it for the moment the call lasts. That is
# the tool's limitation, not a choice; the variable is cleared straight after.
printf 'Mot de passe de session : ' >&2
read -rs LOGIN_PASSWORD
printf '\n' >&2
security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
  -k "$LOGIN_PASSWORD" \
  "$HOME/Library/Keychains/login.keychain-db" >/dev/null
unset LOGIN_PASSWORD

echo "==> confiance pour la signature de code (mot de passe administrateur)"
sudo security add-trusted-cert -d -r trustRoot -p codeSign \
  -k /Library/Keychains/System.keychain "$WORK/cert.pem"

echo
security find-identity -v -p codesigning
echo "Fait. Relance ./build.sh, puis coche Myosotis une dernière fois."
