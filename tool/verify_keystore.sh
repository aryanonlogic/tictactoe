#!/usr/bin/env bash
# Usage: STOREPASS=... bash tool/verify_keystore.sh <keystore> <alias>
# Fails unless the keystore's certificate SHA-256 equals EXPECTED_SHA256 (default: the identity of the installed app).
# The password is read from the environment and never printed.
set -u
EXPECTED="${EXPECTED_SHA256:-fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82}"
KS="${1:-}"; ALIAS="${2:-}"
[ -f "$KS" ] || { echo "::error::keystore file not found (is the keystore secret set and valid base64?)"; exit 1; }
[ -n "${STOREPASS:-}" ] || { echo "::error::keystore password is empty"; exit 1; }
OUT=$(keytool -list -v -keystore "$KS" -alias "$ALIAS" -storepass:env STOREPASS 2>&1) || {
  echo "::error::keytool could not open the keystore with that alias/password (wrong ANDROID_KEYSTORE_PASSWORD or ANDROID_KEY_ALIAS?)"
  exit 1
}
GOT=$(printf '%s\n' "$OUT" | grep -m1 'SHA256:' | sed 's/.*SHA256:[[:space:]]*//' | tr -d ': ' | tr 'A-Z' 'a-z')
if [ "$GOT" != "$EXPECTED" ]; then
  echo "::error::keystore certificate SHA-256 is ${GOT:-unknown}, expected $EXPECTED. It would NOT update the installed app."
  exit 1
fi
echo "keystore identity OK ($EXPECTED)"
