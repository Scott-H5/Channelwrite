#!/bin/bash
# build_app.sh builds Channelwrite as a universal app (Apple silicon and Intel), with Sparkle
# inside it, and installs it in /Applications. It signs the app ad hoc, for this Mac only.
# For a release, use release.sh, which signs with a Developer ID and notarizes.
#
# Run from anywhere: bash /Users/scott/dev/d75-access/build_app.sh
set -euo pipefail

cd "$(dirname "$0")"
APP_NAME="Channelwrite"
OUT=".build/out/Products/Release"

# Both chips in one binary, so one download runs on either.
swift build -c release --arch arm64 --arch x86_64

APP="$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp "$OUT/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Info.plist "$APP/Contents/Info.plist"
# The Help page, shown by Help > Channelwrite Help.
mkdir -p "$APP/Contents/Resources"
ditto Help "$APP/Contents/Resources/Help"
# Sparkle's licence must travel with the app (MIT).
cp Licenses/Sparkle-LICENSE.txt "$APP/Contents/Resources/Sparkle-LICENSE.txt"
# Sparkle lives in the app, and the program finds it there through this search path.
ditto "$OUT/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/$APP_NAME" | grep -q "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/$APP_NAME"
fi
bash tools/sign-app.sh "$APP" "-"
echo "Built $(pwd)/$APP"

# Install: replace the old copy in /Applications.
rm -rf "/Applications/$APP"
cp -R "$APP" "/Applications/$APP"
echo "Installed /Applications/$APP"
