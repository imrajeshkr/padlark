#!/bin/sh
# Build, sign and install /Applications/Padlark.app, then open it.
# Signs with a certificate named "Padlark Local" if your keychain has one, else ad
# hoc, which needs no certificate. It writes to build/ and .build/ here and to
# /Applications/Padlark.app, and quits only the Padlark installed there.
# `install.sh --no-open` skips the launch.
set -e
# Installing quits Padlark, which ends everything in its own terminal: this script too.
if [ -n "$PADLARK_TERMINAL" ]; then
    echo "This is Padlark's own terminal, which ends when Padlark is replaced. Run install.sh from the Terminal app." >&2
    exit 1
fi
cd "$(dirname "$0")/.."
dest=/Applications/Padlark.app
if [ -e "$dest" ] && [ "$(defaults read "$dest/Contents/Info" CFBundleIdentifier 2>/dev/null)" != local.padlark.app ]; then
    echo "$dest exists and is another app; not touching it" >&2
    exit 1
fi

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

# Only the installed copy, by its full path.
running="^$dest/Contents/MacOS/Padlark( |\$)"
pkill -f "$running" || true
tries=0
while pgrep -f "$running" >/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -le 50 ] || { echo "Padlark is still running; quit it and retry" >&2; exit 1; }
    sleep 0.1
done
# Copy beside the old app first, so a failed copy leaves it in place.
new=/Applications/.Padlark.new
old=/Applications/.Padlark.old
rm -rf "$new" "$old"
ditto "$app" "$new"
[ ! -e "$dest" ] || mv "$dest" "$old"
mv "$new" "$dest" || { [ ! -e "$old" ] || mv "$old" "$dest"; exit 1; }
rm -rf "$old"
echo "Installed $dest"
[ "$1" = "--no-open" ] || open "$dest"
