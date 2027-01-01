set -x
O="$RUNNER_TEMP/out"; mkdir -p "$O"
cat tmpshots/Room3DShot.swift.txt >> Sources/Kitchen3D.swift
cp tmpshots/Harness.swift.txt Sources/Harness.swift
mkdir -p UITests; cp tmpshots/UITests.swift.txt UITests/FingerTests.swift
sed -i '' 's/ContentView(store: store)/ShotRoot()/' Sources/SiteTapeApp.swift
sed -i '' 's/@State private var tab = Tab.plan/@State private var tab = Tab(rawValue: Shots.env["TAB"] ?? "Plan") ?? .plan/; s/@State private var selection: KSelection?$/@State private var selection: KSelection? = Shots.pick/; s/@State private var editing: KSelection?$/@State private var editing: KSelection? = Shots.edit/; s/@State private var wall = 0/@State private var wall = Int(Shots.env["WALL"] ?? "1") ?? 1/; s/@State private var opened = false/@State private var opened = Shots.env["OPEN"] != nil/; s/@State private var stretching = false/@State private var stretching = Shots.env["STRETCH"] != nil/' Sources/KitchenViews.swift
sed -i '' '/UIRequiredDeviceCapabilities/d' project.yml
sed -i '' 's/^\( *\)\.navigationTitle(it.wrappedValue.title)/\1.defaultScrollAnchor(Shots.anchor).navigationTitle(it.wrappedValue.title)/' Sources/KitchenViews.swift
sed -i '' 's/private var standards: some View/var standards: some View/' Sources/Workshop.swift
cat >> project.yml <<'Y'
  FingerTests:
    type: bundle.ui-testing
    platform: iOS
    sources: [UITests]
    dependencies:
      - target: SiteTape
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: xyz.empowertours.sitetape.fingers
        GENERATE_INFOPLIST_FILE: YES
schemes:
  Fingers:
    build:
      targets: {SiteTape: all, FingerTests: [test]}
    test:
      targets: [FingerTests]
Y
xcodegen generate
xcodebuild -project SiteTape.xcodeproj -scheme Fingers -configuration Debug -sdk iphonesimulator -destination "id=$ID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO build-for-testing > "$O/build.txt" 2>&1 || { grep -E "error:" "$O/build.txt" | sort -u | head -60; exit 1; }
grep -E "warning:.*(StretchScreen|WallCabinets|Kitchen3D|KitchenViews)" "$O/build.txt" | sort -u | head
APP=$(ls -d sim/Build/Products/Debug-iphonesimulator/SiteTape.app)
xcrun simctl bootstatus "$ID" >/dev/null
xcrun simctl install "$ID" "$APP"
B=xyz.empowertours.sitetape
SIMCTL_CHILD_SHOT=pictures xcrun simctl launch "$ID" $B
D=$(xcrun simctl get_app_container "$ID" $B data)/Documents
for i in $(seq 1 60); do [ -f "$D/done" ] && break; sleep 2; done
cp "$D"/*.png "$D/log.txt" "$D"/sheet*.pdf "$O/"
shot() { n=$1; shift; xcrun simctl terminate "$ID" $B; env "$@" xcrun simctl launch "$ID" $B; sleep 6; xcrun simctl io "$ID" screenshot --type=png "$O/screen-$n.png"; }
shot item-low SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_PLAN=wall SIMCTL_CHILD_EDIT=wallCabinet SIMCTL_CHILD_LOW=low
shot item-mid SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_PLAN=wall SIMCTL_CHILD_EDIT=fridge SIMCTL_CHILD_LOW=low
export TEST_RUNNER_OUT="$O"
xcodebuild -project SiteTape.xcodeproj -scheme Fingers -destination "id=$ID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO test-without-building > "$O/test.txt" 2>&1; echo "tests $?"
grep -E "error:|Test Case|Executed" "$O/test.txt" | head -40
cat "$O"/ui-*.txt
rm "$O/build.txt" "$O/test.txt"
