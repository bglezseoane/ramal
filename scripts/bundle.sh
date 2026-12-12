#!/bin/sh
# Builds Ramal in release mode, for Apple Silicon and Intel, into build/Ramal.app.
#
#   scripts/bundle.sh            build the bundle
#   scripts/bundle.sh --install  build and copy it to /Applications
#   scripts/bundle.sh --zip      build and zip it for a release
set -eu

cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.3.0}"
APP="build/Ramal.app"

# CFBundleVersion takes up to three dot-separated integers.
if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+(\.[0-9]+){0,2}$'; then
    echo "error: VERSION must look like 1.2.3, got '$VERSION'" >&2
    exit 1
fi

# SwiftPM builds one architecture at a time without Xcode, so each is built
# on its own and the binaries are merged. Each one is copied out right away:
# with some toolchains both triples share one output path.
SLICES="build/slices"
rm -rf "$SLICES"
mkdir -p "$SLICES"
for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx14.0"
    swift build -c release --product Ramal --triple "$TRIPLE"
    cp "$(swift build -c release --triple "$TRIPLE" --show-bin-path)/Ramal" "$SLICES/Ramal-$ARCH"
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$SLICES/Ramal-arm64" "$SLICES/Ramal-x86_64" -output "$APP/Contents/MacOS/Ramal"
cp Resources/Ramal.icns "$APP/Contents/Resources/Ramal.icns"
# The command that opens this very bundle from a shell.
cp scripts/ramal "$APP/Contents/Resources/ramal"
chmod 755 "$APP/Contents/Resources/ramal"

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Ramal</string>
    <key>CFBundleDisplayName</key><string>Ramal</string>
    <key>CFBundleExecutable</key><string>Ramal</string>
    <key>CFBundleIdentifier</key><string>es.glezseoane.ramal</string>
    <key>CFBundleIconFile</key><string>Ramal</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Borja González Seoane</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Folder</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>public.folder</string></array>
        </dict>
    </array>
</dict>
</plist>
EOF

plutil -lint -s "$APP/Contents/Info.plist"

# Ad-hoc signature: enough to run, not to notarize.
codesign --force --sign - "$APP"
echo "Built $APP ($VERSION)"

case "${1:-}" in
--install)
    rm -rf /Applications/Ramal.app
    cp -R "$APP" /Applications/Ramal.app
    echo "Installed /Applications/Ramal.app"
    ;;
--zip)
    ZIP="build/Ramal-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo "Zipped $ZIP"
    shasum -a 256 "$ZIP"
    ;;
esac
