#!/bin/bash
# Shows and changes which label is on each roll of the installed printer.
#   labels.sh list                    every label the driver knows
#   labels.sh show left|right         the label set for a roll, or nothing
#   labels.sh set left|right NUMBER   NUMBER is a DYMO number such as 30256, or "none"
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C

QUEUE=MacYMO_LW450
PPD="$(cd "$(dirname "$0")" && pwd)/LW450TT.ppd"

fail() { echo "$1" >&2; exit 1; }

# "NAME/TEXT" for each label, such as "w79h252/30252, 30320, 99010 Address, ...".
labels() { sed -n 's|^\*LeftLabel \(w[^:]*\):.*|\1|p' "$PPD"; }

# The driver's name for the label set on LeftLabel or RightLabel.
current() { lpoptions -p "$QUEUE" -l 2>/dev/null | sed -n "s|^$1/.*\*\([^ ]*\).*|\1|p"; }

case "${2:-}" in left) roll=LeftLabel ;; right) roll=RightLabel ;; *) roll= ;; esac
case "${1:-}:$roll" in
list:) labels | sed 's|^[^/]*/||' ;;
show:?*)
    name="$(current "$roll")"
    labels | sed -n "s|^$name/||p"
    ;;
set:?*)
    number="${3:-}"
    if [ "$number" = none ]; then name=None
    else
        [[ "$number" =~ ^[0-9]{5}$ ]] || fail "That is not a DYMO label number."
        name="$(labels | sed -n "s|^\([^/]*\)/\([0-9]*, \)*$number[ ,].*|\1|p")"
        [ -n "$name" ] || fail "The driver doesn't know label $number."
    fi
    lpstat -p "$QUEUE" >/dev/null 2>&1 || fail "MacYMO isn't installed. Open Install MacYMO first."
    [ -n "$(current "$roll")" ] || fail "This printer uses an older MacYMO driver. Open Install MacYMO to update it."
    out="$(lpadmin -p "$QUEUE" -o "$roll=$name" 2>&1 </dev/null)" || fail "macOS could not save the label: $out"
    [ "$(current "$roll")" = "$name" ] || fail "macOS did not save the label."
    # New documents start at the size of a label that is loaded, left roll first.
    for r in LeftLabel RightLabel; do
        size="$(current "$r")"
        [ "$size" = None ] || { lpadmin -p "$QUEUE" -o PageSize="$size" </dev/null; break; }
    done
    ;;
*) fail "Usage: labels.sh list | show left|right | set left|right NUMBER|none" ;;
esac
