import SwiftUI
import simd

let presetNames = ["Pila", "Truck", "Canopy edge", "Power pole", "Road entry", "Back gap", "Corner"]

struct ContentView: View {
    @ObservedObject var store: SurveyStore
    @State private var showNames = false
    @State private var showCustom = false
    @State private var customName = ""
    @State private var showPlan = false
    @State private var showTips = false
    @State private var showAreas = false
    @State private var saveFailed = false
    @State private var showScans = false
    @State private var openScansWhenSaved = false
    @State private var showKitchen = false
    @State private var confirmKitchen = false

    var body: some View {
        ZStack {
            ARContainer(store: store)
                .ignoresSafeArea()

            if store.mode != .scan {
                Crosshair(active: store.crosshair != nil)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Picker("Mode", selection: $store.mode) {
                        ForEach(MeasureMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                    .padding(4)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .disabled(store.isSavingScan)

                    // Indoors: plan a kitchen or a bathroom. It needs the camera for its own room
                    // scan, so the outdoor session stops while it is open.
                    Button {
                        if store.currentPins.isEmpty && store.draftCorners.isEmpty {
                            openKitchen()
                        } else {
                            confirmKitchen = true
                        }
                    } label: {
                        Text("Rooms")
                            .font(.footnote.weight(.semibold))
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .disabled(store.isScanning || store.isSavingScan)
                    .accessibilityLabel("Kitchen and bathroom planner")
                }

                switch store.mode {
                case .tape: readout
                case .area: areaReadout
                case .scan:
                    scanReadout
                    if store.isScanning {
                        ScanMiniMap(cells: store.scanCoverage, cell: store.scanBuilder.coverageCell, path: store.scanPath)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                if store.mode != .scan {
                    scanWhileMeasuring
                }
                if !store.diagnostics.isEmpty {
                    Text(store.diagnostics)
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .foregroundStyle(.white)
                }
                if let site = store.relocalizingSite {
                    VStack(spacing: 6) {
                        Text("Looking for the site of \(site)")
                            .font(.footnote.weight(.semibold))
                        Text("Stand where that scan was made and point at the same ground, slowly.")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                        if let message = store.trackingMessage, message.hasPrefix("AR stopped") {
                            Text(message)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        Button("Start fresh instead") { store.startFresh() }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                            .controlSize(.small)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else if let message = store.trackingMessage {
                    Text(message)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.black)
                }
                Spacer()
                switch store.mode {
                case .tape: controls
                case .area: areaControls
                case .scan: scanControls
                }
            }
            .padding()
        }
        .confirmationDialog("Name this pin", isPresented: $showNames, titleVisibility: .visible) {
            ForEach(presetNames, id: \.self) { name in
                Button(name) { drop(name) }
            }
            Button("Custom name…") { customName = ""; showCustom = true }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Custom name", isPresented: $showCustom) {
            TextField("e.g. Gate", text: $customName)
            Button("Drop pin") { drop(customName) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showPlan) { PlanView(store: store) }
        .sheet(isPresented: $showTips) { TipsView() }
        .sheet(isPresented: $showAreas) { AreasView(store: store) }
        .sheet(isPresented: $showScans) { ScansView(store: store) }
        .fullScreenCover(isPresented: $showKitchen, onDismiss: { store.startFresh() }) {
            KitchensScreen()
                .preferredColorScheme(.dark)
        }
        .confirmationDialog("Open the kitchen and bathroom planner?", isPresented: $confirmKitchen, titleVisibility: .visible) {
            Button("Open Rooms") { openKitchen() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This ends the current measuring session. Saved pins and areas are kept, but new pins will not line up with them, and an unfinished area is dropped.")
        }
        .onChange(of: store.mode) { _, mode in
            if mode != .area { store.stopTrace() }
        }
        .onChange(of: store.isSavingScan) { _, saving in
            if !saving && openScansWhenSaved {
                openScansWhenSaved = false
                if store.scanError == nil { showScans = true }
            }
        }
        .alert("Scan", isPresented: Binding(get: { store.scanError != nil }, set: { if !$0 { store.scanError = nil } })) {
            if store.hasUnsavedScan {
                Button("Try again") { openScansWhenSaved = true; store.retrySaveScan() }
                Button("Discard scan", role: .destructive) { store.discardUnsavedScan() }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(store.scanError ?? "")
        }
        .alert("Could not save the area", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your corners are still here. Free some storage on the phone and tap Save again.")
        }
    }

    private func drop(_ name: String) {
        if store.dropPin(named: name) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private var readout: some View {
        VStack(spacing: 4) {
            if let c = store.crosshair {
                if let o = store.origin {
                    let d = horizontalDistance(o.position, c)
                    let dh = c.y - o.y
                    Text(String(format: "%.2f m", d))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("from \(o.name) · height \(String(format: "%+.2f", dh)) m")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Drop your first pin")
                        .font(.title3.weight(.semibold))
                }
            } else {
                Text("Point at the ground")
                    .font(.title3.weight(.semibold))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: scanning in any mode

    /// In Tape and Area: start a scan, or show the running one with Stop, so
    /// the 3D is recorded while pads are measured.
    @ViewBuilder private var scanWhileMeasuring: some View {
        if store.isScanning, let start = store.scanStartedAt {
            HStack(spacing: 10) {
                Circle().fill(.red).frame(width: 10, height: 10)
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text("Scanning \(clock(context.date.timeIntervalSince(start)))").monospacedDigit()
                }
                Text("\(store.scanPointCount.formatted()) pts").foregroundStyle(.secondary).monospacedDigit()
                Button("Stop") {
                    openScansWhenSaved = true
                    store.stopScan()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
        } else if store.isSavingScan {
            ProgressView("Saving the scan…")
                .font(.footnote)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
        } else if store.depthAvailable && !store.isRelocalizing && !store.hasUnsavedScan {
            Button {
                store.startScan()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } label: {
                Label("Also scan the 3D while measuring", systemImage: "record.circle")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.teal)
            .controlSize(.small)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }

    private func openKitchen() {
        store.stopTrace()
        store.setTorch(false, byUser: false)
        store.session?.pause()
        showKitchen = true
    }

    // MARK: scan mode

    private var scanReadout: some View {
        VStack(spacing: 4) {
            if !store.depthAvailable {
                Text("Scan needs a phone with LiDAR")
                    .font(.title3.weight(.semibold))
            } else if store.isSavingScan {
                ProgressView("Saving the scan…")
            } else if store.isScanning, let start = store.scanStartedAt {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(clock(context.date.timeIntervalSince(start)))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Text("\(store.scanPointCount.formatted()) points · \(String(format: "%.0f", store.scanWalkedMetres)) m walked")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if store.scanFull {
                    Text("This scan is full. Tap Stop, then start another for the next section.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            } else {
                Text("Tap Start, then walk slowly")
                    .font(.title3.weight(.semibold))
                Text("Ground, grass, rocks and slopes within about 5 m are captured")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var scanControls: some View {
        HStack(spacing: 12) {
            Button {
                if store.isScanning {
                    openScansWhenSaved = true
                    store.stopScan()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    store.startScan()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } label: {
                Label(store.isScanning ? "Stop" : "Start scan",
                      systemImage: store.isScanning ? "stop.circle.fill" : "record.circle")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.isScanning ? .red : .teal)
            .disabled(!store.depthAvailable || store.isSavingScan || store.hasUnsavedScan || store.isRelocalizing)

            if Torch.available {
                Button { store.setTorch(!store.torchOn, byUser: true) } label: {
                    Label("Light", systemImage: store.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .tint(store.torchOn ? Color.yellow : nil)
            }

            Button { showScans = true } label: {
                Label("Scans", systemImage: "cube.transparent")
            }
            .disabled(store.isScanning)

            Button { showTips = true } label: {
                Image(systemName: "questionmark.circle")
            }
            .accessibilityLabel("Tips")
        }
        .labelStyle(AdaptiveLabelStyle())
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: area mode

    private var areaReadout: some View {
        let corners = store.draftCorners
        let nextSide: Float? = {
            guard let c = store.crosshair, let last = corners.last else { return nil }
            return simd_distance(last, c)
        }()
        return VStack(spacing: 4) {
            if corners.count >= 3 {
                Text(String(format: "%.2f m²", surfaceArea(corners)))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("\(corners.count) corners · \(String(format: "%.2f", perimeter(corners))) m around")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if outlineCrossesItself(corners) {
                    Text("Lines cross. Undo and add the corners in order around the edge.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                } else if slopeChangesInside(corners) {
                    Text("The slope changes inside this outline, so it reads low. Save each stretch as its own area.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else if let nextSide {
                    Text(String(format: "next side %.2f m · tap Save when done", nextSide))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if store.tracing {
                Text("Tracing: walk slowly along the edge with the crosshair on it. Tap Stop at the end.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            if corners.isEmpty {
                Text(store.crosshair == nil ? "Point at the ground" : "Aim at the first corner")
                    .font(.title3.weight(.semibold))
                Text("Walk around the edge and add each corner in order")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if corners.count < 3 {
                if let nextSide {
                    Text(String(format: "%.2f m", nextSide))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Text("\(corners.count) of at least 3 corners")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var areaControls: some View {
        HStack(spacing: 10) {
            Button { store.undoCorner() } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(store.draftCorners.isEmpty)

            Button {
                if store.addCorner() {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } label: {
                Label("Corner", systemImage: "plus.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.yellow)
            .foregroundStyle(.black)
            .disabled(store.crosshair == nil || store.isRelocalizing || store.tracing)

            Button {
                if store.tracing {
                    store.stopTrace()
                } else {
                    store.startTrace()
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } label: {
                Label(store.tracing ? "Stop" : "Trace", systemImage: store.tracing ? "stop.fill" : "scribble.variable")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.tracing ? .red : .orange)
            .disabled((store.crosshair == nil && !store.tracing) || store.isRelocalizing)

            Button {
                if store.finishArea() {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    showAreas = true
                } else {
                    saveFailed = true
                }
            } label: {
                Label("Save", systemImage: "checkmark.circle.fill")
            }
            .tint(.green)
            .disabled(store.draftCorners.count < 3)

            if Torch.available {
                Button { store.setTorch(!store.torchOn, byUser: true) } label: {
                    Label("Light", systemImage: store.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .tint(store.torchOn ? Color.yellow : nil)
            }

            Button { showAreas = true } label: {
                Label("Areas", systemImage: "list.bullet.rectangle")
            }

        }
        .labelStyle(AdaptiveLabelStyle())
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { store.undo() } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(store.currentPins.isEmpty)

            Button { showNames = true } label: {
                Label("Drop pin", systemImage: "mappin.and.ellipse")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(store.crosshair == nil)

            if Torch.available {
                Button { store.setTorch(!store.torchOn, byUser: true) } label: {
                    Label("Light", systemImage: store.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .tint(store.torchOn ? Color.yellow : nil)
            }

            Button { showPlan = true } label: {
                Label("Plan", systemImage: "square.grid.3x3")
            }

            Button { showTips = true } label: {
                Image(systemName: "questionmark.circle")
            }
            .accessibilityLabel("Tips")
        }
        .labelStyle(AdaptiveLabelStyle())
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Icon-only for the small buttons, icon + title for the main one.
struct AdaptiveLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 2) {
            configuration.icon
            configuration.title.font(.caption2)
        }
    }
}

struct Crosshair: View {
    let active: Bool
    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 2).frame(width: 36, height: 36)
            Rectangle().frame(width: 2, height: 54)
            Rectangle().frame(width: 54, height: 2)
        }
        .foregroundStyle(active ? Color.orange : Color.white.opacity(0.6))
        .shadow(radius: 2)
    }
}

struct TipsView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("How to measure") {
                    Text("Move the phone slowly until the crosshair turns orange.")
                    Text("Aim at the ground at the base of each thing (the foot of the pila, under the truck's bumper, the ground below the canopy edge) and tap Drop pin.")
                    Text("The big number is the distance across the ground from the last pin, or from any pin you choose on the Plan screen.")
                }
                Section("Measure an area (m²)") {
                    Text("Switch to Area at the top. Walk around the edge of the finished work and tap Add corner at each corner, in order, without skipping across.")
                    Text("The yellow lines show the outline. After three corners the big number is the area in square metres.")
                    Text("Tap Save to keep it. The Areas screen lists every saved area with its date, adds them up, and multiplies by your price per m².")
                    Text("For a curved edge, tap Trace and walk slowly along it with the crosshair on the edge: a point is added every 30 cm. Tap Stop at the next straight part, then go on with Corner. Or add a Corner every metre along the curve.")
                    Text("Tap \"Also scan the 3D while measuring\" to record the scan at the same time; the pads then show on that scan by themselves.")
                    Text("To fix a saved area later, open a scan of it, choose Edit, tap the area, then tap where the real edge is.")
                    Text("For a long street, measure it in pieces of about 20 m and save each one. Short pieces drift less, and the app adds them up.")
                    Text("Where the street changes steepness, end one area and start the next at that line.")
                    Text("The area follows the slope of the ground, so a street going uphill measures as the surface that was really poured.")
                }
                Section("Scan the ground, rocks and slopes") {
                    Text("Switch to Scan and tap Start. Walk slowly with the phone pointed at the ground 1 to 4 m ahead. The coloured mesh shows what has been captured; the small map shows where you have been.")
                    Text("The LiDAR reaches about 5 m. For a wide street or a lot, walk back and forth in strips.")
                    Text("On a hill, scan in strips from the bottom up and sweep the phone over rocks from several sides.")
                    Text("Grass is scanned at its top, not the soil under it.")
                    Text("Tap Stop to save. Long walks drift, so scan big sites in sections of about 20 to 30 m.")
                    Text("Pads measured in Area mode before you close the app are drawn on that session's scans. Older pads can be placed on a scan from its Place pads tool.")
                    Text("To come back to a site another day, open its scan and choose Continue this site. Stand where that scan was made; once the app recognises the place, new pads and scans line up with the old ones.")
                }
                Section("Getting good numbers") {
                    Text("Walk slowly and keep the camera on the ground as you go. Fast turns make the measurements drift.")
                    Text("Check the drift: at the end, walk back to your first pin and aim at it. A good walk reads under about 0.2 m.")
                    Text("If the app is closed or interrupted, start a New session. Pins from different sessions can't be measured against each other.")
                }
                Section("At night") {
                    Text("The light turns on by itself when it gets dark. Tap Light to switch it on or off.")
                    Text("The light reaches about 3 to 5 m. Walk up to each thing and drop the pin at your feet instead of aiming from far away.")
                    Text("Keep the camera on the lit ground while you walk between points. If the screen says \"Too dark\", stop, point at the ground close to you, and wait for the crosshair to turn orange.")
                    Text("The light uses battery and the phone may get warm. Start with a full charge.")
                }
                Section("Send the results") {
                    Text("Open Plan, then Export. Send the JSON and the plan picture to Claude.")
                }
            }
            .navigationTitle("Tips")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

func clock(_ seconds: TimeInterval) -> String {
    let n = max(0, Int(seconds))
    return String(format: "%d:%02d", n / 60, n % 60)
}

/// Small top-down map shown while scanning: covered ground in teal, the walk in yellow.
struct ScanMiniMap: View {
    let cells: [SIMD2<Int32>]
    let cell: Float
    let path: [SIMD3<Float>]

    var body: some View {
        Canvas { ctx, size in
            var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
            var hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
            for c in cells {
                let p = SIMD2<Float>(Float(c.x), Float(c.y)) * cell
                lo = simd_min(lo, p)
                hi = simd_max(hi, p + cell)
            }
            for p in path {
                lo = simd_min(lo, SIMD2(p.x, p.z))
                hi = simd_max(hi, SIMD2(p.x, p.z))
            }
            guard lo.x <= hi.x else { return }
            let span = Double(max(hi.x - lo.x, hi.y - lo.y, 4))
            let s = (min(Double(size.width), Double(size.height)) - 10) / span
            let ox = (Double(size.width) - Double(hi.x - lo.x) * s) / 2
            let oz = (Double(size.height) - Double(hi.y - lo.y) * s) / 2
            func pt(_ x: Float, _ z: Float) -> CGPoint {
                CGPoint(x: ox + Double(x - lo.x) * s, y: oz + Double(z - lo.y) * s)
            }
            let side = max(1, Double(cell) * s)
            var covered = Path()
            for c in cells {
                let o = pt(Float(c.x) * cell, Float(c.y) * cell)
                covered.addRect(CGRect(x: o.x, y: o.y, width: side, height: side))
            }
            ctx.fill(covered, with: .color(.teal.opacity(0.8)))
            if path.count > 1 {
                var walk = Path()
                walk.move(to: pt(path[0].x, path[0].z))
                for p in path.dropFirst() { walk.addLine(to: pt(p.x, p.z)) }
                ctx.stroke(walk, with: .color(.yellow), lineWidth: 1.5)
            }
            if let last = path.last {
                let c = pt(last.x, last.z)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(.yellow))
            }
        }
        .frame(width: 110, height: 140)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .allowsHitTesting(false)
    }
}
