#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/Glide.app"
DMG_PATH="${DIST_DIR}/Glide-1.0.0-rc1-arm64.dmg"
cd "${ROOT_DIR}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "NOTE: Building Glide.app and Glide.dmg requires macOS (Darwin)."
  echo "Building cross-platform Swift release binaries (glide CLI) on $(uname -s) instead..."
  swift build -c release --product glide
  BIN_DIR="$(swift build -c release --show-bin-path)"
  mkdir -p "${DIST_DIR}"
  cp -f "${BIN_DIR}/glide" "${DIST_DIR}/glide"
  echo "Built: ${DIST_DIR}/glide"
  exit 0
fi

echo "==> Building GlideApp and glide CLI (Release, Apple Silicon)..."
echo "    Swift: $(swift --version | head -n 1)"
echo "    Developer dir: $(xcode-select -p 2>/dev/null || echo unknown)"
swift build -c release --product GlideApp
swift build -c release --product glide

BIN_DIR="$(swift build -c release --show-bin-path)"
echo "==> Resolved Release binary directory: ${BIN_DIR}"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_DIR}/GlideApp" "${APP_BUNDLE}/Contents/MacOS/GlideApp"
cp "${BIN_DIR}/glide" "${APP_BUNDLE}/Contents/MacOS/glide"
cp "${ROOT_DIR}/apps/macos/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp -R "${ROOT_DIR}/models" "${APP_BUNDLE}/Contents/Resources/models"
cp -R "${ROOT_DIR}/database" "${APP_BUNDLE}/Contents/Resources/database"
cp -R "${ROOT_DIR}/services" "${APP_BUNDLE}/Contents/Resources/services"

if [[ -n "${APPLE_DEVELOPER_ID:-}" ]]; then
  echo "==> Code signing with Developer ID: ${APPLE_DEVELOPER_ID}"
  codesign --force --deep --options runtime \
    --entitlements "${ROOT_DIR}/apps/macos/Resources/Glide.entitlements" \
    --sign "${APPLE_DEVELOPER_ID}" \
    "${APP_BUNDLE}"
else
  echo "==> APPLE_DEVELOPER_ID not set: applying ad-hoc local development signature (not notarized)."
  codesign --force --deep --sign - "${APP_BUNDLE}"
fi

echo "==> Packaging DMG installer at ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create -volname "Glide" -srcfolder "${APP_BUNDLE}" -ov -format UDZO "${DMG_PATH}"

if [[ -n "${APPLE_NOTARY_PROFILE:-}" ]]; then
  echo "==> Submitting DMG for Apple notarization (profile: ${APPLE_NOTARY_PROFILE})..."
  xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${APPLE_NOTARY_PROFILE}" --wait
  xcrun stapler staple "${DMG_PATH}"
else
  echo "==> APPLE_NOTARY_PROFILE not set: skipped Apple notarization (local development build only)."
fi

echo "==> macOS package complete: ${APP_BUNDLE} and ${DMG_PATH}"
