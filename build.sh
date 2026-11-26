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
codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature so macOS will run it

echo "Built $APP"
if [[ "${1:-}" == "open" ]]; then open "$APP"; fi
