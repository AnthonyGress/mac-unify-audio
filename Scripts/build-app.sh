#!/bin/bash
# Builds and signs build/UnifyAudio.app for this Mac. With --install, also copies
# it to /Applications and (re)starts it.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/bundle.sh

# macOS ties the keyboard permission to the signing identity, so every build on this Mac must
# use the same one. A Developer ID wins when there is one: the permission then also survives
# a renewed certificate and carries over to released copies.
DEVELOPER_ID="$(security find-identity -v -p codesigning |
    awk -F'"' '/"Developer ID Application:/ { print $2; exit }' || true)"
NAME="${UNIFYAUDIO_IDENTITY:-${DEVELOPER_ID:-UnifyAudio Dev}}"
APP=build/UnifyAudio.app
INSTALLED=/Applications/UnifyAudio.app

UNIFYAUDIO_IDENTITY="$NAME" Scripts/make-cert.sh
Scripts/build-driver.sh
swift build -c release --product UnifyAudio
assemble_app "$(swift build -c release --show-bin-path)" "$APP"
# Keep a local build from replacing itself with the released app.
plutil -remove SUFeedURL "$APP/Contents/Info.plist"
# No hardened runtime: it only loads Sparkle when both are signed by an Apple team.
sign_app "$APP" "$NAME"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    requirement() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^designated => //p'; }
    if [[ -d "$INSTALLED" && "$(requirement "$INSTALLED")" != "$(requirement "$APP")" ]]; then
        echo "warning: the installed app is signed differently, so macOS will ask for the keyboard" \
            "permission again. In its settings, remove UnifyAudio with the minus button first." >&2
    fi
    pkill -x UnifyAudio && sleep 1 || true
    rm -rf "$INSTALLED"
    ditto "$APP" "$INSTALLED"
    open "$INSTALLED"
    echo "Installed and started $INSTALLED"
fi
