#!/bin/bash
# Builds a signed, notarized, universal "Venus-Mac-<version>.dmg" and, unless
# --no-publish is given, publishes it as a GitHub Release tagged v<version>.
#
#   scripts/release.sh 1.0.0                 # build, notarize, publish
#   scripts/release.sh 1.0.0 --no-publish    # build and notarize only
#   scripts/release.sh 1.0.0 --dry-run       # local test: no Developer ID,
#                                            # no notarization, no publish
#
# One-time setup (see README → "Making a release"):
#   1. A "Developer ID Application" certificate in your login keychain.
#   2. Notary credentials saved under the profile below:
#        xcrun notarytool store-credentials venus-mac-notary \
#          --apple-id <you@example.com> --team-id <TEAMID>
#   3. The GitHub CLI signed in (gh auth login).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
MODE="${2:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-venus-mac-notary}"
GH="$(command -v gh || echo "$HOME/.local/bin/gh")"
APP="build/Venus Mac.app"
DMG="build/Venus-Mac-${VERSION}.dmg"

die() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: $0 <major.minor.patch> [--no-publish|--dry-run]"
[[ -z "$MODE" || "$MODE" == "--no-publish" || "$MODE" == "--dry-run" ]] || die "unknown option $MODE"
DRY_RUN=false; PUBLISH=true
[[ "$MODE" == "--dry-run" ]] && { DRY_RUN=true; PUBLISH=false; }
[[ "$MODE" == "--no-publish" ]] && PUBLISH=false

# --- Preflight -------------------------------------------------------------

if $DRY_RUN; then
    IDENTITY="-"
    echo "Dry run: ad-hoc signature, no notarization, nothing published."
else
    [[ -z "$(git status --porcelain)" ]] || die "commit or stash your changes first; releases are built from a clean tree"
    IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
    [[ -n "$IDENTITY" ]] || die "no \"Developer ID Application\" certificate in your keychain (see README)"
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || die "notary profile \"$NOTARY_PROFILE\" not found or not working (see README)"
    if $PUBLISH; then
        "$GH" auth status >/dev/null 2>&1 || die "GitHub CLI is not signed in (gh auth login)"
        git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "tag v$VERSION already exists"
        [[ "$(git rev-parse HEAD)" == "$(git rev-parse '@{u}' 2>/dev/null)" ]] \
            || die "push main first so the release tag points at a commit GitHub has"
    fi
    echo "Signing as: $IDENTITY"
fi

# --- Build -----------------------------------------------------------------

step "Building universal app (arm64 + x86_64)"
swift test > build/test.log 2>&1 || { tail -30 build/test.log; die "tests failed"; }
grep -E "Test run with" build/test.log
ARCHS="arm64 x86_64" VERSION="$VERSION" SIGN_IDENTITY="$IDENTITY" \
    SECURE_TIMESTAMP=$($DRY_RUN || echo 1) ./scripts/build-app.sh
lipo -info "$APP/Contents/MacOS/VenusMac"
codesign --verify --strict --verbose=1 "$APP"

notarize() {
    step "Notarizing $(basename "$1") (usually takes a few minutes)"
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json \
        | tee build/notary.json | python3 -c 'import json,sys; d=json.load(sys.stdin); print("status:", d.get("status")); sys.exit(d.get("status") != "Accepted")' \
        || { id=$(python3 -c 'import json; print(json.load(open("build/notary.json")).get("id",""))');
             [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE";
             die "notarization was rejected"; }
}

if ! $DRY_RUN; then
    # Notarize and staple the app itself, so a copy dragged out of the DMG
    # opens without warnings even when the Mac is offline.
    ditto -c -k --keepParent "$APP" build/notarize-app.zip
    notarize build/notarize-app.zip
    xcrun stapler staple "$APP"
    rm -f build/notarize-app.zip
fi

# --- Disk image ------------------------------------------------------------

step "Creating $DMG"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Venus Mac.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Venus Mac $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

if ! $DRY_RUN; then
    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"

    step "Checking Gatekeeper accepts it"
    spctl --assess --type execute --verbose=2 "$APP"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi
shasum -a 256 "$DMG" | tee "$DMG.sha256"

# --- Publish ---------------------------------------------------------------

if $PUBLISH; then
    step "Publishing GitHub Release v$VERSION"
    NOTES="$(mktemp)"
    cat > "$NOTES" <<EOF
Unofficial macOS configurator for the UtechSmart Venus Pro MMO mouse.

**Install:** open \`Venus-Mac-$VERSION.dmg\`, drag **Venus Mac** to Applications, then open it and click **Allow Access…** to turn on Input Monitoring (macOS requires it for any app that configures this mouse).

Signed with a Developer ID and notarized by Apple. Universal: runs on Apple silicon and Intel Macs with macOS 14 or later.

SHA-256: \`$(cut -d' ' -f1 "$DMG.sha256")\`
EOF
    "$GH" release create "v$VERSION" "$DMG" --target "$(git rev-parse HEAD)" \
        --title "Venus Mac $VERSION" --notes-file "$NOTES"
    rm -f "$NOTES"
else
    echo; echo "Built $DMG (not published)."
fi
