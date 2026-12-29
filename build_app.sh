#!/bin/bash
# build_app.sh builds Channelwrite as an app bundle and installs it in /Applications.
# A bare build (.build/debug/Channelwrite) is not an app: macOS does not list it in
# System Settings > Privacy & Security, so it cannot be given access to the backup folder
# or the Trash. Running the bundle is the way to test the window.
# Run from anywhere: bash /Users/scott/dev/d75-access/build_app.sh
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release

# Change APP_NAME here if the name changes; everything else follows from it.
APP_NAME="Channelwrite"
APP="$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Channelwrite "$APP/Contents/MacOS/Channelwrite"
cp Info.plist "$APP/Contents/Info.plist"
# An ad hoc signature (-) is enough for an app used only on this Mac.
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"

# Install: replace the old copy in /Applications.
rm -rf "/Applications/$APP"
cp -R "$APP" "/Applications/$APP"
echo "Installed /Applications/$APP"
