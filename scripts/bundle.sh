#!/bin/sh
# Builds Ramal in release mode and wraps it into build/Ramal.app.
set -eu

cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
APP="build/Ramal.app"

# CFBundleVersion takes up to three dot-separated integers.
if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+(\.[0-9]+){0,2}$'; then
    echo "error: VERSION must look like 1.2.3, got '$VERSION'" >&2
    exit 1
fi

swift build -c release --product Ramal
BIN="$(swift build -c release --show-bin-path)/Ramal"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Ramal"
if [ -f Resources/Ramal.icns ]; then
    cp Resources/Ramal.icns "$APP/Contents/Resources/Ramal.icns"
fi

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Ramal</string>
    <key>CFBundleDisplayName</key><string>Ramal</string>
    <key>CFBundleExecutable</key><string>Ramal</string>
    <key>CFBundleIdentifier</key><string>io.github.bglezseoane.Ramal</string>
    <key>CFBundleIconFile</key><string>Ramal</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF

plutil -lint -s "$APP/Contents/Info.plist"

# Ad-hoc signature: enough to run on this Mac, not to notarize or distribute.
codesign --force --sign - "$APP"

echo "$APP"
