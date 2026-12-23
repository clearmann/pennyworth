#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_BUNDLE="${APP_BUNDLE-Pennyworth.app}"

case "$APP_BUNDLE" in
    *.app) ;;
    *) echo "APP_BUNDLE must name an .app directory" >&2; exit 1 ;;
esac
[[ "$APP_BUNDLE" = /* ]] || APP_BUNDLE="$PWD/$APP_BUNDLE"
if [[ -L "$APP_BUNDLE" || ( -e "$APP_BUNDLE" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null)" != "com.clearmann.pennyworth" ) ]]; then
    echo "Refusing to replace a symlink or non-Pennyworth bundle: $APP_BUNDLE" >&2
    exit 1
fi

ARCH_FLAGS=()
if [[ -n "${ARCHS:-}" ]]; then
    read -r -a ARCH_LIST <<< "$ARCHS"
    for arch in "${ARCH_LIST[@]}"; do
        ARCH_FLAGS+=(--arch "$arch")
    done
fi

if [[ ${#ARCH_FLAGS[@]} -gt 0 ]]; then
    echo "▶ swift build (release: $ARCHS)"
    swift build -c release "${ARCH_FLAGS[@]}"
    BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
    BIN_DIR="${BIN_DIR:-.build/apple/Products/Release}"
else
    echo "▶ swift build (release)"
    swift build -c release
    BIN_DIR=".build/release"
fi

BINARY_PATH="$BIN_DIR/Pennyworth"
RESOURCE_BUNDLE="$BIN_DIR/Pennyworth_Pennyworth.bundle"

echo "▶ Packaging $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp "$BINARY_PATH" "$APP_BUNDLE/Contents/MacOS/Pennyworth"
cp Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/"

RESOLVED_VERSION="${APP_VERSION:-}"
if [[ -z "$RESOLVED_VERSION" && ( -d "$PWD/.git" || -f "$PWD/.git" ) ]]; then
    if GIT_DESCRIBE="$(git -C "$PWD" describe --tags --match 'v*' 2>/dev/null)"; then
        RESOLVED_VERSION="${GIT_DESCRIBE#v}"
    fi
fi

RESOLVED_BUILD="${APP_BUILD:-}"
if [[ -z "$RESOLVED_BUILD" && ( -d "$PWD/.git" || -f "$PWD/.git" ) ]]; then
    if GIT_COMMIT_COUNT="$(git -C "$PWD" rev-list --count HEAD 2>/dev/null)"; then
        RESOLVED_BUILD="$GIT_COMMIT_COUNT"
    fi
fi

if [[ -n "$RESOLVED_VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $RESOLVED_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "$RESOLVED_BUILD" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $RESOLVED_BUILD" "$APP_BUNDLE/Contents/Info.plist"
fi

# Default ad-hoc signing cannot guarantee TCC permissions survive rebuilds.
# CODE_SIGN_IDENTITY may select an existing stable certificate; failures never fall back.
/usr/bin/codesign --force --sign "${CODE_SIGN_IDENTITY--}" "$APP_BUNDLE"
/usr/bin/codesign --verify --strict --deep "$APP_BUNDLE"

echo "✅ Done → $APP_BUNDLE"
echo "   Run: open \"$APP_BUNDLE\"  (then press ⌥Space to summon)"
