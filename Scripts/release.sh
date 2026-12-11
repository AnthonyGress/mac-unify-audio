#!/bin/bash
# Builds build/UnifyAudio-<version>.dmg for other people: universal, signed with a
# Developer ID Application certificate, notarized by Apple and stapled. Then
# updates appcast.xml (automatic updates) and Casks/unifyaudio.rb (Homebrew).
#
# GitHub Actions runs this for every new version on main (.github/workflows/release.yml).
# To run it on your own Mac, set up once:
#   xcrun notarytool store-credentials UnifyAudio
#   Scripts/make-update-key.sh
#
# --dry-run signs ad hoc, skips notarization and the update signature, and writes
# everything to build/dry-run. It needs no certificates or credentials.
#
# Used by CI:
#   NOTARY_KEYCHAIN      keychain that holds the notarization login
#   SPARKLE_PRIVATE_KEY  update key, instead of the one in the login keychain
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/bundle.sh

REPO=https://github.com/AnthonyGress/mac-unify-audio
NOTARY_LOGIN=(--keychain-profile UnifyAudio ${NOTARY_KEYCHAIN:+--keychain "$NOTARY_KEYCHAIN"})

fail() {
    echo "$1" >&2
    exit 1
}
info() { plutil -extract "$1" raw Resources/Info.plist; }
feed() { sed -n "s|.*<sparkle:$1>\(.*\)</sparkle:$1>.*|\1|p" appcast.xml; }

# Prints the update signature of a file, after checking that the app will accept it.
update_signature() {
    local signature
    if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
        signature="$("$SPARKLE/bin/sign_update" --ed-key-file - -p "$1" <<<"$SPARKLE_PRIVATE_KEY")" || return 1
    else
        signature="$("$SPARKLE/bin/sign_update" --account UnifyAudio -p "$1")" || return 1
    fi
    swift Scripts/verify-signature.swift "$PUBLIC_KEY" "$signature" "$1" || return 1
    echo "$signature"
}

VERSION="$(info CFBundleShortVersionString)"
BUILD_NUMBER="$(info CFBundleVersion)"
MIN_SYSTEM="$(info LSMinimumSystemVersion)"
NOTES="$(Scripts/changelog.sh "$VERSION")"

if [[ "${1:-}" == "--dry-run" ]]; then
    DRY_RUN=1
    OUT=build/dry-run
    FEEDS="$OUT"
    IDENTITY=-
    # No hardened runtime: it only loads Sparkle when both are signed by an Apple team.
    SIGN_OPTIONS=(--timestamp=none)
else
    DRY_RUN=
    OUT=build
    FEEDS=.
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ { print $2; exit }')"
    [[ -n "$IDENTITY" ]] || fail "No valid Developer ID Application certificate found in your keychain."
    xcrun notarytool history "${NOTARY_LOGIN[@]}" >/dev/null ||
        fail "Set up notarization first: xcrun notarytool store-credentials UnifyAudio"
    SIGN_OPTIONS=(--options runtime --timestamp)

    PUBLIC_KEY="$(info SUPublicEDKey 2>/dev/null)" || fail "Create the update key first: Scripts/make-update-key.sh"
    swift package resolve
    # Find out about a wrong key now, not after notarization.
    mkdir -p build
    echo test > build/key-test.bin
    update_signature build/key-test.bin >/dev/null || fail "The update key is missing or doesn't match Info.plist."

    # Running the latest release again is fine, in case it failed halfway.
    if [[ -f appcast.xml && "$(feed shortVersionString)" != "$VERSION" ]]; then
        ((BUILD_NUMBER > $(feed version))) || fail "Raise CFBundleVersion above $(feed version), or nobody gets the update."
    fi
fi

STAGE="$OUT/stage"
APP="$STAGE/UnifyAudio.app"
DMG="$OUT/UnifyAudio-$VERSION.dmg"
mkdir -p "$FEEDS/Casks"

