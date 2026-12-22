#!/bin/bash
# Builds Vox to Txt (Mantra).app: Swift + whisper.cpp (Metal, embedded), signed "Mantra Apps", zipped as dist/VoiceToTextMantra-vN-mac.zip.
#   ./build.sh               build, zip and publish (tools/publish.sh: release, page, live check; MANTRA_MANIFEST download-always-latest)
#   ./build.sh --no-publish  build and zip only
#   every build is installed in /Applications (v3, Marko 1.11.2026: "in the Star menu ... and also inside the application
#   folder"): the running copy is asked to quit (refused while it listens or writes down), the new one is opened
# WHISPER: a whisper.cpp checkout built as static libraries (see README), default ~/Developer/VOICE_ENGINES/src/whisper.cpp
set -euo pipefail
cd "$(dirname "$0")"
PUBLISH=1
for a in "$@"; do case "$a" in --install) ;; --no-publish) PUBLISH=0;; *) echo "unknown option $a"; exit 1;; esac; done
# GITHUB (v8, 8.11.2026, MANTRA_MANIFEST android-app.md §0: compiled only by GitHub): the workflow runs
# SIGN=- NO_INSTALL=1 ./build.sh; then nothing is installed or published here, and whisper.cpp is fetched at the
# pinned commit with the macOS 15 Metal patch when it is not on the machine.
SIGN="${SIGN:-Mantra Apps}"
NO_INSTALL="${NO_INSTALL:-0}"
[ "$NO_INSTALL" = 1 ] && PUBLISH=0
WHISPER_COMMIT=482279b8a18855ba741d7b88c30fcb3874691f59
W="${WHISPER:-$HOME/Developer/VOICE_ENGINES/src/whisper.cpp}"
if [ ! -d "$W/include" ]; then
  git clone -q https://github.com/ggml-org/whisper.cpp.git "$W"
  git -C "$W" checkout -q "$WHISPER_COMMIT"
  git -C "$W" apply "$(pwd)/whisper-metal-macos15.patch"
fi
B="$W/build-static"
if [ ! -f "$B/src/libwhisper.a" ]; then
  cmake -S "$W" -B "$B" -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_C_FLAGS="-ffile-prefix-map=$W=whisper.cpp" -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$W=whisper.cpp" -DCMAKE_OBJC_FLAGS="-ffile-prefix-map=$W=whisper.cpp"
  cmake --build "$B" -j 8 --config Release
fi
V=$(grep -E '^let appVersion' Sources/Engines.swift | grep -oE '[0-9]+')
NAME="Vox to Txt (Mantra)"
APP="build/$NAME.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift \
  -import-objc-header Sources/Bridge.h -I "$W/include" -I "$W/ggml/include" \
  "$B/src/libwhisper.a" "$B/ggml/src/libggml.a" "$B/ggml/src/libggml-base.a" "$B/ggml/src/libggml-cpu.a" \
  "$B/ggml/src/ggml-metal/libggml-metal.a" "$B/ggml/src/ggml-blas/libggml-blas.a" -lc++ \
  -framework AppKit -framework AVFoundation -framework Carbon -framework Speech -framework Metal -framework MetalKit \
  -framework Foundation -framework Accelerate -framework WebKit -framework JavaScriptCore \
  -o "$APP/Contents/MacOS/$NAME"
sed "s/__VERSION__/$V/g" Resources/Info.plist > "$APP/Contents/Info.plist"
swift Tools/make_icon.swift build/AppIcon.iconset "$V"
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/go.m4a "$APP/Contents/Resources/go.m4a"           # v58: the spoken Go (Beatrice), rendered once
cp -R Resources/dict "$APP/Contents/Resources/dict"      # v50: TTT's dictionaries (hr, en, their word pairs and triples)
cp -R Resources/settings "$APP/Contents/Resources/settings"    # v87: the settings page (index.html + MANTRA_MANIFEST modules/ui/panels, unchanged)
cp -R Resources/panel "$APP/Contents/Resources/panel"    # v85: the quick panel page (panel.html + the COPPER kit mantra.css)
codesign --force --deep -s "$SIGN" "$APP"
codesign --verify --deep "$APP"
rm -f "dist/VoiceToTextMantra-v$V-mac.zip"
ditto -c -k --keepParent "$APP" "dist/VoiceToTextMantra-v$V-mac.zip"
echo "built v$V: $APP and dist/VoiceToTextMantra-v$V-mac.zip ($(du -h "dist/VoiceToTextMantra-v$V-mac.zip" | cut -f1))"
if [ "$NO_INSTALL" = 1 ]; then echo "not installed (NO_INSTALL=1)"; exit 0; fi
running() { pgrep -qf "/Contents/MacOS/(Vox to Txt \(Mantra\)|Voice to Text \(Mantra\)|Transcribe Voice to Text RT)( |$)"; }
WAS=0
if running; then
  WAS=1
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.mantra.voicetotext.quit", $(), $(), true)' >/dev/null
  for i in $(seq 1 30); do running || break; sleep 0.2; done
  if running; then echo "it is still running (a take in progress): not installed"; exit 1; fi
  echo "the running copy quit"
fi
rm -rf "/Applications/$NAME.app"; cp -R "$APP" /Applications/; echo "installed /Applications/$NAME.app"
[ "$WAS" = 1 ] && open "/Applications/$NAME.app" && echo "opened the new one"
if [ $PUBLISH = 1 ]; then ../tools/publish.sh; else echo "not published (--no-publish)"; fi
