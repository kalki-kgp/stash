#!/bin/sh
# Shows the first-launch window as a new person sees it, in a separate copy of Stash with its own
# settings, permissions and empty history. The installed Stash isn't touched, and nothing is sent.
# Its shortcut is ⌃⌥C, because the installed Stash already answers to ⌘⇧C.
set -e
cd "$(dirname "$0")/.."
ID=dev.kalki.stash.preview
APP="$PWD/Stash.app"
pkill -f "^$APP/Contents/MacOS/Stash" || true
if [ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null)" != "$ID" ]; then
    BUNDLE_ID="$ID" ARCHS="$(uname -m)" ./build.sh test
fi
defaults delete "$ID" 2>/dev/null || true
defaults write "$ID" openShortcut -data "$(printf '{"keyCode":8,"modifiers":6144}' | xxd -p)"
open -n $OPEN_FLAGS --env STASH_ONBOARD=1 --env STASH_HOME="$(mktemp -d)" "$APP"
