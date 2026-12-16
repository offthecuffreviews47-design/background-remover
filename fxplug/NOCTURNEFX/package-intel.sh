#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${FXPLUG_APP_PATH:-$ROOT/build/fxplug-intel/NOCTURNE BG REMOVER.app}"
OUT_DIR="${1:-$ROOT/build/fxplug-intel}"
PKG="$OUT_DIR/NOCTURNE-BG-REMOVER-Intel.pkg"
SERVICE="$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit"
SERVICE_BIN="$SERVICE/Contents/MacOS/NOCTURNEFXService"
STAGE="$OUT_DIR/pkg-root"
SCRIPTS="$OUT_DIR/pkg-scripts"
COMPONENTS="$OUT_DIR/pkg-components.plist"

if [[ ! -d "$APP" || ! -x "$SERVICE_BIN" ]]; then
  echo "Built NOCTURNE BG REMOVER app/service not found: $APP" >&2
  echo "Run bash fxplug/NOCTURNEFX/build-intel.sh first." >&2
  exit 2
fi

mkdir -p "$OUT_DIR"
plutil -lint "$APP/Contents/Info.plist" "$SERVICE/Contents/Info.plist"
# Validate the exact static-registration schema Motion reads from the XPC plist.
python3 - "$SERVICE/Contents/Info.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as stream:
    info = plistlib.load(stream)

groups = info["ProPlugPlugInGroupList"]
plugins = info["ProPlugPlugInList"]
if len(groups) != 1 or len(plugins) != 1:
    raise SystemExit("Expected exactly one static FxPlug group and filter entry.")

group_uuid = groups[0]["uuid"]
plugin = plugins[0]
required = {"className", "displayName", "infoString", "groupUUID", "plugInUUID", "protocolNames", "version"}
missing = required.difference(plugin)
if missing:
    raise SystemExit("FxPlug registration entry is missing: " + ", ".join(sorted(missing)))
if plugin["groupUUID"] != group_uuid:
    raise SystemExit("FxPlug filter groupUUID does not match its ProPlugPlugInGroupList uuid.")
if plugin["plugInUUID"] == group_uuid:
    raise SystemExit("FxPlug filter UUID must be distinct from its group UUID.")
if plugin["className"] != "NOCTURNEFXPlugIn" or plugin["protocolNames"] != ["FxFilter"]:
    raise SystemExit("FxPlug filter class/protocol metadata does not match the implementation.")
if "uuid" in plugin or "group" in plugin:
    raise SystemExit("Deprecated/incorrect UUID keys found in ProPlugPlugInList.")
print("FxPlug static registration metadata validated.")
PY
# Keep the filter UUID visible to the CI packaging metadata audit.
grep -q '7D2D7B0C-9C2B-4D9D-9A1C-3A55F8CDBA02' "$SERVICE/Contents/Info.plist"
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

rm -rf "$STAGE" "$SCRIPTS" "$COMPONENTS"
mkdir -p "$STAGE/Applications" "$SCRIPTS"
ditto "$APP" "$STAGE/Applications/NOCTURNE BG REMOVER.app"

cat > "$SCRIPTS/postinstall" <<'POSTINSTALL'
#!/bin/bash
set -euo pipefail

PLUGIN_BUNDLE_ID="com.nocturnefx.backgroundremover.xpc"
CONSOLE_USER="$(/usr/bin/stat -f '%Su' /dev/console)"
PLUGIN_CANDIDATES=(
  "/Applications/NOCTURNE BG REMOVER.app/Contents/PlugIns/NOCTURNEFXService.pluginkit"
  "/Applications/NOCTURNE BG REMOVER.localized/NOCTURNE BG REMOVER.app/Contents/PlugIns/NOCTURNEFXService.pluginkit"
)
PLUGIN=""

LOG="/var/log/nocturne-fx-install.log"
exec >>"$LOG" 2>&1
echo "===== NOCTURNE BG REMOVER postinstall $(/bin/date) ====="
echo "Console user: $CONSOLE_USER"
for candidate in "${PLUGIN_CANDIDATES[@]}"; do
  if [[ -d "$candidate" ]]; then
    PLUGIN="$candidate"
    break
  fi
done
echo "Plugin path: ${PLUGIN:-not found}"

if [[ -z "$PLUGIN" ]]; then
  echo "ERROR: NOCTURNE BG REMOVER FxPlug service was not found in any expected application path."
  printf 'Checked: %s\\n' "${PLUGIN_CANDIDATES[@]}"
  exit 0
