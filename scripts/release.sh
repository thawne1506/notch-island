#!/bin/bash
# Builds a Notch Island release, ready for GitHub and the in-app updater.
#
#   scripts/release.sh                 (ALLOW_DIRTY=1 to try it on uncommitted changes)
#
# Prints the release zip's path and the <item> to add at the top of
# Updates/appcast.xml. It publishes nothing: tagging, `gh release create`
# and pushing the appcast stay by hand.
#
# Needs, in the login Keychain of the Mac that runs it:
#   - the code signing identity "Notch Island Signing" (a self-signed
#     certificate). Every release is signed with it, so macOS sees each
#     version as the same app and keeps the permissions people granted.
#   - the Sparkle EdDSA private key (from Sparkle's generate_keys), whose
#     public half is SUPublicEDKey in DynamicIsland/Info.plist. Installed
#     copies only accept updates signed with it.
# Neither ever goes into git. Lose them and installed copies can't update.

set -euo pipefail

IDENTITY="Notch Island Signing"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-$(mktemp -d)}"
DERIVED="$WORK/derived"
mkdir -p "$WORK"

cd "$ROOT"

if ! security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    echo "error: no code signing identity \"$IDENTITY\" in the Keychain" >&2
    exit 1
fi
if [ -n "$(git status --porcelain)" ] && [ -z "${ALLOW_DIRTY:-}" ]; then
    echo "error: commit or stash your changes first; a release is built from a clean tree" >&2
    exit 1
fi

VERSION=$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' DynamicIsland.xcodeproj/project.pbxproj | head -1)
BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION = \([0-9]*\);.*/\1/p' DynamicIsland.xcodeproj/project.pbxproj | head -1)
echo "Building Notch Island $VERSION ($BUILD) in $WORK"

xcodebuild -project DynamicIsland.xcodeproj -scheme DynamicIsland -configuration Release \
    -destination 'platform=macOS' -derivedDataPath "$DERIVED" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="" \
    OTHER_CODE_SIGN_FLAGS="--timestamp=none" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    build > "$WORK/build.log" 2>&1 || { tail -30 "$WORK/build.log"; exit 1; }

APP="$WORK/NotchIsland.app"
ditto "$DERIVED/Build/Products/Release/NotchIsland.app" "$APP"

# The ClickUp OAuth credentials are for local builds only: never shipped.
if [ -f "$APP/Contents/Resources/ClickUpOAuth.plist" ]; then
    rm "$APP/Contents/Resources/ClickUpOAuth.plist"
    # Only the outer bundle changed. Re-sign it alone, keeping its
    # entitlements and hardened runtime: a plain --force drops both.
    codesign --force -s "$IDENTITY" --timestamp=none \
        --preserve-metadata=entitlements,flags,runtime "$APP"
fi

codesign --verify --deep --strict "$APP"
SIGNING_INFO=$(codesign -dvv "$APP" 2>&1)
[[ "$SIGNING_INFO" == *"Authority=$IDENTITY"* ]] || { echo "error: not signed with $IDENTITY" >&2; exit 1; }
[[ "$SIGNING_INFO" == *"(runtime)"* ]] || { echo "error: hardened runtime missing" >&2; exit 1; }
# get-task-allow lets any process attach a debugger to the app and read its
# memory (tokens included): fine for Debug, never in a release.
ENTITLEMENTS=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
[[ "$ENTITLEMENTS" != *"get-task-allow"* ]] || { echo "error: get-task-allow is in the release entitlements" >&2; exit 1; }

ZIP="$WORK/NotchIsland-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

SIGN_UPDATE=$(find "$DERIVED/SourcePackages/artifacts" -path "*Sparkle/bin/sign_update" -type f | head -1)
SIGNATURE_ATTRS=$("$SIGN_UPDATE" "$ZIP")

cat <<EOF

Release zip: $ZIP
SHA-256:     $(shasum -a 256 "$ZIP" | cut -d' ' -f1)

Add at the top of the <channel> in Updates/appcast.xml:

    <item>
      <title>Version $VERSION</title>
      <pubDate>$(LC_ALL=C date -R)</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.6</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/thawne1506/notch-island/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure
        url="https://github.com/thawne1506/notch-island/releases/download/v$VERSION/NotchIsland-$VERSION.zip"
        $SIGNATURE_ATTRS
        type="application/octet-stream" />
    </item>
EOF
