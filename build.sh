#!/bin/sh
# Builds Stash.app with the Command Line Tools alone (no Xcode needed), as one universal binary
# for Apple silicon and Intel. ARCHS="arm64" builds a single slice for quicker local builds.
set -e
cd "$(dirname "$0")"
APP="Stash.app"
ARCHS="${ARCHS:-arm64 x86_64}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
FLAGS=""; [ "$1" = test ] && FLAGS="-D STASH_TEST"
OUT=$(mktemp -d)
# Each slice compiles in parallel; a failure in either stops the build.
PIDS=""
for ARCH in $ARCHS; do
    swiftc -O $FLAGS -swift-version 5 -parse-as-library -target "$ARCH-apple-macosx14.0" \
        -framework SwiftUI -framework AppKit -framework Carbon -lsqlite3 \
        -module-cache-path "$OUT/cache-$ARCH" \
        Sources/*.swift -o "$OUT/Stash-$ARCH" &
    PIDS="$PIDS $!"
done
for PID in $PIDS; do wait "$PID"; done
lipo -create "$OUT"/Stash-* -output "$APP/Contents/MacOS/Stash"
rm -rf "$OUT"
cp Info.plist "$APP/Contents/Info.plist"
# BUNDLE_ID builds a copy with its own preferences and permissions, so trying it never touches the
# installed Stash.
BUNDLE_ID="${BUNDLE_ID:-dev.kalki.stash}"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
[ -f Assets/AppIcon.icns ] && cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/"
# What Stash sends, for anyone (or any tool) inspecting the app.
cp PRIVACY.md PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
# Signed with Stash's own certificate where it exists, so macOS keeps the Accessibility permission from
# one version to the next. Anyone else's build is signed without one, and works, but asks again each time.
if IDENTITY=$(Scripts/signing-identity.sh 2>/dev/null) && [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" --keychain "$HOME/Library/Keychains/stash-signing.keychain-db" --identifier "$BUNDLE_ID" "$APP"
else
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
echo "built $PWD/$APP ($(lipo -archs "$APP/Contents/MacOS/Stash"))"