fi
if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" || "$CONSOLE_USER" == "loginwindow" ]]; then
  echo "ERROR: No logged-in desktop user is available to register NOCTURNE BG REMOVER."
  exit 0
fi

# Apple requires the FxPlug wrapper application to be launched once so
# Launch Services can register the embedded plug-in with PlugInKit. Calling
# pluginkit -a on the nested service alone is not a substitute for this step.
APP_PATH="${PLUGIN%/Contents/PlugIns/*}"
CONSOLE_UID="$(/usr/bin/id -u "$CONSOLE_USER")"
echo "Launching wrapper application once for FxPlug registration: $APP_PATH"
if [[ ! -d "$APP_PATH" || ! -x "$APP_PATH/Contents/MacOS/NOCTURNEFXHost" ]]; then
  echo "ERROR: Wrapper application or executable is missing: $APP_PATH"
else
  if /bin/launchctl asuser "$CONSOLE_UID" /usr/bin/sudo -n -u "$CONSOLE_USER" /usr/bin/open -a "$APP_PATH"; then
    echo "Wrapper application launch requested in the logged-in user's GUI session."
    # Give Launch Services time to process the application launch and register
    # the embedded FxPlug service before checking PlugInKit.
    /bin/sleep 3
  else
    echo "ERROR: Could not launch the wrapper application in the logged-in user's GUI session."
  fi
fi

echo "Registering plugin bundle as an additional diagnostic/fallback step..."
if /usr/bin/sudo -n -u "$CONSOLE_USER" /usr/bin/pluginkit -a "$PLUGIN"; then
  echo "pluginkit -a completed."
else
  echo "ERROR: pluginkit registration command failed with status $?."
fi

echo "Current FxPlug registrations for $CONSOLE_USER:"
/usr/bin/sudo -n -u "$CONSOLE_USER" /usr/bin/pluginkit -m -v -p FxPlug || echo "ERROR: Could not list user FxPlug registrations."
if /usr/bin/sudo -n -u "$CONSOLE_USER" /usr/bin/pluginkit -m -v -p FxPlug 2>/dev/null | /usr/bin/grep -F "$PLUGIN_BUNDLE_ID" >/dev/null; then
  echo "SUCCESS: NOCTURNE BG REMOVER registered for $CONSOLE_USER: $PLUGIN_BUNDLE_ID"
else
  echo "ERROR: NOCTURNE BG REMOVER FxPlug service is not registered for $CONSOLE_USER."
fi
# Do not roll back the app installation if PlugInKit registration needs diagnosis.
exit 0
POSTINSTALL
chmod 755 "$SCRIPTS/postinstall"

# pkgbuild detects .app, .pluginkit and framework bundles as relocatable
# components by default. Installer can then silently relocate/skip a nested
# bundle, leaving the receipt populated while the expected /Applications path
# is empty. Analyze the payload and explicitly disable bundle relocation.
pkgbuild --analyze --root "$STAGE" "$COMPONENTS"
i=0
while /usr/libexec/PlistBuddy -c "Print :$i:RootRelativeBundlePath" "$COMPONENTS" >/dev/null 2>&1; do
  bundle_path="$(/usr/libexec/PlistBuddy -c "Print :$i:RootRelativeBundlePath" "$COMPONENTS")"
  echo "Disabling Installer relocation for bundle: $bundle_path"
  /usr/libexec/PlistBuddy -c "Set :$i:BundleIsRelocatable false" "$COMPONENTS"
  i=$((i + 1))
done
if [[ "$i" -lt 1 ]]; then
  echo "pkgbuild did not identify any bundle components; refusing ambiguous package." >&2
  exit 4
fi

pkgbuild \
  --root "$STAGE" \
  --component-plist "$COMPONENTS" \
  --scripts "$SCRIPTS" \
  --install-location / \
  --identifier com.nocturnefx.backgroundremover.installer \
  --version 0.4.0 \
  "$PKG"

pkgutil --payload-files "$PKG" >/dev/null
EXPANDED="$OUT_DIR/pkg-expanded-check"
rm -rf "$EXPANDED"
pkgutil --expand "$PKG" "$EXPANDED"
test -s "$EXPANDED/Scripts/postinstall"
rm -rf "$EXPANDED"
shasum -a 256 "$PKG"
echo "Created Intel FxPlug installer: $PKG"
echo "The installer registers the FxPlug service for the logged-in macOS user."
