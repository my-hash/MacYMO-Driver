#!/bin/bash
# Installs the MacYMO driver and sets up its print queue. Runs as root.
#   install.sh usb [LEFT RIGHT]              printer on a USB cable
#   install.sh server ADDRESS [LEFT RIGHT]   printer on a DYMO LabelWriter Print Server
#   install.sh labels                        lists the labels
#   install.sh loaded left|right             shows the label set for a roll
# LEFT and RIGHT are the DYMO numbers of the labels on each roll, such as 30256,
# or "none" if you don't want to say.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C

QUEUE=MacYMO_LW450
DEST=/Library/Printers/MacYMO
HERE="$(cd "$(dirname "$0")" && pwd)"

fail() { echo "$1" >&2; exit 1; }

# Prints "NAME/TEXT" for each label the driver knows.
labels() { sed -n 's|^\*LeftLabel \(w[^:]*\):.*|\1|p' "$HERE/LW450TT.ppd"; }

# Turns a DYMO number into the driver's name for that size.
label_name() {
    [ "$1" != none ] || { echo None; return; }
    [[ "$1" =~ ^[0-9]{5}$ ]] || return 1
    labels | sed -n "s|^\([^/]*\)/\([0-9]*, \)*$1[ ,].*|\1|p" | grep .
}

case "${1:-}" in
labels) labels | sed 's|^[^/]*/||'; exit ;;
loaded)
    case "${2:-}" in left) roll=LeftLabel ;; right) roll=RightLabel ;; *) fail "Say left or right." ;; esac
    name="$(lpoptions -p "$QUEUE" -l 2>/dev/null | sed -n "s|^$roll/.*\*\([^ ]*\).*|\1|p")"
    labels | sed -n "s|^$name/||p"
    exit ;;
usb)
    shift
    uri="$(lpinfo --include-schemes usb -v | sed -n 's|^direct \(usb://DYMO/LabelWriter%20450%20Twin.*\)$|\1|p' | head -n 1)"
    [ -n "$uri" ] || fail "No LabelWriter 450 Twin Turbo was found on USB. Check the cable and that the printer is on, then try again."
    ;;
server)
    host="${2:-}"
    [[ "$host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || fail "That is not a valid address."
    nc -z -G 5 "$host" 9100 >/dev/null 2>&1 || fail "Nothing answered at $host on port 9100. Check the address and that the print server is on, then try again."
    uri="socket://$host:9100"
    shift 2
    ;;
*) fail "Usage: install.sh usb [LEFT RIGHT] | server ADDRESS [LEFT RIGHT] | labels | loaded left|right" ;;
esac
left="$(label_name "${1:-none}")" || fail "The driver doesn't know label $1."
right="$(label_name "${2:-none}")" || fail "The driver doesn't know label $2."
# New documents start at the size of a label that is loaded.
size="$left"
[ "$size" != None ] || size="$right"
[ "$size" != None ] || size=w167h288

[ "$(id -u)" = 0 ] || fail "The installer needs administrator rights."
install -d -o root -g wheel -m 755 "$DEST" "$DEST/PPDs"
install -o root -g wheel -m 755 "$HERE/macymo-filter" "$DEST/macymo-filter"
install -o root -g wheel -m 644 "$HERE/LW450TT.ppd" "$DEST/PPDs/LW450TT.ppd"
# fit-to-page: without it macOS crops a sideways page to the width of the label.
# macOS warns that printer drivers are deprecated; show it only if this fails.
out="$(lpadmin -p "$QUEUE" -D MacYMO -v "$uri" -P "$DEST/PPDs/LW450TT.ppd" -o printer-is-shared=false \
    -o fit-to-page-default=true -o LeftLabel="$left" -o RightLabel="$right" -o PageSize="$size" -E 2>&1)" ||
    fail "macOS could not add the printer: $out"
echo "MacYMO is installed."
