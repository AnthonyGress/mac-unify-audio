#!/bin/bash
# Builds build/UnifyAudioEverywhere.driver, the "Everywhere" sound output. Unsigned:
# bundle.sh copies it into the app and signs it there. Builds for this Mac, or with
# --universal for Apple silicon and Intel.
set -euo pipefail
cd "$(dirname "$0")/.."

DRIVER=build/UnifyAudioEverywhere.driver
OBJECTS=build/driver-objects
FLAGS=(-mmacosx-version-min=26.0 -O2 -fvisibility=hidden -ISources/EverywhereProtocol/include -arch)
if [[ "${1:-}" == "--universal" ]]; then FLAGS+=(arm64 -arch x86_64); else FLAGS+=("$(uname -m)"); fi

[[ -f Vendor/libASPL/src/Driver.cpp ]] || git submodule update --init Vendor/libASPL

# Nothing to do if the last build is newer than every source and used the same flags.
if [[ -d "$DRIVER" && "$(cat "$OBJECTS/flags" 2>/dev/null)" == "${FLAGS[*]}" ]] &&
    [[ -z "$(find Driver Sources/EverywhereProtocol Vendor/libASPL/src Vendor/libASPL/include Scripts/build-driver.sh \
        -type f -newer "$OBJECTS/flags" -print -quit)" ]]; then
    echo "$DRIVER is up to date"
    exit 0
fi

rm -rf "$DRIVER" "$OBJECTS"
mkdir -p "$OBJECTS" "$DRIVER/Contents/MacOS"

compile() { # <source> <compiler and its options...>
    local source="$1"
    shift
    "$@" "${FLAGS[@]}" -c "$source" -o "$OBJECTS/$(basename "$source").o" ||
        { echo "Couldn't compile $source" >&2; return 1; }
}
compile Sources/EverywhereProtocol/EverywhereProtocol.c xcrun clang -Wall -Wextra
JOBS=()
for source in Vendor/libASPL/src/*.cpp; do
    # Its warnings aren't ours to fix.
    compile "$source" xcrun clang++ -std=c++17 -w -IVendor/libASPL/include &
    JOBS+=($!)
done
compile Driver/EverywhereDriver.cpp xcrun clang++ -std=c++17 -Wall -Wextra -isystem Vendor/libASPL/include &
JOBS+=($!)
for job in "${JOBS[@]}"; do wait "$job"; done

xcrun clang++ "${FLAGS[@]}" -bundle "$OBJECTS"/*.o -framework CoreAudio -framework CoreFoundation \
    -o "$DRIVER/Contents/MacOS/UnifyAudioEverywhere"
cp Driver/Info.plist "$DRIVER/Contents/"
echo "${FLAGS[*]}" > "$OBJECTS/flags"
echo "Built $DRIVER"
