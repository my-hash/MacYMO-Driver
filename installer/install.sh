#!/bin/bash
# Installs the MacYMO driver and sets up its print queue. Runs as root.
#   install.sh usb              printer on a USB cable
#   install.sh server ADDRESS   printer on a DYMO LabelWriter Print Server
#   install.sh web              only the MacYMO server, for printing from websites
# Labels already set for the rolls are kept.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C

QUEUE=MacYMO_LW450
DEST=/Library/Printers/MacYMO
LABELS="/Applications/MacYMO Labels.app"
SERVER="/Applications/MacYMO Server.app"
HERE="$(cd "$(dirname "$0")" && pwd)"

fail() { echo "$1" >&2; exit 1; }

if [ "${1:-}" = web ]; then
    [ "$(id -u)" = 0 ] || fail "The installer needs administrator rights."
    rm -rf "$SERVER"
    ditto "$HERE/MacYMO Server.app" "$SERVER"
    chown -R root:wheel "$SERVER"
    # What this app was called before it was part of MacYMO.
    rm -rf "/Applications/MacYMO Settings.app" "/Library/Application Support/MacYMO-WebService"
    exit 0
fi

case "${1:-}" in
usb)
    uri="$(lpinfo --include-schemes usb -v | sed -n 's|^direct \(usb://DYMO/LabelWriter%20450%20Twin.*\)$|\1|p' | head -n 1)"
    [ -n "$uri" ] || fail "No LabelWriter 450 Twin Turbo was found on USB. Check the cable and that the printer is on, then try again."
    ;;
server)
    host="${2:-}"
    [[ "$host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || fail "That is not a valid address."
    nc -z -G 5 "$host" 9100 >/dev/null 2>&1 || fail "Nothing answered at $host on port 9100. Check the address and that the print server is on, then try again."
    uri="socket://$host:9100"
    ;;
*) fail "Usage: install.sh usb | server ADDRESS | web" ;;
esac
[ "$(id -u)" = 0 ] || fail "The installer needs administrator rights."
install -d -o root -g wheel -m 755 "$DEST" "$DEST/PPDs"
install -o root -g wheel -m 755 "$HERE/macymo-filter" "$DEST/macymo-filter"
install -o root -g wheel -m 644 "$HERE/LW450TT.ppd" "$DEST/PPDs/LW450TT.ppd"
rm -rf "$LABELS"
ditto "$HERE/MacYMO Labels.app" "$LABELS"
chown -R root:wheel "$LABELS"
# macOS forgets these when the driver is replaced, so set them again.
keep=()
for option in LeftLabel RightLabel PageSize; do
    value="$(lpoptions -p "$QUEUE" -l 2>/dev/null | sed -n "s|^$option/.*\*\(w[0-9]*h[0-9]*\).*|\1|p")" || true
    [ -z "$value" ] || keep+=(-o "$option=$value")
done
# fit-to-page: without it macOS crops a sideways page to the width of the label.
# macOS warns that printer drivers are deprecated; show it only if this fails.
out="$(lpadmin -p "$QUEUE" -D MacYMO -v "$uri" -P "$DEST/PPDs/LW450TT.ppd" -o printer-is-shared=false \
    -o fit-to-page-default=true ${keep[@]+"${keep[@]}"} -E 2>&1)" ||
    fail "macOS could not add the printer: $out"
echo "MacYMO is installed."
