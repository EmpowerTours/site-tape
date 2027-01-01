import SceneKit
import SwiftUI
import simd

/// Made-to-measure pieces as they are chosen: colours, doors, handles, hinges and worktop, for the whole room or one
/// piece, seen in 3D while they change. The app proposes looks; the person takes one, changes anything, or starts from nothing.
struct LookScreen: View {
    @Binding var plan: KitchenPlan
    /// The piece being changed, or nil for the whole room.
    @State var target: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var opened = false
    @State private var seen: Set<String> = []
    @State private var ideas: [KProposal] = []
    @State private var mine: KProposal?
    @State private var wish = ""
    @State private var thinking = false
    @State private var wishNote: String?
    @State private var before: KitchenPlan?
    /// What the last change did to the sheet.
    @State private var effect: [String]?
    @State private var guides: [KGuide] = []
    @State private var showGuides = false
    @State private var searching: KPartKind?

    private var piece: KItem? { target.flatMap { id in plan.items.first { $0.id == id } } }
    private var finishing: KFinishing { piece.map(plan.finishing) ?? plan.roomFinishing }
    private var counters: Bool { plan.madePieces.contains { $0.kind.hasCounter && $0.standsOnFloor } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                if let effect { EffectLine(lines: effect) }
                choices
            }
            .navigationTitle("Look and hardware")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if ideas.isEmpty { ideas = plan.proposals() } }
            .sheet(isPresented: $showGuides) { GuideScreen(guides: guides) }
            .sheet(item: $searching) { kind in
                PartSearchScreen(kind: kind, current: inUse(kind)) { part in
                    write { $0.use(part) }
                    opened = kind == .hinge
                }
            }
        }
    }

    private var choices: some View {
        Form {
            scope
            if target == nil {
                current
                suggestions
            }
            problems
            fronts
            handles
            tops
            boxes
            reset
        }
    }

    // MARK: seeing it

    private var preview: some View {
        ZStack(alignment: .bottomTrailing) {
            if let piece, let parts = plan.cabinetParts(piece, open: opened ? 0.94 : 0) {
                PiecePreview(parts: parts, size: SIMD3(piece.width, piece.height, max(piece.depth, piece.corner?.length ?? 0) * (opened ? 1.8 : 1)), opened: opened)
            } else {
                Room3DView(plan: plan, selected: nil, opened: opened, showcase: true, onTap: { id in
                    if plan.madePieces.contains(where: { $0.id == id }) { target = id }
                })
            }
            Button { opened.toggle() } label: {
                Label(opened ? "Close doors" : "Open doors", systemImage: opened ? "cabinet" : "cabinet.fill").lineLimit(1).fixedSize()
            }
            .buttonStyle(.plain)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(10)
        }
        .frame(height: 260)
    }

    private var scope: some View {
        Section {
            Picker("Change", selection: $target) {
                Text("The whole room").tag(UUID?.none)
                ForEach(plan.madePieces) { Text($0.title).tag(Optional($0.id)) }
            }
        } footer: {
            let own = plan.ownPicks.filter { $0.id != target }
            if target == nil, !own.isEmpty {
                Text("\(own.map(\.title).joined(separator: ", ")) \(own.count == 1 ? "keeps" : "keep") choices of \(own.count == 1 ? "its" : "their") own.")
            } else if target != nil {
                Text("What you change here is for this piece only. The rest follows the room.")
            }
        }
    }

    // MARK: proposals

    @ViewBuilder private var current: some View {
        if let look = plan.look {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(look.name).font(.headline)
                    Text(look.why).font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    remember()
                    plan.confirmLook()
                } label: { Label("Keep it: this is my choice", systemImage: "checkmark.circle") }
                if before != nil { undoButton }
            } header: {
                Text("Suggested look, in use")
            } footer: {
                Text("Until you keep it, the workshop sheet marks it as the app's suggestion and not as yours.")
            }
        } else if before != nil {
            Section { undoButton }
        }
    }

    private var undoButton: some View {
        Button {
            if let old = before { effect = old.changes(since: plan); plan = old }
            before = nil
        } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
    }

    private func remember() { before = plan }

    private var suggestions: some View {
        Section {
            ForEach((mine.map { [$0] } ?? []) + ideas) { p in
                ProposalRow(proposal: p, inUse: plan.look?.id == p.id && plan.look?.choices == p.look.choices, counters: counters) {
                    remember()
                    plan.put(p.look)
                    if let before { effect = plan.changes(since: before) }
                }
            }
            Button {
                seen.formUnion(ideas.map(\.id))
                if seen.count >= KLookIdea.all.count { seen = [] }
                ideas = plan.proposals(skipping: seen)
            } label: { Label("Show me others", systemImage: "arrow.clockwise") }
            HStack {
                TextField("Or say what you like: warm, dark wood, no handles", text: $wish, axis: .vertical)
                    .lineLimit(1...3)
                if thinking {
                    ProgressView()
                } else {
                    Button("Suggest") { fromWish() }.disabled(wish.trimmingCharacters(in: .whitespaces).count < 3)
                }
            }
            .buttonStyle(.bordered)
            if let wishNote { Text(wishNote).font(.footnote).foregroundStyle(.orange) }
        } header: {
            Text("Suggest a look")
        } footer: {
            Text(LookWriter.missing ?? "Your words are read by the AI on this iPhone: nothing is sent, and it costs nothing. Every look is checked before you see it, so its doors open and its parts can be cut.")
        }
    }

    private func fromWish() {
        let words = wish, room = plan
        thinking = true
        wishNote = nil
        Task { @MainActor in
            defer { thinking = false }
            if LookWriter.missing == nil, let answer = try? await LookWriter.answer(to: words, in: room), let p = room.proposal(from: answer, wish: words) {
                mine = p
            } else if let p = room.proposal(fromWords: words) {
                mine = p
            } else {
                mine = nil
                wishNote = "I found no color or material in that. Try one, like \"white and oak\" or \"verde con latón\"."
            }
        }
    }

    // MARK: changing it

    private func show(_ found: [KGuide]) {
        guides = found
        showGuides = !found.isEmpty
    }

    private func inUse(_ kind: KPartKind) -> [KShopPart] {
        let f = finishing
        switch kind {
        case .handle: return [f.handlePart].compactMap { $0 }
        case .top: return [f.topPart].compactMap { $0 }
        case .hinge: return [f.hingeParts.full, f.hingeParts.half].compactMap { $0 }
        }
    }

    /// The shop's products in use, and the way to find another.
    @ViewBuilder private func partRow(_ one: KShopPart?, _ other: KShopPart?, _ kind: KPartKind) -> some View {
        ForEach([one, other].compactMap { $0 }) { part in
            VStack(alignment: .leading, spacing: 2) {
                Text(part.name).font(.subheadline)
                Text(part.short + (part.price.map { ", $\(KShopPart.pesos($0)) on \(KShopPart.day(part.readOn, spanish: false))" } ?? "")).font(.caption).foregroundStyle(.secondary)
                if !part.missing.isEmpty { Text("\(part.missing.count) size\(part.missing.count == 1 ? "" : "s") to measure on the part").font(.caption).foregroundStyle(.orange) }
            }
        }
        Button { searching = kind } label: { Label(one == nil && other == nil ? "Find one at Home Depot" : "Change it or add its sizes", systemImage: "magnifyingglass") }
        if one != nil || other != nil {
            Button("Use no particular product") { write { $0.drop(kind) } }
        }
    }

    private func write(_ change: (inout KChoices) -> Void) {
        let old = plan
        // Undo takes back the last change, whichever it was.
        before = old
        defer { effect = plan.changes(since: old) }
        if let target, let i = plan.items.firstIndex(where: { $0.id == target }) {
            var c = plan.items[i].picks ?? KChoices()
            change(&c)
            plan.items[i].picks = c.isEmpty ? nil : c
        } else {
            var c = plan.picks ?? KChoices()
            change(&c)
            plan.picks = c.isEmpty ? nil : c
        }
    }

    private func pick<T: Equatable>(_ key: WritableKeyPath<KChoices, T?>, _ shown: T) -> Binding<T> {
        Binding(get: { shown }, set: { new in if new != shown { write { $0[keyPath: key] = new } } })
    }

    private func setMaterial(_ m: KMaterial) {
        let now = finishing
        write { c in
            c.frontMaterial = m
            if let tone = now.frontTone.value, !m.tones.contains(tone) { c.frontTone = m.tones.count == 1 ? m.tones[0] : nil }
            if !m.doors.contains(now.door.value) { c.door = m.doors[0] }
        }
    }

    private func setDoor(_ d: KDoorStyle) {
        let now = finishing
        write { c in
            c.door = d
            guard !now.frontMaterial.value.doors.contains(d) else { return }
            let makers = KMaterial.allCases.filter { $0.doors.contains(d) }
            guard let m = makers.first(where: { m in now.frontTone.value.map { m.tones.contains($0) } ?? true }) ?? makers.first else { return }
            c.frontMaterial = m
            if let tone = now.frontTone.value, !m.tones.contains(tone) { c.frontTone = nil }
        }
    }

    private func setTone(_ t: KTone) {
        let now = finishing
        write { c in
            c.frontTone = t
            guard !now.frontMaterial.value.tones.contains(t) else { return }
            let makers = KMaterial.allCases.filter { $0.tones.contains(t) }
            guard let m = makers.first(where: { $0.doors.contains(now.door.value) }) ?? makers.first else { return }
            c.frontMaterial = m
            if !m.doors.contains(now.door.value) { c.door = m.doors[0] }
        }
    }

    private var fronts: some View {
        let f = finishing
        return Section {
            Swatches(title: "Color", by: f.frontTone.by, chosen: f.frontTone.value, tones: KTone.allCases, set: setTone)
            DecisionPicker("Doors", f.door.by, "Changes the cut list", selection: Binding(get: { f.door.value }, set: { setDoor($0) })) {
                ForEach(KDoorStyle.allCases) { Text($0.label).tag($0) }
            }
            DecisionPicker("Made of", f.frontMaterial.by, "Can change the cut list", selection: Binding(get: { f.frontMaterial.value }, set: { setMaterial($0) })) {
                ForEach(KMaterial.allCases) { Text($0.label).tag($0) }
            }
            ForEach(f.fitted, id: \.self) { Label($0, systemImage: "info.circle").font(.footnote).foregroundStyle(.orange) }
        } header: {
            Text("Doors and drawer fronts")
        } footer: {
            Text("A color or a door that does not come in one material changes the material with it. Colors on a screen are only close: ask the workshop for a sample.")
        }
    }

    private var handles: some View {
        let f = finishing
        return Section {
            DecisionPicker("Handles", f.handle.by, "Moves the handles' holes", selection: Binding(get: { f.handle.value }, set: { new in
                guard new != f.handle.value else { return }
                write { $0.handle = new }
                opened = false
            })) {
                ForEach(KHandleStyle.allCases) { Text($0.label).tag($0) }
            }
            if f.handle.value == .bar {
                DecisionPicker("Bar length", f.barHoles.by, "Moves their holes", selection: pick(\.barHoles, f.barHoles.value)) {
                    ForEach(KHandleStyle.barHoles, id: \.self) { Text("\(cmText($0 + KHandleStyle.barPast))").tag($0) }
                }
            }
            if f.handle.value != .none {
                DecisionPicker("Their finish", f.metal.by, selection: Binding(get: { f.metal.value }, set: { new in write { $0.metal = new } })) {
                    if f.metal.value == nil { Text("Not chosen").tag(KMetal?.none) }
                    ForEach(KMetal.allCases) { Text($0.label).tag(Optional($0)) }
                }
            }
            partRow(f.handlePart, nil, .handle)
            if f.handle.value == .none {
                LabeledContent("Hinges", value: KHinge.push.label)
            } else {
                // Closed doors hide their hinges, so they open to show the change.
                DecisionPicker("Hinges", f.hinge.by, "Can change the cups' holes", selection: Binding(get: { f.hinge.value }, set: { new in
                    guard new != f.hinge.value else { return }
                    write { $0.hinge = new }
                    opened = true
                })) {
                    ForEach([KHinge.soft, .plain, .wide]) { Text($0.label).tag($0) }
                }
                partRow(f.hingeParts.full, f.hingeParts.half, .hinge)
                Button { show(plan.hingeGuides(piece.map { [$0] } ?? plan.madePieces)) } label: { Label("See these hinges and how they go on", systemImage: "book.pages") }
                DecisionPicker("Drawer slides", f.slide.by, selection: pick(\.slide, f.slide.value)) {
                    ForEach([KSlide.full, .soft]) { Text($0.label).tag($0) }
                }
            }
            if f.handle.value == .bar {
                if f.handlePart == nil, let same = KShopPart.known.first(where: { $0.kind == .handle && $0.holes == f.barHoles.value && $0.metal == f.metal.value }) {
                    Text("Sold at Home Depot México like this: \(same.short), $\(KShopPart.pesos(same.price ?? 0)) on \(KShopPart.day(same.readOn, spanish: false)).").font(.footnote).foregroundStyle(.secondary)
                }
                Button { show(plan.barGuides(piece.map { [$0] } ?? plan.madePieces)) } label: { Label("See this handle and how it goes on", systemImage: "book.pages") }
            }
        } header: {
            Text("Handles and hinges")
        } footer: {
            Text(f.hingeParts.full == nil && f.hingeParts.half == nil
                 ? "\(f.hinge.value.about) The sheet names Blum \(f.hinge.value.model(half: false)) as the example; your workshop can use an equal one. How many each door gets follows its weight."
                 : "Sizes that its page does not give stay marked on the sheet, to be measured on the part before drilling. Where two doors share one board they need a half overlay hinge: until you pick one, that stays Blum.")
        }
    }

    private var boxes: some View {
        let f = finishing
        return Section {
            Swatches(title: "Color inside", by: f.boxTone.by, chosen: f.boxTone.value, tones: f.boxMaterial.value.tones) { t in write { $0.boxTone = t } }
            DecisionPicker("Made of", f.boxMaterial.by, "Can change the cut list", selection: pick(\.boxMaterial, f.boxMaterial.value)) {
                ForEach(KMaterial.forBoxes) { Text($0.label).tag($0) }
            }
            DecisionPicker("Edge banding", f.edge.by, selection: Binding(get: { f.edge.value }, set: { new in write { $0.edge = new } })) {
                if f.edge.value == nil { Text("Not chosen").tag(KEdge?.none) }
                ForEach(KEdge.allCases) { Text($0.label).tag(Optional($0)) }
            }
            if let piece, piece.kind.canHaveLegs, piece.mount < 5 {
                DecisionPicker("Stands on", f.feet.by, selection: pick(\.feet, f.feet.value)) {
                    ForEach(KFeet.allCases) { Text($0.label).tag($0) }
                }
            }
        } header: {
            Text("Boxes and shelves")
        } footer: {
            Text("Shelves, drawers and doors are chosen on each piece. Board thickness and toe kick are in Workshop sheet.")
        }
    }

    @ViewBuilder private var tops: some View {
        let f = finishing
        if target == nil ? counters : piece?.kind == .desk {
            Section {
                DecisionPicker(target == nil ? "Worktop" : "Top", f.top.by, "Its thickness changes the boxes' height", selection: Binding(get: { f.top.value }, set: { new in if new != f.top.value { write { $0.useTop(new) } } })) {
                    Text(target == nil ? "Not chosen" : "Same as the fronts").tag(KTop?.none)
                    ForEach(target == nil ? KTop.allCases : KTop.forTables) { t in
                        Text("\(t.label), \(cmText(t.thickness))").tag(Optional(t))
                    }
                }
                if target == nil { partRow(f.topPart, nil, .top) }
            } footer: {
                if let t = f.top.value {
                    Text(t.care + " " + (t.kind == .concrete ? "About \(Int(t.thickness * t.density / 1000)) kg for each square metre: have somebody qualified check that the cabinets carry it."
                         : t.takesUndermount ? "Its cut edge can stay in sight, so a sink can hang under it." : "The sink sits on top of it: its cut edge must not stay wet."))
                }
            }
        }
    }

    // MARK: whether it can be made

    @ViewBuilder private var problems: some View {
        let pieces = piece.map { [$0] } ?? plan.madePieces
        let bad = pieces.flatMap { it in (plan.cabinet(it)?.buildFaults ?? []).map { "\(it.title): \($0.en)." } }
        let care = pieces.flatMap { it in (plan.cabinet(it)?.professional ?? []).map { "\(it.title): \($0.en)" } }
        if !bad.isEmpty || !care.isEmpty {
            Section("Before it is made") {
                ForEach(bad, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                ForEach(care, id: \.self) { Label($0, systemImage: "person.badge.shield.checkmark") }
            }
            .font(.footnote)
        }
    }

    @ViewBuilder private var reset: some View {
        if let target, piece?.picks != nil {
            Section {
                Button("Same as the room again") {
                    if let i = plan.items.firstIndex(where: { $0.id == target }) { plan.items[i].picks = nil }
                }
            }
        } else if target == nil, plan.picks != nil || plan.look != nil {
            Section {
                Button("Start over", role: .destructive) {
                    remember()
                    plan.picks = nil
                    plan.look = nil
                }
            }
        }
    }
}

