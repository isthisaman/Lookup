#!/bin/bash
# Makes a release of Lookup for GitHub: the app for Apple Silicon and Intel, zipped, plus appcast.xml, the feed that
# installed copies read to find it (Sparkle; see Sources/Lookup/Updates.swift).
#
#   ./release.sh version 0.2.0   set the version in Resources/Info.plist (then commit that)
#   ./release.sh                 build the release of the version in Info.plist, into build/release/
#   ./release.sh notes.html      the same, with these release notes (HTML) in the update window
#
# Needs a clean, committed tree (a release is a commit), the "Lookup local signing" certificate (installed copies
# accept only an update signed like them) and Sparkle's private key in the login keychain (account "lookup"; macOS
# may ask once whether sign_update may use it).
set -euo pipefail
cd "$(dirname "$0")"
PLIST=Resources/Info.plist
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }

if [[ "${1:-}" == "version" ]]; then
    v="${2:-}"
    [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: ./release.sh version X.Y.Z"; exit 1; }
    # Only the two strings change: PlistBuddy would write the whole file again, sorted and without its comments.
    V="$v" perl -0pi -e 's{(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)}{$1$ENV{V}$2};
                         s{(<key>CFBundleVersion</key>\s*<string>)[^<]*(</string>)}{$1$ENV{V}$2}' "$PLIST"
    [[ "$(plist CFBundleShortVersionString)" == "$v" && "$(plist CFBundleVersion)" == "$v" ]] \
        || { echo "Couldn't set the version in $PLIST"; exit 1; }
    echo "Version set to $v in $PLIST. Commit it, then run ./release.sh"
    exit 0
fi

NOTES="${1:-}"
[[ -z "$NOTES" || -f "$NOTES" ]] || { echo "No such notes file: $NOTES"; exit 1; }
VERSION=$(plist CFBundleShortVersionString)
[[ "$(plist CFBundleVersion)" == "$VERSION" ]] || { echo "CFBundleVersion and CFBundleShortVersionString differ: use ./release.sh version X.Y.Z"; exit 1; }
FEED=$(plist SUFeedURL)
# The repository, from the feed: https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml
REPO_URL=${FEED%/releases/latest/download/appcast.xml}
if [[ "$REPO_URL" == "$FEED" || "$REPO_URL" != https://github.com/* || "$REPO_URL" == *GITHUB_USER* ]]; then
    echo "SUFeedURL in $PLIST isn't this project's GitHub release feed yet: $FEED"; exit 1
fi
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or put away your changes first: a release is built from a commit."; exit 1; }
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null \
   && [[ "$(git rev-parse "v$VERSION^{commit}")" != "$(git rev-parse HEAD)" ]]; then
    echo "v$VERSION is already tagged on another commit: set a new version (./release.sh version X.Y.Z)"; exit 1
fi

./build.sh universal
APP=build/Lookup.app
# codesign's whole answer first: piped straight into `grep -q`, codesign is cut off mid-write and pipefail fails it.
SIGNED_BY=$(codesign -dvv "$APP" 2>&1 | grep '^Authority=' || true)
[[ "$SIGNED_BY" == *"Authority=${LOOKUP_SIGNING_IDENTITY:-Lookup local signing}"* ]] \
    || { echo "$APP isn't signed with the Lookup certificate, so installed copies would refuse it: no release."; exit 1; }

OUT=build/release
mkdir -p "$OUT"
ZIP="Lookup-$VERSION.zip"
rm -f "$OUT/$ZIP" "$OUT/appcast.xml"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"
SIGNATURE=$("$SPARKLE_BIN/sign_update" --account lookup "$OUT/$ZIP")   # sparkle:edSignature="…" length="…"

{
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
    echo '  <channel>'
    echo '    <title>Lookup</title>'
    echo '    <item>'
    echo "      <title>Lookup $VERSION</title>"
    echo "      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>"
    echo "      <sparkle:version>$VERSION</sparkle:version>"
    echo "      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>"
    echo "      <sparkle:minimumSystemVersion>$(plist LSMinimumSystemVersion)</sparkle:minimumSystemVersion>"
    echo "      <link>$REPO_URL/releases/tag/v$VERSION</link>"
    [[ -n "$NOTES" ]] && echo "      <description><![CDATA[$(cat "$NOTES")]]></description>"
    echo "      <enclosure url=\"$REPO_URL/releases/download/v$VERSION/$ZIP\" $SIGNATURE type=\"application/octet-stream\"/>"
    echo '    </item>'
    echo '  </channel>'
    echo '</rss>'
} > "$OUT/appcast.xml"

cat <<EOF

Made $OUT/$ZIP and $OUT/appcast.xml. To publish:
  git tag v$VERSION && git push origin v$VERSION
  On GitHub: Releases ▸ Draft a new release ▸ tag v$VERSION ▸ attach both files ▸ Publish (as the latest release,
  not a pre-release: installed copies read the latest release's appcast.xml).
EOF
