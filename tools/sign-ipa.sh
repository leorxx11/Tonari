#!/usr/bin/env bash
# Signs the unsigned Release build with the purchased distribution certificate
# into Tonari-signed.ipa next to Tonari.app.
#
# Usage: tools/sign-ipa.sh  (after the unsigned Release xcodebuild in AGENTS.md)
#
# The p12, the provisioning profile and 密码.txt live in 证书/证书_*/ (gitignored).
# Team ID and the bundle ID are read from the profile so neither lands in git.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCTS="$ROOT/native/build/DerivedData/Build/Products/Release-iphoneos"
CERT_DIRS=("$ROOT"/证书/证书_*/)
P12S=("${CERT_DIRS[0]}"*.p12)
PROFILES=("${CERT_DIRS[0]}"*.mobileprovision)
# The seller's 密码.txt reads "密码：xxx"; importing with the prefix fails the MAC check.
PASSWORD="$(sed 's/^密码：//' "${CERT_DIRS[0]}密码.txt" | tr -d '\r\n')"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

security cms -D -i "${PROFILES[0]}" > "$WORK/profile.plist"
TEAM_ID="$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$WORK/profile.plist")"
APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$WORK/profile.plist")"
echo "==> profile expires $(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' "$WORK/profile.plist")"

mkdir "$WORK/Payload"
cp -R "$PRODUCTS/Tonari.app" "$WORK/Payload/"
APP="$WORK/Payload/Tonari.app"
# The profile is locked to one App ID; the installed release app carries it as its bundle ID.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${APP_ID#"$TEAM_ID".}" "$APP/Info.plist"
cp "${PROFILES[0]}" "$APP/embedded.mobileprovision"

# Only what the app uses: the profile also grants a pile of paid capabilities, and
# declaring them unused breaks the Files import picker's Open button.
cat > "$WORK/Tonari.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>application-identifier</key>
    <string>${APP_ID}</string>
    <key>com.apple.developer.team-identifier</key>
    <string>${TEAM_ID}</string>
    <key>keychain-access-groups</key>
    <array>
        <string>${APP_ID}</string>
    </array>
    <key>com.apple.developer.siri</key>
    <true/>
    <key>get-task-allow</key>
    <false/>
</dict>
</plist>
EOF

if ! security find-identity -v -p codesigning | grep -q "($TEAM_ID)"; then
    security import "${P12S[0]}" -k ~/Library/Keychains/login.keychain-db -P "$PASSWORD" -T /usr/bin/codesign
fi
IDENTITY="$(security find-identity -v -p codesigning | grep "($TEAM_ID)" | head -1 | awk '{print $2}')"

echo "==> signing"
codesign --force --sign "$IDENTITY" "$APP"/Frameworks/*.framework
codesign --force --sign "$IDENTITY" --entitlements "$WORK/Tonari.entitlements" "$APP"
codesign --verify --deep --strict "$APP"

(cd "$WORK" && zip -qry Tonari-signed.ipa Payload)
mv -f "$WORK/Tonari-signed.ipa" "$PRODUCTS/Tonari-signed.ipa"
echo "==> $PRODUCTS/Tonari-signed.ipa"
