#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="LegionToolkit"
BUILD_DIR="$ROOT/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_PATH="/Applications/$APP_NAME.app"
ICON_PATH="$ROOT/Resources/AppIcon.icns"
BRIDGING_HEADER="$ROOT/Sources/Bridging/ReYogaSMC-Bridging-Header.h"
STORAGE_M="$ROOT/Sources/Bridging/StorageTemperatureReader.m"
FAN_AUTH_M="$ROOT/Sources/Bridging/FanAuthorizationClient.m"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT/Resources/Info.plist" 2>/dev/null || echo "2.0.0")"

ARCH="x86_64"
MIN_MACOS="14.0"
DO_INSTALL=0
DO_ZIP=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch)
            ARCH="${2:-x86_64}"
            shift 2
            ;;
        --min-macos)
            MIN_MACOS="${2:-14.0}"
            shift 2
            ;;
        --install)
            DO_INSTALL=1
            shift
            ;;
        --zip)
            DO_ZIP=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--arch universal|x86_64|arm64] [--min-macos 14.0] [--install] [--zip]" >&2
            exit 1
            ;;
    esac
done

case "$ARCH" in
    universal) ARCHES=(x86_64 arm64) ;;
    x86_64)    ARCHES=(x86_64) ;;
    arm64)     ARCHES=(arm64) ;;
    *)
        echo "Invalid --arch '$ARCH'. Use universal, x86_64, or arm64." >&2
        exit 1
        ;;
esac

if [[ ! -f "$ICON_PATH" ]]; then
    echo "[build] Generating AppIcon.icns..."
    swift "$ROOT/scripts/generate_icon.swift" "$ICON_PATH"
fi

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/slices" "$BUILD_DIR/obj" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

SWIFT_FILES=()
while IFS= read -r -d '' f; do
    SWIFT_FILES+=("$f")
done < <(find "$ROOT/Sources" -name '*.swift' -print0 | sort -z)

FRAMEWORKS=(
    -framework AppKit
    -framework ApplicationServices
    -framework AudioToolbox
    -framework Carbon
    -framework Combine
    -framework CoreAudio
    -framework CoreFoundation
    -framework CoreGraphics
    -framework CoreWLAN
    -framework CryptoKit
    -framework Foundation
    -framework IOBluetooth
    -framework IOKit
    -framework Metal
    -framework Security
    -framework ServiceManagement
    -framework SwiftUI
    -framework SystemConfiguration
    -framework UniformTypeIdentifiers
)

SLICE_BINS=()
for a in "${ARCHES[@]}"; do
    TARGET="${a}-apple-macosx${MIN_MACOS}"
    OBJ_FILE="$BUILD_DIR/obj/StorageTemperatureReader-${a}.o"
    FAN_OBJ_FILE="$BUILD_DIR/obj/FanAuthorizationClient-${a}.o"
    echo "[build] Compiling Bridging ObjC sources (${TARGET})..."
    clang -O2 -fobjc-arc -c -arch "$a" -mmacosx-version-min="$MIN_MACOS" \
        -I"$ROOT/Sources/Bridging" \
        "$STORAGE_M" -o "$OBJ_FILE"
    clang -O2 -fobjc-arc -c -arch "$a" -mmacosx-version-min="$MIN_MACOS" \
        -I"$ROOT/Sources/Bridging" \
        "$FAN_AUTH_M" -o "$FAN_OBJ_FILE"

    OUT_BIN="$BUILD_DIR/slices/${APP_NAME}-${a}"
    echo "[build] Compiling ${#SWIFT_FILES[@]} Swift files (release, ${TARGET})..."
    swiftc -O -parse-as-library -whole-module-optimization \
        -target "$TARGET" \
        -swift-version 5 \
        -import-objc-header "$BRIDGING_HEADER" \
        -I"$ROOT/Sources/Bridging" \
        "${FRAMEWORKS[@]}" \
        "$OBJ_FILE" \
        "$FAN_OBJ_FILE" \
        "${SWIFT_FILES[@]}" \
        -o "$OUT_BIN"
    SLICE_BINS+=("$OUT_BIN")
done

