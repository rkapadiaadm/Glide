#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if ! command -v swift >/dev/null 2>&1 && [ -x "$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin/swift" ]; then
  export PATH="$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin:$PATH"
fi

echo "==> Running Swift automated test suite..."
cd "${ROOT_DIR}"
swift test --parallel

echo "==> Running Glide doctor diagnostics..."
swift run glide doctor

echo "==> All tests passed!"
