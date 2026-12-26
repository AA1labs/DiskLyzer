#!/usr/bin/env bash
# Builds, signs, notarizes and packages a DiskLyzer release into dist/, with the appcast
# the app reads to update itself.
#
# Usage: scripts/release.sh vX.Y.Z [--skip-notarize]
#
#   NOTARY_PROFILE    notarytool keychain profile, required unless --skip-notarize.
#                     Create it once with: xcrun notarytool store-credentials <name> --team-id LNB2B52JKK
#   SIGNING_IDENTITY  overrides the Developer ID Application identity.
#   SPARKLE_BIN       folder with Sparkle's sign_update, instead of the one in the resolved package.
#
# The update is signed with the EdDSA key in the login keychain, account "disklyzer".
# A release needs all three files from dist/ uploaded: the .dmg, its .sha256 and appcast.xml.
# Raise CURRENT_PROJECT_VERSION in project.yml for every release, or nobody is offered it.
#
# It creates no tags and no GitHub releases.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SIGNING_IDENTITY="${SIGNING_IDENTITY:-Developer ID Application: AA1 Labs (LNB2B52JKK)}"
SPARKLE_ACCOUNT="disklyzer"
REPOSITORY_URL="https://github.com/AA1labs/DiskLyzer"
MINIMUM_SYSTEM_VERSION="15.0"

usage() {
  echo "usage: scripts/release.sh vX.Y.Z [--skip-notarize]" >&2
  echo "upload to the release: the .dmg, its .sha256 and appcast.xml from dist/" >&2
  exit 1
}

log() { echo "[release] $*"; }
fail() { echo "[release] error: $*" >&2; exit 1; }

TAG=""
NOTARIZE=1
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-notarize) NOTARIZE=0 ;;
    v*) [ -z "$TAG" ] || usage; TAG="$1" ;;
    *) usage ;;
  esac
  shift
done
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
VERSION="${TAG#v}"

# Preconditions

STATUS="$(git status --porcelain)" || fail "git status failed"
[ -z "$STATUS" ] || fail "working tree is dirty, commit or stash before releasing"

PROJECT_VERSION="$(awk -F'"' '/^[[:space:]]*MARKETING_VERSION:/{print $2; exit}' project.yml)"
[ "$PROJECT_VERSION" = "$VERSION" ] || fail "project.yml has version $PROJECT_VERSION, not $VERSION"

security find-identity -v -p codesigning | grep -F "$SIGNING_IDENTITY" >/dev/null \
  || fail "signing identity not found: $SIGNING_IDENTITY (set SIGNING_IDENTITY to override)"

if [ "$NOTARIZE" = 1 ]; then
  [ -n "${NOTARY_PROFILE:-}" ] || fail "NOTARY_PROFILE is not set (or pass --skip-notarize)"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null \
    || fail "notarytool keychain profile '$NOTARY_PROFILE' does not work"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/disklyzer-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The build number must be higher than the released one, which is what Sparkle compares.

BUILD_NUMBER="$(awk -F'"' '/^[[:space:]]*CURRENT_PROJECT_VERSION:/{print $2; exit}' project.yml)"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "CURRENT_PROJECT_VERSION in project.yml is not a whole number"

LATEST="$WORK/latest-appcast.xml"
HTTP_STATUS="$(curl --silent --show-error --location --max-time 60 --output "$LATEST" \
  --write-out '%{http_code}' "$REPOSITORY_URL/releases/latest/download/appcast.xml")" \
  || fail "could not fetch the appcast of the latest release"
case "$HTTP_STATUS" in
  200)
    RELEASED="$(sed -n 's/.*<sparkle:version>\([0-9][0-9]*\)<\/sparkle:version>.*/\1/p' "$LATEST" | sort -n | tail -1)"
    [ -n "$RELEASED" ] || fail "no build number in the appcast of the latest release"
    ;;
  404) RELEASED=1 ;;
  *) fail "could not fetch the appcast of the latest release (HTTP $HTTP_STATUS)" ;;
esac
[ "$BUILD_NUMBER" -gt "$RELEASED" ] \
  || fail "CURRENT_PROJECT_VERSION is $BUILD_NUMBER, it must be higher than the released $RELEASED"