FINAL_BIN="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [[ "${#SLICE_BINS[@]}" -gt 1 ]]; then
    echo "[build] Merging Universal binary (${ARCHES[*]}) with lipo..."
    lipo -create "${SLICE_BINS[@]}" -output "$FINAL_BIN"
else
    cp "${SLICE_BINS[0]}" "$FINAL_BIN"
fi
chmod +x "$FINAL_BIN"

# Bundle metadata, icons, OSD PDFs, hardware profiles, localizations, and GPLv2 notices
cp "$ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if [[ -d "$ROOT/Resources/OSD" ]]; then
    cp "$ROOT/Resources/OSD/"*.pdf "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
fi
if [[ -d "$ROOT/Resources/HardwareProfiles" ]]; then
    cp -R "$ROOT/Resources/HardwareProfiles" "$APP_BUNDLE/Contents/Resources/HardwareProfiles"
fi
if [[ -d "$ROOT/Resources/Localizations" ]]; then
    cp -R "$ROOT/Resources/Localizations/"*.lproj "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
fi
[[ -f "$ROOT/LICENSE" ]] && cp "$ROOT/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
[[ -f "$ROOT/THIRD_PARTY_NOTICES.md" ]] && cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

# Unlock local signing keychain silently if present and locked
SIGN_KC="/Users/orywt/Library/Keychains/nvdriver-signing.keychain-db"
if [[ -f "$SIGN_KC" && -n "${SIGN_KC_PASSWORD:-}" ]]; then
    security unlock-keychain -p "$SIGN_KC_PASSWORD" "$SIGN_KC" 2>/dev/null || true
fi

# Persistent signing identity keeps macOS TCC permissions bound across rebuilds.
RESOLVED_SIGN_ID="${SIGN_IDENTITY:-}"
if [[ -z "$RESOLVED_SIGN_ID" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Ce1lo NVDriver Software Signing"'; then
        RESOLVED_SIGN_ID="Ce1lo NVDriver Software Signing"
    else
        RESOLVED_SIGN_ID="-"
    fi
fi

echo "[build] Signing $APP_BUNDLE with '$RESOLVED_SIGN_ID'..."
codesign --force --deep --sign "$RESOLVED_SIGN_ID" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "[build] Binary architectures:"
lipo -info "$FINAL_BIN"

if [[ "$DO_ZIP" -eq 1 ]]; then
    CLANG_ARCH_FLAGS=()
    for a in "${ARCHES[@]}"; do
        CLANG_ARCH_FLAGS+=(-arch "$a")
    done
    if [[ -f "$ROOT/scripts/zenpm_ctl.c" ]]; then
        echo "[build] Compiling zenpm-ctl (${ARCHES[*]}, macOS ${MIN_MACOS}+)..."
        clang -O2 -Wall "${CLANG_ARCH_FLAGS[@]}" -mmacosx-version-min="$MIN_MACOS" \
            "$ROOT/scripts/zenpm_ctl.c" \
            -framework IOKit -framework CoreFoundation \
            -o "$BUILD_DIR/zenpm-ctl"
        codesign --force --sign - "$BUILD_DIR/zenpm-ctl"
        lipo -info "$BUILD_DIR/zenpm-ctl"
    fi

    ARCH_TAG="Universal"
    if [[ "$ARCH" != "universal" ]]; then
        ARCH_TAG="$ARCH"
    fi
    ZIP_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_TAG}.zip"
    STAGE_DIR="$BUILD_DIR/release-stage"
    mkdir -p "$STAGE_DIR"
    ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
    [[ -f "$BUILD_DIR/zenpm-ctl" ]] && cp "$BUILD_DIR/zenpm-ctl" "$STAGE_DIR/zenpm-ctl"
    cp "$ROOT/README.md" "$STAGE_DIR/README.md" 2>/dev/null || true
    cp "$ROOT/LICENSE" "$STAGE_DIR/LICENSE" 2>/dev/null || true

    echo "[build] Packaging $BUILD_DIR/$ZIP_NAME..."
    (cd "$STAGE_DIR" && ditto -c -k --sequesterRsrc . "$BUILD_DIR/$ZIP_NAME")
    (cd "$BUILD_DIR" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")
    cat "$BUILD_DIR/${ZIP_NAME}.sha256"
fi

if [[ "$DO_INSTALL" -eq 1 ]]; then
    echo "[build] Installing to $INSTALL_PATH..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.4
    rm -rf "$INSTALL_PATH"
    ditto "$APP_BUNDLE" "$INSTALL_PATH"
    codesign --force --deep --sign "$RESOLVED_SIGN_ID" "$INSTALL_PATH"
    codesign --verify --deep --strict "$INSTALL_PATH"
    echo "[build] Installed: $INSTALL_PATH"
fi

echo "[build] Done!"
