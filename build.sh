#!/bin/zsh
# Builds Island.app.
#   ./build.sh            build only
#   ./build.sh --run      build and launch the fresh build
#   ./build.sh --install  build, copy to /Applications, launch
#   ./build.sh --dmg      build, install, and write Island.dmg next to this script
#
# Compiles in ~/Library/Caches, never inside ~/Documents: iCloud re-adds file
# metadata mid-build there and breaks codesign.
set -euo pipefail
cd "${0:A:h}"
ROOT="$PWD"
MODE="${1:-}"
WORK="$HOME/Library/Caches/com.whoslandon.island"
APP="$WORK/Island.app"

rm -rf "$APP"
mkdir -p "$WORK/ModuleCache" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

echo "› Compiling MediaRemote adapter"
clang -dynamiclib -fobjc-arc -O2 -arch arm64 -mmacosx-version-min=14.2 -framework Foundation \
  Adapter/MediaRemoteAdapter.m -o "$APP/Contents/Frameworks/libIslandAdapter.dylib"

echo "› Compiling Island"
swiftc -O -swift-version 5 -module-cache-path "$WORK/ModuleCache" -target arm64-apple-macos14.2 \
  -module-name Island Sources/*.swift -o "$APP/Contents/MacOS/Island"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Adapter/island-adapter.pl "$APP/Contents/Resources/"

# A stable identity keeps camera / audio permissions across rebuilds (ad-hoc re-prompts every build).
ID=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')
ID=${ID:--}
codesign --force --sign "$ID" "$APP/Contents/Frameworks/libIslandAdapter.dylib"
codesign --force --sign "$ID" "$APP"
echo "› Signed with: $ID"
echo "✓ Built $APP"

case "$MODE" in
  --run)
    pkill -x Island 2>/dev/null || true; sleep 0.5
    open "$APP" ;;
  --install|--dmg)
    pkill -x Island 2>/dev/null || true; sleep 0.5
    rm -rf /Applications/Island.app
    ditto "$APP" /Applications/Island.app
    echo "✓ Installed /Applications/Island.app"
    if [[ "$MODE" == "--dmg" ]]; then
      STAGE="$WORK/dmg"
      rm -rf "$STAGE"; mkdir -p "$STAGE"
      ditto "$APP" "$STAGE/Island.app"
      ln -s /Applications "$STAGE/Applications"
      rm -f "$WORK/Island.dmg"
      hdiutil create -quiet -volname "Island" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$WORK/Island.dmg"
      codesign --force --sign "$ID" "$WORK/Island.dmg"
      cp "$WORK/Island.dmg" "$ROOT/Island.dmg"
      echo "✓ Wrote $ROOT/Island.dmg"
    fi
    open /Applications/Island.app ;;
esac
