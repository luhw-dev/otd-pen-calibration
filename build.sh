#!/bin/sh
# Builds the three measurement apps into ~/Applications and records where this
# checkout lives, so the apps can find the control scripts next to it.
set -eu
cd "$(dirname "$0")"
ROOT="$(pwd)"
APPS="${APPS:-$HOME/Applications}"

build() {
    source="$1" name="$2" executable="$3" identifier="$4"
    app="$APPS/$name.app"
    mkdir -p "$app/Contents/MacOS"
    xcrun swiftc -O -target arm64-apple-macosx13.0 "$source" \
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

build CalibrateFull.swift  "Calibrar Tela XP-Pen"    CalibrateFull  local.otd-pen-calibration.full
build CalibrateLeft.swift  "Calibrar XP-Pen"         CalibrateLeft  local.otd-pen-calibration.left
build CalibrateRight.swift "Calibrar Direita XP-Pen" CalibrateRight local.otd-pen-calibration.right
