#!/bin/sh
# Builds MediaRemoteAdapter.framework from the vendored source into directory $1.
set -e
cd "$(dirname "$0")/../vendor/mediaremote-adapter"
framework="$1/MediaRemoteAdapter.framework"
version="$framework/Versions/A"
rm -rf "$framework"
mkdir -p "$version/Resources"
# arm64e as well: /usr/bin/perl loads it.
xcrun clang -dynamiclib -fobjc-arc -fvisibility=default -arch arm64 -arch arm64e -I include -I src \
    src/adapter/*.m src/private/MediaRemote.m src/utility/*.m \
    -framework Foundation -framework AppKit -framework ImageIO -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -o "$version/MediaRemoteAdapter"
cat > "$version/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.padlark.mediaremote-adapter</string>
<key>CFBundleName</key><string>MediaRemoteAdapter</string>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
</dict></plist>
PLIST
ln -s A "$framework/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$framework/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$framework/Resources"
