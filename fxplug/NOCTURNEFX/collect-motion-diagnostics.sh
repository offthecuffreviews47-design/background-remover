#!/bin/bash
# Collect non-invasive diagnostics for NOCTURNE FX / Motion FxPlug discovery.
set -u
OUT="$HOME/Desktop/NOCTURNE-FX-Diagnostics-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
exec > >(tee "$OUT/collection.log") 2>&1
echo "NOCTURNE FX diagnostics"
date
sw_vers
uname -a
echo
echo "=== PlugInKit FxPlug registrations ==="
/usr/bin/pluginkit -m -A -D -v -p FxPlug 2>&1 || true
echo
echo "=== NOCTURNE process / launch services ==="
/bin/launchctl list 2>&1 | grep -iE 'nocturne|fxplug|motion' || true
echo
echo "=== Installed app and service bundle ==="
APP="/Applications/NOCTURNE FX.app"
if [ -d "$APP" ]; then
  find "$APP/Contents" -maxdepth 5 \( -name '*.pluginkit' -o -name '*.xpc' -o -name 'Info.plist' -o -name 'NOCTURNEFXService' \) -print
  for P in "$APP" "$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit" "$APP/Contents/PlugIns/NOCTURNEFXService.pluginkit/Contents/MacOS/NOCTURNEFXService"; do
    if [ -e "$P" ]; then
      echo "--- $P"
      /usr/bin/file "$P" 2>&1 || true
      /usr/bin/codesign -dv --verbose=4 "$P" 2>&1 || true
      /usr/bin/codesign --verify --deep --strict --verbose=2 "$P" 2>&1 || true
    fi
  done
else
  echo "Expected app not found at $APP"
fi
echo
echo "=== Recent Motion / FxPlug unified logs (last 45 minutes) ==="
/usr/bin/log show --last 45m --style compact --info --debug --predicate '(process == "Motion" OR process CONTAINS[c] "NOCTURNE" OR eventMessage CONTAINS[c] "FxPlug" OR eventMessage CONTAINS[c] "pluginkit" OR eventMessage CONTAINS[c] "NOCTURNEFX")' 2>&1 | tail -n 12000 > "$OUT/unified-log.txt"
echo "Saved unified-log.txt"
echo
echo "=== Installer log, if present ==="
if [ -f /var/log/nocturne-fx-install.log ]; then
  cp /var/log/nocturne-fx-install.log "$OUT/"
  cat /var/log/nocturne-fx-install.log
else
  echo "No /var/log/nocturne-fx-install.log found."
fi
echo
echo "=== Crash reports, if any ==="
find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 1 -type f \( -iname '*NOCTURNE*' -o -iname '*Motion*' \) -mtime -7 -print 2>/dev/null | while IFS= read -r F; do cp "$F" "$OUT/" 2>/dev/null || true; done
echo
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$OUT" "$OUT.zip"
echo "Finished. Diagnostic archive: $OUT.zip"
open -R "$OUT.zip"
