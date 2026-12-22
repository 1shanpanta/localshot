#!/bin/bash
# Builds LocalShot.app for Apple silicon and puts it in a DMG in dist/.
#
# Usage:
#   bash scripts/release.sh --unsigned   ad-hoc app, no notarization, to test the layout
#   bash scripts/release.sh              Developer ID signature, notarized and stapled
#
# Environment for a signed release:
#   ASC_KEY_PATH        App Store Connect API key file (.p8)
#   ASC_KEY_ID          ID of that key
#   ASC_ISSUER_ID       issuer ID of that key
#   SIGN_P12_PATH       optional: .p12 to import into a temporary keychain
#   SIGN_P12_PASSWORD   password of the .p12, necessary with SIGN_P12_PATH
#   SIGN_CA_PATH        optional: intermediate certificate to import with the .p12
#   SIGN_IDENTITY       optional: name or SHA-1, if more than one Developer ID exists
# A relative path in these variables starts at the repo root.
set +x # a trace would print the passwords
set -euo pipefail

fail() {
    echo "Error: $1" >&2
    exit 1
}

MODE=signed
case "${1:-}" in
    "") ;;
    --unsigned) MODE=unsigned ;;
    *) fail "unknown argument: $1. Usage: bash scripts/release.sh [--unsigned]" ;;
esac

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(cat "$REPO_DIR/VERSION")"
# Before the path checks, so that a check and its use resolve a relative path the same way.
cd "$REPO_DIR"

# Copy the password out of the environment, so that no child process inherits it.
P12_PASSWORD="${SIGN_P12_PASSWORD-}"
P12_PASSWORD_SET="${SIGN_P12_PASSWORD+yes}"
unset SIGN_P12_PASSWORD

if [ "$MODE" = signed ]; then
    for name in ASC_KEY_PATH ASC_KEY_ID ASC_ISSUER_ID; do
        [ -n "${!name:-}" ] || fail "set $name, or use --unsigned"
    done
    [ -f "$ASC_KEY_PATH" ] || fail "ASC_KEY_PATH is not a file"
    if [ -n "${SIGN_P12_PATH:-}" ]; then
        [ -f "$SIGN_P12_PATH" ] || fail "SIGN_P12_PATH is not a file"
        [ -n "$P12_PASSWORD_SET" ] || fail "set SIGN_P12_PASSWORD"
    fi
    if [ -n "${SIGN_CA_PATH:-}" ]; then
        [ -f "$SIGN_CA_PATH" ] || fail "SIGN_CA_PATH is not a file"
    fi
    DMG_NAME="LocalShot-$VERSION-arm64.dmg"
else
    DMG_NAME="LocalShot-$VERSION-arm64-unsigned.dmg"
fi

DIST="$REPO_DIR/dist"
STAGE_NAME=".build/release-dmg"
STAGE="$REPO_DIR/$STAGE_NAME"
APP="$STAGE/LocalShot.app"
WORK="$(mktemp -d)"
KEYCHAIN=""
SAVED_KEYCHAINS=()

