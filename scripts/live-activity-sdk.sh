#!/bin/bash
# Detect the SDK, not the runtime. Native beta packaging must never silently
# produce an ordinary menu bar icon when the actual ActivityKit APIs are missing.
set -euo pipefail
case "${SI_NATIVE_ACTIVITY:-off}" in
  off) exit 0 ;;
  required|auto) ;;
  *) echo 'SI_NATIVE_ACTIVITY must be auto, required or off' >&2; exit 2 ;;
esac
if [[ "$(python3 -c 'import json; print(json.load(open("release.json")).get("nativeActivity", True))')" == False ]]; then
  if [[ "$SI_NATIVE_ACTIVITY" == required ]]; then
    echo 'Live Activity is disabled for this release.' >&2; exit 1
  fi
  exit 0
fi
sdk="$(xcrun --sdk macosx --show-sdk-version)"
major=${sdk%%.*}
minor=${sdk#*.}; minor=${minor%%.*}
if ((major < 27 || (major == 27 && minor < 3))); then
  if [[ "${SI_NATIVE_ACTIVITY:-auto}" == required ]]; then
    echo "Native Live Activities require the macOS 27.3 SDK or newer; selected SDK: $sdk" >&2; exit 1
  fi
  exit 0
fi
printf 'enabled\n'
