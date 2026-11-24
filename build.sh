#!/bin/bash
# Builds build/Lookup.app.   ./build.sh        build only
#                             ./build.sh open   build, then launch it
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Lookup"

APP=build/Lookup.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Lookup"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature so macOS will run it

echo "Built $APP"
if [[ "${1:-}" == "open" ]]; then open "$APP"; fi
