import SwiftUI
import simd

// MARK: number entry

/// A number typed in centimetres (or any unit) that edits a value held in
/// another unit. Updates as you type; a comma works as the decimal point.
struct NumberField: View {
    let label: String
    @Binding var value: Double
    var unit = "cm"
    /// Value units per typed unit: 10 for cm over mm.
    var factor = 10.0
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("0", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .frame(maxWidth: 110)
                Text(unit).foregroundStyle(.secondary)
            }
        }
        .onAppear { text = Self.show(value / factor) }
        .onChange(of: text) { _, new in
            // Showing a size rounds it: only what somebody types may change it, or count as measured.
            guard focused || new != Self.show(value / factor) else { return }
            // Typing the number that was already there counts too: somebody has just said it is right.
            if let v = Self.parse(new), focused || abs(v * factor - value) > 0.01 { value = v * factor }
        }
        .onChange(of: value) { _, new in
            if !focused { text = Self.show(new / factor) }
        }
    }

    static func show(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return abs(r - r.rounded()) < 0.05 ? String(Int(r.rounded())) : String(format: "%.1f", r)
    }

    static func parse(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return v
    }
}

// MARK: list of kitchens

struct KitchensScreen: View {
    @StateObject private var kitchens = KitchenStore()
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []
    @State private var showScan = false
    @State private var showNew = false
    @State private var showSketch = false
    @State private var showPhotoDesign = false
    @State private var notice: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if kitchens.plans.isEmpty {
                    Section {
                        Text("No rooms yet. Scan a kitchen or bathroom, or type its size, then place cabinets, appliances and fixtures to the centimetre.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(kitchens.plans) { plan in
                        NavigationLink(value: plan.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plan.name).font(.headline)
                                Text(summary(plan)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for id in offsets.map({ kitchens.plans[$0].id }) { kitchens.delete(id) }
                    }
                }
                Section {
                    Button {
                        showScan = true
                    } label: {
                        Label("Scan the room", systemImage: "camera.viewfinder")
                    }
                    .disabled(!RoomScan.isSupported)
                    Button {
                        showNew = true
                    } label: {
                        Label("Type the room's size", systemImage: "ruler")
                    }
                    Button {
                        showSketch = true
                    } label: {
                        Label("Photo of a drawing", systemImage: "doc.viewfinder")
                    }
                    Button {
                        showPhotoDesign = true
                    } label: {
                        Label("Design on a photo of the room", systemImage: "photo.artframe")
                    }
                } footer: {
                    Text(RoomScan.isSupported
                         ? "A scan gets the shape of the room to within a few cm. Cabinets need millimetres, so type each wall's length from a tape or laser afterwards."
                         : "Room scanning needs a phone with LiDAR. You can still type the room's size.")
                }
                if !kitchens.saved {
                    Section {
                        Text("Could not save. Free some space on the phone.")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Kitchens and bathrooms")
            .navigationDestination(for: UUID.self) { id in
                KitchenEditor(kitchens: kitchens, planID: id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .fullScreenCover(isPresented: $showScan) {
            RoomScanScreen { result in
                showScan = false
                if let result { use(result) }
            }
        }
        .sheet(isPresented: $showNew) {
            NewRoomSheet { plan in
                let id = kitchens.add(plan)
                path = [id]
            }
        }
        .sheet(isPresented: $showPhotoDesign) { RenderScreen(plan: nil) }
        .sheet(isPresented: $showSketch) {
            SketchImportScreen { plan in
                showSketch = false
                if let plan {
                    let id = kitchens.add(plan)
                    path = [id]
                }
            }
        }
        .alert("Room scan", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    private func summary(_ plan: KitchenPlan) -> String {
        var parts: [String] = [plan.roomType.label]
        if plan.closed { parts.append(String(format: "%.1f m²", plan.floorSquareMetres)) }
        parts.append("\(plan.wallCount) wall\(plan.wallCount == 1 ? "" : "s")")
        parts.append("\(plan.items.count) item\(plan.items.count == 1 ? "" : "s")")
        let errors = plan.issues().filter { $0.level == .error }.count
        if errors > 0 { parts.append("\(errors) error\(errors == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private func use(_ scan: RoomScanResult) {
        var built = KitchenPlan.fromScan(name: "Kitchen", walls: scan.walls, ceiling: scan.ceiling,
                                         openings: scan.openings, objects: scan.objects)
        built.plan.name = built.plan.roomType.label
        guard built.plan.wallCount >= 1 else {
            notice = "The scan found no walls that could be joined. Scan again, or type the room's size."
            return
        }
        var plan = built.plan
        // Scans come out a degree or two off square; most rooms are meant to be square.
        plan.squareUp(within: 6)
        let id = kitchens.add(plan)
        var notes: [String] = []
        if built.wallsUsed < scan.walls.count {
            notes.append("\(scan.walls.count - built.wallsUsed) scanned wall(s) did not join the others and were left out.")
        }
        if built.dropped > 0 {
            notes.append("\(built.dropped) door, window or appliance was too far from any wall and was left out.")
        }
        if !plan.closed { notes.append("The walls do not close into a full room, so only the scanned run is shown.") }
        if !notes.isEmpty { notice = notes.joined(separator: " ") }
        path = [id]
    }
}

/// A room from typed sizes: a rectangle, an L, or a single wall.
struct NewRoomSheet: View {
    enum RoomShape: String, CaseIterable, Identifiable {
        case rectangle = "Rectangle", ell = "L shape", wall = "One wall"
        var id: String { rawValue }
    }

    let onCreate: (KitchenPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var roomType = KRoomType.kitchen
    @State private var shape = RoomShape.rectangle
    @State private var width = 3000.0
    @State private var depth = 2400.0
    @State private var notchWidth = 1200.0
    @State private var notchDepth = 1000.0
    @State private var ceiling = 2400.0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Room", selection: $roomType) {
                        ForEach(KRoomType.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField(roomType.label, text: $name)
                    Picker("Shape", selection: $shape) {
                        ForEach(RoomShape.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    NumberField(label: shape == .wall ? "Wall length" : "Width (wall 1)", value: $width)
                    if shape != .wall { NumberField(label: "Depth", value: $depth) }
                    if shape == .ell {
                        NumberField(label: "Cut-out width", value: $notchWidth)
                        NumberField(label: "Cut-out depth", value: $notchDepth)
                    }
                    NumberField(label: "Ceiling height", value: $ceiling)
                } footer: {
                    if shape == .ell {
                        Text("The cut-out is the corner missing from the rectangle, opposite where wall 1 starts.")
                    }
                }
                Section {
                    KitchenPlanCanvas(plan: preview, selected: nil, flagged: [], dark: true, zoom: 1, pan: .zero)
                        .frame(height: 220)
                }
            }
            .navigationTitle("New room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        onCreate(preview)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }

    private var valid: Bool {
        if width < 300 || ceiling < 1500 { return false }
        if shape != .wall && depth < 300 { return false }
        if shape == .ell && (notchWidth < 10 || notchDepth < 10 || notchWidth > width - 100 || notchDepth > depth - 100) { return false }
        return true
    }

    private var preview: KitchenPlan {
        var corners: [P2]
        var closed = true
        switch shape {
        case .rectangle:
            corners = [P2(0, 0), P2(width, 0), P2(width, depth), P2(0, depth)]
        case .ell:
            corners = [P2(0, 0), P2(width, 0), P2(width, depth - notchDepth),
                       P2(width - notchWidth, depth - notchDepth), P2(width - notchWidth, depth), P2(0, depth)]
        case .wall:
            corners = [P2(0, 0), P2(width, 0)]
            closed = false
        }
        var plan = KitchenPlan(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? roomType.label : name, corners: corners, closed: closed)
        plan.roomType = roomType
        plan.ceiling = ceiling
        var lengths: [Double?] = []
        for w in 0..<plan.wallCount { lengths.append(plan.wallLength(w)) }
        plan.typed = lengths
        return plan
    }
}

// MARK: editor

struct KitchenEditor: View {
    @ObservedObject var kitchens: KitchenStore
    let planID: UUID

    var body: some View {
        if let i = kitchens.index(of: planID) {
            KitchenEditorBody(plan: $kitchens.plans[i], addPlan: { _ = kitchens.add($0) },
                              addPicture: { id, picture in
                                  if let j = kitchens.index(of: id) {
                                      kitchens.plans[j].pictures = (kitchens.plans[j].pictures ?? []) + [picture]
                                  }
                              })
        } else {
            Text("This room was deleted.").foregroundStyle(.secondary)
        }
    }
}

private struct KitchenEditorBody: View {
    enum Tab: String, CaseIterable, Identifiable {
        case plan = "Plan", wall = "Wall", space = "3D", checks = "Checks", list = "List"
        var id: String { rawValue }
    }

    @Binding var plan: KitchenPlan
    /// Saves a proposed layout as a room of its own.
    let addPlan: (KitchenPlan) -> Void
    /// Adds a kept picture to a room saved earlier.
    let addPicture: (UUID, KPicture) -> Void
    @State private var showArrange = false
    @State private var showRender = false
    @State private var showWalk = false
    @State private var showTiles = false
    @State private var showDrawing = false
    @State private var showRescan = false
    @State private var rescanned: KitchenPlan?
    @State private var savedNote: String?
    /// The room as it was before something in it was moved to make room, to go back to.
    @State private var before: KitchenPlan?
    @State private var opened = false
    @State private var tab = Tab.plan
    @State private var wall = 0
    @State private var selection: KSelection?
    @State private var editing: KSelection?
    @State private var zoom = 1.0
    @State private var zoomStart = 1.0
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var dragged: KItem?
    @State private var dragOrigin: KItem?
    @State private var dragMode = 0          // 0 undecided, 1 pan, 2 item
    // Moving and stretching on a wall with the fingers.
    @State private var stretching = false
    @State private var depthMode = false
    @State private var magnet = true
    @State private var catches: [KCatch] = []
    @State private var hand = Hand()
    @State private var wallZoom = 1.0
    @State private var wallPan = CGSize.zero
    @AppStorage("lengthUnit") private var unitName = KLengthUnit.cm.rawValue
    /// The room before each change, to go back to, and after each one taken back.
    @State private var undone: [KitchenPlan] = []
    @State private var history: [KitchenPlan] = []
    /// Changes made in one sheet are one step, whatever was typed on the way.
    @State private var sheetKept = false
    @State private var stepping = false
    @State private var showLength = false
    @State private var lengthText = ""
    @State private var showRename = false
    @State private var nameText = ""
    @State private var showCeiling = false
    @State private var ceilingText = ""
    @State private var shareItems: [URL] = []
    @State private var showCatalog = false
    @State private var showOwn = false
    @State private var showWorkshop = false
    @State private var showLook = false
    @State private var showMeasure = false
    @State private var showShare = false
    @State private var exportError: String?

    /// The plan as drawn: with the item under the finger where the finger is.
    private var shown: KitchenPlan {
        guard let dragged, let i = plan.items.firstIndex(where: { $0.id == dragged.id }) else { return plan }
        var p = plan
        p.items[i] = dragged
        return p
    }

    /// What the fingers have hold of, and where they took it.
    private struct Hand {
        var origin: KItem?
        var hold: KHold?
        var from: [P2] = []
        var points: [CGPoint] = []
        var scale = 1.0
        /// They move the drawing, not anything on it.
        var view = false
        var zoom = 1.0
        var pan = CGSize.zero
    }

    private var unit: Binding<KLengthUnit> {
        Binding(get: { KLengthUnit(rawValue: unitName) ?? .cm }, set: { unitName = $0.rawValue })
    }

    private var currentWall: Int { min(max(wall, 0), max(plan.wallCount - 1, 0)) }

    var body: some View {
        let issues = shown.issues()
        let flagged = Set(issues.filter { $0.level != .note }.flatMap(\.items))
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { t in
                    Text(label(t, issues)).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 6)

            // The two things most often wanted next, in plain sight instead of only in the menu.
            if tab == .plan {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button { showMeasure = true } label: { Label("Measure", systemImage: "ruler") }
                        Button { showDrawing = true } label: { Label("Add a drawing", systemImage: "doc.viewfinder") }
                        Button { showOwn = true } label: { Label("Something I own", systemImage: "camera.viewfinder") }
                        if plan.roomType != .other {
                            Button { showArrange = true } label: { Label("Generate a design", systemImage: "wand.and.stars") }
                        }
                        if !plan.madePieces.isEmpty {
                            Button { showLook = true } label: { Label("Look and hardware", systemImage: "paintpalette") }
                        }
                        if Catalog.shared != nil {
                            Button { showCatalog = true } label: { Label("Store products", systemImage: "cart") }
                        }
                        Button { showTiles = true } label: { Label("Tiles", systemImage: "square.grid.3x3") }
                        Button { showRender = true } label: { Label("Render to scale", systemImage: "photo.artframe") }
                        Button { showWalk = true } label: { Label("Walk through", systemImage: "figure.walk") }
                        Button { showWorkshop = true } label: { Label("Workshop sheet", systemImage: "hammer") }
                    }
                    .padding(.horizontal)
                }
                .buttonStyle(.bordered)
                .font(.footnote)
                .padding(.bottom, 6)
            }

            switch tab {
            case .plan: planTab(flagged)
            case .wall: wallTab(flagged, issues)
            case .space: spaceTab(issues)
            case .checks: checksTab(issues)
            case .list: listTab
            }
        }
        .navigationTitle(plan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { step(back: true) } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(history.isEmpty)
                    .accessibilityLabel("Undo")
                Button { step(back: false) } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(undone.isEmpty)
                    .accessibilityLabel("Redo")
                roomMenu
            }
        }
        .onChange(of: plan) { old, _ in remember(old) }
        .onChange(of: inSheet) { _, open in if !open { sheetKept = false } }
        // The view is only held still for something on a wall, and only where that was asked for.
        .onChange(of: tab) { _, _ in stretching = false; letGo() }
        .onChange(of: selection) { _, _ in if onWall(nil) == nil { stretching = false } }
        .sheet(item: $editing) { sel in
            switch sel {
            case .item(let id): ItemSheet(plan: $plan, id: id)
            case .opening(let id): OpeningSheet(plan: $plan, id: id)
            case .service(let id): ServiceSheet(plan: $plan, id: id)
            }
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareItems) }
        .sheet(isPresented: $showArrange) {
            ArrangeScreen(plan: plan, onUse: { addPlan($0) }, onPicture: addPicture)
        }
        .sheet(isPresented: $showRender) {
            RenderScreen(plan: plan) { picture in plan.pictures = (plan.pictures ?? []) + [picture] }
        }
        .fullScreenCover(isPresented: $showWalk) {
            WalkScreen(plan: plan) { picture in plan.pictures = (plan.pictures ?? []) + [picture] }
        }
        .sheet(isPresented: $showTiles) { TilesScreen(plan: $plan) }
        .sheet(isPresented: $showDrawing) {
            SketchImportScreen(onto: plan) { merged in
                showDrawing = false
                if let merged { plan = merged }
            }
        }
        .fullScreenCover(isPresented: $showRescan) {
            RoomScanScreen { result in
                showRescan = false
                guard let result else { return }
                var built = KitchenPlan.fromScan(name: plan.name + " (scanned)", walls: result.walls, ceiling: result.ceiling,
                                                 openings: result.openings, objects: result.objects).plan
                guard built.wallCount >= 1 else {
                    savedNote = "The scan found no walls that could be joined. Nothing was changed. Scan again."
                    return
                }
                built.squareUp(within: 6)
                built.roomType = plan.roomType
                built.cooks = plan.cooks
                built.floorTile = plan.floorTile
                built.wallTile = plan.wallTile
                built.wallTileHeight = plan.wallTileHeight
                // Give the scan's cover time to close before the next sheet opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { rescanned = built }
            }
        }
        .sheet(item: $rescanned) { scan in
            ScanOntoDrawingSheet(scan: scan, drawing: plan) { merged in
                rescanned = nil
                if let merged {
                    addPlan(merged)
                    savedNote = "Saved as a new room, \"\(merged.name)\", with the scan's walls and this room's fixtures. This room is unchanged. Go back to the list to open the new one."
                }
            }
        }
        .alert("Room", isPresented: Binding(get: { savedNote != nil }, set: { if !$0 { savedNote = nil } })) {
            if let old = before {
                Button("Undo") { plan = old; before = nil }
            }
            Button("OK", role: .cancel) { before = nil }
        } message: {
            Text(savedNote ?? "")
        }
        .sheet(isPresented: $showCatalog) {
            CatalogSheet(room: plan.roomType) { product, readAt in addProduct(product, readAt) }
        }
        .sheet(isPresented: $showOwn) {
            OwnProductScreen(plan: plan, target: pickedItem) { found, place in useOwn(found, place) }
        }
        .sheet(isPresented: $showMeasure) { MeasureScreen(plan: $plan) }
        .sheet(isPresented: $showWorkshop) { WorkshopScreen(plan: $plan) }
        .sheet(isPresented: $showLook) { LookScreen(plan: $plan, target: nil) }
        .alert("Wall \(currentWall + 1) length", isPresented: $showLength) {
            TextField("cm", text: $lengthText).keyboardType(.decimalPad)
            Button("Set") {
                if let cm = NumberField.parse(lengthText), cm >= 1 {
                    plan.forgetLevels(wall: currentWall)
                    plan.setLength(wall: currentWall, to: cm * 10)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Measured along the wall, corner to corner, in cm. Other typed walls keep their lengths.")
        }
        .alert("Name", isPresented: $showRename) {
            TextField(plan.roomType.label, text: $nameText)
            Button("Save") {
                let t = nameText.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { plan.name = t }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Ceiling height", isPresented: $showCeiling) {
            TextField("cm", text: $ceilingText).keyboardType(.decimalPad)
            Button("Set") {
                if let cm = NumberField.parse(ceilingText), cm >= 150 { plan.record(.ceiling, cm * 10, by: .hand) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    // MARK: undo

    /// Keeps the room as it was before a change.
    private func remember(_ old: KitchenPlan) {
        if stepping { stepping = false; return }
        undone = []
        if inSheet, sheetKept { return }
        sheetKept = inSheet
        history.append(old)
        if history.count > 60 { history.removeFirst() }
    }

    private var inSheet: Bool { editing != nil || showLook || showMeasure || showWorkshop || showTiles }

    private func step(back: Bool) {
        guard let other = back ? history.popLast() : undone.popLast() else { return }
        // A finger still on a cabinet must not put it back when it lifts.
        letGo()
        if back { undone.append(plan) } else { history.append(plan) }
        guard other != plan else { return }
        stepping = true
        // Pictures are files that may be gone by now: those stay as they are.
        var next = other
        next.pictures = plan.pictures
        if next == plan { stepping = false }
        plan = next
        if let sel = selection, !plan.items.contains(where: { $0.id == sel.id }), !plan.openings.contains(where: { $0.id == sel.id }), !plan.services.contains(where: { $0.id == sel.id }) {
            selection = nil
            stretching = false
        }
    }

    // MARK: fingers on a wall

    /// The item that is picked, when it stands on the wall being looked at.
    private func onWall(_ w: Int?) -> KItem? {
        guard let id = pickedItem, let it = shown.items.first(where: { $0.id == id }), it.corner == nil, let own = it.wall, w == nil || own == w else { return nil }
        return it
    }

    private func itemOnWall(_ p: P2) -> KItem? {
        let hits = plan.items.filter { it in
            guard let span = plan.stretch(of: it, on: currentWall) else { return false }
            return p.x >= span.a && p.x <= span.b && p.y >= it.mount && p.y <= it.top
        }
        return hits.first { $0.id == pickedItem } ?? hits.max { $0.mount < $1.mount }
    }

    /// One finger on a handle pulls that edge, one on an item moves it, two stretch what is picked. On a wall's drawing,
    /// fingers on nothing move and zoom the drawing.
    private func fingers(_ phase: FingerPhase, _ lens: WallLens, drawing: Bool) {
        switch phase {
        case .down(let points):
            let mm = points.map(lens.mm), held = onWall(drawing ? currentWall : nil)
            hand = Hand(from: mm, points: points, scale: lens.scale, zoom: wallZoom, pan: wallPan)
            if points.count == 1, let at = points.first, let p = mm.first {
                if let it = held {
                    func far(_ q: P2) -> Double { let c = lens.pt(q, it.gap + it.depth); return hypot(c.x - at.x, c.y - at.y) }
                    let near = depthMode ? nil : StretchPad.handles(of: it).map { ($0.0, far($0.1)) }.min { $0.1 < $1.1 }
                    let slack = 22 / lens.scale
                    if let near, near.1 <= 24 {
                        hand.origin = it
                        hand.hold = near.0
                    } else if p.x > it.offset - slack, p.x < it.offset + it.width + slack, p.y > it.mount - slack, p.y < it.top + slack {
                        hand.origin = it
                        hand.hold = .move
                    }
                }
                if hand.origin == nil, drawing, let it = itemOnWall(p), it.kind == .wallCabinet, it.corner == nil, it.wall == currentWall {
                    // What hangs comes along at once. Anything on the floor is picked first, so a swipe does not shift a kitchen.
                    selection = .item(it.id)
                    hand.origin = it
                    hand.hold = .move
                }
            } else if points.count == 2, mm.count == 2 {
                if let it = held, it.canStretch {
                    hand.origin = it
                } else if drawing, let it = itemOnWall((mm[0] + mm[1]) / 2), it.kind == .wallCabinet, it.canStretch, it.wall == currentWall {
                    selection = .item(it.id)
                    hand.origin = it
                }
            }
            hand.view = hand.origin == nil && drawing
        case .moved(let points):
            guard points.count == hand.points.count else { return }
            if hand.view {
                moveDrawing(points)
                return
            }
            guard let origin = hand.origin else { return }
            let mm = points.map(lens.mm)
            let feel = KFeel(step: unit.wrappedValue.step, reach: magnet ? min(30, 7 / hand.scale) : 0, still: 5 / hand.scale)
            let got: KHandled
            if let hold = hand.hold, let a = hand.from.first, let b = mm.first {
                got = plan.pulled(origin, hold, by: b - a, feel: feel)
            } else if mm.count == 2, hand.from.count == 2 {
                let from = (hand.from[0], hand.from[1]), to = (mm[0], mm[1])
                got = depthMode ? plan.pinchedDepth(origin, from: from, to: to, feel: feel) : plan.pinched(origin, from: from, to: to, feel: feel)
            } else { return }
            if !got.catches.isEmpty, got.catches != catches { UISelectionFeedbackGenerator().selectionChanged() }
            catches = got.catches
            dragged = got.item
        case .up:
            if let dragged, let i = plan.items.firstIndex(where: { $0.id == dragged.id }), plan.items[i] != dragged {
                plan.items[i] = dragged
            }
            letGo()
        case .cancelled:
            letGo()
        }
    }

    private func letGo() {
        dragged = nil
        catches = []
        hand = Hand()
    }

    private func moveDrawing(_ points: [CGPoint]) {
        if points.count == 1, let a = hand.points.first, let b = points.first {
            wallPan = CGSize(width: hand.pan.width + b.x - a.x, height: hand.pan.height + b.y - a.y)
        } else if points.count == 2 {
            let was = hypot(hand.points[0].x - hand.points[1].x, hand.points[0].y - hand.points[1].y), now = hypot(points[0].x - points[1].x, points[0].y - points[1].y)
            // Fingers that start close together would zoom in leaps.
            wallZoom = min(6, max(1, hand.zoom * (1 + Double((now - was) / max(was, 60)))))
            if wallZoom == 1 { wallPan = .zero }
        }
    }

    /// A new wall cabinet, picked and ready for the fingers.
    private func addHung(_ it: KItem) {
        plan.items.append(it)
        selection = .item(it.id)
        if let w = it.wall { wall = w }
        depthMode = false
        stretching = tab == .space
    }

    /// What is wrong with an item as it is drawn now, the worst first.
    private func problems(_ id: UUID, _ issues: [KIssue]) -> [KIssue] {
        issues.filter { $0.level != .note && $0.items.contains(id) }
    }

    private func label(_ t: Tab, _ issues: [KIssue]) -> String {
        if t == .checks {
            let n = issues.filter { $0.level != .note }.count
            return n > 0 ? "Checks (\(n))" : "Checks"
        }
        return t.rawValue
    }

    private var roomMenu: some View {
        Menu {
            Button { nameText = plan.name; showRename = true } label: { Label("Rename", systemImage: "pencil") }
            Button { ceilingText = NumberField.show(plan.ceiling / 10); showCeiling = true } label: {
                Label("Ceiling height (\(cmText(plan.ceiling)))", systemImage: "arrow.up.and.down")
            }
            Picker("Room", selection: $plan.roomType) {
                ForEach(KRoomType.allCases) { Text($0.label).tag($0) }
            }
            if plan.roomType == .kitchen {
                Picker("Cooks", selection: $plan.cooks) {
                    Text("One cook (107 cm aisles)").tag(1)
                    Text("Two cooks (122 cm aisles)").tag(2)
                }
            }
            Button { plan.squareUp() } label: { Label("Square the corners", systemImage: "square.dashed") }
            if !plan.closed {
                Button { plan.flip.toggle() } label: { Label("Room is on the other side", systemImage: "arrow.left.arrow.right") }
            }
            Button { zoom = 1; pan = .zero } label: { Label("Fit the plan", systemImage: "arrow.up.left.and.arrow.down.right") }
            Button { export() } label: { Label("Share plan and list", systemImage: "square.and.arrow.up") }
            Divider()
            // The designs and their pictures are made for kitchens and bathrooms.
            if plan.roomType != .other {
                Button { showArrange = true } label: { Label("Generate a design for me", systemImage: "wand.and.stars") }
            }
            if !plan.madePieces.isEmpty {
                Button { showLook = true } label: { Label("Look and hardware", systemImage: "paintpalette") }
            }
            Button { showOwn = true } label: { Label("Something I own, from a photo", systemImage: "camera.viewfinder") }
            Button { showMeasure = true } label: { Label("Measure what is missing", systemImage: "ruler") }
            Button { showWorkshop = true } label: { Label("Workshop sheet and finding a workshop", systemImage: "hammer") }
            if plan.roomType != .other {
                Button { showRender = true } label: { Label("Render this room to scale", systemImage: "photo.artframe") }
            }
            Button { showTiles = true } label: { Label("Floor and wall tiles", systemImage: "square.grid.3x3") }
            Divider()
            Button { showDrawing = true } label: { Label("Add what is on a drawing", systemImage: "doc.viewfinder") }
            if RoomScan.isSupported {
                Button { showRescan = true } label: { Label("Scan this room for its true size", systemImage: "viewfinder") }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func export() {
        do {
            shareItems = try KitchenStore.files(for: plan)
            showShare = true
        } catch {
            exportError = error.localizedDescription
        }
    }

    // MARK: plan tab

    private func planTab(_ flagged: Set<UUID>) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                KitchenPlanCanvas(plan: shown, selected: selection, flagged: flagged, selectedWall: currentWall,
                                  dark: true, zoom: zoom, pan: pan)
                    .contentShape(Rectangle())
                    .gesture(planDrag(size: geo.size))
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { zoom = min(12, max(0.5, zoomStart * Double($0))) }
                            .onEnded { _ in zoomStart = zoom }
                    )
            }
            Divider()
            if case .item(let id) = selection, let it = shown.items.first(where: { $0.id == id }) {
                itemBar(it)
            } else if let selection {
                HStack {
                    Text(title(of: selection)).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Edit") { editing = selection }.buttonStyle(.bordered)
                }
                .padding(.horizontal).padding(.vertical, 8)
            } else {
                Text("Tap a wall to choose it, then Add. Drag an item to move it; pinch to zoom.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.vertical, 8)
            }
            addBar
        }
    }

    private func title(of sel: KSelection) -> String {
        switch sel {
        case .item(let id): return plan.items.first { $0.id == id }?.title ?? ""
        case .opening(let id):
            guard let o = plan.openings.first(where: { $0.id == id }) else { return "" }
            return "\(o.kind.label) · \(cmText(o.width)) wide · wall \(o.wall + 1)"
        case .service(let id):
            guard let s = plan.services.first(where: { $0.id == id }) else { return "" }
            return "\(s.kind.label) point · wall \(s.wall + 1) · \(cmText(s.offset)) from left"
        }
    }

    private func itemBar(_ it: KItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(it.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(it.corner.map { "\(cmText(it.width)) + \(cmText($0.length)), from the corner" }
                     ?? "\(cmText(it.width)) × \(cmText(it.depth)) × \(cmText(it.height))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let w = it.wall, let side = plan.cornerSide(it) {
                    Text("One piece in the corner of walls \(w + 1) and \(side.wall + 1)").font(.caption)
                } else if let w = it.wall, w < plan.wallCount {
                    let right = plan.wallLength(w) - it.offset - it.width
                    Text("Wall \(w + 1): \(cmText(it.offset)) from left, \(cmText(right)) from right")
                        .font(.caption.monospacedDigit())
                } else {
                    Text("Free-standing").font(.caption)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                if it.wall != nil, it.corner == nil {
                    Button { nudge(it.id, -10) } label: { Image(systemName: "arrow.left") }
                    Button { nudge(it.id, 10) } label: { Image(systemName: "arrow.right") }
                    Text("1 cm").font(.caption2).foregroundStyle(.secondary)
                }
                if it.corner == nil {
                    Button { turn(it.id, -90) } label: { Image(systemName: "rotate.left") }
                    Button { turn(it.id, 90) } label: { Image(systemName: "rotate.right") }
                }
                Spacer()
                Button("Edit") { editing = .item(it.id) }
                Button { duplicate(it.id) } label: { Image(systemName: "plus.square.on.square") }
                Button(role: .destructive) {
                    plan.items.removeAll { $0.id == it.id }
                    selection = nil
                } label: { Image(systemName: "trash") }
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal).padding(.vertical, 8)
    }

    private var addBar: some View {
        HStack(spacing: 8) {
            Menu {
                if Catalog.shared != nil {
                    Button { showCatalog = true } label: { Label("A real model from Home Depot Acapulco…", systemImage: "cart") }
                }
                Button { showOwn = true } label: { Label("Something I own: photo of its label…", systemImage: "camera.viewfinder") }
                Divider()
                ForEach(KItemKind.allCases.filter { $0.offered(in: plan.roomType) && !$0.isFurniture }) { kind in
                    Button(kind.label) { add(kind) }
                }
                Section("Furniture made to measure") {
                    ForEach(KItemKind.allCases.filter(\.isFurniture)) { kind in Button(kind.label) { add(kind) } }
                }
            } label: {
                Label(plan.wallCount > 0 ? "Add to wall \(currentWall + 1)" : "Add", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            Spacer()
            Button { zoom = min(12, zoom * 1.4); zoomStart = zoom } label: { Image(systemName: "plus.magnifyingglass") }
            Button { zoom = max(0.5, zoom / 1.4); zoomStart = zoom } label: { Image(systemName: "minus.magnifyingglass") }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal).padding(.bottom, 8)
    }

    private func add(_ kind: KItemKind) {
        var it = KItem(kind: kind, wall: kind == .island || plan.wallCount == 0 ? nil : currentWall)
        if let w = it.wall {
            it.offset = plan.nextFreeOffset(wall: w, width: it.width, mount: it.mount, height: it.height)
        } else {
            var c = P2(0, 0)
            for p in plan.corners { c += p }
            if !plan.corners.isEmpty { c /= Double(plan.corners.count) }
            it.centre = P2((c.x / 10).rounded() * 10, (c.y / 10).rounded() * 10)
        }
        if it.top > plan.ceiling && it.mount == 0 { it.height = plan.ceiling }
        plan.items.append(it)
        selection = .item(it.id)
    }

    /// The item that is picked on the plan, if one is.
    private var pickedItem: UUID? {
        if case .item(let id) = selection { return id }
        return nil
    }

    /// Something the person owns: in the place of what was drawn for it, or new at the next free place on the current wall.
    private func useOwn(_ found: ProductFinding, _ place: UUID?) {
        if let place {
            plan.replace(place, with: found)
            selection = .item(place)
            // Give the sheet time to close before saying what moved.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { makeRoom(for: place) }
            return
        }
        selection = .item(plan.add(found, wall: currentWall))
    }

    /// A sink or hob gets a cabinet as wide as its maker asks, out of what is beside it, and the person is told what changed.
    private func makeRoom(for id: UUID) {
        guard let change = plan.widening(id) else { return }
        if let changed = change.plan {
            before = plan
            plan = changed
        }
        savedNote = change.said
    }

    /// Places a catalogue product with the sizes its page publishes.
    private func addProduct(_ p: CatalogItem, _ readAt: String) {
        let kind = p.itemKind
        var it = KItem(kind: kind, wall: kind == .island || plan.wallCount == 0 ? nil : currentWall)
        if let w = p.widthMM, w > 0 { it.width = w }
        if let d = p.depthMM, d > 0 { it.depth = d }
        if let h = p.heightMM, h > 0 { it.height = h }
        let model = (p.model ?? "").trimmingCharacters(in: .whitespaces)
        it.name = model.isEmpty ? String(p.name.prefix(40)).capitalized : "\(p.brand.capitalized) \(model)"
        it.product = p.reference(readAt: readAt)
        if let w = it.wall {
            it.offset = plan.nextFreeOffset(wall: w, width: it.width, mount: it.mount, height: it.height)
        } else {
            var c = P2(0, 0)
            for q in plan.corners { c += q }
            if !plan.corners.isEmpty { c /= Double(plan.corners.count) }
            it.centre = P2((c.x / 10).rounded() * 10, (c.y / 10).rounded() * 10)
        }
        plan.items.append(it)
        selection = .item(it.id)
    }

    private func duplicate(_ id: UUID) {
        guard let src = plan.items.first(where: { $0.id == id }) else { return }
        // Of a corner cabinet, the part along its own wall.
        var copy = plan.splitCorner(src).first ?? src
        copy.id = UUID()
        copy.scanned = false
        if let w = copy.wall {
            copy.offset = plan.nextFreeOffset(wall: w, width: copy.width, mount: copy.mount, height: copy.height)
        } else {
            copy.centre += P2(200, 200)
        }
        plan.items.append(copy)
        selection = .item(copy.id)
    }

    /// Turns an item where it stands. One against a wall comes off the wall to turn.
    private func turn(_ id: UUID, _ degrees: Double) {
        guard let i = plan.items.firstIndex(where: { $0.id == id }) else { return }
        plan.items[i] = plan.turned(plan.items[i], by: degrees)
    }

    private func nudge(_ id: UUID, _ by: Double) {
        guard let i = plan.items.firstIndex(where: { $0.id == id }) else { return }
        plan.items[i].offset = ((plan.items[i].offset + by) / 10).rounded() * 10
        plan.items[i].drawSpot([.along])
    }

    /// One finger: a tap picks, a drag on an item moves it, a drag on empty
    /// floor moves the view.
    private func planDrag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                let fit = PlanFit(plan: plan, size: size, zoom: zoom, pan: panStart)
                if dragMode == 0 {
                    let travelled = hypot(g.translation.width, g.translation.height)
                    if travelled < 8 { return }
                    if let hit = itemAt(fit.mm(g.startLocation)) {
                        dragMode = 2
                        dragOrigin = hit
                        selection = .item(hit.id)
                    } else {
                        dragMode = 1
                    }
                }
                if dragMode == 1 {
                    pan = CGSize(width: panStart.width + g.translation.width, height: panStart.height + g.translation.height)
                } else if dragMode == 2, let origin = dragOrigin {
                    let delta = P2(Double(g.translation.width) / fit.scale, Double(g.translation.height) / fit.scale)
                    dragged = moved(origin, by: delta)
                }
            }
            .onEnded { g in
                let fit = PlanFit(plan: plan, size: size, zoom: zoom, pan: panStart)
                if dragMode == 0 {
                    tap(fit.mm(g.startLocation), grab: 16 / fit.scale)
                } else if dragMode == 1 {
                    panStart = pan
                } else if let dragged, let i = plan.items.firstIndex(where: { $0.id == dragged.id }) {
                    plan.items[i] = dragged
                }
                dragged = nil
                dragOrigin = nil
                dragMode = 0
            }
    }

    private func itemAt(_ p: P2) -> KItem? {
        let hits = plan.items.filter { pointInside(p, plan.outline(of: $0)) }
        if hits.isEmpty { return nil }
        if case .item(let id) = selection, let picked = hits.first(where: { $0.id == id }) { return picked }
        return hits.first(where: { $0.standsOnFloor }) ?? hits.first
    }

    /// The item moved by `delta` mm: along its wall, or freely for an island.
    /// Lands on whole centimetres, or flush against a neighbour or a wall end
    /// when it comes within 3 cm of one.
    private func moved(_ origin: KItem, by delta: P2) -> KItem {
        var it = origin
        if origin.corner != nil { return origin }   // made for its corner
        guard let w = origin.wall, w < plan.wallCount else {
            let c = origin.centre + delta
            it.centre = P2((c.x / 10).rounded() * 10, (c.y / 10).rounded() * 10)
            return it
        }
        let f = plan.frame(w)
        var x = origin.offset + simd_dot(delta, f.axis)
        x = (x / 10).rounded() * 10
        var stops: [Double] = [0, f.length - it.width]
        for other in plan.items where other.id != it.id {
            guard let span = plan.stretch(of: other, on: w) else { continue }
            let sameBand = other.mount < it.top - 1 && it.mount < other.top - 1
            if sameBand {
                stops.append(span.b)
                stops.append(span.a - it.width)
            }
        }
        for o in plan.openings where o.wall == w {
            stops.append(o.offset + o.width)
            stops.append(o.offset - it.width)
        }
        var best = 30.0
        var snapped = x
        for s in stops where abs(s - x) <= best {
            best = abs(s - x)
            snapped = s
        }
        it.offset = snapped
        if abs(snapped - origin.offset) > 0.01 { it.drawSpot([.along]) }
        return it
    }

    private func tap(_ p: P2, grab: Double) {
        // Service points and openings are small, so they win over what is behind them.
        for s in plan.services {
            if let q = plan.position(s), simd_distance(p, q) <= grab {
                selection = .service(s.id)
                wall = s.wall
                return
            }
        }
        let hits = plan.items.filter { pointInside(p, plan.outline(of: $0)) }
        if !hits.isEmpty {
            // Tapping again where two things are stacked picks the next one.
            if case .item(let id) = selection, let at = hits.firstIndex(where: { $0.id == id }) {
                selection = .item(hits[(at + 1) % hits.count].id)
            } else {
                selection = .item((hits.first(where: { $0.standsOnFloor }) ?? hits[0]).id)
            }
            return
        }
        if let near = plan.nearestWall(to: p), near.distance <= grab {
            wall = near.wall
            let f = plan.frame(near.wall)
            let along = f.along(p)
            if let o = plan.openings.first(where: { $0.wall == near.wall && along >= $0.offset && along <= $0.offset + $0.width }) {
                selection = .opening(o.id)
            } else {
                selection = nil
            }
            return
        }
        selection = nil
    }

    // MARK: wall tab

    private func wallTab(_ flagged: Set<UUID>, _ issues: [KIssue]) -> some View {
        VStack(spacing: 0) {
            if plan.wallCount == 0 {
                Text("This room has no walls.").foregroundStyle(.secondary).padding()
                Spacer()
            } else {
                HStack {
                    Button { wall = (currentWall - 1 + plan.wallCount) % plan.wallCount; selection = nil; wallZoom = 1; wallPan = .zero } label: {
                        Image(systemName: "chevron.left")
                    }
                    Spacer()
                    VStack(spacing: 2) {
                        Text("Wall \(currentWall + 1) of \(plan.wallCount)").font(.subheadline.weight(.semibold))
                        Text(lengthLine).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { wall = (currentWall + 1) % plan.wallCount; selection = nil; wallZoom = 1; wallPan = .zero } label: {
                        Image(systemName: "chevron.right")
                    }
                }
                .buttonStyle(.bordered)
                .padding(.horizontal).padding(.vertical, 6)

                GeometryReader { geo in
                    WallElevationCanvas(plan: shown, wall: currentWall, selected: selection, flagged: flagged, zoom: wallZoom, pan: wallPan)
                        .overlay {
                            WallPad(plan: shown, wall: currentWall, item: onWall(currentWall)?.id,
                                    fit: ElevationFit(length: plan.wallLength(currentWall), ceiling: plan.ceiling, size: geo.size, zoom: wallZoom, pan: wallPan),
                                    depth: depthMode, unit: unit.wrappedValue, catches: catches, live: dragged != nil,
                                    onTap: { tapElevation($0, size: geo.size) }, onPhase: { fingers($0, $1, drawing: true) })
                        }
                        .clipped()
                }
                Text(onWall(currentWall) == nil ? "Tap a cabinet to pick it. Drag moves it, two fingers stretch it. On an empty spot they move the drawing."
                     : "Drag it anywhere. Open two fingers to stretch it, or pull a white handle. Tap an empty spot to let go.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2).padding(.horizontal)
                Divider().padding(.top, 4)
                if let it = onWall(currentWall) {
                    StretchBar(plan: $plan, item: it, problems: problems(it.id, issues), depth: $depthMode, magnet: $magnet, unit: unit) { editing = .item(it.id) }
                } else if let selection {
                    HStack {
                        Text(title(of: selection)).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer()
                        Button("Edit") { editing = selection }.buttonStyle(.bordered)
                    }
                    .padding(.horizontal).padding(.top, 8)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        WallCabinetMenu(plan: plan, wall: currentWall, onAdd: addHung)
                        if wallZoom > 1 { Button { wallZoom = 1; wallPan = .zero } label: { Label("Whole wall", systemImage: "arrow.up.left.and.arrow.down.right") } }
                        Button {
                            lengthText = NumberField.show(plan.wallLength(currentWall) / 10)
                            showLength = true
                        } label: { Label("Length", systemImage: "ruler") }
                        Menu {
                            ForEach(KItemKind.allCases.filter { $0 != .island && $0.offered(in: plan.roomType) }) { kind in
                                Button(kind.label) { add(kind) }
                            }
                        } label: { Label("Item", systemImage: "plus") }
                        Menu {
                            ForEach(KOpeningKind.allCases) { kind in
                                Button(kind.label) { addOpening(kind) }
                            }
                        } label: { Label("Door / window", systemImage: "plus") }
                        Menu {
                            ForEach(KServiceKind.allCases) { kind in
                                Button(kind.label) { addService(kind) }
                            }
                        } label: { Label("Water / gas / outlet", systemImage: "plus") }
                    }
                    .buttonStyle(.bordered)
                    .padding(.horizontal).padding(.vertical, 8)
                }
            }
        }
    }

    private var lengthLine: String {
        let w = currentWall
        let typed = w < plan.typed.count && plan.typed[w] != nil
        let how = typed ? "typed" : (plan.source == "scan" ? "scanned, not yet measured" : "not typed")
        return "\(cmText(plan.wallLength(w))) (\(how))"
    }

    private func tapElevation(_ at: CGPoint, size: CGSize) {
        let w = currentWall
        let fit = ElevationFit(length: plan.wallLength(w), ceiling: plan.ceiling, size: size, zoom: wallZoom, pan: wallPan)
        let p = fit.mm(at)
        let grab = 16 / fit.scale
        for s in plan.services where s.wall == w {
            if hypot(s.offset - p.along, s.height - p.up) <= grab { selection = .service(s.id); return }
        }
        // What is drawn on top (hung highest) is tried first.
        let here = plan.items.sorted { $0.mount > $1.mount }.first { it in
            guard let span = plan.stretch(of: it, on: w) else { return false }
            return p.along >= span.a && p.along <= span.b && p.up >= it.mount && p.up <= it.top
        }
        if let it = here {
            selection = .item(it.id)
            return
        }
        if let o = plan.openings.first(where: { $0.wall == w && p.along >= $0.offset && p.along <= $0.offset + $0.width && p.up >= $0.sill && p.up <= $0.sill + $0.height }) {
            selection = .opening(o.id)
            return
        }
        selection = nil
    }

    private func addOpening(_ kind: KOpeningKind) {
        let w = currentWall
        let len = plan.wallLength(w)
        var o: KOpening
        switch kind {
        case .door: o = KOpening(kind: .door, wall: w, offset: 0, width: 800, sill: 0, height: 2000)
        case .window: o = KOpening(kind: .window, wall: w, offset: 0, width: 1000, sill: 1000, height: 1000)
        case .passage: o = KOpening(kind: .passage, wall: w, offset: 0, width: 900, sill: 0, height: 2100)
        }
        o.width = min(o.width, max(100, len))
        o.offset = (max(0, (len - o.width) / 2) / 10).rounded() * 10
        plan.openings.append(o)
        selection = .opening(o.id)
        editing = .opening(o.id)
    }

    private func addService(_ kind: KServiceKind) {
        let w = currentWall
        let height: Double
        switch kind {
        case .water: height = 500
        case .drain: height = 400
        case .gas: height = 600
        case .outlet: height = 1100
        }
        let s = KService(kind: kind, wall: w, offset: (plan.wallLength(w) / 2 / 10).rounded() * 10, height: height)
        plan.services.append(s)
        selection = .service(s.id)
        editing = .service(s.id)
    }

    // MARK: 3D tab

    private func spaceTab(_ issues: [KIssue]) -> some View {
        let held = stretching ? onWall(nil) : nil
        return VStack(spacing: 0) {
            Room3DView(plan: shown, selected: pickedItem, opened: opened, onTap: { id in
                selection = .item(id)
            }, hold: held.map { it in
                RoomHold(item: it.id, live: dragged != nil, depth: depthMode, unit: unit.wrappedValue, catches: catches,
                         onTap: { id in
                             // Another one is picked up where it stands; a tap on nothing changes nothing.
                             if let id, let other = plan.items.first(where: { $0.id == id }), other.wall != nil, other.corner == nil { selection = .item(id) }
                         },
                         onPhase: { fingers($0, $1, drawing: false) })
            })
            if let it = held {
                StretchBar(plan: $plan, item: it, problems: problems(it.id, issues), depth: $depthMode, magnet: $magnet, unit: unit) { editing = .item(it.id) }
                HStack(spacing: 8) {
                    Button { stretching = false } label: { Label("Done", systemImage: "checkmark").lineLimit(1).fixedSize() }
                        .buttonStyle(.borderedProminent)
                    Button { opened.toggle() } label: { Text(opened ? "Close doors" : "Open doors").lineLimit(1).fixedSize() }
                    WallCabinetMenu(plan: plan, wall: nil, onAdd: addHung)
                    Spacer(minLength: 0)
                }
                .buttonStyle(.bordered)
                .font(.footnote)
                .padding(.horizontal).padding(.top, 8)
                Text("The view stands still while you do this. Drag the cabinet anywhere on its wall, open two fingers to stretch it, or pull a white handle. Pale blue is air the fridge needs.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(8)
            } else {
                VStack(spacing: 8) {
                    // What is picked has lines of its own, so no button is ever squeezed by a long name.
                    if case .item(let id) = selection, let it = plan.items.first(where: { $0.id == id }) {
                        HStack(spacing: 8) {
                            Text(it.title).font(.footnote.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 8)
                            Button { editing = .item(id) } label: { Text("Details").lineLimit(1).fixedSize() }
                        }
                        if it.wall != nil, it.corner == nil {
                            HStack(spacing: 8) {
                                Button { depthMode = false; stretching = true } label: {
                                    Label(it.canStretch ? "Move and stretch" : "Move", systemImage: "hand.draw").lineLimit(1).fixedSize()
                                }
                                .tint(.teal)
                                Spacer(minLength: 0)
                            }
                        }
                        if it.corner == nil {
                            HStack(spacing: 8) {
                                Button { turn(id, -90) } label: { Image(systemName: "rotate.left") }
                                Button { turn(id, -15) } label: { Text("−15°").lineLimit(1).fixedSize() }
                                Button { turn(id, 15) } label: { Text("+15°").lineLimit(1).fixedSize() }
                                Button { turn(id, 90) } label: { Image(systemName: "rotate.right") }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button { opened.toggle() } label: {
                                Label(opened ? "Close doors" : "Open doors", systemImage: opened ? "cabinet" : "cabinet.fill").lineLimit(1).fixedSize()
                            }
                            if plan.wallCount > 0 { WallCabinetMenu(plan: plan, wall: nil, onAdd: addHung) }
                            if !plan.madePieces.isEmpty {
                                Button { showLook = true } label: { Label("Look", systemImage: "paintpalette").lineLimit(1).fixedSize() }
                            }
                            Button { showWalk = true } label: { Label("Walk through", systemImage: "figure.walk").lineLimit(1).fixedSize() }
                        }
                    }
                }
                .buttonStyle(.bordered)
                .font(.footnote)
                .padding(.horizontal)
                .padding(.top, 8)
                Text("Drag to turn the view, pinch to zoom, two fingers to move. Tap an item to pick it: the arrows turn it, and Details has its store page, price and the shop's phone. Sizes are real; something you own is drawn in its own shape, a store product with a 3D model as that model, and each made-to-measure cabinet as it is built: Open doors shows its inside.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
        }
    }

    // MARK: checks tab

    private func checksTab(_ issues: [KIssue]) -> some View {
        List {
            if issues.isEmpty {
                Section {
                    Label(plan.items.isEmpty ? "Nothing placed yet." : "No problems found.", systemImage: "checkmark.circle")
                        .foregroundStyle(plan.items.isEmpty ? Color.secondary : Color.green)
                }
            }
            let left = plan.measureTasks.filter { $0.level == .cut && !$0.isDone }.count
            if left > 0 {
                Section {
                    Button { showMeasure = true } label: { Label("\(left) \(left == 1 ? "thing" : "things") to measure before anybody cuts", systemImage: "ruler") }
                }
            }
            let narrow = plan.items.filter { plan.neededWidth($0) != nil }
            if !narrow.isEmpty {
                Section {
                    ForEach(narrow) { it in
                        if let change = plan.widening(it.id) {
                            if change.plan != nil {
                                Button { makeRoom(for: it.id) } label: { Label(change.offer, systemImage: "arrow.left.and.right") }
                            } else {
                                Text(change.offer).font(.subheadline)
                            }
                        }
                    }
                } header: {
                    Text("Make room for \(narrow.count == 1 ? narrow[0].title : "what needs a wider cabinet")")
                } footer: {
                    Text("Only made-to-measure cabinets give space, never an appliance or a cabinet whose width you typed. You can undo it.")
                }
            }
            ForEach([KIssueLevel.error, .warning, .note], id: \.rawValue) { level in
                let group = issues.filter { $0.level == level }
                if !group.isEmpty {
                    Section(heading(level, group.count)) {
                        ForEach(group) { issue in
                            Button {
                                if let first = issue.items.first {
                                    selection = .item(first)
                                    if let w = plan.items.first(where: { $0.id == first })?.wall { wall = w }
                                    tab = .plan
                                }
                            } label: {
                                Label {
                                    Text(issue.text).font(.subheadline).foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: icon(level)).foregroundStyle(levelTint(level))
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Text("Errors are things that cannot be built as drawn. Warnings and notes compare the layout with the NKBA kitchen and bathroom planning guidelines (aisles, work triangle, worktop beside the sink, cooking and fridge; clear floor at a toilet, basin, shower or bath). They are advice for a comfortable room, and the usual-code-minimum figures are the US model code's, not Mexican law. Gas, electrical and ventilation work follow the local rules and the appliance manuals, which this app does not check.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func heading(_ level: KIssueLevel, _ n: Int) -> String {
        switch level {
        case .error: return "Errors (\(n))"
        case .warning: return "Warnings (\(n))"
        case .note: return "Notes (\(n))"
        }
    }

    private func icon(_ level: KIssueLevel) -> String {
        switch level {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .note: return "info.circle"
        }
    }

    private func levelTint(_ level: KIssueLevel) -> Color {
        switch level {
        case .error: return .red
        case .warning: return .orange
        case .note: return .secondary
        }
    }

    // MARK: list tab

    private var listTab: some View {
        List {
            Section("Cabinets and appliances") {
                let rows = plan.schedule()
                if rows.isEmpty {
                    Text("Nothing placed yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text("\(row.count) ×").monospacedDigit().foregroundStyle(.secondary)
                        Text(row.label)
                        Spacer()
                        Text("\(NumberField.show(row.width / 10)) × \(NumberField.show(row.depth / 10)) × \(NumberField.show(row.height / 10)) cm")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if plan.items.contains(where: { $0.product != nil }) {
                Section {
                    PlanProductRows(items: plan.items.filter { $0.product != nil })
                }
            }
            if let pictures = plan.pictures, !pictures.isEmpty {
                Section {
                    ForEach(pictures) { picture in
                        if let image = RoomPictures.image(picture) {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                                Text("Made by \(picture.by), \(picture.madeAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 18) {
                                    ShareLink(item: Image(uiImage: image),
                                              preview: SharePreview("Room design", image: Image(uiImage: image))) {
                                        Text("Share")
                                    }
                                    Button("Delete", role: .destructive) {
                                        RoomPictures.delete(picture)
                                        plan.pictures?.removeAll { $0.id == picture.id }
                                    }
                                }
                                .font(.subheadline)
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    Text("Pictures of this design")
                }
            }
            Section {
                LabeledContent("Length", value: metresText(plan.counterLength))
                LabeledContent("Area", value: String(format: "%.2f m²", plan.counterSquareMetres))
            } header: {
                Text("Worktop")
            } footer: {
                Text("Length is measured along the walls. Area is the footprint of every unit under the worktop, with no overhang added.")
            }
            Section("Room") {
                if plan.closed { LabeledContent("Floor", value: String(format: "%.2f m²", plan.floorSquareMetres)) }
                LabeledContent("Ceiling", value: cmText(plan.ceiling))
                ForEach(0..<plan.wallCount, id: \.self) { w in
                    let typed = w < plan.typed.count && plan.typed[w] != nil
                    LabeledContent("Wall \(w + 1)", value: "\(cmText(plan.wallLength(w)))\(typed ? " ✓ typed" : (plan.source == "scan" ? " (scanned)" : ""))")
                }
                if plan.closureGap > 2 {
                    Text("The typed lengths miss closing the room by \(cmText(plan.closureGap)).")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section {
                Button { export() } label: { Label("Share plan picture, list (CSV) and plan file", systemImage: "square.and.arrow.up") }
            }
        }
    }
}

// MARK: edit sheets

private struct ItemSheet: View {
    @Binding var plan: KitchenPlan
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var owning: Owning?
    @State private var roomNote: String?
    @State private var before: KitchenPlan?
    @State private var showLook = false
    /// Waiting for the product screen to close. Cancelled with this sheet, which has to be there to say what moved and to undo it.
    @State private var growing: Task<Void, Never>?

    /// The own-product screen, on nothing yet or on what was found before.
    private struct Owning: Identifiable {
        let id = UUID()
        var starting: ProductFinding?
    }

    var body: some View {
        NavigationStack {
            if let i = plan.items.firstIndex(where: { $0.id == id }) {
                form($plan.items[i])
            } else {
                Text("Removed.").foregroundStyle(.secondary)
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $owning) { sheet in
            OwnProductScreen(plan: plan, target: id, starting: sheet.starting) { found, place in
                if let place {
                    plan.replace(place, with: found)
                    growing = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        if !Task.isCancelled { makeRoom(for: place) }
                    }
                } else {
                    _ = plan.add(found, wall: plan.items.first { $0.id == id }?.wall)
                }
            }
        }
        .sheet(isPresented: $showLook) { LookScreen(plan: $plan, target: id) }
        .onDisappear { growing?.cancel() }
        .alert("Its cabinet", isPresented: Binding(get: { roomNote != nil }, set: { if !$0 { roomNote = nil } })) {
            if let old = before {
                Button("Undo") { plan = old; before = nil }
            }
            Button("OK", role: .cancel) { before = nil }
        } message: {
            Text(roomNote ?? "")
        }
    }

    /// Gives a sink's cabinet the width its maker asks for, and says what changed.
    private func makeRoom(for item: UUID) {
        guard let change = plan.widening(item) else { return }
        if let changed = change.plan {
            before = plan
            plan = changed
        }
        roomNote = change.said
    }

    private func form(_ it: Binding<KItem>) -> some View {
        Form {
            Section {
                TextField(it.wrappedValue.kind.label, text: it.name)
                Picker("Kind", selection: Binding(get: { it.wrappedValue.kind }, set: { it.wrappedValue.become($0) })) {
                    ForEach(KItemKind.allCases) { Text($0.label).tag($0) }
                }
                if it.wrappedValue.corner == nil {
                    Picker("Stands", selection: placement(it)) {
                        Text("Free in the room").tag(-1)
                        ForEach(0..<plan.wallCount, id: \.self) { Text("Against wall \($0 + 1)").tag($0) }
                    }
                }
            }
            if it.wrappedValue.corner != nil {
                CornerSection(plan: $plan, item: it)
            } else if let partner = plan.cornerPartner(of: it.wrappedValue)?.item {
                Section {
                    Button {
                        let one = it.wrappedValue.width >= partner.width ? id : partner.id
                        plan.joinCorner(id)
                        if one != id { dismiss() }
                    } label: {
                        Label("Make it one cabinet with \(partner.title)", systemImage: "arrow.turn.down.right")
                    }
                } footer: {
                    Text("The two meet in the corner and take up the same place there, so they can only be built as one piece.")
                }
            }
            if it.wrappedValue.corner != nil {
                EmptyView()
            } else if let w = it.wrappedValue.wall, w < plan.wallCount {
                Section {
                    NumberField(label: "From the left corner", value: Binding(get: { it.wrappedValue.offset }, set: { it.wrappedValue.offset = $0; it.wrappedValue.settleSpot(.along) }))
                    LabeledContent("From the right corner", value: cmText(plan.wallLength(w) - it.wrappedValue.offset - it.wrappedValue.width))
                    NumberField(label: "Gap behind", value: it.gap)
                } header: {
                    Text("Position on wall \(w + 1)")
                } footer: {
                    Text("Left and right are as you face the wall from inside the room.")
                }
            } else {
                Section("Position of its centre") {
                    NumberField(label: "Across", value: it.centre.x)
                    NumberField(label: "Down", value: it.centre.y)
                    NumberField(label: "Turned", value: it.angle, unit: "°", factor: 1)
                }
            }
            if it.wrappedValue.corner == nil { Section {
                HStack(spacing: 10) {
                    Button { it.wrappedValue = plan.turned(it.wrappedValue, by: -90) } label: { Label("90°", systemImage: "rotate.left") }
                    Button { it.wrappedValue = plan.turned(it.wrappedValue, by: -15) } label: { Text("−15°") }
                    Button { it.wrappedValue = plan.turned(it.wrappedValue, by: 15) } label: { Text("+15°") }
                    Button { it.wrappedValue = plan.turned(it.wrappedValue, by: 90) } label: { Label("90°", systemImage: "rotate.right") }
                }
                .buttonStyle(.bordered)
            } header: {
                Text("Turn it")
            } footer: {
                Text(it.wrappedValue.wall != nil
                     ? "Turning takes it off the wall: it then stands free where it was, and \"Stands\" above puts it back against a wall."
                     : "It turns about its own middle.")
            } }
            if it.wrappedValue.kind.hasProductShape, it.wrappedValue.corner == nil {
                Section {
                    if let found = ProductFinding(ownedIn: it.wrappedValue) {
                        Button { owning = Owning(starting: found) } label: { Label("Check or correct it", systemImage: "slider.horizontal.3") }
                    }
                    Button { owning = Owning() } label: {
                        Label(it.wrappedValue.own == nil ? "I already own this one" : "I own a different one", systemImage: "camera.viewfinder")
                    }
                } footer: {
                    Text("Photograph its label or type its model: it takes that product's real size and shape, in this place.")
                }
            }
            ProductModelSection(item: it.wrappedValue)
            if let own = it.wrappedValue.own {
                OwnPieceSection(own: own)
            }
            if let p = it.wrappedValue.product {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        ProductPhoto(product: p, side: 110)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.name.capitalized).font(.footnote.weight(.semibold))
                            Text("\(cmText(it.wrappedValue.width)) wide × \(cmText(it.wrappedValue.depth)) deep × \(cmText(it.wrappedValue.height)) high")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    CopySKUButton(sku: p.sku)
                    LabeledContent("SKU", value: p.sku)
                    if !p.model.isEmpty { LabeledContent("Model", value: p.model) }
                    if let price = p.priceMXN {
                        LabeledContent("Price when read", value: String(format: "$%.0f MXN", price))
                    }
                    if let link = URL(string: p.url) {
                        Link(destination: link) { Label("Open the product page", systemImage: "safari") }
                    }
                    ForEach(p.parts ?? [], id: \.sku) { part in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bought with it: " + part.name.capitalized).font(.footnote)
                            Text("SKU \(part.sku)" + (part.priceMXN.map { String(format: " · $%.0f MXN", $0) } ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let link = URL(string: part.url) {
                            Link(destination: link) { Label("Open its product page", systemImage: "safari") }
                        }
                    }
                    ForEach(Catalog.shared.map { c in c.items.first { $0.sku == p.sku }.map(c.shops(for:)) ?? c.stores } ?? []) { shop in
                        if let tel = shop.telURL {
                            Link(destination: tel) { Label("Call \(shop.name) · \(shop.phone)", systemImage: "phone") }
                        }
                    }
                } header: {
                    Text("Store product")
                } footer: {
                    Text("Price read \(p.readAt). If the store's page will not open, copy the SKU and call: the store can look it up by that number and tell you if it is in stock.")
                }
            }
            if let change = plan.widening(id) {
                Section {
                    if change.plan != nil {
                        Button { makeRoom(for: id) } label: { Label(change.offer, systemImage: "arrow.left.and.right") }
                    } else {
                        Text(change.offer).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Needs a cabinet at least \(cmText(change.need)) wide")
                }
            }
            if plan.cabinet(it.wrappedValue) != nil {
                if it.wrappedValue.kind == .desk {
                    DeskSection(item: it)
                } else if it.wrappedValue.kind.isFurniture {
                    SectionsSection(item: it)
                } else {
                    FittingSection(plan: plan, item: it)
                }
                LookSummary(plan: plan, item: it.wrappedValue) { showLook = true }
            }
            Section {
                if it.wrappedValue.corner == nil {
                    NumberField(label: "Width", value: Binding(get: { it.wrappedValue.width }, set: { it.wrappedValue.measure(.width, $0) }))
                    NumberField(label: "Depth", value: Binding(get: { it.wrappedValue.depth }, set: { it.wrappedValue.measure(.depth, $0) }))
                }
                NumberField(label: "Height", value: Binding(get: { it.wrappedValue.height }, set: { it.wrappedValue.measure(.height, $0) }))
                NumberField(label: "Bottom above floor", value: Binding(get: { it.wrappedValue.mount }, set: { it.wrappedValue.mount = $0; it.wrappedValue.settleSpot(.up) }))
                if !it.wrappedValue.drawnSizes.isEmpty || it.wrappedValue.drawnSpot != nil {
                    Button("Keep these sizes and this place") { it.wrappedValue.confirmDrawn() }
                }
            } header: {
                Text("Size")
            } footer: {
                Text(it.wrappedValue.scanned
                     ? "This size came from the room scan and is only good to a few cm. Measure it."
                     : !it.wrappedValue.drawnSizes.isEmpty
                     ? "Set by eye on the screen. Measure the place, then type the sizes or keep these. Until then the workshop sheet says they are not confirmed."
                     : (it.wrappedValue.own != nil
                        ? (it.wrappedValue.kind.isSetIntoCabinet ? "This is the cabinet. The piece set into it has its own size, above." : "This is the product you own. Where each size came from is above.")
                        : it.wrappedValue.product != nil
                        ? "These are the sizes the store's page publishes. Pages are sometimes wrong; check the box or the spec sheet."
                        : "Starting sizes are common ones, not a particular product. Type the real cabinet or appliance size."))
            }
            if it.wrappedValue.corner == nil, it.wrappedValue.unmeasured != nil {
                MeasuredSection(item: it)
            }
            if it.wrappedValue.kind == .wallCabinet { HangingSection(plan: $plan, item: it.wrappedValue) }
            AirSection(item: it.wrappedValue)
            Section {
                Button("Delete", role: .destructive) {
                    plan.items.removeAll { $0.id == id }
                    dismiss()
                }
            }
        }
        .navigationTitle(it.wrappedValue.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }

    /// -1 for free-standing, else the wall. Moving between the two keeps the
    /// item where it is as nearly as it can.
    private func placement(_ it: Binding<KItem>) -> Binding<Int> {
        Binding(
            get: { it.wrappedValue.wall ?? -1 },
            set: { new in
                var item = it.wrappedValue
                if new < 0 {
                    let fp = plan.footprint(item)
                    item.centre = (fp[0] + fp[2]) / 2
                    item.angle = 0
                    item.wall = nil
                } else if new < plan.wallCount {
                    item.wall = new
                    item.gap = 0
                    item.offset = plan.nextFreeOffset(wall: new, width: item.width, mount: item.mount, height: item.height)
                }
                it.wrappedValue = item
            }
        )
    }
}

/// How a made-to-measure cabinet is fitted out: doors or drawers, shelves, and where a single door hangs.
private struct FittingSection: View {
    let plan: KitchenPlan
    @Binding var item: KItem

    private func choice<T>(_ field: WritableKeyPath<KCabinetBuild, T>) -> Binding<T> {
        Binding(get: { (item.build ?? KCabinetBuild())[keyPath: field] },
                set: { new in
                    var build = item.build ?? KCabinetBuild()
                    build[keyPath: field] = new
                    item.build = build == KCabinetBuild() ? nil : build
                })
    }

    var body: some View {
        let cabinet = plan.cabinet(item)
        let doors = cabinet?.doors.count ?? 0
        let shelves = Set((cabinet?.panels ?? []).filter { $0.role == .shelf }.map { ($0.lo.y).rounded() }).count
        let carries = item.kind.isSetIntoCabinet || item.kind == .vanity
        let front = item.build?.front ?? .doors
        Section {
            Picker("Front", selection: Binding(get: { front }, set: { choice(\.front).wrappedValue = $0 == .doors ? nil : $0 })) {
                ForEach(KFront.allCases.filter { carries ? $0 == .doors || $0 == .open : item.corner == nil || $0 != .drawerDoor }) { Text($0.label).tag($0) }
            }
            if front == .doors || front == .drawerDoor {
                Picker("Doors", selection: choice(\.doors)) {
                    Text("Usual for its width").tag(Int?.none)
                    ForEach(1...4, id: \.self) { Text("\($0)").tag(Optional($0)) }
                }
            }
            if doors == 1, item.corner == nil {
                Picker("Door hangs on", selection: choice(\.hinge)) {
                    Text("The side where it opens best").tag(KSide?.none)
                    Text("Left").tag(Optional(KSide.left))
                    Text("Right").tag(Optional(KSide.right))
                }
            }
            if front != .drawers, item.kind != .sink, item.kind != .vanity {
                Stepper("Shelves: \(shelves)", value: Binding(get: { shelves }, set: { choice(\.shelves).wrappedValue = $0 }), in: 0...6)
            }
        } header: {
            Text("Front and inside")
        } footer: {
            Text(item.kind == .sink ? "A sink's cabinet has no shelf and no back: the bowls, the trap and the pipes need that space."
                 : "Colors, doors, handles and hinges are below. Board thickness and toe kick are in Workshop sheet.")
        }
    }
}

/// What a closet, a bookcase or a TV unit holds, section by section.
private struct SectionsSection: View {
    @Binding var item: KItem

    private func change(_ edit: (inout KCabinetBuild) -> Void) {
        var build = item.build ?? KCabinetBuild()
        edit(&build)
        item.build = build == KCabinetBuild() ? nil : build
    }

    var body: some View {
        let now = item.sections
        Section {
            Stepper("Sections: \(now.count)", value: Binding(get: { now.count }, set: { n in
                change { $0.sections = n > now.count ? now + [now.last ?? .shelves] : Array(now.prefix(max(1, n))) }
            }), in: 1...8)
            ForEach(Array(now.enumerated()), id: \.offset) { i, section in
                Picker("\(i + 1), from the left", selection: Binding(get: { section }, set: { new in
                    var all = now
                    all[i] = new
                    change { $0.sections = all }
                })) { ForEach(KSection.offered(for: item.kind)) { Text($0.label).tag($0) } }
            }
            if item.kind == .closet {
                Toggle("Doors", isOn: Binding(get: { item.build?.front != .open }, set: { yes in change { $0.front = yes ? nil : .open } }))
            }
            if now.contains(.drawers) {
                Stepper("Drawers in a stack: \(item.build?.drawers.map(String.init) ?? "usual")", value: Binding(get: { item.build?.drawers ?? 3 }, set: { n in change { $0.drawers = n } }), in: 1...8)
            }
            if now.contains(.shelves) || now.contains(.doors) {
                Stepper("Shelves in a section: \(item.build?.shelves.map(String.init) ?? "usual")", value: Binding(get: { item.build?.shelves ?? 3 }, set: { n in change { $0.shelves = n } }), in: 0...12)
            }
            if item.build != nil { Button("Back to the usual") { item.build = nil } }
        } header: {
            Text("What it holds")
        } footer: {
            Text(item.kind == .closet ? "Each section is a box of its own, so it goes through the door and up the stairs. Clothes on hangers need about 60 cm of depth." : "Every section is as wide as the next. Raise its bottom above the floor to hang it on the wall.")
        }
    }
}

/// What a desk stands on and whether it has drawers.
private struct DeskSection: View {
    @Binding var item: KItem

    private func change(_ edit: (inout KCabinetBuild) -> Void) {
        var build = item.build ?? KCabinetBuild()
        edit(&build)
        item.build = build == KCabinetBuild() ? nil : build
    }

    var body: some View {
        Section {
            Picker("Stands on", selection: Binding(get: { item.build?.support }, set: { new in change { $0.support = new } })) {
                Text("Usual for its top").tag(KSupport?.none)
                ForEach(KSupport.allCases) { Text($0.label).tag(Optional($0)) }
            }
            Toggle("Drawers at one end", isOn: Binding(get: { item.build?.front == .drawers }, set: { yes in change { $0.front = yes ? .drawers : nil } }))
            if item.build?.front == .drawers {
                Stepper("Drawers: \(item.build?.drawers ?? 3)", value: Binding(get: { item.build?.drawers ?? 3 }, set: { n in change { $0.drawers = n } }), in: 1...6)
                Picker("At which end", selection: Binding(get: { item.build?.hinge ?? .right }, set: { new in change { $0.hinge = new == .right ? nil : new } })) {
                    Text("Left").tag(KSide.left)
                    Text("Right").tag(KSide.right)
                }
            }
        } header: {
            Text("How it is made")
        } footer: {
            Text("Drawers need a desk at least 1 m wide, so the legs still fit beside them.")
        }
    }
}

/// The piece's colours and hardware in a line each, and the way to change them.
private struct LookSummary: View {
    let plan: KitchenPlan
    let item: KItem
    let open: () -> Void
    @State private var guides: [KGuide] = []
    @State private var showGuides = false

    private func row(_ title: String, _ value: String, _ found: @escaping () -> [KGuide]) -> some View {
        Button {
            guides = found()
            showGuides = !guides.isEmpty
        } label: {
            HStack {
                LabeledContent(title, value: value)
                Image(systemName: "info.circle").foregroundStyle(.teal)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint("Shows how it looks and how it is installed")
    }

    var body: some View {
        let f = plan.finishing(item)
        Section {
            LabeledContent("Fronts", value: [f.frontTone.value?.label ?? "Color not chosen", f.door.value.label.lowercased()].joined(separator: ", "))
            if f.handle.value == .bar {
                row("Handles", f.handle.value.label) { plan.barGuides([item]) }
            } else {
                LabeledContent("Handles", value: f.handle.value.label)
            }
            if !(plan.cabinet(item)?.doors.isEmpty ?? true) { row("Hinges", f.hinge.value.label) { plan.hingeGuides([item]) } }
            Button(action: open) { Label("Change its look and hardware", systemImage: "paintpalette") }
        } header: {
            Text("Look and hardware")
                .sheet(isPresented: $showGuides) { GuideScreen(guides: guides) }
        } footer: {
            if f.hasSuggestions { Text("Part of this is the app's suggestion. Nobody has confirmed it yet.") }
        }
    }
}

/// For a cabinet that was part of a corner cabinet: which of its sizes still have to be measured.
private struct MeasuredSection: View {
    @Binding var item: KItem

    private func measured(_ size: KCornerSize) -> Binding<Bool> {
        Binding(get: { item.unmeasured?.contains(size) != true },
                set: { yes in
                    if yes {
                        item.settle(size)
                    } else {
                        item.given?.removeAll { $0 == size }
                        item.unmeasured?.append(size)
                    }
                })
    }

    var body: some View {
        Section {
            Toggle("Width", isOn: measured(.along))
            Toggle("Depth", isOn: measured(.depth))
            Toggle("Height", isOn: measured(.height))
        } header: {
            Text("Measured")
        } footer: {
            Text("Switch one on once you have measured it. Until then the workshop sheet says POR MEDIR instead of a number, so nobody cuts from a guess.")
        }
    }
}

/// A corner cabinet's own sizes, and which of them still have to be measured.
private struct CornerSection: View {
    @Binding var plan: KitchenPlan
    @Binding var item: KItem

    private var corner: Binding<KCorner> {
        Binding(get: { item.corner ?? KCorner(atLeft: true, length: 0, depth: 0) },
                set: { if item.corner != nil { item.corner = $0 } })
    }

    private func label(_ size: KCornerSize, _ own: Int, _ side: Int) -> String {
        switch size {
        case .along: return "Length along wall \(own)"
        case .depth: return "Depth on wall \(own)"
        case .sideAlong: return "Length along wall \(side)"
        case .sideDepth: return "Depth on wall \(side)"
        case .curve: return "Radius of the curve"
        case .height: return "Height"
        }
    }

    private func measured(_ size: KCornerSize) -> Binding<Bool> {
        Binding(get: { !(item.corner?.missing.contains(size) ?? false) },
                set: { yes in
                    if yes {
                        item.settle(size)
                    } else {
                        item.given?.removeAll { $0 == size }
                        if item.corner?.toMeasure.contains(size) != true { item.corner?.toMeasure.append(size) }
                    }
                })
    }

    /// Typing a size is giving it: the sheet has the number from then on.
    private func typed(_ value: Binding<Double>, _ size: KCornerSize) -> Binding<Double> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; item.settle(size) })
    }

    var body: some View {
        let own = (item.wall ?? 0) + 1
        let side = (plan.cornerSide(item)?.wall ?? 0) + 1
        let largest = plan.cornerShape(item)?.largestRadius ?? 0
        Section {
            NumberField(label: label(.along, own, side), value: typed($item.width, .along))
            NumberField(label: label(.depth, own, side), value: typed($item.depth, .depth))
            NumberField(label: label(.sideAlong, own, side), value: typed(corner.length, .sideAlong))
            NumberField(label: label(.sideDepth, own, side), value: typed(corner.depth, .sideDepth))
            Toggle("Curved front", isOn: corner.curved)
            if corner.wrappedValue.curved {
                NumberField(label: label(.curve, own, side), value: Binding(
                    get: { item.corner?.radius ?? 0 },
                    set: { new in
                        item.corner?.radius = new > 0 ? new : nil
                        if new > 0 { item.settle(.curve) }
                        if new <= 0, item.corner?.toMeasure.contains(.curve) == false { item.corner?.toMeasure.append(.curve) }
                    }))
            }
        } header: {
            Text("One piece in the corner of walls \(own) and \(side)")
        } footer: {
            Text("Lengths are measured from the corner."
                 + (corner.wrappedValue.curved ? " With these sizes the curve's radius can be \(cmText(largest)) at most." : ""))
        }
        Section {
            ForEach(KCornerSize.allCases.filter { $0 != .curve || corner.wrappedValue.curved }) { size in
                Toggle(label(size, own, side), isOn: measured(size))
                    .disabled(size == .curve && item.corner?.radius == nil)
            }
        } header: {
            Text("Measured")
        } footer: {
            Text("Typing a size switches it on. Until then the workshop sheet says POR MEDIR instead of a number, so nobody cuts from a guess.")
        }
        Section {
            Button {
                let two = plan.splitCorner(item)
                let id = item.id
                plan.items.append(contentsOf: two.dropFirst())
                if let first = two.first, let i = plan.items.firstIndex(where: { $0.id == id }) { plan.items[i] = first }
            } label: {
                Label("Make it two cabinets", systemImage: "square.split.2x1")
            }
        }
    }
}

private struct OpeningSheet: View {
    @Binding var plan: KitchenPlan
    let id: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let i = plan.openings.firstIndex(where: { $0.id == id }) {
                let o = $plan.openings[i]
                Form {
                    Section {
                        Picker("Kind", selection: o.kind) {
                            ForEach(KOpeningKind.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Wall", selection: o.wall) {
                            ForEach(0..<plan.wallCount, id: \.self) { Text("Wall \($0 + 1)").tag($0) }
                        }
                    }
                    Section {
                        NumberField(label: "From the left corner", value: Binding(get: { o.wrappedValue.offset }, set: { plan.record(.opening(id, .left), $0, by: .hand) }))
                        NumberField(label: "Width", value: Binding(get: { o.wrappedValue.width }, set: { plan.record(.opening(id, .width), $0, by: .hand) }))
                        NumberField(label: "Bottom above floor", value: Binding(get: { o.wrappedValue.sill }, set: { plan.record(.opening(id, .sill), $0, by: .hand) }))
                        NumberField(label: "Height", value: Binding(get: { o.wrappedValue.height }, set: { plan.record(.opening(id, .height), $0, by: .hand) }))
                    } footer: {
                        Text(o.wrappedValue.scanned
                             ? "From the room scan, good to a few cm. Measure it: a window sill decides what fits under it."
                             : "Left is as you face the wall from inside the room.")
                    }
                    Section {
                        Toggle("Arched top", isOn: Binding(
                            get: { o.wrappedValue.archRise > 0 },
                            set: { o.wrappedValue.arch = $0 ? o.wrappedValue.width / 2 : nil }))
                        if o.wrappedValue.archRise > 0 {
                            NumberField(label: "Curve starts below the top by", value: Binding(
                                get: { o.wrappedValue.archRise },
                                set: { o.wrappedValue.arch = max(0, $0) }))
                            Button("Same arch for every door and window in this room") {
                                let rise = o.wrappedValue.archRise, width = o.wrappedValue.width
                                for j in plan.openings.indices where width > 0 {
                                    // The same shape on each: the rise in proportion to its own width.
                                    plan.openings[j].arch = plan.openings[j].width * rise / width
                                }
                            }
                        }
                    } footer: {
                        Text("A room scan cannot see an arch: it reports every door and window as a rectangle, so mark arched ones here. Height is to the very top of the arch. A half circle starts half the width below the top; a flatter arch starts less.")
                    }
                    Section {
                        Button("Delete", role: .destructive) {
                            plan.openings.removeAll { $0.id == id }
                            dismiss()
                        }
                    }
                }
                .navigationTitle(o.wrappedValue.kind.label)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            } else {
                Text("Removed.").foregroundStyle(.secondary)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ServiceSheet: View {
    @Binding var plan: KitchenPlan
    let id: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let i = plan.services.firstIndex(where: { $0.id == id }) {
                let s = $plan.services[i]
                Form {
                    Section {
                        Picker("Kind", selection: s.kind) {
                            ForEach(KServiceKind.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Wall", selection: s.wall) {
                            ForEach(0..<plan.wallCount, id: \.self) { Text("Wall \($0 + 1)").tag($0) }
                        }
                    }
                    Section {
                        NumberField(label: "From the left corner", value: Binding(get: { s.wrappedValue.offset }, set: { plan.record(.service(id, up: false), $0, by: .hand) }))
                        NumberField(label: "Above the floor", value: Binding(get: { s.wrappedValue.height }, set: { plan.record(.service(id, up: true), $0, by: .hand) }))
                        if let by = plan.measure(.service(id, up: false))?.by { LabeledContent("Measured with", value: by.label) }
                    } footer: {
                        Text("Mark where the pipe, gas tap or outlet really is, measured on the wall.")
                    }
                    Section {
                        Button("Delete", role: .destructive) {
                            plan.services.removeAll { $0.id == id }
                            dismiss()
                        }
                    }
                }
                .navigationTitle("\(s.wrappedValue.kind.label) point")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            } else {
                Text("Removed.").foregroundStyle(.secondary)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: store catalogue

/// Pick a real product to place. Calls back with the product and the date
/// the catalogue was read.
struct CatalogSheet: View {
    let room: KRoomType
    /// The kind shown first, when the picker is opened to replace something.
    var startKind: KItemKind? = nil
    let onPick: (CatalogItem, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: KItemKind?
    @State private var search = ""
    @State private var inStockOnly = false

    var body: some View {
        NavigationStack {
            if let catalog = Catalog.shared {
                let kinds = catalog.kinds(for: room)
                let chosen = kind ?? startKind.flatMap { kinds.contains($0) ? $0 : nil } ?? kinds.first ?? .other
                List {
                    Section {
                        Picker("Kind", selection: Binding(get: { chosen }, set: { kind = $0 })) {
                            ForEach(kinds) { Text($0.label).tag($0) }
                        }
                        Toggle("Only what a store has in stock", isOn: $inStockOnly)
                    } footer: {
                        Text("Read \(catalog.readAt) from homedepot.com.mx for the two Acapulco stores. Prices and stock change; the link and a phone call are the check.")
                    }
                    Section {
                        let rows = matches(catalog, chosen)
                        if rows.isEmpty {
                            Text("Nothing matches.").foregroundStyle(.secondary)
                        }
                        ForEach(rows) { p in
                            Button {
                                onPick(p, catalog.readAt)
                                dismiss()
                            } label: {
                                row(p, catalog)
                            }
                            .disabled(!p.canPlace)
                        }
                    }
                }
                .searchable(text: $search, prompt: "Name, brand or model")
                .navigationTitle("Home Depot Acapulco")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            } else {
                Text("The product catalogue is not in this build.").foregroundStyle(.secondary)
            }
        }
    }

    private func matches(_ catalog: Catalog, _ chosen: KItemKind) -> [CatalogItem] {
        let words = search.lowercased().split(separator: " ")
        return catalog.items.filter { p in
            if p.itemKind != chosen { return false }
            if inStockOnly && p.totalStock <= 0 { return false }
            let hay = "\(p.name) \(p.brand) \(p.model ?? "") \(p.sku)".lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    private func row(_ p: CatalogItem, _ catalog: Catalog) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(p.name.capitalized).font(.subheadline).foregroundStyle(Color.primary).lineLimit(2)
            HStack {
                Text(p.sizeText).font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(p.hasFootprint ? Color.teal : Color.orange)
                Spacer()
                if let price = p.fullPrice {
                    Text(String(format: "$%.0f", price)).font(.caption.monospacedDigit()).foregroundStyle(Color.primary)
                }
            }
            ForEach(p.parts ?? [], id: \.sku) { part in
                Text("Price includes: " + part.name.capitalized + (part.totalStock > 0 ? "" : " (order only)"))
                    .font(.caption2).foregroundStyle(Color.teal)
            }
            if let caution = p.caution {
                Text(caution).font(.caption2).foregroundStyle(Color.orange)
            }
            Text(stockLine(p, catalog)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func stockLine(_ p: CatalogItem, _ catalog: Catalog) -> String {
        var parts: [String] = []
        for shop in catalog.stores {
            guard let offer = p.stores[shop.id] else { continue }
            guard let n = offer.stock else {
                parts.append("\(shop.name): stock not published, call first")
                continue
            }
            parts.append("\(shop.name): \(n > 0 ? "\(n) in stock" : "order only")")
        }
        return parts.isEmpty ? "Not listed at either store" : parts.joined(separator: " · ")
    }
}
