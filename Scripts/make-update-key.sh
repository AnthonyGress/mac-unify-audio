#!/bin/bash
# Run once, before the first release. Creates the key that signs updates, keeps the
# private half in your login keychain and puts the public half in Info.plist.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/bundle.sh

if plutil -extract SUPublicEDKey raw Resources/Info.plist >/dev/null 2>&1; then
    echo "Info.plist already has an update key. Replacing it would break updates for existing users." >&2
    exit 1
fi
swift package resolve
"$SPARKLE/bin/generate_keys" --account UnifyAudio >/dev/null
plutil -insert SUPublicEDKey -string "$("$SPARKLE/bin/generate_keys" --account UnifyAudio -p)" Resources/Info.plist
cat <<DONE
Added the public key to Resources/Info.plist. Commit that change.

Back up the private key somewhere safe, outside this repository. If you lose it,
existing users may not be able to update:
  $SPARKLE/bin/generate_keys --account UnifyAudio -x <file>
DONE
