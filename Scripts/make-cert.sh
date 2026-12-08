#!/bin/bash
# Creates a self-signed code-signing identity in the login keychain (once).
# macOS ties the app's keyboard permission to its signature, so signing every
# build with the same identity keeps the permission across rebuilds.
set -euo pipefail

NAME="${UNIFYAUDIO_IDENTITY:-UnifyAudio Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# The system LibreSSL writes PKCS#12 files that `security import` can read;
# newer OpenSSL defaults may not be accepted.
OPENSSL=/usr/bin/openssl

if security find-identity -p codesigning "$KEYCHAIN" | grep -qF "\"$NAME\""; then
    echo "Identity \"$NAME\" already exists."
    exit 0
fi

umask 077
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

"$OPENSSL" rand -hex 16 > "$WORK/pass"
"$OPENSSL" pkcs12 -export -name "$NAME" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout "file:$WORK/pass"

security import "$WORK/identity.p12" -k "$KEYCHAIN" -f pkcs12 \
    -P "$(cat "$WORK/pass")" -T /usr/bin/codesign

echo "Created \"$NAME\". The first codesign run may show a keychain prompt: choose Always Allow."