// MARK: rows

/// A choice with who made it under its name.
private struct DecisionPicker<Value: Hashable, Options: View>: View {
    let title: String
    let by: KBy
    /// What picking another does to the sheet.
    let effect: String?
    @Binding var selection: Value
    let options: Options

    init(_ title: String, _ by: KBy, _ effect: String? = nil, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.by = by
        self.effect = effect
        _selection = selection
        self.options = options()
    }

    var body: some View {
        Picker(selection: $selection) { options } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                ByTag(by: by)
                if let effect { Text(effect).font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Said right under the picture: what the last pick means for the workshop.
private struct EffectLine: View {
    let lines: [String]
    var body: some View {
        Label(lines.isEmpty ? "Only the looks changed: same boards, same holes." : lines.joined(separator: " "), systemImage: lines.isEmpty ? "paintbrush" : "ruler")
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemBackground))
    }
}

private struct ByTag: View {
    let by: KBy
    var body: some View {
        Text(by.label)
            .font(.caption2)
            .foregroundStyle(by == .chosen ? Color.teal : by == .usual ? Color.secondary : Color.orange)
    }
}

extension KTone {
    var colour: Color { Color(red: rgb.x, green: rgb.y, blue: rgb.z) }
}

private struct Swatches: View {
    let title: String
    let by: KBy
    let chosen: KTone?
    let tones: [KTone]
    let set: (KTone) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    ByTag(by: by)
                }
                Spacer()
                Text(chosen?.label ?? "Not chosen").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 8)], spacing: 8) {
                ForEach(tones) { tone in
                    Button { set(tone) } label: {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(tone.colour)
                            .frame(height: 34)
                            .overlay {
                                if tone.isWood {
                                    // A few lines tell wood from paint.
                                    HStack(spacing: 5) { ForEach(0..<4, id: \.self) { _ in Rectangle().fill(.black.opacity(0.14)).frame(width: 1.2) } }
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen == tone ? Color.teal : Color.gray.opacity(0.4), lineWidth: chosen == tone ? 3 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tone.label)
                    .accessibilityAddTraits(chosen == tone ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct ProposalRow: View {
    let proposal: KProposal
    let inUse: Bool
    let counters: Bool
    let use: () -> Void

    private func chip(_ tint: KTint?) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(tint.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.gray.opacity(0.4)))
    }

    var body: some View {
        let c = proposal.look.choices
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 3) {
                if counters { chip(c.top?.tint).frame(width: 46, height: 11) }
                chip(c.frontTone.map { KTint($0) }).frame(width: 46, height: 34)
                if let metal = c.metal { chip(metal.tint).frame(width: 46, height: 7) }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(proposal.look.name).font(.subheadline.weight(.semibold))
                Text(c.summary(counters: counters)).font(.caption)
                Text(proposal.look.why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if inUse {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal).accessibilityLabel("In use")
            } else {
                Button("Use", action: use).buttonStyle(.bordered).fixedSize()
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: one piece on its own

/// A made-to-measure piece turning under the finger.
struct PiecePreview: UIViewRepresentable {
    let parts: [KPart]
    let size: SIMD3<Double>
    var opened = false

    final class Holder {
        var shown: [KPart] = []
        var size = SIMD3<Double>(0, 0, 0)
        let world = SCNNode()
        let eye = SCNNode()
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(white: 0.94, alpha: 1)
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        Self.light(scene)
        scene.rootNode.addChildNode(context.coordinator.world)
        context.coordinator.eye.camera = Self.camera()
        scene.rootNode.addChildNode(context.coordinator.eye)
        view.scene = scene
        view.pointOfView = context.coordinator.eye
        draw(context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if context.coordinator.shown != parts { draw(context.coordinator) }
    }

    private static func camera() -> SCNCamera {
        let camera = SCNCamera()
        camera.zNear = 0.02
        camera.zFar = 60
        camera.fieldOfView = 34
        return camera
    }

    /// Light from all round and a lamp up in front, so tops and insides do not turn black.
    private static func light(_ scene: SCNScene) {
        let lights: [(SCNLight.LightType, Double, SCNVector3)] = [(.ambient, 560, SCNVector3(0, 0, 0)), (.directional, 480, SCNVector3(-0.75, -0.35, 0)), (.directional, 120, SCNVector3(-0.2, 0.9, 0))]
        for (kind, strength, turn) in lights {
            let light = SCNLight()
            light.type = kind
            light.intensity = CGFloat(strength)
            let node = SCNNode()
            node.light = light
            node.eulerAngles = turn
            scene.rootNode.addChildNode(node)
        }
    }

    /// Stands where the whole piece is in view, a little to the left and above.
    private static func place(_ eye: SCNNode, _ size: SIMD3<Double>) {
        let w = Float(size.x / 1000), h = Float(size.y / 1000), d = Float(size.z / 1000)
        let far = max(h * 1.9, w * 1.55) + d
        let middle = SCNVector3(w / 2, h * 0.5, d / 2)
        eye.position = SCNVector3(w / 2 - far * 0.45, middle.y + far * 0.32, d / 2 + far)
        eye.look(at: middle)
    }

    private func draw(_ holder: Holder) {
        holder.shown = parts
        for child in holder.world.childNodes { child.removeFromParentNode() }
        for node in ProductShapes.nodes(parts, finish: .steel) { holder.world.addChildNode(node) }
        // Keep the view the person turned to, unless the piece itself changed size.
        guard holder.size != size else { return }
        holder.size = size
        Self.place(holder.eye, size)
    }

    /// The same as a picture.
    static func picture(_ parts: [KPart], size: SIMD3<Double>, pixels: CGSize) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.95, alpha: 1)
        for node in ProductShapes.nodes(parts, finish: .steel) { scene.rootNode.addChildNode(node) }
        let eye = SCNNode()
        eye.camera = camera()
        place(eye, size)
        scene.rootNode.addChildNode(eye)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = eye
        light(scene)
        return renderer.snapshot(atTime: 0, with: pixels, antialiasingMode: .multisampling4X)
    }
}
