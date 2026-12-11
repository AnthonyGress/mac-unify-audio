# Shared by build-app.sh and release.sh.

SPARKLE=.build/artifacts/sparkle/Sparkle
DRIVER=UnifyAudioEverywhere.driver

# Needs build/UnifyAudioEverywhere.driver from build-driver.sh.
# assemble_app <directory with the built executable> <path of the .app to create>
assemble_app() {
    local contents="$2/Contents"
    rm -rf "$2"
    mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
    cp "$1/UnifyAudio" "$contents/MacOS/"
    cp Resources/Info.plist "$contents/"
    cp Resources/AppIcon.icns "$contents/Resources/"
    cp .build/checkouts/Sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
    cp Resources/Cacophony-LICENSE.txt "$contents/Resources/"
    cat Vendor/libASPL/LICENSE Vendor/libASPL/LICENSE.apple* > "$contents/Resources/libASPL-LICENSE.txt"
    ditto "build/$DRIVER" "$contents/Resources/$DRIVER"
    ditto "$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
        "$contents/Frameworks/Sparkle.framework"
    # Only sandboxed apps need Sparkle's XPC services.
    rm -rf "$contents/Frameworks/Sparkle.framework/XPCServices" \
        "$contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
}

# sign_app <path of the .app> <identity> [codesign options...]
# Nested code has to be signed before the code that contains it.
sign_app() {
    local app="$1" identity="$2"
    shift 2
    local sparkle="$app/Contents/Frameworks/Sparkle.framework"
    local item
    for item in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle" \
        "$app/Contents/Resources/$DRIVER" "$app"; do
        codesign --force "$@" --sign "$identity" "$item"
    done
    codesign --verify --deep --strict "$app"
}
