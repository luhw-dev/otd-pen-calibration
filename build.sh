#!/bin/sh
# Builds the calibration app into ~/Applications and records where this
# checkout lives, so the app can find the control script next to it.
set -eu
cd "$(dirname "$0")"
ROOT="$(pwd)"
APPS="${APPS:-$HOME/Applications}"

build() {
    name="$1" executable="$2" identifier="$3"; shift 3
    app="$APPS/$name.app"
    mkdir -p "$app/Contents/MacOS"
    xcrun swiftc -O -target arm64-apple-macosx13.0 "$@" \
        -o "$app/Contents/MacOS/$executable" -framework AppKit
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleExecutable</key><string>$executable</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CalibrationRoot</key><string>$ROOT</string>
</dict></plist>
PLIST
    codesign --force --sign - "$app"
    echo "built $app"
}

# The calibration, the edge measurement and the saved versions all live in one app.
# Older builds installed each as its own app; they are removed so only this one is left.
for old in "Calibrar Tela XP-Pen" "Calibrar Direita XP-Pen" "Medir Borda XP-Pen"; do
    rm -rf "$APPS/$old.app"
done
rm -rf "$APPS/Calibrar XP-Pen.app"
build "Calibrar XP-Pen" CalibrarXPPen local.otd-pen-calibration App/*.swift