cleanup() {
    set +e
    if [ -n "$KEYCHAIN" ]; then
        security list-keychains -d user -s ${SAVED_KEYCHAINS[@]+"${SAVED_KEYCHAINS[@]}"} ||
            echo "Warning: check the keychain search list: security list-keychains -d user" >&2
        if [ -f "$KEYCHAIN" ]; then
            security delete-keychain "$KEYCHAIN"
        fi
    fi
    rm -rf "$WORK" "$STAGE"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

import_certificate() {
    local list line password
    list="$(security list-keychains -d user)"
    while IFS= read -r line; do
        line="${line#*\"}"
        line="${line%\"*}"
        [ -z "$line" ] || SAVED_KEYCHAINS+=("$line")
    done <<<"$list"

    # Set KEYCHAIN before the create, so that cleanup also covers a partial one.
    KEYCHAIN="$WORK/release.keychain-db"
    password="$(openssl rand -hex 24)"
    security create-keychain -p "$password" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN" # no lock timeout during notarization
    security unlock-keychain -p "$password" "$KEYCHAIN"
    if [ -n "${SIGN_CA_PATH:-}" ]; then
        security import "$SIGN_CA_PATH" -k "$KEYCHAIN"
    fi
    security import "$SIGN_P12_PATH" -k "$KEYCHAIN" -P "$P12_PASSWORD" \
        -T /usr/bin/codesign -T /usr/bin/security
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$KEYCHAIN" >/dev/null
    security list-keychains -d user -s "$KEYCHAIN" ${SAVED_KEYCHAINS[@]+"${SAVED_KEYCHAINS[@]}"}
}

# Sets IDENTITY to the SHA-1 of the one Developer ID Application identity that matches.
find_identity() {
    local found count
    found="$(security find-identity -v -p codesigning ${KEYCHAIN:+"$KEYCHAIN"} |
        grep '"Developer ID Application: ' |
        grep -F -- "${SIGN_IDENTITY:-}" |
        awk '{print $2}' | sort -u || true)"
    count="$(printf '%s' "$found" | grep -c . || true)"
    [ "$count" != 0 ] || fail "no valid Developer ID Application identity found. A .p12 can need SIGN_CA_PATH"
    [ "$count" = 1 ] || fail "$count Developer ID Application identities found, set SIGN_IDENTITY"
    IDENTITY="$found"
}

# notarytool can exit 0 for a rejected file, so the status decides.
notarize() {
    local result="$WORK/notary.json" status id
    xcrun notarytool submit "$1" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" --wait --output-format json >"$result" || true
    status="$(plutil -extract status raw -o - "$result" 2>/dev/null)" || status=""
    if [ "$status" != Accepted ]; then
        cat "$result" >&2
        if id="$(plutil -extract id raw -o - "$result" 2>/dev/null)"; then
            xcrun notarytool log "$id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" \
                --issuer "$ASC_ISSUER_ID" >&2 || true
        fi
        fail "notarization of $(basename "$1") failed"
    fi
    echo "Notarized: $(basename "$1")"
}

mkdir -p "$DIST"
# An old file must not look like the result of a run that fails.
rm -f "$DIST/$DMG_NAME"
rm -rf "$STAGE"

swift build -c release --arch arm64
BINARY="$(swift build -c release --arch arm64 --show-bin-path)/localshot"

if [ "$MODE" = signed ]; then
    if [ -n "${SIGN_P12_PATH:-}" ]; then
        import_certificate
    fi
    find_identity
    SIGN_IDENTITY="$IDENTITY" HARDENED_RUNTIME=1 \
        bash scripts/bundle-app.sh "$BINARY" "$STAGE_NAME/LocalShot.app"
    codesign --verify --strict "$APP"
    # Staple the app too, so that a copy of it opens on a Mac that is offline.
    ditto -c -k --keepParent "$APP" "$WORK/LocalShot.zip"
    notarize "$WORK/LocalShot.zip"
    xcrun stapler staple "$APP"
else
    SIGN_IDENTITY=- bash scripts/bundle-app.sh "$BINARY" "$STAGE_NAME/LocalShot.app"
    codesign --verify --strict "$APP"
fi

ln -s /Applications "$STAGE/Applications"
DMG="$WORK/$DMG_NAME"
hdiutil create -volname LocalShot -srcfolder "$STAGE" -format UDZO "$DMG"

if [ "$MODE" = signed ]; then
    codesign --sign "$IDENTITY" ${KEYCHAIN:+--keychain "$KEYCHAIN"} --timestamp "$DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    assessment="$(spctl -a -vv -t open --context context:primary-signature "$DMG" 2>&1)" ||
        fail "spctl rejects the DMG: $assessment"
    grep -q "source=Notarized Developer ID" <<<"$assessment" ||
        fail "spctl does not report Notarized Developer ID: $assessment"
    echo "spctl: accepted, Notarized Developer ID"
fi

mv "$DMG" "$DIST/$DMG_NAME"
echo "Done: $DIST/$DMG_NAME"
