#!/bin/bash
set -euo pipefail

# Run only on the fresh simulator supplied by the CI job.
device=$(xcrun simctl list devices available -j | python3 -c '
import sys,json
print(next(d["udid"] for runtime, devices in json.load(sys.stdin)["devices"].items()
           if "iOS" in runtime for d in devices if d["name"].startswith("iPhone")))')
xcrun simctl boot "$device"
xcodebuild -quiet -project SwipewipeCleanup.xcodeproj -scheme SwipewipeCleanup \
    -configuration Debug -destination "id=$device" -derivedDataPath "$RUNNER_TEMP/smoke" \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG SIMULATOR_SMOKE' build
xcrun simctl bootstatus "$device" -b
bundle=app.local.swipewipe-cleanup
xcrun simctl install "$device" "$RUNNER_TEMP/smoke/Build/Products/Debug-iphonesimulator/SwipewipeCleanup.app"
xcrun simctl privacy "$device" grant photos "$bundle"
xcrun simctl addmedia "$device" assets/repo-banner.png assets/swipewipe-mark.png
xcrun simctl launch "$device" "$bundle"
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
for i in {1..45}; do
    if [[ -f "$data/Documents/passed" ]]; then
        sleep 2
        xcrun simctl io "$device" screenshot deck.png
        exit 0
    fi
    sleep 1
done
echo "Simulator smoke checks did not finish"
exit 1
