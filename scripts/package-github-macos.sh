#!/bin/bash
set -euo pipefail

if [[ "$#" != 6 ]]; then
    echo "Usage: $0 APP SYSTEM_EXTENSION APP_PROFILE SYSTEM_EXTENSION_PROFILE SPARKLE_TOOLS OUTPUT_DIRECTORY" >&2
    exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
source_app="$1"
source_extension="$2"
app_profile="$3"
extension_profile="$4"
sparkle_tools="$5"
output="$6"
identity="${SHADOWCAT_DEVELOPER_ID:?Set SHADOWCAT_DEVELOPER_ID to your Developer ID Application identity}"
bundle_id="me.alvinzhu.Shadowcat"
feed_url="https://raw.githubusercontent.com/gbammc/Shadowcat/refs/heads/master/releases/appcast.xml"

require_arm64_bundle() {
    local bundle="$1" executable architectures
    executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$bundle/Contents/Info.plist")"
    architectures="$(/usr/bin/lipo -archs "$bundle/Contents/MacOS/$executable")"
    if [[ "$architectures" != arm64 ]]; then
        printf 'Expected an arm64-only executable in %s (found %s).\n' "$bundle" "$architectures" >&2
        return 1
    fi
}

require_arm64_bundle "$source_app"
require_arm64_bundle "$source_extension"
public_key="$("$sparkle_tools/generate_keys" --account "$bundle_id" -p)"

[[ -n "$public_key" && -f "$app_profile" && -f "$extension_profile" ]]
mkdir -p "$output"
app="$output/Shadowcat.app"
[[ ! -e "$app" ]]
ditto "$source_app" "$app"

app_info="$app/Contents/Info.plist"
embedded_appex="$app/Contents/PlugIns/ShadowcatTunnel.appex"
[[ -d "$embedded_appex" ]]
rm -r "$embedded_appex"
rmdir "$app/Contents/PlugIns"

extension_name="$bundle_id.SystemTunnel.systemextension"
system_extensions="$app/Contents/Library/SystemExtensions"
mkdir -p "$system_extensions"
extension="$system_extensions/$extension_name"
ditto "$source_extension" "$extension"
cp "$app_profile" "$app/Contents/embedded.provisionprofile"
cp "$extension_profile" "$extension/Contents/embedded.provisionprofile"

/usr/libexec/PlistBuddy -c "Add :SUFeedURL string $feed_url" "$app_info"
/usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $public_key" "$app_info"
/usr/libexec/PlistBuddy -c "Add :SUEnableInstallerLauncherService bool true" "$app_info"
/usr/libexec/PlistBuddy -c "Add :SUVerifyUpdateBeforeExtraction bool true" "$app_info"
/usr/libexec/PlistBuddy -c "Add :SURequireSignedFeed bool true" "$app_info"
/usr/libexec/PlistBuddy -c "Add :SUSignedFeedFailureExpirationInterval integer 0" "$app_info"

sign() {
    codesign --force --timestamp --options runtime --sign "$identity" "$@"
}

sparkle="$app/Contents/Frameworks/Sparkle.framework"
sparkle_version="$sparkle/Versions/Current"
for executable in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater \
    XPCServices/Installer.xpc/Contents/MacOS/Installer XPCServices/Downloader.xpc/Contents/MacOS/Downloader; do
    binary="$sparkle_version/$executable"
    if [[ "$(/usr/bin/lipo -archs "$binary")" != arm64 ]]; then
        /usr/bin/lipo -thin arm64 "$binary" -output "$binary.arm64"
        mv "$binary.arm64" "$binary"
    fi
done

sign "$sparkle_version/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle_version/XPCServices/Downloader.xpc"
sign "$sparkle_version/Autoupdate"
sign "$sparkle_version/Updater.app"
sign "$sparkle"
sign --entitlements "$root/ShadowcatTunnel/SystemExtension/ShadowcatSystemTunnel.entitlements" "$extension"
sign --entitlements "$root/Shadowcat/Shadowcat-DeveloperID.entitlements" "$app"
codesign --verify --deep --strict --all-architectures "$app"
printf '%s\n' "$app"
