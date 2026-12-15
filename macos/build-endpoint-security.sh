#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: bash macos/build-endpoint-security.sh EXTENSION_PROFILE [APP_PROFILE]" >&2
    exit 2
fi
extension_profile="$(realpath "$1")"
host_profile=""
if [[ $# -eq 2 ]]; then host_profile="$(realpath "$2")"; fi
cd "$(dirname "$0")"

build="$PWD/.build/endpoint-security"
mkdir -p "$build"
staging="$(mktemp -d "$build/staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
extension_id=vn.securityhook.slack-desktop.endpointsecurity
host_id=vn.securityhook.slack-desktop
extension="$staging/$extension_id.systemextension"
app="$staging/SecurityHook.app"

python3 -B ../secret-guard/check_rules.py
mkdir -p "$extension/Contents/MacOS" "$extension/Contents/Resources"
cp endpoint-security/Info.plist "$extension/Contents/Info.plist"
policy_path="$(cd ../secret-guard && pwd)/policy.json"
/usr/libexec/PlistBuddy -c "Add :SecurityHookPolicyPath string $policy_path" "$extension/Contents/Info.plist"
cp ../secret-guard/rules.json "$extension/Contents/Resources/"
cp "$extension_profile" "$extension/Contents/embedded.provisionprofile"
architecture="$(uname -m)"
compiler=(xcrun swiftc -O -module-cache-path "$PWD/.build/module-cache" -target "$architecture-apple-macos13.0")
"${compiler[@]}" CredentialScanner.swift RulePolicy.swift endpoint-security/*.swift \
    -import-objc-header endpoint-security/ArchiveBridge.h -larchive -lEndpointSecurity -lbsm -framework PDFKit -o "$extension/Contents/MacOS/SecurityHookEndpoint"
"$extension/Contents/MacOS/SecurityHookEndpoint" --self-test
extension_identity="$(python3 -B endpoint-security/profile_signing.py \
    "$extension_profile" "$extension_id" com.apple.developer.endpoint-security.client "$staging/extension.entitlements")"
codesign --force --sign "$extension_identity" --timestamp=none --options runtime \
    --entitlements "$staging/extension.entitlements" "$extension"
codesign --verify --strict "$extension"

if [[ -z "$host_profile" ]]; then
    ditto "$extension" "$build/$extension_id.systemextension"
    printf '%s\n' "$build/$extension_id.systemextension"
    exit 0
fi

host_identity="$(python3 -B endpoint-security/profile_signing.py \
    "$host_profile" "$host_id" com.apple.developer.system-extension.install "$staging/host.entitlements")"
team_key='com.apple.developer.team-identifier'
extension_team="$(/usr/libexec/PlistBuddy -c "Print :$team_key" "$staging/extension.entitlements")"
host_team="$(/usr/libexec/PlistBuddy -c "Print :$team_key" "$staging/host.entitlements")"
if [[ "$host_team" != "$extension_team" ]]; then
    echo "The app and the extension must be signed by the same Apple Developer team." >&2
    exit 1
fi

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/SystemExtensions"
cp Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :SecurityHookPolicyPath string $policy_path" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :NSSystemExtensionUsageDescription string SecurityHook checks supported local Slack attachments before upload.' "$app/Contents/Info.plist"
cp "$host_profile" "$app/Contents/embedded.provisionprofile"
cp ../secret-guard/rules.json "$app/Contents/Resources/"
mv "$extension" "$app/Contents/Library/SystemExtensions/"
"${compiler[@]}" ./*.swift -framework SystemExtensions -o "$app/Contents/MacOS/SecurityHook"
"$app/Contents/MacOS/SecurityHook" --self-test
codesign --force --sign "$host_identity" --timestamp=none --options runtime \
    --entitlements "$staging/host.entitlements" "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$build/SecurityHook.app"
printf '%s\n' "$build/SecurityHook.app"
