#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
PKG_DIR="$REPO_ROOT/Packages/DesignWorkbenchSwiftail"
OUT_ROOT="/Volumes/InternalFast/build/design-workbench/swiftail-kit"

df -h /Volumes/InternalFast >/dev/null
mkdir -p "$OUT_ROOT"

build_platform() {
  local platform="$1"
  local destination="$2"
  local configuration="${3:-Debug}"
  local purpose="swiftail-kit-${platform}"
  local build_dir="/Volumes/InternalFast/build/design-workbench/${purpose}"
  local dest_dir="${OUT_ROOT}/${platform}"

  echo "==> Building DesignWorkbenchSwiftailKit for ${platform} (${destination})"
  eyebuild rm "$purpose" >/dev/null 2>&1 || true

  (
    cd "$PKG_DIR"
    eyebuild xcodebuild "$purpose" -- \
      -scheme DesignWorkbenchSwiftail \
      -configuration "$configuration" \
      -destination "$destination" \
      ARCHS=arm64 \
      ONLY_ACTIVE_ARCH=NO \
      SKIP_INSTALL=NO \
      build
  )

  rm -rf "$dest_dir"
  mkdir -p "$dest_dir"

  # Collect per-target object files produced in Products/<Config*>/
  local obj_list
  obj_list=$(mktemp /Volumes/InternalFast/tmp/swiftobj.XXXXXX)
  find "$build_dir/DerivedData/Build/Products" \
    -maxdepth 3 -type f -name '*.o' \
    ! -name 'DesignWorkbenchSwiftail.o' \
    > "$obj_list"

  if [ ! -s "$obj_list" ]; then
    echo "ERROR: No .o object files found for $platform in $build_dir/DerivedData/Build/Products" >&2
    rm -f "$obj_list"
    exit 1
  fi

  /usr/bin/libtool -static -no_warning_for_no_symbols -filelist "$obj_list" -o "$dest_dir/libDesignWorkbenchSwiftailKit.a"
  rm -f "$obj_list"

  # Copy all Swift module bundles required by Xcode's explicit module scanner (excluding the CLI executable module).
  while IFS= read -r -d '' mod; do
    cp -R "$mod" "$dest_dir/"
  done < <(find "$build_dir/DerivedData/Build/Products" -maxdepth 4 -type d -name '*.swiftmodule' ! -name 'DesignWorkbenchSwiftail.swiftmodule' -print0)

  if [ ! -d "$dest_dir/DesignWorkbenchSwiftailKit.swiftmodule" ]; then
    echo "ERROR: DesignWorkbenchSwiftailKit.swiftmodule not found for $platform" >&2
    exit 1
  fi

  eyebuild rm "$purpose" >/dev/null 2>&1 || true
  ls -lh "$dest_dir/libDesignWorkbenchSwiftailKit.a"
}

build_platform "macosx" "generic/platform=macOS"
build_platform "iphoneos" "generic/platform=iOS"
build_platform "iphonesimulator" "generic/platform=iOS Simulator"

echo "Built DesignWorkbenchSwiftailKit for macosx, iphoneos, iphonesimulator in $OUT_ROOT"
