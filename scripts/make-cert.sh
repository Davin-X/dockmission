#!/bin/sh
# Run once per Mac: adds a local "Dockmission Dev" code-signing certificate to your login keychain,
# so macOS can keep Dockmission's Accessibility permission across rebuilds. Releases need the original certificate, see README.
# --dry-run makes the certificate and throws it away without touching the keychain.
set -eu
if security find-identity -p codesigning | grep -q '"Dockmission Dev"'; then
  echo '"Dockmission Dev" is already there.'
  exit 0
fi
umask 077
tmp="$(mktemp -d)"
# the private key only stays in the keychain
trap 'rm -rf "$tmp"' EXIT
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config /dev/stdin \
  -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null <<'CONF'
[req]
distinguished_name = name
x509_extensions = signing
prompt = no
[name]
CN = Dockmission Dev
[signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
if [ "${1:-}" = "--dry-run" ]; then
  /usr/bin/openssl x509 -in "$tmp/cert.pem" -noout -subject -text | grep -E 'subject|Code Signing'
  exit 0
fi
keychain="$HOME/Library/Keychains/login.keychain-db"
security import "$tmp/key.pem" -k "$keychain" -T /usr/bin/codesign
security import "$tmp/cert.pem" -k "$keychain"
if security find-identity -p codesigning | grep -q '"Dockmission Dev"'; then
  echo 'Done. Now run scripts/dev.sh'
else
  echo 'Imported, but macOS does not list "Dockmission Dev" as a signing identity.' >&2
  exit 1
fi
