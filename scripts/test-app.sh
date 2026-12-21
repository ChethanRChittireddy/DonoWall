#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep test defaults, window restoration and history separate from the real app.
dir=$(mktemp -d "$PWD/.build/check.XXXXXX")
trap 'rm -rf "$dir"' EXIT
app="$dir/Test.app"
ditto .build/DonoWall.app "$app"
plutil -replace CFBundleIdentifier -string "dev.donowall.check.$(basename "$dir")" "$app/Contents/Info.plist"
codesign --force -s - "$app"
if [[ "${1:-}" == --soak ]]; then
    "$app/Contents/MacOS/DonoWall" --smoke-test --check-emotes -minimal NO --soak
else
    for minimal in NO YES; do
        "$app/Contents/MacOS/DonoWall" --smoke-test --check-emotes -minimal "$minimal" -ApplePersistenceIgnoreState YES
    done
fi
