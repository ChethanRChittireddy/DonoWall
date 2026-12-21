#!/bin/bash
set -eu
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p .build/DonoWall.app/Contents/MacOS
(
  cd core
  cargo build --locked --features bindings --bin bindgen
  cargo build --locked --release --lib
  target/debug/bindgen generate --library target/release/libdonowall.dylib --language swift --out-dir ../.build --no-format
)
app=.build/DonoWall.app
mkdir -p "$app/Contents/Resources"
cp icon/DonoWall.icns icon/Assets.car "$app/Contents/Resources/"
cp mac/Providers/* "$app/Contents/Resources/"
cp mac/Info.plist "$app/Contents/"
if [[ -n "${TWITCH_CLIENT_ID:-}" ]]; then
  [[ "$TWITCH_CLIENT_ID" =~ ^[[:alnum:]]+$ ]] || { echo "Invalid public Twitch client ID" >&2; exit 1; }
  plutil -replace TwitchClientID -string "$TWITCH_CLIENT_ID" "$app/Contents/Info.plist"
fi
swiftc -O -target "$(uname -m)-apple-macosx14.0" -I .build -Xcc -fmodule-map-file=.build/donowallFFI.modulemap \
    mac/*.swift .build/donowall.swift core/target/release/libdonowall.a -o "$app/Contents/MacOS/DonoWall"
# Keep the same designated requirement across rebuilds for login Keychain access.
identity=${DONOWALL_SIGN_IDENTITY:-}
if [[ -z "$identity" ]]; then
  candidates=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2 }')
  if [[ "$candidates" =~ ^[A-Fa-f0-9]{40}$ ]]; then
    identity=$candidates
  else
    echo "No unique Apple Development identity. Using ad hoc signing. Set DONOWALL_SIGN_IDENTITY for stable Keychain access." >&2
    identity=-
  fi
fi
codesign --force -s "$identity" "$app"
