#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build="$PWD/.build"
app="$build/SecurityHook.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :SecurityHookPolicyPath string $(cd ../secret-guard && pwd)/policy.json" "$app/Contents/Info.plist"

python3 -B ../secret-guard/check_rules.py
cp ../secret-guard/rules.json "$app/Contents/Resources/rules.json"

xcrun swiftc -O -module-cache-path "$build/module-cache" ./*.swift \
    -o "$app/Contents/MacOS/SecurityHook"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SecurityHook" --self-test
printf '%s\n' "$app"
