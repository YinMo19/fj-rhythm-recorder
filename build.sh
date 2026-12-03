#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

archs=("$(uname -m)")
if [[ "$#" -eq 1 && "$1" == "--universal" ]]; then
    archs=(arm64 x86_64)
elif [[ "$#" -ne 0 ]]; then
    echo "Usage: ./build.sh [--universal]" >&2
    exit 2
fi

dest="${BUILD_OUTPUT_DIR:-$PWD}"
mkdir -p "$dest"
stage="$(mktemp -d "$dest/.build-fj.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
name="FJ 采音器.app"
bundle="$stage/$name"
iconset="$stage/AppIcon.iconset"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$iconset"
cp Resources/Info.plist "$bundle/Contents/Info.plist"

for size in 16 32 128 256 512; do
    retina=$((size * 2))
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$retina" "$retina" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$bundle/Contents/Resources/AppIcon.icns"

binaries=()
for arch in "${archs[@]}"; do
    options=(--scratch-path "$PWD/.build/$arch" -c release --triple "$arch-apple-macosx")
    xcrun swift build "${options[@]}" --product FJRecorder
    bin_dir="$(xcrun swift build "${options[@]}" --show-bin-path)"
    binaries+=("$bin_dir/FJRecorder")
done
executable="$bundle/Contents/MacOS/FJRecorder"
if [[ "${#binaries[@]}" -gt 1 ]]; then
    xcrun lipo -create "${binaries[@]}" -output "$executable"
else
    cp "${binaries[0]}" "$executable"
fi
xcrun strip -S "$executable"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

if [[ -e "$dest/$name" ]]; then mv "$dest/$name" "$stage/previous.app"; fi
if ! mv "$bundle" "$dest/$name"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest/$name"; fi
    exit 1
fi
printf '%s\n' "$dest/$name"
