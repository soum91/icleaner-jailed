#!/bin/bash
# Builds the unsigned iCleaner Jailed IPA on a macOS runner.
# Output: build/icleaner-jailed_<version>-b<build>.ipa
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d ' \n' < VERSION)"
BUILD="${GITHUB_RUN_NUMBER:-0}"
APP_NAME="icleaner-jailed"
BUNDLE="iCleaner Jailed.app"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos -f clang)"

echo "version=$VERSION build=$BUILD"
echo "sdk=$SDK"

rm -rf build
mkdir -p "build/Payload/$BUNDLE"

# Compile the app (CLI front end cli_main.m is intentionally excluded).
APP_SRCS="src/app_main.m src/AppDelegate.m src/ViewController.m src/CleanerEngine.m"
"$CLANG" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 \
    -fobjc-arc -fmodules -Wall \
    -framework UIKit -framework Foundation -framework CoreGraphics \
    $APP_SRCS -o "build/Payload/$BUNDLE/$APP_NAME"

# Info.plist with version/build substituted in.
sed -e "s/__VERSION__/${VERSION}/g" -e "s/__BUILD__/${BUILD}/g" \
    app/Info.plist > "build/Payload/$BUNDLE/Info.plist"

# Fake-sign with entitlements so it can run under the jailed context / be re-signed.
ldid -S"app/entitlements.plist" "build/Payload/$BUNDLE/$APP_NAME"

# Package.
IPA="build/${APP_NAME}_${VERSION}-b${BUILD}.ipa"
( cd build && zip -qry "$(basename "$IPA")" Payload )
rm -rf build/Payload

echo "built: $IPA"
ls -la "$IPA"

# Expose names to later workflow steps.
if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "ipa_path=$IPA" >> "$GITHUB_OUTPUT"
    echo "version=$VERSION" >> "$GITHUB_OUTPUT"
    echo "build=$BUILD" >> "$GITHUB_OUTPUT"
    echo "tag=v${VERSION}-b${BUILD}" >> "$GITHUB_OUTPUT"
fi
