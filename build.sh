#!/bin/bash
# Builds build/Lookup.app.   ./build.sh            build only (this Mac's kind of chip)
#                             ./build.sh open       build, then launch it
#                             ./build.sh universal  Apple Silicon and Intel in one app (release.sh uses it; compiles twice)
set -euo pipefail
cd "$(dirname "$0")"

if [[ "${1:-}" == "universal" ]]; then
    # One run builds both into one binary (SwiftPM's default build system; separate --arch runs share an output
    # folder, so the second overwrote the first). Its "x86_64 is deprecated for macOS 27" warning is wrong: the
    # binary's minimum is still 14.0.
    ARCHS=(--arch arm64 --arch x86_64)
else
    ARCHS=()
fi
swift build -c release "${ARCHS[@]+"${ARCHS[@]}"}"
PRODUCTS="$(swift build -c release "${ARCHS[@]+"${ARCHS[@]}"}" --show-bin-path)"
BIN="$PRODUCTS/Lookup"
if [[ "${1:-}" == "universal" && "$(lipo -archs "$BIN")" != *x86_64*arm64* && "$(lipo -archs "$BIN")" != *arm64*x86_64* ]]; then
    echo "Not a universal binary: $(lipo -archs "$BIN")"; exit 1
fi

# App icon: Resources/AppIcon.svg is the source. It becomes an .icns only when it (or the script) changed.
ICON=build/AppIcon.icns
if [[ ! -f "$ICON" || Resources/AppIcon.svg -nt "$ICON" || Resources/make_icon.swift -nt "$ICON" ]]; then
    mkdir -p build
    swift Resources/make_icon.swift Resources/AppIcon.svg "$ICON"
fi

APP=build/Lookup.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$APP/Contents/Resources/Licenses"
cp "$BIN" "$APP/Contents/MacOS/Lookup"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Help.md "$APP/Contents/Resources/Help.md"   # Help ▸ Lookup Help reads it when first opened
cp -R Resources/MathFonts "$APP/Contents/Resources/MathFonts"   # Latin Modern Math, loaded when math is first typeset
# Sparkle (updates; Package.swift), a universal framework, found through the binary's @executable_path/../Frameworks.
ditto "$PRODUCTS/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# The licences of what's bundled: Lookup's own, SwiftMath's and Sparkle's (Latin Modern's is in MathFonts).
cp LICENSE "$APP/Contents/Resources/Licenses/Lookup.txt"
cp Sources/SwiftMath/LICENSE "$APP/Contents/Resources/Licenses/SwiftMath.txt"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Licenses/Sparkle.txt"

# Signed with the owner's "Lookup local signing" certificate (Keychain Access, self-signed, Code Signing) when it's in
# the keychain: the same signature every build, so macOS keeps the app's permissions (Downloads access) across
# rebuilds, and Sparkle accepts an update only if it's signed the same way as the installed app. Without it, an
# ad-hoc signature, which macOS takes for a new app each time. (Self-signed, so `security` calls it not trusted;
# signing works anyway.) LOOKUP_SIGNING_IDENTITY picks another certificate by name.
SIGNING_NAME="${LOOKUP_SIGNING_IDENTITY:-Lookup local signing}"
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk -v name="\"$SIGNING_NAME\"" 'index($0, name) { print $2; exit }')
# Sparkle's helpers first, inside out, then the app (which seals them).
FW="$APP/Contents/Frameworks/Sparkle.framework"
for part in "$FW/Versions/B/XPCServices/Installer.xpc" "$FW/Versions/B/XPCServices/Downloader.xpc" \
            "$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW"; do
    # Quiet when it works ("replacing existing signature"), but a failure says what and why.
    if ! out=$(codesign --force --sign "${IDENTITY:--}" --preserve-metadata=entitlements "$part" 2>&1); then
        echo "$out" >&2
        echo "build.sh: couldn't sign ${part#"$APP"/}" >&2
        exit 1
    fi
done
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null

echo "Built $APP${IDENTITY:+ (signed with \"$SIGNING_NAME\")}"
if [[ "${1:-}" == "open" ]]; then open "$APP"; fi