# Submits a file, waits and stops unless Apple accepted it.
notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | tee "$WORK/notary.log"
  grep -q "status: Accepted" "$WORK/notary.log" \
    || fail "notarization of $(basename "$1") was not accepted (see: xcrun notarytool log <id>)"
}

# Build

log "building DiskLyzer $VERSION"
xcodegen generate
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$WORK/DerivedData" -quiet build

APP="$WORK/DerivedData/Build/Products/Release/DiskLyzer.app"
[ -d "$APP" ] || fail "no app was built"

SPARKLE_BIN="${SPARKLE_BIN:-$WORK/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin}"
[ -x "$SPARKLE_BIN/sign_update" ] || fail "sign_update not found in $SPARKLE_BIN (set SPARKLE_BIN)"

# Sign, inside out. Never --deep: Downloader.xpc keeps entitlements of its own.

sign() { codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp "$@"; }

log "signing the app"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$SPARKLE" ] || fail "the app has no Sparkle.framework"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
# Only the app itself may send events to Finder, never Sparkle's parts.
sign --entitlements App/DiskLyzer.entitlements "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

GRANTED="$(codesign --display --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - -)" \
  || fail "could not read the entitlements of the signed app"
[ "$GRANTED" = '{"com.apple.security.automation.apple-events":true}' ] \
  || fail "the signed app has other entitlements than the one for Apple events: $GRANTED"

if [ "$NOTARIZE" = 1 ]; then
  log "notarizing the app"
  ditto -c -k --keepParent "$APP" "$WORK/DiskLyzer.zip"
  notarize "$WORK/DiskLyzer.zip"
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

# Package

log "making the disk image"
NAME="DiskLyzer-$VERSION.dmg"
DMG="$WORK/$NAME"
mkdir "$WORK/image"
ditto "$APP" "$WORK/image/DiskLyzer.app"
ln -s /Applications "$WORK/image/Applications"
hdiutil create -volname DiskLyzer -srcfolder "$WORK/image" -format UDZO "$DMG"
codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG"
codesign --verify --strict --verbose=2 "$DMG"

if [ "$NOTARIZE" = 1 ]; then
  log "notarizing the disk image"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

# Appcast, made from the finished disk image, as stapling changes it.

log "signing the update and writing the appcast"
SIGNATURE="$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" -p "$DMG")" \
  || fail "sign_update failed (is the key '$SPARKLE_ACCOUNT' in the keychain?)"
PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")" \
  || fail "the app has no SUPublicEDKey"

# Checked against the key inside the app, which is what installed copies will use.
cat > "$WORK/verify.swift" <<'SWIFT'
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let key = Data(base64Encoded: arguments[1]).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
      let signature = Data(base64Encoded: arguments[2]),
      let file = FileManager.default.contents(atPath: arguments[3]),
      key.isValidSignature(signature, for: file)
else { exit(1) }
SWIFT
xcrun swift "$WORK/verify.swift" "$PUBLIC_KEY" "$SIGNATURE" "$DMG" \
  || fail "the update's signature does not match the public key in the app"

cat > "$WORK/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>DiskLyzer</title>
    <item>
      <title>DiskLyzer $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <link>$REPOSITORY_URL/releases/tag/$TAG</link>
      <sparkle:version>$BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MINIMUM_SYSTEM_VERSION</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <enclosure url="$REPOSITORY_URL/releases/download/$TAG/$NAME"
                 length="$(stat -f %z "$DMG")" type="application/octet-stream"
                 sparkle:edSignature="$SIGNATURE" />
    </item>
  </channel>
</rss>
XML
xmllint --noout "$WORK/appcast.xml" || fail "the appcast is not valid XML"

# Output, written only once every step above has passed.

mkdir -p dist
mv -f "$DMG" "dist/$NAME"
(cd dist && shasum -a 256 "$NAME" > "$NAME.sha256")
mv -f "$WORK/appcast.xml" dist/appcast.xml

log "done: $ROOT/dist/$NAME"
log "upload to the $TAG release: $NAME, $NAME.sha256 and appcast.xml"
if [ "$NOTARIZE" = 0 ]; then
  log "WARNING: not notarized, do not publish this file"
fi
