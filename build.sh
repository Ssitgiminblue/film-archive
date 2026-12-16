#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p build
CACHE="${TMPDIR:-/tmp}/filmarchive-swift-module-cache"
mkdir -p "$CACHE"
SDK="$(xcrun --show-sdk-path)"
if [[ -d /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ]]; then
 SDK=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk
fi
cat > Source/CSQLite/module.modulemap <<MAP
module CSQLite [system] {
 header "$SDK/usr/include/sqlite3.h"
 link "sqlite3"
 export *
}
MAP
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/FilmArchive-build.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/Film Archive.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ditto Source "$STAGING/Source"
xcrun swiftc -sdk "$SDK" -swift-version 5 -O -target arm64-apple-macosx14.0 -module-cache-path "$CACHE" -I "$STAGING/Source/CSQLite" "$STAGING"/Source/*.swift -o "$APP/Contents/MacOS/FilmArchive"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FilmArchive</string>
<key>CFBundleIdentifier</key><string>local.filmarchive.desktop</string>
<key>CFBundleName</key><string>Film Archive</string>
<key>CFBundleDisplayName</key><string>필름 아카이브</string>
<key>CFBundleVersion</key><string>22</string>
<key>CFBundleShortVersionString</key><string>0.9.2</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Film Archive Roll</string><key>CFBundleURLSchemes</key><array><string>filmarchive</string></array></dict></array>
</dict></plist>
PLIST
cp -R "${FILMARCHIVE_EXIFTOOL_SOURCE:-Vendor/ExifTool}" "$APP/Contents/Resources/ExifTool"
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto "$APP" "build/Film Archive.app"
printf 'Built: %s\n' "build/Film Archive.app"
