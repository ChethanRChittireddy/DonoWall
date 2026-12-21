#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cargo test --manifest-path core/Cargo.toml --locked --lib
./build.sh
codesign --verify --strict .build/DonoWall.app
./scripts/test-app.sh
swift scripts/launch.swift
