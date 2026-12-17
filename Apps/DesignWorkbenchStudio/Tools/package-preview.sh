#!/bin/bash
# Add the toolchain-matched modules and the app-scoped exchange to a local build.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "usage: $0 build-products-directory" >&2
  exit 2
fi
tools="$(cd "$(dirname "$0")" && pwd)"
products="$1"
app="$products/DesignWorkbenchStudio.app"
test -x "$app/Contents/MacOS/DesignWorkbenchStudio"
sdk="$app/Contents/Resources/PreviewSDK"
mkdir -p "$sdk"
for name in Swiftal SwiftalCore SwiftalDSL SwiftalMetal SwiftalPreview; do
  ditto "$products/$name.swiftmodule" "$sdk/$name.swiftmodule"
done
id=dev.oozoofrog.DesignWorkbenchStudio.PreviewExchange
service="$app/Contents/XPCServices/$id.xpc"
mkdir -p "$service/Contents/MacOS"
cat > "$service/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleExecutable</key><string>PreviewExchange</string>
<key>CFBundleName</key><string>PreviewExchange</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>XPCService</key>
<dict>
<key>ServiceType</key><string>Application</string>
<key>RunLoopType</key><string>dispatch_main</string>
</dict>
</dict>
</plist>
PLIST
flags=()
if nm -u "$products/SwiftalPreview.o" | grep '___llvm_profile_runtime' >/dev/null; then
  flags+=(-profile-generate)
fi
xcrun --sdk macosx swiftc -parse-as-library -swift-version 6 ${flags[@]+"${flags[@]}"} -I "$products" \
    "$tools/PreviewExchange.swift" -Xlinker -dead_strip "$products"/{SwiftalPreview,Swiftal,SwiftalMetal,SwiftalDSL,SwiftalCore}.o -o "$service/Contents/MacOS/PreviewExchange"
# RemoteSudo verifies the Developer ID of Studio for remote owner enrollment.
identity="${STUDIO_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$service"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
