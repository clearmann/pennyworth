#!/bin/bash
set -euo pipefail

APP_BUNDLE="${1:-${APP_BUNDLE:-Pennyworth.app}}"
OUTPUT_DMG="${2:-${OUTPUT_DMG:-}}"
VOLUME_NAME="${VOLUME_NAME:-Pennyworth}"
SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-}"

if [[ -z "$OUTPUT_DMG" ]]; then
    echo "Usage: $0 <path-to-Pennyworth.app> <output.dmg>" >&2
    exit 1
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "App bundle not found: $APP_BUNDLE" >&2
    exit 1
fi

case "$OUTPUT_DMG" in
    *.dmg) ;;
    *) echo "Output path must end with .dmg: $OUTPUT_DMG" >&2; exit 1 ;;
esac

echo "▶ Verifying app signature before packaging DMG"
/usr/bin/codesign --verify --strict --deep "$APP_BUNDLE"

STAGING_DIR="$(mktemp -d)"
MOUNT_POINT=""
cleanup() {
    if [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]]; then
        hdiutil detach "$MOUNT_POINT" -quiet || hdiutil detach "$MOUNT_POINT" -force -quiet || true
    fi
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

ditto "$APP_BUNDLE" "$STAGING_DIR/Pennyworth.app"
ln -s /Applications "$STAGING_DIR/Applications"

mkdir -p "$(dirname "$OUTPUT_DMG")"
rm -f "$OUTPUT_DMG"

echo "▶ Creating DMG → $OUTPUT_DMG"
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$OUTPUT_DMG"

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    echo "▶ Signing DMG with $SIGN_IDENTITY"
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$OUTPUT_DMG"
    /usr/bin/codesign --verify --verbose=2 "$OUTPUT_DMG"
fi

echo "▶ Verifying DMG image integrity"
hdiutil verify "$OUTPUT_DMG"

echo "▶ Verifying app signature inside mounted DMG"
MOUNT_POINT="$(mktemp -d)"
hdiutil attach "$OUTPUT_DMG" -mountpoint "$MOUNT_POINT" -nobrowse -readonly -quiet
/usr/bin/codesign --verify --strict --deep "$MOUNT_POINT/Pennyworth.app"
hdiutil detach "$MOUNT_POINT" -quiet
rmdir "$MOUNT_POINT"
MOUNT_POINT=""

echo "✅ DMG ready → $OUTPUT_DMG"
shasum -a 256 "$OUTPUT_DMG"
