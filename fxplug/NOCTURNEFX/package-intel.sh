#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${FXPLUG_APP_PATH:-$ROOT/build/fxplug-intel/NOCTURNE FX.app}"
OUT_DIR="${1:-$ROOT/build/fxplug-intel}"
PKG="$OUT_DIR/NOCTURNE-FX-Intel.pkg"
SERVICE="$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit"
SERVICE_BIN="$SERVICE/Contents/MacOS/NOCTURNEFXService"

if [[ ! -d "$APP" || ! -x "$SERVICE_BIN" ]]; then
  echo "Built NOCTURNE FX app/service not found: $APP" >&2
  echo "Run bash fxplug/NOCTURNEFX/build-intel.sh first." >&2
  exit 2
fi

mkdir -p "$OUT_DIR"
plutil -lint "$APP/Contents/Info.plist" "$SERVICE/Contents/Info.plist"
test "$(file -b "$SERVICE_BIN" | grep -c 'Mach-O 64-bit executable x86_64')" -eq 1
test -f "$SERVICE/Contents/Frameworks/FxPlug.framework/Versions/A/FxPlug"
test -f "$SERVICE/Contents/Frameworks/PluginManager.framework/Versions/B/PluginManager"

# The service must load the copies inside its own bundle, never the developer SDK.
LINKS="$(otool -L "$SERVICE_BIN")"
printf '%s\n' "$LINKS"
if printf '%s\n' "$LINKS" | grep -E '/Library/Developer/Frameworks/(FxPlug|PluginManager)\.framework'; then
  echo "Service still links to developer-only FxPlug frameworks." >&2
  exit 3
fi
printf '%s\n' "$LINKS" | grep -q '@rpath/FxPlug.framework/Versions/A/FxPlug'
printf '%s\n' "$LINKS" | grep -q '@rpath/PluginManager.framework/Versions/B/PluginManager'

pkgbuild \
  --component "$APP" \
  --install-location /Applications \
  --identifier com.nocturnefx.backgroundremover.installer \
  --version 0.1.0 \
  "$PKG"

pkgutil --payload-files "$PKG" >/dev/null
shasum -a 256 "$PKG"
echo "Created installer: $PKG"
echo "Installs NOCTURNE FX.app into /Applications."
echo "After installation, launch NOCTURNE FX once to register the FxPlug service."
