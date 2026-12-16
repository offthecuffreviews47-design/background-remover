#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SDK_ROOT="${FXPLUG_SDK_ROOT:-/Library/Developer/SDKs/FxPlug.sdk}"
FX_FRAMEWORKS="${FXPLUG_FRAMEWORKS_ROOT:-/Library/Developer/Frameworks}"
MACOS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
OUT="${1:-$ROOT/build/fxplug-intel}"
APP="$OUT/NOCTURNE BG REMOVER.app"
SERVICE="$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit"

mkdir -p "$OUT"
HEADERS="$SDK_ROOT/Library/Frameworks/FxPlug.framework/Versions/A/Headers"
PLUGINMANAGER_HEADERS="$SDK_ROOT/Library/Frameworks/PluginManager.framework/Versions/B/Headers"

if [[ ! -d "$SDK_ROOT" || ! -d "$FX_FRAMEWORKS/FxPlug.framework" || ! -d "$FX_FRAMEWORKS/PluginManager.framework" ]]; then
  echo "FxPlug SDK/frameworks are missing. Expected SDK at $SDK_ROOT" >&2
  exit 2
fi

# FxPlug 4 uses a wrapper app containing the XPC service in Contents/PlugIns.
# The XPC service itself contains the plug-in implementation.
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
mkdir -p "$APP/Contents/PlugIns"
mkdir -p "$SERVICE/Contents/MacOS"
mkdir -p "$SERVICE/Contents/Resources"
mkdir -p "$SERVICE/Contents/Frameworks"

COMMON_FLAGS=(
  -arch x86_64
  -mmacosx-version-min="$DEPLOYMENT_TARGET"
  -isysroot "$MACOS_SDK"
  -fobjc-arc
  -O2
  -DNDEBUG
  -F"$SDK_ROOT/Library/Frameworks"
  -F"$FX_FRAMEWORKS"
  -I"$HEADERS"
  -I"$PLUGINMANAGER_HEADERS"
)

clang "${COMMON_FLAGS[@]}" -c "$ROOT/fxplug/NOCTURNEFX/NOCTURNEFXPlugIn.m" \
  -o "$OUT/NOCTURNEFXPlugIn.o"
clang "${COMMON_FLAGS[@]}" -c "$ROOT/fxplug/NOCTURNEFX/main.m" \
  -o "$OUT/main.o"

# Link outside the deeply nested .app/.pluginkit bundle first, then move the
# finished executable into place. This avoids ld failing to create its output
# directly inside the nested PlugInKit bundle on some local APFS setups.
SERVICE_BUILD="$OUT/NOCTURNEFXService"
rm -f "$SERVICE_BUILD" "$SERVICE/Contents/MacOS/NOCTURNEFXService"

clang -arch x86_64 -mmacosx-version-min="$DEPLOYMENT_TARGET" -isysroot "$MACOS_SDK" \
  "$OUT/main.o" "$OUT/NOCTURNEFXPlugIn.o" \
  "$FX_FRAMEWORKS/FxPlug.framework/Versions/A/FxPlug" \
  "$FX_FRAMEWORKS/PluginManager.framework/Versions/B/PluginManager" \
  -framework Foundation -framework AppKit -framework Vision -framework CoreImage \
  -framework CoreVideo -framework IOSurface -framework ImageIO -framework CoreGraphics \
  -Wl,-rpath,@executable_path/../Frameworks \
  -o "$SERVICE_BUILD"

test -s "$SERVICE_BUILD"
install -m 755 "$SERVICE_BUILD" "$SERVICE/Contents/MacOS/NOCTURNEFXService"

cp "$ROOT/fxplug/NOCTURNEFX/Info-XPCService.plist" "$SERVICE/Contents/Info.plist"

# Embed the Apple FxPlug frameworks so the installed plug-in does not depend
# on the developer SDK/framework locations.
ditto "$FX_FRAMEWORKS/FxPlug.framework" "$SERVICE/Contents/Frameworks/FxPlug.framework"
ditto "$FX_FRAMEWORKS/PluginManager.framework" "$SERVICE/Contents/Frameworks/PluginManager.framework"

# Rewrite the developer-machine framework install names to the embedded copies.
install_name_tool -id "@rpath/FxPlug.framework/Versions/A/FxPlug" \
  "$SERVICE/Contents/Frameworks/FxPlug.framework/Versions/A/FxPlug"
install_name_tool -id "@rpath/PluginManager.framework/Versions/B/PluginManager" \
  "$SERVICE/Contents/Frameworks/PluginManager.framework/Versions/B/PluginManager"
install_name_tool -change "$FX_FRAMEWORKS/FxPlug.framework/Versions/A/FxPlug" \
  "@rpath/FxPlug.framework/Versions/A/FxPlug" \
  "$SERVICE/Contents/MacOS/NOCTURNEFXService"
install_name_tool -change "$FX_FRAMEWORKS/PluginManager.framework/Versions/B/PluginManager" \
  "@rpath/PluginManager.framework/Versions/B/PluginManager" \
  "$SERVICE/Contents/MacOS/NOCTURNEFXService"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>NOCTURNEFXHost</string>
  <key>CFBundleIdentifier</key><string>com.nocturnefx.backgroundremover</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>NOCTURNE BG REMOVER</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>$DEPLOYMENT_TARGET</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

# The quoted plist heredoc preserves XML literally; set the target explicitly.
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $DEPLOYMENT_TARGET" "$APP/Contents/Info.plist"

cat > "$OUT/host-main.m" <<'HOST'
#import <AppKit/AppKit.h>
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        return NSApplicationMain(argc, argv);
    }
}
HOST

clang -arch x86_64 -mmacosx-version-min="$DEPLOYMENT_TARGET" -isysroot "$MACOS_SDK" \
  -fobjc-arc -framework Foundation -framework AppKit "$OUT/host-main.m" \
  -o "$APP/Contents/MacOS/NOCTURNEFXHost"

/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$APP/Contents/Info.plist" >/dev/null
plutil -lint "$APP/Contents/Info.plist" "$SERVICE/Contents/Info.plist"

# Match FxPlug's Xcode "Sign to Run Locally" behavior for this development
# build. Sign edited embedded frameworks first, then the XPC service with its
# base development entitlement, and finally the wrapper app.
SIGN_IDENTITY="-"
XPC_ENTITLEMENTS="$ROOT/fxplug/NOCTURNEFX/NOCTURNEFXService.entitlements"
codesign --force --sign "$SIGN_IDENTITY" "$SERVICE/Contents/Frameworks/FxPlug.framework"
codesign --force --sign "$SIGN_IDENTITY" "$SERVICE/Contents/Frameworks/PluginManager.framework"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$XPC_ENTITLEMENTS" "$SERVICE"
codesign --force --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

echo "Built Intel FxPlug PlugInKit bundle:"
echo "$SERVICE"
file "$SERVICE/Contents/MacOS/NOCTURNEFXService"
otool -L "$SERVICE/Contents/MacOS/NOCTURNEFXService"

echo "Embedded frameworks:"
find "$SERVICE/Contents/Frameworks" -maxdepth 2 -name "*.framework" -print

echo "Wrapper app:"
echo "$APP"
