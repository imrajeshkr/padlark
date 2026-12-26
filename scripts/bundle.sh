#!/bin/sh
# Build and sign build/Padlark.app, for install.sh and dmg.sh.
# Signs with a certificate named "Padlark Local" if your keychain has one, else ad
# hoc, which needs no certificate. It writes only to build/ and .build/ here.
set -e
cd "$(dirname "$0")/.."

if [ "$(uname -m)" != arm64 ]; then
    echo "Padlark needs a Mac with Apple silicon." >&2
    exit 1
fi
command -v swift >/dev/null || { echo "Swift was not found. Install Xcode, open it once, and try again." >&2; exit 1; }

swift build -c release
app=build/Padlark.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Padlark "$app/Contents/MacOS/Padlark"
# The debug symbol entries name the folder this was built in.
strip -S "$app/Contents/MacOS/Padlark"
mkdir -p "$app/Contents/Resources"
scripts/build-adapter.sh "$PWD/$app/Contents/Frameworks"
cp vendor/mediaremote-adapter/bin/mediaremote-adapter.pl "$app/Contents/Resources/"
cp vendor/mediaremote-adapter/LICENSE "$app/Contents/Resources/mediaremote-adapter-LICENSE"
swift scripts/icon.swift build/Padlark.iconset
iconutil -c icns -o "$app/Contents/Resources/Padlark.icns" build/Padlark.iconset
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.padlark.app</string>
<key>CFBundleName</key><string>Padlark</string>
<key>CFBundleExecutable</key><string>Padlark</string>
<key>CFBundleIconFile</key><string>Padlark</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Padlark moves the play position in Music or Spotify when it cannot do so directly.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Padlark lists your recent downloads at the notch and shows when one finishes.</string>
<key>NSCameraUsageDescription</key><string>Mirror shows you the camera picture while it is open. Nothing is recorded.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Padlark shows your next meeting at the notch, with a button to join it. Events stay on this Mac.</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Padlark lists your connected Bluetooth devices and their batteries at the notch.</string>
</dict></plist>
PLIST
if security find-identity -p codesigning | grep -q '"Padlark Local"'; then
    identity="Padlark Local"
else
    identity=-
    cat <<'NOTE'

No "Padlark Local" certificate found, so the app is signed ad hoc. It works, but
macOS sees every rebuild as a new app: after each one, remove Padlark from the lists
in System Settings > Privacy & Security and grant its permissions again.

To keep them, make your own certificate once:
  1. Open Keychain Access. Choose Certificate Assistant > Create a Certificate.
  2. Name: Padlark Local. Identity Type: Self Signed Root. Certificate Type: Code Signing.
  3. Run this script again, and click Always Allow when macOS asks about the key.

NOTE
fi
codesign --force --sign "$identity" "$app/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign "$identity" "$app"
