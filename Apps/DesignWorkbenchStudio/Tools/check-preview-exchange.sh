#!/bin/bash
set -euo pipefail
tools="$(cd "$(dirname "$0")" && pwd)"
products="${1:?Release products directory required}"
source="${2:?Swift file required}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/PreviewExchangeCheck.app"
mkdir -p "$app/Contents/MacOS"
ditto "$products/DesignWorkbenchStudio.app/Contents/XPCServices" "$app/Contents/XPCServices"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string dev.oozoofrog.PreviewExchangeCheck "$app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string Check "$app/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
xcrun --sdk macosx swiftc -profile-generate -swift-version 6 -parse-as-library -I "$products" -Xlinker -dead_strip "$products"/{SwiftalPreview,Swiftal,SwiftalMetal,SwiftalDSL,SwiftalCore}.o \
    "$tools/CheckPreviewExchange.swift" -o "$app/Contents/MacOS/Check"
codesign --sign - --force "$app"
LLVM_PROFILE_FILE=/dev/null "$app/Contents/MacOS/Check" "$source"
