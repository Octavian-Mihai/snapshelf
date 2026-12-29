#!/bin/sh
# Builds SnapShelf.app for Apple Silicon and Intel, then packs it into a .dmg.
set -eu
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
APP="dist/SnapShelf.app"

# A separate scratch folder per architecture: newer SwiftPM would otherwise reuse one output path.
binaries=""
for arch in arm64 x86_64; do
    flags="-c release --triple $arch-apple-macosx13.0 --scratch-path .build/$arch"
    swift build $flags
    binaries="$binaries $(swift build $flags --show-bin-path)/SnapShelf"
done

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/SnapShelf" $binaries
cp -R Resources/. "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>SnapShelf</string>
    <key>CFBundleIdentifier</key><string>io.github.octavian-mihai.snapshelf</string>
    <key>CFBundleName</key><string>SnapShelf</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP"

mkdir dist/dmg
cp -R "$APP" dist/dmg/
ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname SnapShelf -srcfolder dist/dmg -ov -format UDZO "dist/SnapShelf-$VERSION.dmg"
rm -rf dist/dmg

lipo -archs "$APP/Contents/MacOS/SnapShelf"
echo "Built $APP and dist/SnapShelf-$VERSION.dmg"
