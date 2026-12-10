#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
build="$PWD/.build"
app="$build/SecurityHook.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"

python3 -B - <<'PY' > "$app/Contents/Resources/rules.json"
import re
import sys
import json

sys.path.insert(0, "../secret-guard")
from guard import RULES, MASK

json.dump({"mask": MASK, "rules": [
    {
        "label": label,
        "expression": pattern.pattern.replace(r"\Z", r"\z").replace("(?P<", "(?<"),
        "ignoreCase": bool(pattern.flags & re.IGNORECASE),
        "dotAll": bool(pattern.flags & re.DOTALL),
        "captureGroups": list(pattern.groupindex.values()),
    }
    for label, pattern in RULES
]}, sys.stdout, ensure_ascii=False)
PY

xcrun swiftc -O -module-cache-path "$build/module-cache" ./*.swift \
    -o "$app/Contents/MacOS/SecurityHook"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SecurityHook" --self-test
printf '%s\n' "$app"
