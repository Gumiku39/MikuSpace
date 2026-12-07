#!/usr/bin/env bash
set -euo pipefail
mkdir -p build
xcodebuild -version
xcrun simctl list devices available -j > build/simulators.json

boot_simulator() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b
}

if (( $# == 0 )); then
  set -- iPhone
fi

for family in "$@"; do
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
  boot_simulator "$udid"
  if [[ "$family" == iPhone ]]; then
    # Install the released version and create a real completed task before updating.
    baseline=e9338fff26fcc9c061ea5cd3a994f73431fd680e
    old=$(mktemp -d)
    git fetch --no-tags --depth=1 origin "$baseline"
    git archive "$baseline" | tar -x -C "$old"
    xcodebuild -project "$old/MikuSpace.xcodeproj" -scheme MikuSpace \
      -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO \
      -derivedDataPath build/PreviousVersion test
    bundle=com.gugumiku.mikuspace
    relative="Library/Application Support/MikuSpace/space.json"
    boot_simulator "$udid"
    data_dir=$(xcrun simctl get_app_container "$udid" "$bundle" data)
    cp "$data_dir/$relative" build/history-v1.json
  fi
  xcodebuild -project MikuSpace.xcodeproj -scheme MikuSpace \
    -destination "platform=iOS Simulator,id=$udid" \
    -parallel-testing-enabled NO -derivedDataPath build/DerivedData \
    -resultBundlePath "build/$family.xcresult" test
  if [[ "$family" == iPhone ]]; then
    boot_simulator "$udid"
    data_dir=$(xcrun simctl get_app_container "$udid" "$bundle" data)
    current="$data_dir/$relative"
    python3 - build/history-v1.json "$current" <<'PYTHON'
import json
import sys
from pathlib import Path

old, new = [json.loads(Path(path).read_bytes())["data"] for path in sys.argv[1:]]
assert old["todos"] and any("completedAt" in row for row in old["todos"])
for key in ("todos", "countdowns", "footprints", "subscriptions"):
    by_id = {row["id"]: row for row in (new.get(key) or [])}
    for row in (old.get(key) or []):
        assert by_id[row["id"]] == row, (key, row["id"])
assert len(new["todos"]) > len(old["todos"]), "New build did not save alongside history"
assert not {"transactions", "categories", "monthlyBudgetCents", "merchantCategories"}.intersection(new)
print("Verified the upgrade preserves non-ledger records and removes the old ledger")
PYTHON
  fi
  xcrun simctl shutdown "$udid" || true
done

