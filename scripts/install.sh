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

scripts/bundle.sh
app=build/Padlark.app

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
