#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT="$ROOT/build/fxplug-intel"
PKG="$OUT/NOCTURNE-BG-REMOVER-Intel.pkg"
PLUGIN_BUNDLE_ID="com.nocturnefx.backgroundremover.xpc"

# Earlier installer/build attempts may leave root-owned files in this generated
# directory. Remove only this dedicated build output before rebuilding.
if [[ -d "$OUT" ]]; then
  echo "Cleaning previous Intel build output (administrator permission may be requested)..."
  sudo /bin/rm -rf "$OUT"
fi
mkdir -p "$OUT"

echo "===== 1/4 BUILD INTEL FXPLUG ====="
bash "$SCRIPT_DIR/build-intel.sh"

echo "===== 2/4 PACKAGE FXPLUG ====="
bash "$SCRIPT_DIR/package-intel.sh"

echo "===== 3/4 INSTALL AND REGISTER ====="
if [[ ! -s "$PKG" ]]; then
  echo "Installer package was not created: $PKG" >&2
  exit 20
fi
sudo /usr/sbin/installer -pkg "$PKG" -target /

echo "===== 4/4 VERIFY USER REGISTRATION ====="
if ! /usr/bin/pluginkit -m -v -p FxPlug | /usr/bin/grep -F "$PLUGIN_BUNDLE_ID"; then
  echo "NOCTURNE BG REMOVER is not present in this user's FxPlug registration list." >&2
  echo "===== POSTINSTALL DIAGNOSTICS =====" >&2
  if [[ -f /var/log/nocturne-fx-install.log ]]; then
    sudo /bin/cat /var/log/nocturne-fx-install.log >&2
  else
    echo "No postinstall log was created." >&2
  fi
  echo "===== END DIAGNOSTICS =====" >&2
  exit 21
fi

echo
echo "SUCCESS: NOCTURNE BG REMOVER is registered with macOS PlugInKit."
echo "Open Motion 5.8 and look in the Filters library for:"
echo "  NOCTURNE BG REMOVER"
echo
echo "Do not create a Final Cut Pro template yet. First confirm that the filter appears in Motion."
