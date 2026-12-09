#!/bin/bash
# Builds "build/Venus Mac.app" and "build/venusctl" in release mode.
# Works with just the Xcode Command Line Tools; Xcode is not required.
#
# Signing: macOS ties the Input Monitoring permission to the code signature.
# An ad-hoc signature changes on every build, so the script signs with the
# "Venus Mac Local Signing" certificate when it is in your keychain (create
# it with scripts/make-signing-cert.sh) and the permission survives
# rebuilds. Override with SIGN_IDENTITY=<name or SHA-1>; "-" means ad-hoc.
# scripts/release.sh sets SIGN_IDENTITY to your Developer ID certificate.
#
# ARCHS: architectures to build, default this Mac's own. Releases use
# "arm64 x86_64" for a universal app that runs on Apple silicon and Intel.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP="build/Venus Mac.app"
ARCH_FLAGS=()
for arch in ${ARCHS:-$(uname -m)}; do ARCH_FLAGS+=(--arch "$arch"); done

swift build -c release "${ARCH_FLAGS[@]}" --product VenusMac
swift build -c release "${ARCH_FLAGS[@]}" --product venusctl
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/VenusMac" "$APP/Contents/MacOS/VenusMac"
cp "$BIN/venusctl" build/venusctl
if [[ -f Resources/AppIcon.icns ]]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Venus Mac</string>
    <key>CFBundleDisplayName</key><string>Venus Mac</string>
    <key>CFBundleIdentifier</key><string>io.github.jimmybaker.venus-mac</string>
    <key>CFBundleExecutable</key><string>VenusMac</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Jimmy Baker. MIT License. Not affiliated with UtechSmart.</string>
</dict>
</plist>
PLIST

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
        | awk '/"Venus Mac Local Signing"/ { print $2; exit }')"
    SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
# A secure timestamp is required for notarization; local builds skip it.
TIMESTAMP=--timestamp=none
[[ "$SIGN_IDENTITY" == "Developer ID Application"* || -n "${SECURE_TIMESTAMP:-}" ]] && TIMESTAMP=--timestamp
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_IDENTITY" build/venusctl
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_IDENTITY" "$APP"
echo "Built $APP (signed with: $([[ "$SIGN_IDENTITY" == "-" ]] && echo ad-hoc || echo "$SIGN_IDENTITY"))"
