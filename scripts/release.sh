#!/usr/bin/env bash
# Builds, signs, notarizes and packages a DiskLyzer release into dist/.
#
# Usage: scripts/release.sh vX.Y.Z [--skip-notarize]
#
#   NOTARY_PROFILE    notarytool keychain profile, required unless --skip-notarize.
#                     Create it once with: xcrun notarytool store-credentials <name> --team-id LNB2B52JKK
#   SIGNING_IDENTITY  overrides the Developer ID Application identity.
#
# It creates no tags and no GitHub releases.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SIGNING_IDENTITY="${SIGNING_IDENTITY:-Developer ID Application: AA1 Labs (LNB2B52JKK)}"

usage() {
  echo "usage: scripts/release.sh vX.Y.Z [--skip-notarize]" >&2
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

# Sign

log "signing the app"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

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

# Output, written only once every step above has passed.

mkdir -p dist
mv -f "$DMG" "dist/$NAME"
(cd dist && shasum -a 256 "$NAME" > "$NAME.sha256")

log "done: $ROOT/dist/$NAME"
if [ "$NOTARIZE" = 0 ]; then
  log "WARNING: not notarized, do not publish this file"
fi
