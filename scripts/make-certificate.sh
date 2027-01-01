#!/bin/bash
# Makes the certificate that signs Clipo and puts it in your keychain. You need it once. It is free, it has
# no name, e-mail address or account in it, and nothing goes to the internet.
#
# Why: macOS ties every permission to the signature of an app. Are two versions signed with the same certificate?
# Then macOS knows that they are the same app, and the permissions stay. docs/LOCAL-SIGNING.md says more.
#
# Usage:  ./scripts/make-certificate.sh
set -euo pipefail

CERTIFICATE="Clipo Signing"
if security find-certificate -c "$CERTIFICATE" >/dev/null 2>&1; then
    echo "STOPPED: $CERTIFICATE is in your keychain already, and you only need one. With another one, macOS" >&2
    echo "asks for every permission again." >&2
    exit 1
fi

# The key is in this folder while it is made. Only you can look in there, and it goes at the end.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/settings" <<SETTINGS
[req]
prompt = no
distinguished_name = who
x509_extensions = what
[who]
CN = $CERTIFICATE
[what]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
SETTINGS
echo "==> Making $CERTIFICATE"
# The openssl that comes with macOS, because the keychain can't read what a newer one makes.
OPENSSL=/usr/bin/openssl
"$OPENSSL" req -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 -config "$WORK/settings" \
    -keyout "$WORK/key" -out "$WORK/certificate" 2>/dev/null
# The keychain only takes the two together in a file with a password, so that gets one that nobody has to know.
PASSWORD="$("$OPENSSL" rand -hex 24)"
PASSWORD="$PASSWORD" "$OPENSSL" pkcs12 -export -name "$CERTIFICATE" -passout env:PASSWORD \
    -inkey "$WORK/key" -in "$WORK/certificate" -out "$WORK/both.p12"
# codesign is the only program that may use the key.
security import "$WORK/both.p12" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null

echo "Done. It is in your keychain, and good for 20 years. Its number is:"
"$OPENSSL" x509 -in "$WORK/certificate" -noout -fingerprint -sha1 | sed 's/.*=/    /; s/://g'
echo "The first time that you build Clipo with it, macOS may ask for the password of this Mac. Type it and"
echo "press Always Allow, so it only asks once."
