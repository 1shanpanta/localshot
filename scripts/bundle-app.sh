#!/bin/bash
set -e

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BINARY="${1:-$REPO_DIR/.build/release/localshot}"
APP_NAME="${2:-LocalShot.app}"
APP_DIR="$REPO_DIR/$APP_NAME"
VERSION="${3:-$(cat "$REPO_DIR/VERSION")}"

# Every check runs before the rm below, so a failed run keeps the last good app.
if [ ! -f "$BINARY" ]; then
    echo "Error: no binary at $BINARY. Run: swift build -c release" >&2
    exit 1
fi

# TCC stores the grant against `identifier com.localshot.app and certificate
# leaf = H"<hash>"`. Ad-hoc has no leaf, so every rebuild reads as a new app and
# macOS asks for Screen Recording again. Refuse ad-hoc unless it is asked for.
if [ -z "${SIGN_IDENTITY:-}" ]; then
    IDENTITIES="$(security find-identity -v -p codesigning \
        | sed -n 's/^ *[0-9][0-9]*) [0-9A-F]* "\(.*\)"$/\1/p')"
    COUNT="$(printf '%s' "$IDENTITIES" | grep -c . || true)"

    if [ "$COUNT" = "1" ]; then
        SIGN_IDENTITY="$IDENTITIES"
    else
        if [ "$COUNT" = "0" ]; then
            echo "Error: no code signing identity found in your keychains." >&2
        else
            echo "Error: $COUNT code signing identities found, so pick one:" >&2
            printf '%s\n' "$IDENTITIES" | sed 's/^/    /' >&2
        fi
        echo "  Choose one: SIGN_IDENTITY=\"My Identity\" bash scripts/bundle-app.sh" >&2
        echo "  Ad-hoc:     SIGN_IDENTITY=- bash scripts/bundle-app.sh" >&2
        exit 1
    fi
fi

echo "Bundling $APP_NAME v$VERSION..."

# Clean previous bundle
rm -rf "$APP_DIR"

# Create bundle structure
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

# Copy binary
cp "$BINARY" "$APP_DIR/Contents/MacOS/localshot"
# Debug symbols hold the absolute paths of the machine that built the binary.
strip -S "$APP_DIR/Contents/MacOS/localshot"

# Copy icon if it exists
if [ -f "$REPO_DIR/resources/AppIcon.icns" ]; then
    cp "$REPO_DIR/resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"
fi

# Create Info.plist
cat > "$APP_DIR/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>LocalShot</string>
    <key>CFBundleDisplayName</key>
    <string>LocalShot</string>
    <key>CFBundleIdentifier</key>
    <string>com.localshot.app</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleExecutable</key>
    <string>localshot</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>LocalShot saves screenshots to your Desktop.</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSInputMonitoringUsageDescription</key>
    <string>LocalShot needs Input Monitoring to respond to global hotkeys (Cmd+Shift+S, Cmd+Shift+A).</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsSuddenTermination</key>
    <true/>
</dict>
</plist>
PLIST

if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Signing ad-hoc. macOS will ask for Screen Recording again after every rebuild."
else
    echo "Signing with: $SIGN_IDENTITY"
fi
# The notary service needs both options. HARDENED_RUNTIME=1 covers an identity
# that is given as a SHA-1 hash, which the name match cannot see.
SIGN_OPTIONS=()
if [[ "$SIGN_IDENTITY" == "Developer ID Application"* || "${HARDENED_RUNTIME:-}" == "1" ]]; then
    SIGN_OPTIONS=(--options runtime --timestamp)
fi
codesign --force "${SIGN_OPTIONS[@]}" --sign "$SIGN_IDENTITY" --identifier com.localshot.app "$APP_DIR"

echo "Done: $APP_DIR"
# release.sh bundles into a staging folder that it deletes, so no install hint there.
if [ "$APP_NAME" = "LocalShot.app" ]; then
    echo "Install: mkdir -p ~/Applications && rsync -a --delete \"$APP_DIR/\" ~/Applications/LocalShot.app/"
fi
