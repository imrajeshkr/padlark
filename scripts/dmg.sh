#!/bin/sh
# Make build/Padlark-1.0.dmg: Padlark.app beside a link to /Applications.
# The app is signed as install.sh signs it and is not notarized.
set -e
cd "$(dirname "$0")/.."
scripts/bundle.sh
dmg=build/Padlark-1.0.dmg
stage=build/dmg
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto build/Padlark.app "$stage/Padlark.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname Padlark -srcfolder "$stage" -format UDZO "$dmg"
rm -rf "$stage"
echo "Made $dmg"
