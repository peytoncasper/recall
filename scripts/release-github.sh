#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="${1:-}"
VERSION="${VERSION#v}"
if [[ ! "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$' ]]; then
    echo "usage: $0 <version>" >&2
    exit 2
fi

SIGNING_IDENTITY="${SIGNING_IDENTITY:?Set SIGNING_IDENTITY to a Developer ID Application certificate}"
NOTARY_PROFILE="${NOTARY_PROFILE:-recall-notary}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
ARCHS="${ARCHS:-arm64 x86_64}"
APP="$ROOT/.build/Recall.app"
DIST="$ROOT/dist"
ARTIFACT="$DIST/Recall-$VERSION-macOS.zip"
CHECKSUM="$ARTIFACT.sha256"

rm -rf "$DIST"
mkdir -p "$DIST"

MARKETING_VERSION="$VERSION" \
BUILD_NUMBER="$BUILD_NUMBER" \
SIGNING_IDENTITY="$SIGNING_IDENTITY" \
SWIFT_ARCHS="$ARCHS" \
    "$ROOT/scripts/build-app.sh"

codesign --verify --deep --strict --verbose=2 "$APP"
for executable in "$APP/Contents/MacOS/Recall" "$APP/Contents/Helpers/recall"; do
    built_archs="$(lipo -archs "$executable")"
    for arch in ${(z)ARCHS}; do
        if [[ " $built_archs " != *" $arch "* ]]; then
            echo "$executable is missing architecture $arch" >&2
            exit 1
        fi
    done
done

ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARTIFACT"
xcrun notarytool submit "$ARTIFACT" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"

rm -f "$ARTIFACT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARTIFACT"
(
    cd "$DIST"
    LC_ALL=C LANG=C shasum -a 256 "${ARTIFACT:t}" > "${CHECKSUM:t}"
)

echo "$ARTIFACT"
echo "$CHECKSUM"
