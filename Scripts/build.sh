#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
build="$(mktemp -d "${TMPDIR:-/tmp}/redquitto.XXXXXX")"
trap 'rm -rf "$build"' EXIT
app="$build/Redquitto.app"
cache="$PWD/.build/ModuleCache"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist "$cache"

cp Resources/Info.plist "$app/Contents/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
xcrun swift -module-cache-path "$cache" Scripts/MakeIcon.swift "$app/Contents/Resources/AppIcon.icns"
xcrun swiftc -target arm64-apple-macosx13.0 -module-cache-path "$cache" \
    -O -warnings-as-errors -parse-as-library Sources/*.swift -o "$app/Contents/MacOS/Redquitto"
codesign --force --sign "${REDQUITTO_SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict "$app"

ditto -c -k --keepParent "$app" "$build/Redquitto-macOS-arm64.zip"
ditto "$app" dist/Redquitto.app
mv -f "$build/Redquitto-macOS-arm64.zip" dist/
codesign --verify --strict dist/Redquitto.app
printf '%s\n' "$PWD/dist/Redquitto.app" "$PWD/dist/Redquitto-macOS-arm64.zip"
