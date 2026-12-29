#!/bin/bash
# release.sh makes the download for a Channelwrite release: a universal build, signed with your
# Developer ID, sent to Apple to be notarized (checked for malware, so people can open it without
# warnings), and packed as a zip with a checksum in build/release/. It also makes the update zip
# Sparkle installs. It doesn't upload anything: you publish the zips yourself, on GitHub.
#
# Before the first run, once:
#   1. A "Developer ID Application" certificate in your keychain. Check with:
#        security find-identity -v -p codesigning
#   2. Notary credentials stored under a name. The name used by Clearcopy works for the same team:
#        xcrun notarytool store-credentials solid-copy-notary
#
# Then, from this folder:
#   bash release.sh
set -euo pipefail
cd "$(dirname "$0")"

PROFILE="${NOTARY_PROFILE:-solid-copy-notary}"
IDENTITY="$(security find-identity -v -p codesigning \
  | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
if [ -z "$IDENTITY" ]; then
  echo "No Developer ID Application certificate in your keychain. See the notes at the top of release.sh." >&2
  exit 1
fi
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "No notary credentials named \"$PROFILE\". See the notes at the top of release.sh." >&2
  exit 1
fi

# A clean universal Release build.
swift build -c release --arch arm64 --arch x86_64
OUT="build/release"
rm -rf "$OUT"
mkdir -p "$OUT"
APP_NAME="Channelwrite"
BUILT=".build/out/Products/Release"
APP="$OUT/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp "$BUILT/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Info.plist "$APP/Contents/Info.plist"
# The Help page, shown by Help > Channelwrite Help.
mkdir -p "$APP/Contents/Resources"
ditto Help "$APP/Contents/Resources/Help"
# Sparkle's licence must travel with the app (MIT).
cp Licenses/Sparkle-LICENSE.txt "$APP/Contents/Resources/Sparkle-LICENSE.txt"
ditto "$BUILT/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/$APP_NAME" 2>/dev/null || true

# Sign with the Developer ID, with a timestamp, inside out. Check it before sending anything to Apple.
bash tools/sign-app.sh "$APP" "$IDENTITY" --timestamp

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
ZIP="$OUT/$APP_NAME-$VERSION-$BUILD.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

# Notarize. Apple's answer is printed; "Accepted" is the one that counts.
echo "Sending to Apple to notarize (this can take a few minutes)..."
RESULT="$(xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait 2>&1 || true)"
echo "$RESULT"
if ! grep -q "status: Accepted" <<<"$RESULT"; then
  echo "Apple didn't accept the app. Read the log for the reasons, with the id shown above:" >&2
  echo "  xcrun notarytool log <id> --keychain-profile $PROFILE" >&2
  exit 1
fi

# Attach the notary ticket, so the app opens offline, then check it and pack the download:
# the app and the Read Me in one folder.
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose=2 "$APP"
rm -f "$ZIP"
FOLDER="$OUT/$APP_NAME $VERSION"
mkdir -p "$FOLDER"
ditto "$APP" "$FOLDER/$APP_NAME.app"
cp README.md "$FOLDER/Read Me.md"
ditto -c -k --keepParent "$FOLDER" "$ZIP"
shasum -a 256 "$ZIP" > "$ZIP.sha256"

# The update Sparkle installs: the notarized app alone at the top of a zip, as Sparkle expects.
# tools/make-appcast.sh signs it and writes the feed.
UPDATE="$OUT/$APP_NAME-$VERSION-$BUILD-update.zip"
ditto -c -k --keepParent "$APP" "$UPDATE"

echo
echo "Ready to publish:"
echo "  $(pwd)/$ZIP"
echo "  $(pwd)/$ZIP.sha256"
echo "  $(pwd)/$UPDATE"
echo "Then, with the release notes written: bash tools/make-appcast.sh <notes.md>"
