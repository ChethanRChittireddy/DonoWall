#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cargo test --manifest-path core/Cargo.toml --locked --lib
./build.sh
codesign --verify --strict .build/DonoWall.app
swiftc mac/StreamStats.swift scripts/test-stream-stats.swift -o .build/test-stream-stats
.build/test-stream-stats
./scripts/test-app.sh
swift scripts/launch.swift
