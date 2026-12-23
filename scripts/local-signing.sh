#!/bin/bash
# Makes sure this Mac has a signing identity just for Notchcraft, and prints the keychain it lives in.
#
# macOS remembers permissions (Full Disk Access, Accessibility, Calendar…) by the app's signature.
# An ad hoc signature changes with every build, so every build looked like a new app and lost them.
# Signing every build with this one certificate keeps them: same signature, same app.
#
# The certificate is self-signed and stays on this Mac, in its own keychain with a fixed password,
# so building never asks for anything. It can only sign; it isn't trusted for anything else.
set -euo pipefail

NAME="Notchcraft Local Signing"
KEYCHAIN="$HOME/Library/Keychains/notchcraft-signing.keychain-db"
PASSWORD="notchcraft-local"

if [ ! -f "$KEYCHAIN" ]; then
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1
  /usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/identity.p12" -passout pass:"$PASSWORD" >/dev/null 2>&1
  security create-keychain -p "$PASSWORD" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
  security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null
  echo "Created the $NAME certificate (once)." >&2
fi

security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
# codesign finds identities in the user's keychain list, so keep this keychain in it.
if ! security list-keychains -d user | grep -q "notchcraft-signing"; then
  existing=$(security list-keychains -d user | sed 's/^ *"//; s/"$//')
  # shellcheck disable=SC2086
  security list-keychains -d user -s $existing "$KEYCHAIN"
fi
echo "$KEYCHAIN"
