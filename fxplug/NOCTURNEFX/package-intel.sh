#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${FXPLUG_APP_PATH:-$ROOT/build/fxplug-intel/NOCTURNE FX.app}"
OUT_DIR="${1:-$ROOT/build/fxplug-intel}"
PKG="$OUT_DIR/NOCTURNE-FX-Intel.pkg"
SERVICE="$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit"
SERVICE_BIN="$SERVICE/Contents/MacOS/NOCTURNEFXService"
STAGE="$OUT_DIR/pkg-root"
SCRIPTS="$OUT_DIR/pkg-scripts"
PLUGIN_UUID="7D2D7B0C-9C2B-4D9D-9A1C-3A55F8CDBA02"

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

LINKS="$(otool -L "$SERVICE_BIN")"
printf '%s\n' "$LINKS"
if printf '%s\n' "$LINKS" | grep -E '/Library/Developer/Frameworks/(FxPlug|PluginManager)\.framework'; then
  echo "Service still links to developer-only FxPlug frameworks." >&2
  exit 3
fi
printf '%s\n' "$LINKS" | grep -q '@rpath/FxPlug.framework/Versions/A/FxPlug'
printf '%s\n' "$LINKS" | grep -q '@rpath/PluginManager.framework/Versions/B/PluginManager'

# Register the FxPlug service explicitly after installation. This is the
# discovery step that must succeed before authoring a Motion/FCP template.
rm -rf "$STAGE" "$SCRIPTS"
mkdir -p "$STAGE/Applications" "$SCRIPTS"
ditto "$APP" "$STAGE/Applications/NOCTURNE FX.app"

cat > "$SCRIPTS/postinstall" <<'POSTINSTALL'
#!/bin/bash
set -euo pipefail

PLUGIN="/Applications/NOCTURNE FX.app/Contents/PlugIns/NOCTURNEFXService.pluginkit"
PLUGIN_UUID="7D2D7B0C-9C2B-4D9D-9A1C-3A55F8CDBA02"
CONSOLE_USER="$(/usr/bin/stat -f '%Su' /dev/console)"

if [[ ! -d "$PLUGIN" ]]; then
  echo "NOCTURNE FxPlug service was not installed at: $PLUGIN" >&2
  exit 10
fi
if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" || "$CONSOLE_USER" == "loginwindow" ]]; then
  echo "No logged-in desktop user is available to register NOCTURNE FX." >&2
  exit 12
fi

/usr/bin/sudo -u "$CONSOLE_USER" /usr/bin/pluginkit -a "$PLUGIN"
/usr/bin/sudo -u "$CONSOLE_USER" /usr/bin/pluginkit -m -v -p FxPlug | /usr/bin/grep -F "$PLUGIN_UUID" >/dev/null || {
  echo "NOCTURNE FxPlug service did not register for $CONSOLE_USER." >&2
  /usr/bin/sudo -u "$CONSOLE_USER" /usr/bin/pluginkit -m -v -p FxPlug >&2
  exit 11
}

echo "NOCTURNE FX registered for $CONSOLE_USER: $PLUGIN_UUID"
exit 0
POSTINSTALL
chmod 755 "$SCRIPTS/postinstall"

pkgbuild \
  --root "$STAGE" \
  --scripts "$SCRIPTS" \
  --install-location / \
  --identifier com.nocturnefx.backgroundremover.installer \
  --version 0.3.0 \
  "$PKG"

pkgutil --payload-files "$PKG" >/dev/null
pkgutil --scripts "$PKG" | grep -q postinstall
shasum -a 256 "$PKG"
echo "Created Intel FxPlug installer: $PKG"
echo "The installer explicitly registers the FxPlug service and verifies its PlugInKit UUID."
echo "Motion filter discovery must be verified before creating the Final Cut Pro effect template."
