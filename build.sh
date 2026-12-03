#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="RecentCleanr"
BUNDLE_ID="com.jamessavoie.RecentCleanr"
APP_BUNDLE="${APP_NAME}.app"
TMP_BUILD="/tmp/${APP_NAME}_build"
TMP_BUNDLE="${TMP_BUILD}/${APP_BUNDLE}"
CONTENTS_DIR="${TMP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Compiling ${APP_NAME}..."
rm -rf "${TMP_BUILD}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${TMP_BUILD}/Sources"

# Flatten Swift sources into staging directory and strip volume extended attributes
find Sources/RecentCleanr -name "*.swift" -exec cp {} "${TMP_BUILD}/Sources/" \;
xattr -cr "${TMP_BUILD}/Sources" 2>/dev/null || true

FRAMEWORKS=(
    -framework AppKit
    -framework SwiftUI
    -framework CoreServices
    -framework CoreGraphics
    -framework ServiceManagement
    -framework UserNotifications
)

swiftc \
    -O \
    -parse-as-library \
    -module-cache-path /tmp/swift-module-cache \
    -target arm64-apple-macosx14.0 \
    "${FRAMEWORKS[@]}" \
    "${TMP_BUILD}/Sources/"*.swift \
    -o "${TMP_BUILD}/${APP_NAME}_arm64"

if swiftc \
    -O \
    -parse-as-library \
    -module-cache-path /tmp/swift-module-cache \
    -target x86_64-apple-macosx14.0 \
    "${FRAMEWORKS[@]}" \
    "${TMP_BUILD}/Sources/"*.swift \
    -o "${TMP_BUILD}/${APP_NAME}_x86_64" 2>/dev/null; then
    lipo -create -output "${MACOS_DIR}/${APP_NAME}" \
        "${TMP_BUILD}/${APP_NAME}_arm64" \
        "${TMP_BUILD}/${APP_NAME}_x86_64"
    echo "Built Universal Binary (arm64 + x86_64)."
else
    cp "${TMP_BUILD}/${APP_NAME}_arm64" "${MACOS_DIR}/${APP_NAME}"
    echo "Built Apple Silicon Binary (arm64)."
fi

chmod +x "${MACOS_DIR}/${APP_NAME}"

cp Info.plist "${CONTENTS_DIR}/Info.plist"
if [ ! -f "AppIcon.icns" ] && [ -f "scripts/generate_icon.swift" ]; then
    echo "Generating AppIcon.icns..."
    ICONSET_DIR="${TMP_BUILD}/AppIcon.iconset"
    swift scripts/generate_icon.swift "${ICONSET_DIR}"
    iconutil -c icns "${ICONSET_DIR}" -o "AppIcon.icns"
fi
if [ -f "AppIcon.icns" ]; then
    cp AppIcon.icns "${RESOURCES_DIR}/AppIcon.icns"
fi

xattr -cr "${TMP_BUNDLE}" 2>/dev/null || true

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "${SIGN_IDENTITY}" ]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application" | head -n 1 | awk '{print $2}' || true)
fi
if [ -z "${SIGN_IDENTITY}" ]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep "Apple Development:" | head -n 1 | awk '{print $2}' || true)
fi
if [ -z "${SIGN_IDENTITY}" ]; then
    SIGN_IDENTITY="-"
fi

echo "Signing ${APP_BUNDLE}..."
if [ "${SIGN_IDENTITY}" = "-" ]; then
    codesign --force --deep --sign - --identifier "${BUNDLE_ID}" "${TMP_BUNDLE}"
else
    codesign --force --deep --options runtime --sign "${SIGN_IDENTITY}" --identifier "${BUNDLE_ID}" "${TMP_BUNDLE}"
fi

rm -rf "${APP_BUNDLE}"
cp -R "${TMP_BUNDLE}" "${APP_BUNDLE}"

if [ "${1:-}" = "--install" ]; then
    pkill -x "${APP_NAME}" 2>/dev/null || true
    rm -rf "/Applications/${APP_BUNDLE}"
    cp -R "${TMP_BUNDLE}" "/Applications/${APP_BUNDLE}"
    xattr -cr "/Applications/${APP_BUNDLE}" 2>/dev/null || true
    echo "Installed to /Applications/${APP_BUNDLE}"
fi

echo "Built and signed ${APP_BUNDLE} successfully!"
