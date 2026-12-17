#!/bin/bash
# Builds Robobuddy.app (Apple silicon + Intel) and dist/Robobuddy-<version>.dmg. Runs on macOS.
# Needs only the Xcode Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME=Robobuddy
VERSION="$(tr -d '[:space:]' < VERSION)"
APP="build/$APP_NAME.app"
echo "Building $APP_NAME $VERSION"

rm -rf build dist dmg-stage
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist

SDK=$(xcrun --sdk macosx --show-sdk-path)
for ARCH in arm64 x86_64; do
  xcrun swiftc -O -sdk "$SDK" -target "$ARCH-apple-macos13.0" Sources/*.swift -o "build/$APP_NAME-$ARCH"
done
lipo -create "build/$APP_NAME-arm64" "build/$APP_NAME-x86_64" -output "$APP/Contents/MacOS/$APP_NAME"
rm "build/$APP_NAME-arm64" "build/$APP_NAME-x86_64"

sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Apple silicon requires every app to be signed, even unofficially (ad-hoc).
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

# The .dmg is what people download and what the 1-click updater installs.
mkdir -p dmg-stage
cp -R "$APP" dmg-stage/
ln -s /Applications dmg-stage/Applications
hdiutil create -volname "$APP_NAME" -srcfolder dmg-stage -ov -format UDZO "dist/$APP_NAME-$VERSION.dmg"
rm -rf dmg-stage
ls -la dist