BUILD=(swift build -c release --arch arm64 --arch x86_64)
"${BUILD[@]}" --product UnifyAudio
Scripts/build-driver.sh --universal
rm -rf "$STAGE" "$DMG"
assemble_app "$("${BUILD[@]}" --show-bin-path)" "$APP"
for BINARY in MacOS/UnifyAudio "Resources/$DRIVER/Contents/MacOS/UnifyAudioEverywhere"; do
    ARCHS=" $(lipo -archs "$APP/Contents/$BINARY") "
    [[ "$ARCHS" == *" arm64 "* && "$ARCHS" == *" x86_64 "* ]] || fail "$BINARY isn't universal, got:$ARCHS"
done
sign_app "$APP" "$IDENTITY" "${SIGN_OPTIONS[@]}"

ln -s /Applications "$STAGE/Applications"
# hdiutil sometimes fails with "Resource busy" on CI machines.
for attempt in 1 2 3; do
    hdiutil create -ov -volname UnifyAudio -srcfolder "$STAGE" -format UDZO "$DMG" && break
    ((attempt < 3)) || fail "Couldn't create the DMG."
    sleep 5
done
codesign "${SIGN_OPTIONS[@]}" --sign "$IDENTITY" "$DMG"

if [[ -n "$DRY_RUN" ]]; then
    SIGNATURE=dry-run
else
    # If Apple rejects the build, stapling fails. See why with:
    #   xcrun notarytool log <submission id> --keychain-profile UnifyAudio
    xcrun notarytool submit "$DMG" "${NOTARY_LOGIN[@]}" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
    SIGNATURE="$(update_signature "$DMG")"
fi

# Both files describe the finished DMG, so they come last.
cat > "$FEEDS/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<!-- Written by Scripts/release.sh. -->
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>UnifyAudio</title>
        <item>
            <title>$VERSION</title>
            <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
            <sparkle:version>$BUILD_NUMBER</sparkle:version>
            <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>$MIN_SYSTEM</sparkle:minimumSystemVersion>
            <description sparkle:format="markdown"><![CDATA[$NOTES]]></description>
            <sparkle:fullReleaseNotesLink>$REPO/releases</sparkle:fullReleaseNotesLink>
            <enclosure url="$REPO/releases/download/v$VERSION/UnifyAudio-$VERSION.dmg" length="$(stat -f %z "$DMG")" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
        </item>
    </channel>
</rss>
XML

cat > "$FEEDS/Casks/unifyaudio.rb" <<RUBY
# Written by Scripts/release.sh.
cask "unifyaudio" do
  version "$VERSION"
  sha256 "$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"

  url "$REPO/releases/download/v#{version}/UnifyAudio-#{version}.dmg"
  name "UnifyAudio"
  desc "Volume keys for multi-output devices, and sound on several AirPlay speakers"
  homepage "$REPO"

  livecheck do
    url "https://raw.githubusercontent.com/AnthonyGress/mac-unify-audio/main/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on macos: :tahoe

  app "UnifyAudio.app"

  uninstall quit: "org.zen-labs.UnifyAudio"

  # Not under uninstall, which also runs for upgrades.
  zap delete: [
        "/Library/Application Support/UnifyAudio",
        "/Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver",
      ],
      trash:  [
        "~/Library/Caches/org.zen-labs.UnifyAudio",
        "~/Library/HTTPStorages/org.zen-labs.UnifyAudio",
        "~/Library/Preferences/org.zen-labs.UnifyAudio.plist",
      ]
end
RUBY

if [[ -n "$DRY_RUN" ]]; then
    echo "Dry run finished: $DMG (not notarized, don't distribute)"
    exit 0
fi
cat <<DONE

Ready: $DMG
GitHub Actions does the rest by itself. If you ran this on your own Mac, publish it, then push the feeds so that updates and Homebrew find it:
  Scripts/changelog.sh $VERSION | gh release create v$VERSION $DMG --target main --title "UnifyAudio $VERSION" --notes-file -
  git add appcast.xml Casks && git commit -m "Release $VERSION" && git push origin main
DONE
