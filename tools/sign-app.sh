#!/bin/bash
# Signs a built Channelwrite with a signing identity, inside out, as Sparkle needs:
#
#   bash tools/sign-app.sh <path to the .app> "<signing identity>" [--timestamp]
#
# Used by build_app.sh (identity "-", ad hoc, for this Mac: no timestamp) and release.sh (a
# Developer ID, with --timestamp, which Apple's notarizing needs).
#
# Why inside out, and not codesign --deep: Sparkle's helpers (its installer, its downloader,
# Autoupdate and Updater.app) are signed by Sparkle's own maker, so each one is signed again
# here with the same identity. Then the framework, then the app last, so the app's signature
# covers all of them. Channelwrite has no entitlements (it is not sandboxed), so none are given.
set -euo pipefail
APP="$1"
IDENTITY="$2"
STAMP="${3:---timestamp=none}"

# The hardened runtime (--options runtime) makes macOS check that every library the app loads
# was signed by the same team. A Developer ID build passes that, since all of it has one team.
# An ad hoc build (identity "-") has no team, so the runtime is left off for it, and Sparkle loads.
sign() {
  if [ "$IDENTITY" = "-" ]; then
    codesign --force "$STAMP" --sign "$IDENTITY" "$@"
  else
    codesign --force --options runtime "$STAMP" --sign "$IDENTITY" "$@"
  fi
}

SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP"
codesign --verify --deep --strict "$APP"
