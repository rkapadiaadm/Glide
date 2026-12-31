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
cp "${ROOT_DIR}/apps/macos/Resources/AppIcon-UI.png" "${APP_BUNDLE}/Contents/Resources/AppIcon-UI.png"

# Build AppIcon.icns natively via Apple's iconutil when available for optimal IconServices fidelity;
# otherwise copy the prebuilt multi-resolution AppIcon.icns.
ICON_PNG="${ROOT_DIR}/apps/macos/Resources/AppIcon-macOS.png"
ICON_ICNS_SRC="${ROOT_DIR}/apps/macos/Resources/AppIcon.icns"
ICON_ICNS_DST="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
if [[ -f "${ICON_PNG}" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  echo "==> Compiling native AppIcon.icns via iconutil..."
  ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "${ICONSET_DIR}"
  sips -z 16 16     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_16x16.png"      >/dev/null
  sips -z 32 32     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_32x32.png"      >/dev/null
  sips -z 64 64     "${ICON_PNG}" --out "${ICONSET_DIR}/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_128x128.png"    >/dev/null
  sips -z 256 256   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_256x256.png"    >/dev/null
  sips -z 512 512   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "${ICON_PNG}" --out "${ICONSET_DIR}/icon_512x512.png"    >/dev/null
  cp "${ICON_PNG}"                      "${ICONSET_DIR}/icon_512x512@2x.png"
  if ! iconutil -c icns "${ICONSET_DIR}" -o "${ICON_ICNS_DST}"; then
    echo "    iconutil fallback: copying prebuilt AppIcon.icns"
    cp "${ICON_ICNS_SRC}" "${ICON_ICNS_DST}"
  fi
  rm -rf "$(dirname "${ICONSET_DIR}")"
else
  cp "${ICON_ICNS_SRC}" "${ICON_ICNS_DST}"
fi

if [[ ! -s "${ICON_ICNS_DST}" ]]; then
  echo "ERROR: AppIcon.icns was not bundled into ${ICON_ICNS_DST}" >&2
  exit 1
fi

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

# Bump bundle mtime so Finder/IconServices immediately displays the updated AppIcon.icns
touch "${APP_BUNDLE}"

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
