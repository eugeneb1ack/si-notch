#!/bin/bash
# Draw the production WidgetKit view in an isolated renderer, not the user's app.
set -euo pipefail
cd "$(dirname "$0")/.."
output="$(mkdir -p "$1" && cd "$1" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/si-notch-live-render.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/Renderer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
ditto NativeActivity/Resources "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.local.si-notch.widget-qa</string>
<key>CFBundleExecutable</key><string>render</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string><string>zh-Hans</string></array>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -module-cache-path "$work/modules" -target "$(uname -m)-apple-macos14" \
    Sources/SINotch/NotchPalette.swift Sources/SINotch/LiveSessionSummary.swift \
    NativeActivity/SessionStatusView.swift NativeActivity/QA/RenderSessionStatus.swift \
    -o "$app/Contents/MacOS/render"
if [[ -n "${SI_NOTCH_QA_COMPANION_ASSETS:-}" ]]; then
    ditto "$SI_NOTCH_QA_COMPANION_ASSETS" "$app/Contents/Resources"
fi
for locale in en ru zh-Hans; do
    mkdir -p "$output/$locale"
    "$app/Contents/MacOS/render" "$output/$locale" -AppleLanguages "($locale)"
done
