#!/bin/bash
# Sets up or removes the MacYMO server for the person logged in. Not as root.
#   server.sh start    make its certificate if needed, then (re)start it
#   server.sh remove   stop it and remove its certificate and settings
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C

APP="${APP:-/Applications/MacYMO Server.app}"
LABEL="${LABEL:-com.macyomo.webservice}"
DATA="${DATA:-$HOME/Library/Application Support/MacYMO-WebService}"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SERVICE="gui/$(id -u)/$LABEL"  # with a slash: launchctl ignores the name after a space

fail() { echo "$1" >&2; exit 1; }
[ "$(id -u)" != 0 ] || fail "Run this as yourself, not as root."

stop() { if launchctl print "$SERVICE" >/dev/null 2>&1; then launchctl bootout "$SERVICE" || true; fi; }

# Removes this server's certificates, except the one with the given fingerprint.
forget_certificates() {
    local name hash
    for name in "MacYMO Server" "MacYMO WebService"; do
        for hash in $(security find-certificate -a -Z -c "$name" "$KEYCHAIN" 2>/dev/null | sed -n 's/^SHA-1 hash: //p'); do
            [ "$hash" = "${1:-}" ] || security delete-certificate -Z "$hash" -t "$KEYCHAIN" >/dev/null 2>&1 || true
        done
    done
}

fingerprint() { openssl x509 -in "$1" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g'; }

# Good for another 30 days, and trusted by this Mac?
certificate_works() {
    [ -s "$DATA/server.p12" ] && openssl x509 -in "$DATA/server.crt" -noout -checkend 2592000 >/dev/null 2>&1 &&
        security verify-cert -L -c "$DATA/server.crt" -p ssl -s 127.0.0.1 >/dev/null 2>&1
}

# A certificate for this Mac's own address only. It can't vouch for any other
# site, and macOS accepts such certificates for at most 825 days.
make_certificate() {
    local new="$1"
    cat >"$new/openssl.cnf" <<END
[req]
distinguished_name = name
x509_extensions = only
prompt = no
[name]
CN = MacYMO Server
[only]
basicConstraints = critical, CA:FALSE
extendedKeyUsage = serverAuth
subjectAltName = IP:127.0.0.1, DNS:localhost
END
    openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 820 -config "$new/openssl.cnf" \
        -keyout "$new/key" -out "$new/server.crt" 2>/dev/null
    openssl pkcs12 -export -passout pass:macymo -inkey "$new/key" -in "$new/server.crt" -out "$new/server.p12"
}

# Puts a new file in place: an earlier version's file can belong to root, and
# then it can be replaced but not written to.
write_agent() {
    mkdir -p "$(dirname "$PLIST")"
    sed -e "s|@LABEL@|$LABEL|" -e "s|@APP@|$APP|" -e "s|@DATA@|$DATA|" "$APP/Contents/Resources/agent.plist" >"$PLIST.new"
    mv -f "$PLIST.new" "$PLIST"
}

case "${1:-}" in
start)
    umask 077
    mkdir -p "$DATA"
    chmod 700 "$DATA"
    if ! certificate_works; then
        new="$(mktemp -d)"
        trap 'rm -rf "$new"' EXIT
        make_certificate "$new"
        # macOS asks for a password or fingerprint here.
        security add-trusted-cert -r trustRoot -p ssl -k "$KEYCHAIN" "$new/server.crt" >/dev/null 2>&1 ||
            fail "The MacYMO server was not started, because its certificate was not approved. Websites need it to print. Open Install MacYMO again to retry."
        rm -f "$DATA/server.key"
        mv -f "$new/server.crt" "$new/server.p12" "$DATA/"
        forget_certificates "$(fingerprint "$DATA/server.crt")"
    fi
    write_agent
    stop
    # macOS can refuse this for a moment while the old copy is still stopping.
    for try in 1 2 3 4 5; do
        if launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null; then break; fi
        [ "$try" -lt 5 ] || fail "macOS would not start the MacYMO server. Restart the Mac, then try again."
        sleep 1
    done
    port="$(sed -n 's/.*"port" *: *\([0-9]*\).*/\1/p' "$DATA/config.json" 2>/dev/null || true)"
    port="${port:-41951}"
    for try in 1 2 3 4 5 6 7 8 9 10; do
        if curl -sf -m 3 --cacert "$DATA/server.crt" "https://127.0.0.1:$port/DYMO/DLS/Printing/StatusConnected" >/dev/null; then
            echo "The MacYMO server is running."
            exit 0
        fi
        sleep 1
    done
    fail "The MacYMO server doesn't answer. If DYMO Connect is installed on this Mac, quit its web service, then try again: they use the same port ($port)."
    ;;
remove)
    stop
    rm -f "$PLIST"
    forget_certificates
    rm -f "$DATA/server.p12" "$DATA/server.crt" "$DATA/server.key" "$DATA/config.json"
    rmdir "$DATA" 2>/dev/null || true
    ;;
certificate) make_certificate "$2" ;;  # for the tests: makes one in a folder, trusts nothing
agent) write_agent ;;                  # for the tests: writes the start-up file, starts nothing
*) fail "Usage: server.sh start | remove" ;;
esac
