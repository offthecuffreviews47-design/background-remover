#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${FXPLUG_APP_PATH:-$ROOT/build/fxplug-intel/NOCTURNE FX.app}"
OUT_DIR="${1:-$ROOT/build/fxplug-intel}"
PKG="$OUT_DIR/NOCTURNE-FX-Intel.pkg"
SERVICE="$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit"
SERVICE_BIN="$SERVICE/Contents/MacOS/NOCTURNEFXService"
TEMPLATE_SOURCE="${NOCTURNE_MOTION_TEMPLATE:-$HOME/Movies/Motion Templates/Effects/NOCTURNE FX/NOCTURNE FX}"
TEMPLATE_FILE="$TEMPLATE_SOURCE/NOCTURNE FX.moef"
STAGE="$OUT_DIR/pkg-root"
TEMPLATE_DEST="$STAGE/Library/Application Support/Final Cut Pro/Templates/Effects/NOCTURNE FX/NOCTURNE FX"

if [[ ! -d "$APP" || ! -x "$SERVICE_BIN" ]]; then
  echo "Built NOCTURNE FX app/service not found: $APP" >&2
  echo "Run bash fxplug/NOCTURNEFX/build-intel.sh first." >&2
  exit 2
fi

if [[ ! -d "$TEMPLATE_SOURCE" || ! -s "$TEMPLATE_FILE" ]]; then
  cat >&2 <<EOF
A published Motion Effect template is required before creating the Final Cut Pro installer.

Expected template:
  $TEMPLATE_FILE

Create/publish the NOCTURNE FX effect once in Motion 5.8, then rerun:
  bash fxplug/NOCTURNEFX/package-intel.sh

Or set NOCTURNE_MOTION_TEMPLATE to the published template folder.
EOF
  exit 4
fi

mkdir -p "$OUT_DIR"
plutil -lint "$APP/Contents/Info.plist" "$SERVICE/Contents/Info.plist"
test "$(file -b "$SERVICE_BIN" | grep -c 'Mach-O 64-bit executable x86_64')" -eq 1
test -f "$SERVICE/Contents/Frameworks/FxPlug.framework/Versions/A/FxPlug"
test -f "$SERVICE/Contents/Frameworks/PluginManager.framework/Versions/B/PluginManager"

LINKS="$(otool -L "$SERVICE_BIN")"
printf '%s\n' "$LINKS"
if printf '%s\n' "$LINKS" | grep -E '/Library/Developer/Frameworks/(FxPlug|PluginManager)\.framework'; then
  echo "Service still links to developer-only FxPlug frameworks." >&2
  exit 3
fi
printf '%s\n' "$LINKS" | grep -q '@rpath/FxPlug.framework/Versions/A/FxPlug'
printf '%s\n' "$LINKS" | grep -q '@rpath/PluginManager.framework/Versions/B/PluginManager'

rm -rf "$STAGE"
mkdir -p "$STAGE/Applications" "$TEMPLATE_DEST"
ditto "$APP" "$STAGE/Applications/NOCTURNE FX.app"
ditto "$TEMPLATE_SOURCE" "$TEMPLATE_DEST"

pkgbuild \
  --root "$STAGE" \
  --install-location / \
  --identifier com.nocturnefx.backgroundremover.installer \
  --version 0.2.0 \
  "$PKG"

pkgutil --payload-files "$PKG" >/dev/null
shasum -a 256 "$PKG"
echo "Created complete installer: $PKG"
echo "Installs the Intel FxPlug service and published Motion Effect template."
