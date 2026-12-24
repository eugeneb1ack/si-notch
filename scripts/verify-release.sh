#!/bin/bash
set -euo pipefail
archive="${1:-build/si-notch.zip}"
python3 - "$archive" <<'PY'
import sys, zipfile
from pathlib import PurePosixPath
with zipfile.ZipFile(sys.argv[1]) as z:
    names = z.namelist()
    assert names, 'Empty archive'
    for name in names:
        p=PurePosixPath(name)
        assert not p.is_absolute() and '..' not in p.parts, f'Unsafe path: {name}'
        assert p.parts[0]=='si-notch.app', f'Unexpected root: {name}'
        assert not any(part.endswith('.app') for part in p.parts[1:]), f'Unexpected nested app: {name}'
        assert '.codex' not in p.parts and '.git' not in p.parts, f'Unexpected contents: {name}'
    print(f'Archive inventory: {len(names)} entries, one app bundle')
PY
scratch="$(mktemp -d "${TMPDIR:-/tmp}/si-notch-release-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
ditto -x -k "$archive" "$scratch"
app="$scratch/si-notch.app"
codesign --verify --deep --strict "$app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist"
file "$app/Contents/MacOS/si-notch" "$app/Contents/Helpers/si-notchctl"
python3 - "$app/Contents/Resources" <<'PY'
import subprocess, sys
from pathlib import Path
catalogs = list(Path(sys.argv[1]).rglob('Localizable.strings'))
for locale in ('en', 'ru', 'zh-Hans'):
    matches = [p for p in catalogs if p.parent.name.casefold() == locale.casefold() + '.lproj']
    assert len(matches) == 1, f'Missing or ambiguous locale: {locale}'
    subprocess.run(['plutil', '-lint', str(matches[0])], check=True)
PY
python3 - "$app" <<'PYWIDGET'
import os, plistlib, sys
from pathlib import Path
app = Path(sys.argv[1])
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
widget = app / "Contents/PlugIns/SessionWidget.appex"
native = info.get("NSSupportsLiveActivities") is True
assert widget.exists() == native, "Activity support and embedded widget must agree"
assert native or os.environ.get("SI_NATIVE_ACTIVITY") != "required", "Missing native Live Activity"
if native:
    winfo = plistlib.loads((widget / "Contents/Info.plist").read_bytes())
    assert winfo["CFBundleIdentifier"] == info["CFBundleIdentifier"] + ".SessionWidget"
    assert winfo["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    assert all(info[k] == winfo[k] for k in ("CFBundleVersion", "CFBundleShortVersionString"))
    assert (widget / "Contents/MacOS" / winfo["CFBundleExecutable"]).is_file()
    assert any("si-notch" in entry["CFBundleURLSchemes"] for entry in info["CFBundleURLTypes"])
    resources = widget / "Contents/Resources"
    for metadata in (app / "Contents/Resources/Metadata.appintents", resources / "Metadata.appintents"):
        assert not any(path.is_file() and b"SessionWidgetOpenIntent" in path.read_bytes()
                       for path in metadata.rglob("*")), "Sessions must open through LaunchServices, not a system-owned intent host"
    for style in ("cat","robot","ghost","sprout","fox","frog","penguin","owl","octopus","dragon"):
        for state in ("idle","working","approval","waiting"):
            for suffix in ("","@2x"):
                assert (resources / f"live-{style}-{state}{suffix}.png").is_file()
    print("Verified embedded WidgetKit extension, companion artwork and session link.")
PYWIDGET
shasum -a 256 "$archive"
printf '%s\n' 'Archive and ad-hoc signature verified. Not notarized. Runtime/UI checks are separate.'
