#!/bin/bash
# Builds and signs build/UnifyAudio.app for this Mac. With --install, also copies
# it to /Applications and (re)starts it.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/bundle.sh

NAME="${UNIFYAUDIO_IDENTITY:-UnifyAudio Dev}"
APP=build/UnifyAudio.app

Scripts/make-cert.sh
Scripts/build-driver.sh
swift build -c release --product UnifyAudio
assemble_app "$(swift build -c release --show-bin-path)" "$APP"
# Keep a local build from replacing itself with the released app.
plutil -remove SUFeedURL "$APP/Contents/Info.plist"
# No hardened runtime: it only loads Sparkle when both are signed by an Apple team.
sign_app "$APP" "$NAME"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x UnifyAudio && sleep 1 || true
    rm -rf /Applications/UnifyAudio.app
    ditto "$APP" /Applications/UnifyAudio.app
    open /Applications/UnifyAudio.app
    echo "Installed and started /Applications/UnifyAudio.app"
fi
