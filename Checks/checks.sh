#!/bin/bash
# Lookup's checks. There's no Xcode here, so no test target: these are small window-free programs and test
# apps, each linked with Sources/Lookup (minus main.swift), which is compiled once into a library for all of them.
#
# Quiet by default, because the owner works on this Mac while they run: the test apps are background helpers
# (no Dock icon, never in front, invisible click-through windows; see QuietMode.swift).
#
#   Checks/checks.sh                window-free checks + test apps that need no keyboard focus
#   Checks/checks.sh focus          everything, including keyboard/mouse checks: test apps come to the front and
#                                   take focus for a few minutes, so only when the owner says it's OK. Keeps the
#                                   display awake meanwhile (a locked screen stops any app from taking focus).
#   Checks/checks.sh focus search tabs     only the named checks (any of the names below), in either mode
#
# Everything it makes (test PDFs, binaries, app bundles, logs, snapshots) goes to Checks/out/, which git ignores.
set -uo pipefail
C=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$C/.." && pwd)
MODE=quiet
if [ $# -gt 0 ] && { [ "$1" = quiet ] || [ "$1" = focus ]; }; then MODE=$1; shift; fi
ONLY=("$@")   # names of the checks to run; empty = all
# Every name asked for must be a check: a misspelt one would run nothing, and the run would pass. (The names are the
# `wanted` lines below.)
KNOWN=" $(grep -oE 'wanted [a-z0-9-]+' "$C/checks.sh" | awk '{print $2}' | sort -u | tr '\n' ' ')"
for name in ${ONLY[@]+"${ONLY[@]}"}; do
  if [[ "$KNOWN" != *" $name "* ]]; then
    if [ "$name" = quiet ] || [ "$name" = focus ]; then echo "checks.sh: the mode ($name) goes first, before the names"
    else echo "checks.sh: there's no check named \"$name\". The checks:$KNOWN"; fi
    exit 2
  fi
done
QUIET=1; [ "$MODE" = focus ] && QUIET=0
wanted() {
  [ ${#ONLY[@]} -eq 0 ] && return 0
  for name in "${ONLY[@]}"; do [ "$name" = "$1" ] && return 0; done
  return 1
}
# Keep the display awake during a focus run: if the screen locks, nothing can take focus.
[ $QUIET = 0 ] && { caffeinate -d -i -w $$ & }
OUT=$C/out; BUILD=$OUT/build; P=$OUT/pdfs
FAILED=0
mkdir -p "$BUILD" "$P/toc"

# Which app is in front (made before the test apps start, so the first one is watched too).
front() { [ -x "$BUILD/front" ] && "$BUILD/front"; }

# Whatever way the run ends (Ctrl-C included), nothing keeps running or stays registered: the front-app watcher, a
# memory helper, a test app (started with `open`, so not this script's child).
cleanup() {
  [ -n "${LIB_BUILD:-}" ] && kill "$LIB_BUILD" 2>/dev/null
  for p in ${COMPILING[@]+"${COMPILING[@]}"}; do kill "$p" 2>/dev/null; done
  [ -n "${WATCHER:-}" ] && kill "$WATCHER" 2>/dev/null
  [ -n "${POLLER:-}" ] && kill "$POLLER" 2>/dev/null
  if [ -n "${RUNNING_APP:-}" ]; then
    pkill -f "$RUNNING_APP/Contents/MacOS/Test" 2>/dev/null
    "$LSREGISTER" -u "$RUNNING_APP" >/dev/null 2>&1
    defaults delete "local.lookup.test.${RUNNING_ID:-none}" >/dev/null 2>&1
  fi
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Test PDFs, made on first run: a–c (5 pages), d–h and "extra" (8 pages), test-500, and two with a table of contents.
make_pdfs() {
  # Made on the first run, and again when a tool that makes them changed (toc-big is made last).
  [[ -f "$P/toc/toc-big.pdf" && ! "$C/tools/make_pdf.swift" -nt "$P/toc/toc-big.pdf" \
     && ! "$C/tools/make_toc_pdf.py" -nt "$P/toc/toc-big.pdf" ]] && return
  echo "== making test PDFs"
  swiftc -O "$C/tools/make_pdf.swift" -o "$BUILD/make_pdf" 2>/dev/null || { echo "make_pdf: COMPILE ERROR"; exit 1; }
  local made=1
  for n in a b c; do "$BUILD/make_pdf" "$P/$n.pdf" 5 >/dev/null || made=0; done
  for n in d e f g h extra; do "$BUILD/make_pdf" "$P/$n.pdf" 8 >/dev/null || made=0; done
  "$BUILD/make_pdf" "$P/test-500.pdf" 500 >/dev/null || made=0
  python3 "$C/tools/make_toc_pdf.py" "$P/toc/toc.pdf" 60 >/dev/null || made=0
  python3 "$C/tools/make_toc_pdf.py" "$P/toc/toc-big.pdf" 60 big >/dev/null || made=0
  [ $made = 1 ] || { echo "making test PDFs: FAILED"; rm -f "$P/toc/toc-big.pdf"; FAILED=1; }
}

# Added later than the others, so made on its own when missing: a book-like PDF with printed page numbers.
[[ -f "$P/labels.pdf" && ! "$C/tools/make_toc_pdf.py" -nt "$P/labels.pdf" ]] \
  || python3 "$C/tools/make_toc_pdf.py" "$P/labels.pdf" 60 labels >/dev/null || { echo "labels.pdf: FAILED"; FAILED=1; }
# A small book for Lookup's own links (equations, a section, a figure, citations, a link of its own), remade when its
# tool changes.
[[ -f "$P/links.pdf" && ! "$C/tools/make_links_pdf.py" -nt "$P/links.pdf" ]] \
  || python3 "$C/tools/make_links_pdf.py" "$P/links.pdf" >/dev/null || { echo "links.pdf: FAILED"; FAILED=1; }
# Links whose spot PDFKit loses (FitH, FitR places), remade when its tool changes.
[[ -f "$P/spots.pdf" && ! "$C/tools/make_spots_pdf.py" -nt "$P/spots.pdf" ]] \
  || python3 "$C/tools/make_spots_pdf.py" "$P/spots.pdf" >/dev/null || { echo "spots.pdf: FAILED"; FAILED=1; }
# A book with a printed Contents (the same with its own partial, partly wrong table of contents, and without page
# labels, its titles' words run together).
[[ -f "$P/headings-own.pdf" && ! "$C/tools/make_contents_pdf.py" -nt "$P/headings-own.pdf" ]] \
  || { python3 "$C/tools/make_contents_pdf.py" "$P/contents.pdf" >/dev/null \
       && python3 "$C/tools/make_contents_pdf.py" "$P/contents-own.pdf" own >/dev/null \
       && python3 "$C/tools/make_contents_pdf.py" "$P/contents-plain.pdf" plain >/dev/null \
       && python3 "$C/tools/make_contents_pdf.py" "$P/headings.pdf" headings >/dev/null \
       && python3 "$C/tools/make_contents_pdf.py" "$P/headings-own.pdf" headings own >/dev/null; } || { echo "contents.pdf: FAILED"; FAILED=1; }
# A "scanned" test book (pictures of known text, two columns, a turned page, a crop box, a mixed page…), remade when its
# tool changes.
if [[ ! -f "$P/scanned.pdf" || "$C/tools/make_scanned_pdf.swift" -nt "$P/scanned.pdf" ]]; then
  swiftc -O "$C/tools/make_scanned_pdf.swift" -o "$BUILD/make_scanned_pdf" 2>/dev/null && "$BUILD/make_scanned_pdf" "$P/scanned.pdf" >/dev/null \
    || { echo "make_scanned_pdf: FAILED"; FAILED=1; }
fi

cd "$REPO"
SRCS=(); for f in Sources/Lookup/*.swift; do [[ "$f" == */main.swift ]] || SRCS+=("$f"); done

# Test apps are copies of Lookup that claim PDFs, so macOS would list every one in Finder's Open With and in
# Spotlight. They're built in a folder Spotlight skips (".noindex") and taken off Launch Services' list as soon as
# each one quits. Apps from before this (straight in $BUILD) are removed the same way.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
APPS=$BUILD/apps.noindex
mkdir -p "$APPS"
for old in "$BUILD"/*.app; do
  [ -d "$old" ] || continue
  "$LSREGISTER" -u "$old" >/dev/null 2>&1; rm -rf "${old:?}"
done

# SwiftMath (Sources/SwiftMath, its own module in Swift 5 mode): compiled once into a library every check links,
# again only when its sources change.
SM=$BUILD/swiftmath
mkdir -p "$SM"
# Also when the compiler changed (a Command Line Tools update): a module from another compiler can't be imported.
SWIFTC_VERSION=$(swiftc --version 2>&1 | head -1)
if [[ ! -f "$SM/libSwiftMath.a" ]] || [[ "$(cat "$SM/compiler.txt" 2>/dev/null)" != "$SWIFTC_VERSION" ]] \
   || [[ -n "$(find Sources/SwiftMath -name '*.swift' -newer "$SM/libSwiftMath.a" | head -1)" ]]; then
  SMSRCS=(); while IFS= read -r f; do SMSRCS+=("$f"); done < <(find Sources/SwiftMath -name '*.swift' | sort)
  if ! swiftc -swift-version 5 -O -whole-module-optimization -module-name SwiftMath -parse-as-library \
       -emit-module -emit-module-path "$SM/SwiftMath.swiftmodule" -emit-library -static -o "$SM/libSwiftMath.a" \
       "${SMSRCS[@]}" 2> "$SM/build.log"; then
    echo "SwiftMath: COMPILE ERROR"; grep -E "error" "$SM/build.log" | head -5; rm -f "$SM/libSwiftMath.a"; FAILED=1
  else
    echo "$SWIFTC_VERSION" > "$SM/compiler.txt"
  fi
fi

# The app's sources (all but main.swift): compiled once into a library (module Lookup) that every check links, again
# only when a source file, the list of them, SwiftMath or the compiler changed. Built with -enable-testing, so the
# checks (each in its own module, LookupCheck) reach its internal names through `@testable import Lookup`; optimised
# as before, since the memory and timing checks measure the app's own code. It builds alongside the release build
# below: each spends most of its time on one core.
LIB=$BUILD/lookup
mkdir -p "$LIB"
LIB_FLAGS=(-swift-version 6 -O -enable-testing -whole-module-optimization -parse-as-library -module-name Lookup)
LIB_STAMP=$(echo "$SWIFTC_VERSION"; echo "${LIB_FLAGS[*]}"; shasum "${SRCS[@]}")
LIB_BUILD=""
if [[ ! -f "$LIB/libLookup.a" ]] || [[ "$(cat "$LIB/stamp.txt" 2>/dev/null)" != "$LIB_STAMP" ]] \
   || [[ "$SM/libSwiftMath.a" -nt "$LIB/libLookup.a" ]]; then
  rm -f "$LIB/stamp.txt"
  LIB_START=$(date +%s)
  swiftc "${LIB_FLAGS[@]}" -num-threads "$(sysctl -n hw.ncpu)" -I "$SM" \
    -emit-module -emit-module-path "$LIB/Lookup.swiftmodule" -emit-library -static -o "$LIB/libLookup.a" \
    "${SRCS[@]}" > "$LIB/build.log" 2>&1 &
  LIB_BUILD=$!
fi
# Each check: its own files, compiled against the library and linked with all of it (-force_load: nothing the
# linker sees as unused is left out, as when the sources were compiled into each check).
CHECK_FLAGS=(-swift-version 6 -O -module-name LookupCheck -I "$LIB" -I "$SM"
             -Xlinker -force_load -Xlinker "$LIB/libLookup.a" -L "$SM" -lSwiftMath)

echo "== build"
# The build's own status counts, not only its output (a failed build also prints error lines, and with pipefail the
# old one-line test read that as clean).
swift build -c release > "$BUILD/release-build.log" 2>&1; BUILD_STATUS=$?
BUILD_PROBLEMS=$(grep -E "error|warning:" "$BUILD/release-build.log" | grep -v "search path")
if [ $BUILD_STATUS -ne 0 ] || [ -n "$BUILD_PROBLEMS" ]; then
  [ -n "$BUILD_PROBLEMS" ] && echo "$BUILD_PROBLEMS"
  [ $BUILD_STATUS -ne 0 ] && echo "release build: FAILED (status $BUILD_STATUS; see $BUILD/release-build.log)"
  FAILED=1
else
  echo "release build: clean"
fi
# Without the library no check can be built, so the run stops here. (Its warnings are the release build's, above.)
if [ -n "$LIB_BUILD" ]; then
  wait "$LIB_BUILD"; LIB_STATUS=$?; LIB_BUILD=""
  if [ $LIB_STATUS -ne 0 ]; then
    grep -E "error" "$LIB/build.log" | head -5; rm -f "$LIB/libLookup.a"
    echo "checks' library: COMPILE ERROR (status $LIB_STATUS; see $LIB/build.log)"; echo "SOME CHECKS FAILED"; exit 1
  fi
  echo "$LIB_STAMP" > "$LIB/stamp.txt"
  echo "checks' library: built in $(( $(date +%s) - LIB_START )) s"
else
  echo "checks' library: up to date, not rebuilt"
fi
make_pdfs

# The checks go through the lists below twice. First (PHASE=build) `unit` and `ui` only start compiling, several at
# once (each compile keeps about one core busy); then (PHASE=run) they run, so nothing compiles while the timing and
# memory checks measure.
PHASE=build
COMPILING=()   # the compiles' pids
JOBS=$(( $(sysctl -n hw.ncpu) / 2 )); [ $JOBS -ge 2 ] || JOBS=2
compiling() { local n=0 p; for p in ${COMPILING[@]+"${COMPILING[@]}"}; do kill -0 "$p" 2>/dev/null && n=$((n + 1)); done; echo $n; }
# compile <binary> <files…>: in the background; the binary is there afterwards only if it compiled.
compile() {
  local bin=$1; shift
  rm -f "$bin"
  while [ "$(compiling)" -ge $JOBS ]; do perl -e 'select(undef,undef,undef,0.05)'; done
  swiftc "${CHECK_FLAGS[@]}" "$@" -o "$bin" > "$bin.log" 2>&1 &
  COMPILING+=($!)
}
compiled() { # <binary> <name>
  [ -x "$1" ] && return 0
  echo "$2: COMPILE ERROR"; grep -E "error" "$1.log" | head -5; FAILED=1; return 1
}

# Window-free programs: Checks/<name>/main.swift with the app's library, run directly.
unit() {
  local name=$1; shift
  local bin=$BUILD/$name
  [ $PHASE = build ] && { compile "$bin" "$C/$name/main.swift"; return; }
  compiled "$bin" "$name" || return
  local log status; log=$("$bin" "$@" 2>&1); status=$?
  local fails; fails=$(echo "$log" | grep -c "^FAIL")
  echo "$name: $(echo "$log" | grep -cE "^PASS") passed, $fails failed"
  [ "$fails" -gt 0 ] && { echo "$log" | grep "^FAIL"; FAILED=1; }
  # A check that stops (a crash) can take its unwritten lines with it: its exit status still tells.
  if [ "$status" -ne 0 ] && [ "$fails" -eq 0 ]; then
    echo "$name: FAIL  ended with status $status and no FAIL line (it crashed?)"; echo "$log" | tail -3; FAILED=1
  fi
}

# Test apps: QuietMode.swift + Checks/<name>/main.swift with the app's library, in a bundle with its own id
# (so its preferences never touch the owner's Lookup). Arguments: KEY=value sets an environment variable,
# anything else is a file to open.
ui() {
  local name=$1 id=$2; shift 2
  local envs=() files=()
  for a in "$@"; do if [[ "$a" == *=* ]]; then envs+=(--env "$a"); else files+=("$a"); fi; done
  local app=$APPS/$id.app out=$OUT/$id
  [ $PHASE = build ] && { compile "$BUILD/$id" "$C/QuietMode.swift" "$C/$name/main.swift"; return; }
  compiled "$BUILD/$id" "$id" || return
  mkdir -p "$out"
  rm -rf "${app:?}"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"; cp "$BUILD/$id" "$app/Contents/MacOS/Test"
  cp Resources/Help.md "$app/Contents/Resources/"
  cp -R Resources/MathFonts "$app/Contents/Resources/MathFonts"
  sed -e 's/<string>Lookup<\/string>/<string>Test<\/string>/g' -e "s/local.lookup.reader/local.lookup.test.$id/" \
      -e "s#</dict>#<key>LSUIElement</key><$([ $QUIET = 1 ] && echo true || echo false)/>\n</dict>#" \
      Resources/Info.plist > "$app/Contents/Info.plist"
  # Not a handler of lookup: links, or a link clicked while one is registered could open it instead of Lookup.
  plutil -remove CFBundleURLTypes "$app/Contents/Info.plist" >/dev/null 2>&1
  codesign --force --sign - "$app" >/dev/null 2>&1
  defaults delete "local.lookup.test.$id" >/dev/null 2>&1
  [ -n "${PREFS:-}" ] && defaults write "local.lookup.test.$id" $PREFS
  rm -f "${out:?}"/*.png "${out:?}/log.txt" "${out:?}"/mem-ready-* "${out:?}"/mem-result-*
  # Memory helper: a test app drops mem-ready-N (its pid); answer with its footprint.
  # (Until the app quits: it's stopped right after.)
  # (A test app writes the file atomically: its half-written temporary copy, "mem-ready-N.sb-…", is skipped.)
  ( shopt -s nullglob; while true; do for f in "$out"/mem-ready-*; do [[ "$f" == *.sb-* ]] && continue; n=${f##*-}
      footprint "$(cat "$f")" 2>/dev/null | grep -o 'Footprint: [0-9.]* [MK]B' | head -1 > "$out/mem-result-$n.tmp"
      mv "$out/mem-result-$n.tmp" "$out/mem-result-$n"; rm -f "${f:?}"; done; perl -e 'select(undef,undef,undef,0.1)'; done ) &
  POLLER=$!; RUNNING_APP=$app; RUNNING_ID=$id
  local background=(-g); [ $QUIET = 0 ] && background=()
  open ${background[@]+"${background[@]}"} -W -n --env HARNESS_OUT="$out" --env HARNESS_QUIET=$QUIET ${envs[@]+"${envs[@]}"} \
       --stdout "$out/log.txt" --stderr "$out/log.txt" -a "$app" ${files[@]+"${files[@]}"} --args -AppleShowScrollBars Always
  kill $POLLER 2>/dev/null; wait $POLLER 2>/dev/null; POLLER=""; RUNNING_APP=""
  "$LSREGISTER" -u "$app" >/dev/null 2>&1   # off Finder's Open With list again
  # Leave no preferences behind in ~/Library/Preferences (the test app's own, never the owner's Lookup's).
  defaults delete "local.lookup.test.$id" >/dev/null 2>&1
  rm -f "${HOME:?}/Library/Preferences/local.lookup.test.${id:?}.plist"
  local result; result=$(grep -E "^RESULT|^ABORT" "$out/log.txt" | tail -1)
  echo "$id: ${result:-no result (see $out/log.txt)}"
  grep -E "^FAIL" "$out/log.txt"
  grep -qE "^FAIL|^ABORT" "$out/log.txt" && FAILED=1
  [ -z "$result" ] && FAILED=1
}

needs_focus() {
  [ $PHASE = run ] && echo "$1: skipped in quiet mode (needs keyboard focus; run 'Checks/checks.sh focus' when allowed)"
  return 0
}

# The checks, in the order they run.
window_free() {
wanted shortcuts && unit shortcuts
wanted contents-index && unit contents-index "$P/toc"
wanted search-matcher && unit search-matcher
wanted search-titles && { mkdir -p "$OUT/search-titles"; unit search-titles "$OUT/search-titles"; }
wanted find-matcher && unit find-matcher
wanted navigation && unit navigation
wanted split-layout && unit split-layout
wanted page-numbers && unit page-numbers
wanted folder-scan && { mkdir -p "$OUT/folder-scan"; unit folder-scan "$OUT/folder-scan"; }
wanted help-content && unit help-content
wanted link-layout && unit link-layout
wanted reference-links && unit reference-links
wanted link-spots && unit link-spots "$P/spots.pdf"
wanted contents-builder && unit contents-builder
wanted page-colors && { mkdir -p "$OUT/page-colors"; unit page-colors "$OUT/page-colors"; }
wanted copy-text && unit copy-text
wanted bookmarks-store && unit bookmarks-store
wanted highlights-store && unit highlights-store
wanted math-text && unit math-text
wanted page-analysis && unit page-analysis "$P/a.pdf"
wanted ocr-layout && unit ocr-layout "$OUT/ocr-layout"
wanted ocr-writer && unit ocr-writer "$OUT/ocr-writer"
wanted ocr-store && unit ocr-store "$OUT/ocr-store" "$P/scanned.pdf" "$P/a.pdf"
wanted ocr-engine && unit ocr-engine "$OUT/ocr-engine" "$P/scanned.pdf"   # real Vision (no window)
wanted ocr-display && unit ocr-display "$OUT/ocr-display" "$P/scanned.pdf"
wanted save-copy && unit save-copy "$OUT/save-copy" "$P/a.pdf"
wanted file-rename && unit file-rename "$OUT/file-rename" "$P/a.pdf"
wanted lookup-link && unit lookup-link "$OUT/lookup-link" "$P/a.pdf"
return 0
}

test_apps() {
wanted animation && ui animation animation "$P/test-500.pdf"
# Started with no PDF (as from the Dock): the blank window.
wanted blank && ui blank blank "LOOKUP_TIMING=1" "A_PDF=$P/a.pdf" "B_PDF=$P/b.pdf"
wanted contents && ui contents contents "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/toc/toc-big.pdf"
wanted contents-at-launch && PREFS="contentsShown -bool true" ui contents contents-at-launch \
   "EXTRA_PDF=$P/test-500.pdf" "$P/toc/toc.pdf" "$P/toc/toc-big.pdf"
wanted find && ui find find "$P/toc/toc.pdf" "$P/test-500.pdf"
wanted split && ui split split "EXTRA_PDF=$P/extra.pdf" "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/a.pdf" "$P/b.pdf" \
   "$P/c.pdf" "$P/d.pdf" "$P/e.pdf" "$P/f.pdf"
wanted library && ui library library "$P/a.pdf" "$P/b.pdf" "$P/c.pdf" "$P/d.pdf"
wanted pagebox && ui pagebox pagebox "$P/labels.pdf" "$P/test-500.pdf"
wanted fitpage && ui fitpage fitpage "$P/test-500.pdf" "$P/a.pdf" "$P/b.pdf" "$P/c.pdf"
wanted pagelayout && ui pagelayout pagelayout "$P/test-500.pdf" "$P/a.pdf" "$P/b.pdf" "$P/c.pdf"
wanted copytext && ui copytext copytext "$P/a.pdf"
wanted bookmarks && ui bookmarks bookmarks "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/a.pdf"
wanted highlights && ui highlights highlights "$P/toc/toc.pdf" "$P/a.pdf"
wanted math && ui math math "$P/toc/toc.pdf" "$P/a.pdf"
wanted linkpreview && ui linkpreview linkpreview "$P/test-500.pdf" "$P/a.pdf"
wanted pagecolors && ui pagecolors pagecolors "$P/test-500.pdf" "$P/a.pdf"
wanted ocr && ui ocr ocr "$P/scanned.pdf" "$P/a.pdf"
wanted rename && ui rename rename "TOC_PDF=$P/toc/toc.pdf" "$P/a.pdf"
wanted madecontents && ui madecontents madecontents "CONTENTS_PDF=$P/contents.pdf" "CONTENTS_OWN_PDF=$P/contents-own.pdf" "CONTENTS_PLAIN_PDF=$P/contents-plain.pdf" "HEADINGS_PDF=$P/headings.pdf" "HEADINGS_OWN_PDF=$P/headings-own.pdf" "SCANNED_PDF=$P/scanned.pdf" "$P/a.pdf"
wanted links && ui links links "LINKS_PDF=$P/links.pdf" "SCANNED_PDF=$P/scanned.pdf" "SPOTS_PDF=$P/spots.pdf" "$P/a.pdf"
wanted lookuplink && ui lookuplink lookuplink "BOOK_PDF=$P/test-500.pdf" "PDFS=$P" "$P/a.pdf"
wanted savecopy && ui savecopy savecopy "TOC_PDF=$P/toc/toc.pdf" "SCANNED_PDF=$P/scanned.pdf" "$P/a.pdf"
wanted history && ui history history "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/d.pdf"
# LINKCLICK_PDF / LINKCLICK_TEXT: click a link in another PDF (the first whose text contains LINKCLICK_TEXT).
wanted linkclick && ui linkclick linkclick "${LINKCLICK_PDF:-$P/test-500.pdf}" ${LINKCLICK_TEXT:+"LINKCLICK_TEXT=$LINKCLICK_TEXT"}
wanted peek && ui peek peek "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/toc/toc-big.pdf"
wanted help && ui help help "$P/a.pdf" "$P/b.pdf"
wanted windows && ui windows windows "EXTRA_PDF=$P/extra.pdf" "$P/a.pdf" "$P/b.pdf" "$P/c.pdf" "$P/d.pdf" "$P/e.pdf" \
   "$P/f.pdf"
if wanted memory; then
  mkdir -p "$OUT/memory-pdfs"; for n in book1 book2 book3; do cp "$P/test-500.pdf" "$OUT/memory-pdfs/$n.pdf"; done
  ui memory memory "$P/d.pdf" "$P/e.pdf" "$P/f.pdf" "$P/g.pdf" "$P/h.pdf" \
     "$OUT/memory-pdfs/book1.pdf" "$OUT/memory-pdfs/book2.pdf" "$OUT/memory-pdfs/book3.pdf"
fi
if [ $QUIET = 1 ]; then
  wanted search && needs_focus search
  wanted tabs && needs_focus tabs
else
  wanted search && ui search search "EXTRA_PDF=$P/extra.pdf" "$P/toc/toc.pdf" "$P/test-500.pdf" "$P/toc/toc-big.pdf"
  if wanted tabs; then
    mkdir -p "$OUT/tabs"; cp "$P"/[a-h].pdf "$OUT/tabs/"   # this one opens more PDFs from its own folder
    ui tabs tabs "$OUT/tabs/a.pdf" "$OUT/tabs/b.pdf" "$OUT/tabs/c.pdf"
  fi
fi
return 0
}

PHASE=build; COMPILE_START=$(date +%s)
window_free; test_apps
[ ${#COMPILING[@]} -gt 0 ] && wait "${COMPILING[@]}"
COMPILING=()
echo "== checks compiled in $(( $(date +%s) - COMPILE_START )) s"
PHASE=run

echo "== window-free"
window_free

# Watch which app is in front while the test apps run: in quiet mode it must never be one of them.
[ -x "$BUILD/front" ] || swiftc -O "$C/tools/front.swift" -o "$BUILD/front" 2>/dev/null \
  || { echo "front: COMPILE ERROR (which app is in front can't be watched)"; FAILED=1; }
FRONT_LOG=$OUT/front.log; : > "$FRONT_LOG"
( while true; do front >> "$FRONT_LOG"; perl -e 'select(undef,undef,undef,0.25)'; done ) &
WATCHER=$!

echo "== test apps ($([ $QUIET = 1 ] && echo quiet || echo 'focus: they come to the front'))"
test_apps

kill $WATCHER 2>/dev/null; wait $WATCHER 2>/dev/null
echo "== in front while the test apps ran: $(sort -u "$FRONT_LOG" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
if grep -qx "Test" "$FRONT_LOG"; then
  echo "   a test app came to the front"; [ $QUIET = 1 ] && FAILED=1
else
  echo "   no test app ever came to the front"
fi
[ $FAILED = 0 ] && echo "ALL CHECKS PASSED (skips are listed above)" || echo "SOME CHECKS FAILED"
exit $FAILED
