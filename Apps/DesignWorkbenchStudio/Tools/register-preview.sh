#!/bin/bash
set -euo pipefail
if [[ $# != 4 ]]; then
  echo "usage: $0 host.app build-products-directory trusted-project trusted-adapter" >&2
  exit 2
fi
tools="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
xcrun --sdk macosx swiftc -profile-generate -swift-version 6 -parse-as-library -I "$2" -Xlinker -dead_strip "$2"/{SwiftalPreview,Swiftal,SwiftalMetal,SwiftalDSL,SwiftalCore}.o \
    "$tools/../DesignWorkbenchStudio/MacPureMetal/StudioPreviewService.swift" \
    "$tools/RegisterPreview.swift" -o "$dir/register"
LLVM_PROFILE_FILE=/dev/null "$dir/register" "$@"
