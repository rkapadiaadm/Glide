#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
echo "==> Setting up Project Glide in ${ROOT_DIR}"

if command -v swift >/dev/null 2>&1; then
  echo "Swift: $(swift --version | head -n 1)"
elif [ -x "$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin/swift" ]; then
  export PATH="$HOME/.local/share/swiftly/toolchains/6.4.4/usr/bin:$PATH"
  echo "Swift: $(swift --version | head -n 1)"
else
  echo "ERROR: Swift 6 toolchain not found. Install Xcode 16+ (macOS) or swiftly (Linux)." >&2
  exit 1
fi

if command -v node >/dev/null 2>&1; then
  echo "Node.js: $(node --version)"
  (cd "${ROOT_DIR}/services/browser" && npm install --no-audit --no-fund)
else
  echo "WARNING: Node.js not found; Playwright browser automation bridge will be unavailable."
fi

echo "==> Setup complete."
