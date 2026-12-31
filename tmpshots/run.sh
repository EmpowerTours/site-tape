set -x
O="$RUNNER_TEMP/out"; mkdir -p "$O"
cat tmpshots/Room3DShot.swift >> Sources/Kitchen3D.swift
cp tmpshots/Harness.swift Sources/
sed -i '' 's/ContentView(store: store)/ShotRoot()/' Sources/SiteTapeApp.swift
sed -i '' '/UIRequiredDeviceCapabilities/d' project.yml
xcodegen generate
xcodebuild -project SiteTape.xcodeproj -scheme SiteTape -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ARCHS=arm64 -derivedDataPath sim CODE_SIGNING_ALLOWED=NO build > "$O/build.txt" 2>&1 || { grep -E "error:|warning: var" "$O/build.txt" | sort -u | head -60; exit 1; }
wait
APP=$(ls -d sim/Build/Products/Debug-iphonesimulator/*.app)
xcrun simctl bootstatus "$ID" >/dev/null
xcrun simctl install "$ID" "$APP"
B=xyz.empowertours.sitetape
SIMCTL_CHILD_SHOT=pictures xcrun simctl launch "$ID" $B
D=$(xcrun simctl get_app_container "$ID" $B data)/Documents
for i in $(seq 1 60); do [ -f "$D/done" ] && break; sleep 2; done
cp "$D"/*.png "$D/log.txt" "$O/"
for s in start review-fridge review-stove review-sink editor; do
  xcrun simctl terminate "$ID" $B; SIMCTL_CHILD_SHOT=$s xcrun simctl launch "$ID" $B; sleep 7
  xcrun simctl io "$ID" screenshot --type=jpeg "$O/screen-$s.jpg"
done
rm "$O/build.txt"
