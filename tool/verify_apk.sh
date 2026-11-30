#!/usr/bin/env bash
# Usage: bash tool/verify_apk.sh <apk> [<apk> ...]
# Each release APK must be signed with the original certificate, never the debug key, and must not request INTERNET.
set -u
EXPECTED="${EXPECTED_SHA256:-fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82}"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}"
APKSIGNER=$(ls -d "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)
AAPT2=$(ls -d "$SDK"/build-tools/*/aapt2 2>/dev/null | sort -V | tail -1)
[ -n "$APKSIGNER" ] && [ -n "$AAPT2" ] || { echo "::error::Android build-tools (apksigner/aapt2) not found under $SDK"; exit 1; }
[ "$#" -gt 0 ] || { echo "::error::no APK given: the build produced no release APK"; exit 1; }
for f in "$@"; do
  [ -f "$f" ] || { echo "::error::$f does not exist"; exit 1; }
  echo "== $f"
  CERTS=$("$APKSIGNER" verify --print-certs "$f" 2>&1) || { echo "::error::$f has an invalid signature: $CERTS"; exit 1; }
  printf '%s\n' "$CERTS" | grep -E 'certificate (DN|SHA-256)' | head -2
  if ! printf '%s\n' "$CERTS" | grep -qi "$EXPECTED"; then
    echo "::error::$f is not signed with the original release identity ($EXPECTED); it would not update the installed app"
    exit 1
  fi
  if printf '%s\n' "$CERTS" | grep -qi "Android Debug"; then
    echo "::error::$f is signed with the debug key"
    exit 1
  fi
  if "$AAPT2" dump permissions "$f" | grep -q "android.permission.INTERNET"; then
    echo "::error::$f requests the INTERNET permission"
    exit 1
  fi
done
echo "all APKs verified: original certificate, not debug, no INTERNET"
