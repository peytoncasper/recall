#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-com.recall.threadsearch}"
MARKETING_VERSION="${MARKETING_VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
DISTRIBUTION="${DISTRIBUTION:-direct}"
SWIFT_ARCHS="${SWIFT_ARCHS:-}"

if [[ "$DISTRIBUTION" != "direct" && "$DISTRIBUTION" != "app-store" ]]; then
    echo "DISTRIBUTION must be direct or app-store" >&2
    exit 2
fi

SWIFT_BUILD_ARGS=(-c release)
if [[ -n "$SWIFT_ARCHS" ]]; then
    for arch in ${(z)SWIFT_ARCHS}; do
        SWIFT_BUILD_ARGS+=(--arch "$arch")
    done
fi

swift build "${SWIFT_BUILD_ARGS[@]}" --product RecallApp
if [[ "$DISTRIBUTION" == "direct" ]]; then
    swift build "${SWIFT_BUILD_ARGS[@]}" --product recall
fi
BIN_DIR="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"

APP="$ROOT/.build/Recall.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/RecallApp" "$APP/Contents/MacOS/Recall"
if [[ "$DISTRIBUTION" == "direct" ]]; then
    mkdir -p "$APP/Contents/Helpers"
    cp "$BIN_DIR/recall" "$APP/Contents/Helpers/recall"
fi
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

plutil -replace CFBundleIdentifier -string "$BUNDLE_IDENTIFIER" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$MARKETING_VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
if [[ "$DISTRIBUTION" == "app-store" ]]; then
    plutil -replace RecallSandboxedDistribution -bool YES "$APP/Contents/Info.plist"
    plutil -replace RecallDefaultHistoryAccess -bool YES "$APP/Contents/Info.plist"
    APP_ENTITLEMENTS="${APP_ENTITLEMENTS:-$ROOT/Resources/RecallAppStore.entitlements}"
else
    plutil -replace RecallSandboxedDistribution -bool NO "$APP/Contents/Info.plist"
    plutil -replace RecallDefaultHistoryAccess -bool NO "$APP/Contents/Info.plist"
fi

SIGN_ARGS=(--force --sign "$SIGNING_IDENTITY")
if [[ "$SIGNING_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

if [[ "$DISTRIBUTION" == "direct" ]]; then
    codesign "${SIGN_ARGS[@]}" "$APP/Contents/Helpers/recall"
fi

APP_SIGN_ARGS=("${SIGN_ARGS[@]}")
if [[ -n "${APP_ENTITLEMENTS:-}" ]]; then
    APP_SIGN_ARGS+=(--entitlements "$APP_ENTITLEMENTS")
fi
codesign "${APP_SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"

echo "$APP"
