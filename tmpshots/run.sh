set -x
O="$RUNNER_TEMP/out"; mkdir -p "$O"
cat tmpshots/Room3DShot.swift.txt >> Sources/Kitchen3D.swift
cp tmpshots/Harness.swift.txt Sources/Harness.swift
cat >> Sources/KitchenViews.swift <<'X'
struct TmpFitting: View {
    @State var plan: KitchenPlan
    var body: some View { Form { ForEach(plan.items.indices.filter { plan.items[$0].kind.isCabinetry }, id: \.self) { i in FittingSection(plan: plan, item: $plan.items[i]) } } }
}
X
cat >> Sources/Workshop.swift <<'X'
extension WorkshopScreen { var tmpStandards: some View { Form { standards } } }
X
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
cp "$D"/*.png "$D/log.txt" "$D"/sheet*.pdf "$O/"
shot() { n=$1; shift; xcrun simctl terminate "$ID" $B; env "$@" xcrun simctl launch "$ID" $B; sleep 7; xcrun simctl io "$ID" screenshot --type=jpeg "$O/screen-$n.jpg"; }
shot 3d SIMCTL_CHILD_SHOT=e SIMCTL_CHILD_TAB=3D SIMCTL_CHILD_PICK=sink
shot fitting SIMCTL_CHILD_SHOT=fitting
shot standards SIMCTL_CHILD_SHOT=standards
shot measure SIMCTL_CHILD_SHOT=measure SIMCTL_CHILD_PLAN=seen
for k in wall square counter service-drain hole service-outlet; do shot step-$k SIMCTL_CHILD_SHOT=step SIMCTL_CHILD_STEP=$k SIMCTL_CHILD_PLAN=seen; done
shot camera SIMCTL_CHILD_SHOT=camera
rm "$O/build.txt"
