#!/bin/bash
# Removes the MacYMO print queue and driver. Runs as root.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C

[ "$(id -u)" = 0 ] || { echo "The uninstaller needs administrator rights." >&2; exit 1; }
if lpstat -p MacYMO_LW450 >/dev/null 2>&1; then lpadmin -x MacYMO_LW450; fi
rm -f /Library/Printers/MacYMO/macymo-filter /Library/Printers/MacYMO/PPDs/LW450TT.ppd
rm -rf "/Applications/MacYMO Labels.app" "/Applications/MacYMO Server.app"
rmdir /Library/Printers/MacYMO/PPDs /Library/Printers/MacYMO 2>/dev/null || true
echo "MacYMO is removed."
