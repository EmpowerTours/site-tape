set -x
O="$RUNNER_TEMP/out"; mkdir -p "$O"
cat tmpshots/Room3DShot.swift.txt >> Sources/Kitchen3D.swift
cp tmpshots/Harness.swift.txt Sources/Harness.swift
sed -i '' 's/ContentView(store: store)/ShotRoot()/' Sources/SiteTapeApp.swift
sed -i '' 's/@State private var tab = Tab.plan/@State private var tab = Tab(rawValue: Shots.env["TAB"] ?? "Plan") ?? .plan/; s/@State private var selection: KSelection?$/@State private var selection: KSelection? = Shots.pick/; s/@State private var editing: KSelection?$/@State private var editing: KSelection? = Shots.edit/; s/@State private var wall = 0/@State private var wall = 1/; s/@State private var opened = false/@State private var opened = Shots.env["OPEN"] != nil/' Sources/KitchenViews.swift
sed -i '' '/UIRequiredDeviceCapabilities/d' project.yml
sed -i '' 's/^\( *\)\.navigationTitle(it.wrappedValue.title)/\1.defaultScrollAnchor(Shots.anchor).navigationTitle(it.wrappedValue.title)/' Sources/KitchenViews.swift
sed -i '' 's/^\( *\)\.navigationTitle("Workshop")/\1.defaultScrollAnchor(Shots.anchor).navigationTitle("Workshop")/' Sources/Workshop.swift
xcodegen generate
xcodebuild -project SiteTape.xcodeproj -scheme SiteTape -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' ARCHS=arm64 -derivedDataPath sim CODE_SIGNING_ALLOWED=NO build > "$O/build.txt" 2>&1 || { grep -E "error:" "$O/build.txt" | sort -u | head -60; exit 1; }
APP=$(ls -d sim/Build/Products/Debug-iphonesimulator/*.app)
xcrun simctl bootstatus "$ID" >/dev/null
xcrun simctl install "$ID" "$APP"
B=xyz.empowertours.sitetape
SIMCTL_CHILD_SHOT=pictures xcrun simctl launch "$ID" $B
D=$(xcrun simctl get_app_container "$ID" $B data)/Documents
for i in $(seq 1 90); do [ -f "$D/done" ] && break; sleep 2; done
cp "$D"/*.png "$D/log.txt" "$D/sheet.pdf" "$O/"
shot() { n=$1; shift; xcrun simctl terminate "$ID" $B; env "$@" xcrun simctl launch "$ID" $B; sleep 7; xcrun simctl io "$ID" screenshot --type=jpeg "$O/screen-$n.jpg"; }
shot 3d SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_TAB=3D SIMCTL_CHILD_PICK=sink
shot 3dopen SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_TAB=3D SIMCTL_CHILD_PICK=corner SIMCTL_CHILD_OPEN=1
shot checks SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_TAB=Checks SIMCTL_CHILD_PLAN=saved
shot wall SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_TAB=Wall SIMCTL_CHILD_PICK=sink
shot edit SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_EDIT=sink SIMCTL_CHILD_PLAN=saved
shot editcorner SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_EDIT=corner
shot workshop SIMCTL_CHILD_SHOT=workshop
shot editlow SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_EDIT=base SIMCTL_CHILD_LOW=low
shot workshopmid SIMCTL_CHILD_SHOT=workshop SIMCTL_CHILD_LOW=mid
cat "$D"/same-*.txt > "$O/same.txt"
rm "$O/build.txt"
