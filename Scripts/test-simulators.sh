#!/usr/bin/env bash
set -euo pipefail
mkdir -p build
xcodebuild -version
xcrun simctl list devices available -j > build/simulators.json
for family in iPhone iPad; do
  udid=$(python3 - "$family" <<'PY'
import json
import re
import sys
from pathlib import Path
family = sys.argv[1]
devices = json.loads(Path("build/simulators.json").read_text())["devices"]
options = []
for runtime, entries in devices.items():
    if ".iOS-" not in runtime:
        continue
    version = tuple(map(int, re.findall(r"\d+", runtime.split(".iOS-", 1)[1])))
    for entry in entries:
        if version >= (18,) and entry["isAvailable"] and entry["name"].startswith(family):
            options.append((version, entry["name"], entry["udid"]))
if not options:
    sys.exit("No available " + family + " simulator for iOS 18 or later")
print(max(options)[2])
PY
)
  xcodebuild -project MikuSpace.xcodeproj -scheme MikuSpace \
    -destination "platform=iOS Simulator,id=$udid" \
    -parallel-testing-enabled NO -derivedDataPath build/DerivedData \
    -resultBundlePath "build/$family.xcresult" test
  xcrun simctl shutdown "$udid" || true
done
