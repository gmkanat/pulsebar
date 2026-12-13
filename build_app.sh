#!/usr/bin/env bash
set -euo pipefail

APP_NAME="FitbitHR"
BUNDLE_DIR="${APP_NAME}.app"
UNIVERSAL=false
VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=true
            shift
            ;;
        --version)
            VERSION="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [ "${UNIVERSAL}" = true ]; then
    echo "Building ${APP_NAME} (release, universal arm64 + x86_64)..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
else
    echo "Building ${APP_NAME} (release)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
fi

rm -rf "${BUNDLE_DIR}"
mkdir -p "${BUNDLE_DIR}/Contents/MacOS" "${BUNDLE_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"
cp "Resources/Info.plist" "${BUNDLE_DIR}/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "${BUNDLE_DIR}/Contents/Resources/AppIcon.icns"
fi

if [ -n "${VERSION}" ]; then
    CLEAN_VERSION="${VERSION#v}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${CLEAN_VERSION}" "${BUNDLE_DIR}/Contents/Info.plist"
fi

echo "Ad-hoc signing ${BUNDLE_DIR}..."
codesign --force --deep --sign - "${BUNDLE_DIR}"
touch "${BUNDLE_DIR}"

echo "Built ${BUNDLE_DIR} successfully!"
echo "Launch with: open ${BUNDLE_DIR}"
