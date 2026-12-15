#!/bin/bash
# Builds Wink.app into ./build. Usage: ./build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

OUT_DIR=${WINK_BUILD_DIR:-build}
APP="$OUT_DIR/Wink.app"
if [[ -n "${WINK_BUILD_DIR:-}" ]]; then
  [[ ! -e "$APP" ]] || { echo "Use a fresh WINK_BUILD_DIR" >&2; exit 1; }
else
  rm -rf "$APP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT_DIR/obj"

clang -c -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 Sources/pty.c -o "$OUT_DIR/obj"/pty.o
swiftc -O -swift-version 5 \
  -target arm64-apple-macos13.0 -import-objc-header Sources/pty.h \
  Sources/*.swift "$OUT_DIR/obj"/pty.o -o "$OUT_DIR/obj"/Wink-arm64
swiftc -O -swift-version 5 \
  -target x86_64-apple-macos13.0 -import-objc-header Sources/pty.h \
  Sources/*.swift "$OUT_DIR/obj"/pty.o -o "$OUT_DIR/obj"/Wink-x86_64
lipo -create "$OUT_DIR/obj"/Wink-arm64 "$OUT_DIR/obj"/Wink-x86_64 -output "$APP/Contents/MacOS/Wink"

cp Info.plist "$APP/Contents/"
# AppManager is host UI, not a discoverable plugin. Never copy plugin sources into the app.
rsync -a --exclude '/Plugins/' Resources/ "$APP/Contents/Resources/"
cp -R Resources/Plugins/org.blink.apps "$APP/Contents/Resources/AppManager"
bash tools/mosh/build.sh "$(cd "$APP" && pwd)" "$(cd "$OUT_DIR/obj" && pwd)/mosh"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/Wink.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Wink.app"
fi
