#!/bin/sh
# Stash's signing identity: a certificate made on this Mac, not one from Apple. macOS ties the
# Accessibility permission to the certificate, so it carries over from one version to the next.
# Signed without one, each build counts as a different app and the permission is lost on every update.
#
#   Scripts/signing-identity.sh create   makes it, once. Every release has to use the same one.
#   Scripts/signing-identity.sh          unlocks it and prints its name, or fails if it isn't here.
#
# The key is in its own keychain, whose password is in the login keychain as "Stash signing keychain".
set -e
NAME="Stash Signing"
ITEM="Stash signing keychain"
KEYCHAIN="$HOME/Library/Keychains/stash-signing.keychain-db"

if [ "$1" = create ]; then
    [ ! -e "$KEYCHAIN" ] || { echo "It already exists. A new one would lose everyone's permission once more." >&2; exit 1; }
    umask 077
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
    PASS=$(/usr/bin/openssl rand -hex 24)
    cat > "$WORK/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = signing
prompt = no
[name]
CN = $NAME
[signing]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 9125 -nodes -config "$WORK/cert.conf" \
        -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
    PASS="$PASS" /usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/id.p12" -passout env:PASS
    security create-keychain -p "$PASS" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN"
    security import "$WORK/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KEYCHAIN" >/dev/null
    security add-generic-password -U -a stash -s "$ITEM" -w "$PASS"
fi

[ -e "$KEYCHAIN" ] || exit 1
security unlock-keychain -p "$(security find-generic-password -s "$ITEM" -w)" "$KEYCHAIN"
security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/ { print $3 }'
