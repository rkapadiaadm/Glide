#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if ! command -v swift >/dev/null 2>&1 && [ -x "$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin/swift" ]; then
  export PATH="$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin:$PATH"
fi

echo "==> Running Swift automated test suite..."
cd "${ROOT_DIR}"
swift test --parallel

if command -v cargo >/dev/null 2>&1; then
  echo "==> Running Rust accelerator unit tests (Release)..."
  cargo test --release --manifest-path "${ROOT_DIR}/native/glide-accel/Cargo.toml"
fi

echo "==> Running Glide doctor diagnostics..."
swift run glide doctor

echo "==> All tests passed!"
