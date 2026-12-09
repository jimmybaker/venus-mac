#!/bin/bash
# Builds "build/Venus Mac.app" and "build/venusctl" in release mode.
# Works with just the Xcode Command Line Tools; Xcode is not required.
#
# Signing: macOS ties the Input Monitoring permission to the code signature.
# An ad-hoc signature changes on every build, so the script signs with the
# "Venus Mac Local Signing" certificate when it is in your keychain (create
# it with scripts/make-signing-cert.sh) and the permission survives
# rebuilds. Override with SIGN_IDENTITY=<name or SHA-1>; "-" means ad-hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0.0}"
APP="build/Venus Mac.app"

swift build -c release --product VenusMac
swift build -c release --product venusctl
BIN="$(swift build -c release --show-bin-path)"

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
    <key>CFBundleIdentifier</key><string>io.github.venus-mac</string>
    <key>CFBundleExecutable</key><string>VenusMac</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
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
codesign --force --deep --options runtime --sign "$SIGN_IDENTITY" "$APP"
echo "Built $APP (signed with: $([[ "$SIGN_IDENTITY" == "-" ]] && echo ad-hoc || echo "$SIGN_IDENTITY"))"
