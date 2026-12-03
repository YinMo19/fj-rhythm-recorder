#!/bin/bash
# Set SIGN_IDENTITY to the Developer ID Application identity and NOTARY_PROFILE
# to the name of an existing notarytool keychain profile.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile}"

version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
BUILD_OUTPUT_DIR="$stage" ./build.sh --universal
bundle="$stage/FJ 采音器.app"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$bundle"
codesign --verify --strict --all-architectures "$bundle"
for arch in arm64 x86_64; do
    xcrun lipo "$bundle/Contents/MacOS/FJRecorder" -verify_arch "$arch"
done

/usr/bin/ditto -c -k --keepParent "$bundle" "$stage/submission.zip"
xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$stage/notary.json"
submission="$(plutil -extract id raw "$stage/notary.json")"
status="$(plutil -extract status raw "$stage/notary.json")"
printf 'Apple notarization %s: %s\n' "$submission" "$status"
if [[ "$status" != "Accepted" ]]; then
    xcrun notarytool log "$submission" --keychain-profile "$NOTARY_PROFILE" >&2
    exit 1
fi
xcrun stapler staple "$bundle"
xcrun stapler validate "$bundle"
spctl --assess --type execute --verbose=2 "$bundle"
asset="FJ-Rhythm-Recorder-$version-macOS-universal.zip"
/usr/bin/ditto -c -k --keepParent "$bundle" "$stage/$asset"
mv "$stage/$asset" "dist/$asset"
printf '%s\n' "$PWD/dist/$asset"
