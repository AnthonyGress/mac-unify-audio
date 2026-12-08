#!/bin/bash
# Run once. Uploads the secrets that .github/workflows/release.yml needs to GitHub.
#
# Have ready:
#   - your Developer ID Application certificate, exported from Keychain Access with
#     its private key as a password-protected .p12 file
#   - an app-specific password from https://account.apple.com
#   - the update key, from Scripts/make-update-key.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/bundle.sh

fail() {
    echo "$1" >&2
    exit 1
}

gh auth status >/dev/null 2>&1 || fail "Log in to GitHub first: gh auth login"
plutil -extract SUPublicEDKey raw Resources/Info.plist >/dev/null 2>&1 ||
    fail "Create the update key first: Scripts/make-update-key.sh"
swift package resolve

umask 077
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

read -r -p "Path to the .p12 file (you can drag it here): " P12
# Dragging a file into Terminal escapes spaces and adds one at the end.
P12="${P12//\\/}"
P12="${P12% }"
[[ -f "$P12" ]] || fail "No such file: $P12"
read -r -s -p "Password of the .p12 file: " P12_PASSWORD
echo
export P12_PASSWORD
# The file can hold several certificates, so write each to its own file.
/usr/bin/openssl pkcs12 -in "$P12" -clcerts -nokeys -passin env:P12_PASSWORD 2>/dev/null |
    awk -v dir="$WORK" '/BEGIN CERTIFICATE/ { n++ } n { print > (dir "/" n ".pem") }' ||
    fail "Couldn't open the file. Check the password."
TEAM_ID=
FOUND=
for PEM in "$WORK"/*.pem; do
    [[ -f "$PEM" ]] || continue
    SUBJECT="$(/usr/bin/openssl x509 -in "$PEM" -noout -subject -nameopt multiline)"
    NAME="$(sed -n 's/^ *commonName *= *//p' <<<"$SUBJECT")"
    FOUND+="  $NAME"$'\n'
    if [[ "$NAME" == "Developer ID Application: "* ]]; then
        TEAM_ID="$(sed -n 's/^ *organizationalUnitName *= *//p' <<<"$SUBJECT")"
    fi
done
[[ -n "$TEAM_ID" ]] || fail "No Developer ID Application certificate in this file. It contains:
${FOUND:-  no certificates}"
/usr/bin/openssl pkcs12 -in "$P12" -nocerts -nodes -passin env:P12_PASSWORD 2>/dev/null | grep -q "PRIVATE KEY" ||
    fail "The file has no private key. In Keychain Access, export the certificate together with its key."

read -r -p "Apple ID (email): " APPLE_ID
read -r -s -p "App-specific password: " APP_PASSWORD
echo
echo "Checking the login with Apple..."
xcrun notarytool history --apple-id "$APPLE_ID" --password "$APP_PASSWORD" --team-id "$TEAM_ID" >/dev/null ||
    fail "Apple didn't accept this login for team $TEAM_ID."

"$SPARKLE/bin/generate_keys" --account UnifyAudio -x "$WORK/update-key" >/dev/null

base64 -i "$P12" | gh secret set DEVELOPER_ID_P12
printf %s "$P12_PASSWORD" | gh secret set DEVELOPER_ID_P12_PASSWORD
printf %s "$APPLE_ID" | gh secret set APPLE_ID
printf %s "$APP_PASSWORD" | gh secret set APPLE_APP_PASSWORD
printf %s "$TEAM_ID" | gh secret set APPLE_TEAM_ID
gh secret set SPARKLE_PRIVATE_KEY < "$WORK/update-key"
echo "Done. Merge a new version into main to release it (see README.md)."
