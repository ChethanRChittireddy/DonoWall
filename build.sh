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
cp mac/Info.plist "$app/Contents/"
swiftc -O -target "$(uname -m)-apple-macosx14.0" -I .build -Xcc -fmodule-map-file=.build/donowallFFI.modulemap \
    mac/*.swift .build/donowall.swift core/target/release/libdonowall.a -o "$app/Contents/MacOS/DonoWall"
codesign --force -s - "$app"
