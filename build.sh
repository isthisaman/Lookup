#!/bin/bash
# Builds build/Lookup.app.   ./build.sh        build only
#                             ./build.sh open   build, then launch it
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Lookup"

# App icon: Resources/AppIcon.svg is the source. It becomes an .icns only when it (or the script) changed.
ICON=build/AppIcon.icns
if [[ ! -f "$ICON" || Resources/AppIcon.svg -nt "$ICON" || Resources/make_icon.swift -nt "$ICON" ]]; then
    mkdir -p build
    swift Resources/make_icon.swift Resources/AppIcon.svg "$ICON"
fi

APP=build/Lookup.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lookup"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Help.md "$APP/Contents/Resources/Help.md"   # Help ▸ Lookup Help reads it when first opened
cp -R Resources/MathFonts "$APP/Contents/Resources/MathFonts"   # Latin Modern Math, loaded when math is first typeset
# Signed with the owner's "Lookup local signing" certificate (Keychain Access, self-signed, Code Signing) when it's in
# the keychain: the same signature every build, so macOS keeps the app's permissions (Downloads access) across
# rebuilds. Without it, an ad-hoc signature, which macOS takes for a new app each time. (Self-signed, so `security`
# calls it not trusted; signing works anyway.) LOOKUP_SIGNING_IDENTITY picks another certificate by name.
SIGNING_NAME="${LOOKUP_SIGNING_IDENTITY:-Lookup local signing}"
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk -v name="\"$SIGNING_NAME\"" 'index($0, name) { print $2; exit }')
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null

echo "Built $APP"
if [[ "${1:-}" == "open" ]]; then open "$APP"; fi
