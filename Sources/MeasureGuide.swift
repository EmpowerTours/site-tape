import ARKit
import Combine
import RealityKit
import SwiftUI
import simd

// The guide through what a room still needs measured: one step at a time, with
// where to measure drawn on the wall, a field for the tape or laser, and the
// camera for what stands on a wall. What is needed and what the numbers do is
// in Measuring.swift.

/// The guide by itself, over the room.
struct MeasureScreen: View {
    @Binding var plan: KitchenPlan
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MeasureList(plan: $plan)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct WallNumber: Identifiable { let id: Int }

private extension KMeasuredBy {
    var tint: Color { isExact ? .green : .orange }
    var icon: String {
        switch self {
        case .scan: return "viewfinder"
        case .camera: return "camera"
        case .hand, .tape: return "ruler"
        case .laser: return "laser.burst"
        }
    }
}

struct MeasureList: View {
    @Binding var plan: KitchenPlan
    @State private var camera: WallNumber?

    var body: some View {
        let tasks = plan.measureTasks, cut = tasks.filter { $0.level == .cut }, place = tasks.filter { $0.level == .place }
        let done = cut.filter(\.isDone).count
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(cut.isEmpty ? "Nothing here is made to measure yet." : done == cut.count ? "Everything the cabinets are cut to is measured." : "\(done) of \(cut.count) measured with a tape or laser")
                        .font(.headline)
                    if !cut.isEmpty { ProgressView(value: Double(done), total: Double(cut.count)).tint(.teal) }
                }
                if let next = cut.first(where: { !$0.isDone }) ?? place.first(where: { !$0.isDone }) {
                    NavigationLink { MeasureStep(plan: $plan, current: next.id) } label: {
                        Label("Next: \(next.title)", systemImage: "arrow.right.circle.fill").foregroundStyle(.teal)
                    }
                }
            } footer: {
                Text("A tape or a laser meter is what cabinets are cut to. The phone's camera and its room scan are good to a few cm: enough to place a pipe or an outlet, not to cut a board.")
            }
            let walls = Set(tasks.filter { $0.camera == .wall && !$0.isDone }.compactMap(\.wall)).sorted()
            if !walls.isEmpty {
                Section {
                    ForEach(walls, id: \.self) { w in
                        Button { camera = WallNumber(id: w) } label: { Label("Read wall \(w + 1) with the camera", systemImage: "camera.viewfinder") }
                    }
                } header: {
                    Text("With the camera")
                } footer: {
                    Text("Point at the wall's two bottom corners, then at each pipe, outlet and window on it. What it reads stays marked \"camera\" until you confirm it with a tape.")
                }
            }
            rows("Needed before anybody cuts", cut)
            rows("Good to have on the plan", place)
        }
        .navigationTitle("Measure")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $camera) { w in CameraWallScreen(plan: $plan, wall: w.id) }
    }

    @ViewBuilder private func rows(_ title: String, _ tasks: [KMeasureTask]) -> some View {
        if !tasks.isEmpty {
            Section(title) {
                ForEach(tasks) { t in
                    NavigationLink { MeasureStep(plan: $plan, current: t.id) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: t.isDone ? "checkmark.circle.fill" : t.isStarted ? "circle.lefthalf.filled" : "circle")
                                .foregroundStyle(t.isDone ? Color.green : t.isStarted ? Color.orange : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).font(.subheadline)
                                ForEach(t.parts, id: \.label) { p in
                                    Text("\(p.label): " + (p.now.map(cmText) ?? "not yet") + (p.by.map { ", \($0.label)" } ?? ""))
                                        .font(.caption).foregroundStyle(p.isDone ? Color.secondary : Color.orange)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One thing to measure: where, the fields, and on to the next.
struct MeasureStep: View {
    @Binding var plan: KitchenPlan
    @State var current: String
    @AppStorage("measuredWith") private var with = KMeasuredBy.tape
    @State private var typed: [String: String] = [:]
    @State private var camera: WallNumber?
    @Environment(\.dismiss) private var dismiss

    private func value(_ p: KMeasurePart) -> Double? { KMeasureText.parse(typed[p.label] ?? "") }

    /// What is wrong with what was typed, or worth a second look.
    private func remark(_ p: KMeasurePart) -> (text: String, stops: Bool)? {
        let text = (typed[p.label] ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard let mm = value(p) else { return ("That is not a length. Write 283.9, or 2.839 m.", true) }
        if !p.range.contains(mm) { return ("\(cmText(mm)) can't be right here. It is between \(cmText(p.range.lowerBound)) and \(cmText(p.range.upperBound)).", true) }
        if mm < 30, p.range.lowerBound < 30, !text.contains(where: \.isLetter) { return ("That is \(cmText(mm)). For metres write the m too, as in 1.512 m.", false) }
        if let now = p.now, let by = p.by, !by.isExact, abs(now - mm) > 100 { return ("That is \(cmText(abs(now - mm))) from what the \(by.label) saw. Worth measuring once more.", false) }
        return nil
    }

    var body: some View {
        if let t = plan.measureTasks.first(where: { $0.id == current }) {
            let ready = t.parts.contains { value($0) != nil } && !t.parts.contains { remark($0)?.stops == true }
            Form {
                Section {
                    Text(t.title).font(.title3.weight(.semibold))
                    // What stands free has no wall to be drawn on.
                    if t.wall != nil || t.id == "ceiling" { MeasureDiagram(plan: plan, task: t).frame(height: 230).listRowInsets(EdgeInsets()) }
                    Text(t.how).font(.subheadline)
                }
                Section {
                    ForEach(t.parts, id: \.label) { p in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(p.label) {
                                HStack(spacing: 4) {
                                    TextField(p.now.map { NumberField.show($0 / 10) } ?? "0", text: Binding(get: { typed[p.label] ?? "" }, set: { typed[p.label] = $0 }))
                                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                                    Text("cm").foregroundStyle(.secondary)
                                }
                            }
                            if let r = remark(p) {
                                Text(r.text).font(.caption).foregroundStyle(r.stops ? Color.red : Color.orange)
                            } else if let now = p.now, let by = p.by {
                                Label("\(cmText(now)), \(by.label)" + (by.isExact ? "" : ". Confirm it."), systemImage: by.icon).font(.caption).foregroundStyle(by.tint)
                            }
                        }
                    }
                    if !t.id.hasPrefix("counter"), !t.id.hasPrefix("sizes") {
                        Picker("Measured with", selection: $with) {
                            Text("Tape").tag(KMeasuredBy.tape)
                            Text("Laser").tag(KMeasuredBy.laser)
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("In cm, or write the unit: 2.839 m, 111 3/4 in. A Bluetooth laser meter that works as a keyboard can type it for you.")
                }
                if t.camera == .wall, let w = t.wall, !t.isDone {
                    Section {
                        Button { camera = WallNumber(id: w) } label: { Label("Read it with the camera", systemImage: "camera.viewfinder") }
                    } footer: {
                        Text("Good to a few cm. It places it on the plan, and the sheet still asks for the tape.")
                    }
                }
                Section {
                    Button { save(t) } label: { Text("Save").frame(maxWidth: .infinity).fontWeight(.semibold) }.disabled(!ready)
                    if let after = next(after: t) {
                        Button { go(after) } label: { Text(t.isDone ? "Next: \(after.title)" : "Skip to: \(after.title)").frame(maxWidth: .infinity) }
                    }
                }
            }
            .navigationTitle("Measure")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $camera) { w in CameraWallScreen(plan: $plan, wall: w.id, forLength: t.id.hasPrefix("wall-")) }
        } else {
            Text("This is no longer in the room.").foregroundStyle(.secondary)
        }
    }

    private func next(after t: KMeasureTask) -> KMeasureTask? {
        let all = plan.measureTasks
        guard let i = all.firstIndex(where: { $0.id == t.id }) else { return nil }
        return (all[(i + 1)...] + all[..<i]).first { !$0.isDone }
    }

    private func go(_ t: KMeasureTask) {
        typed = [:]
        current = t.id
    }

    private func save(_ t: KMeasureTask) {
        let by = t.id.hasPrefix("counter") || t.id.hasPrefix("sizes") ? KMeasuredBy.hand : with
        let planned = next(after: t)?.id
        for p in t.parts { if let mm = value(p) { plan.record(p.what, mm, by: by) } }
        typed = [:]
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let all = plan.measureTasks
        if let now = all.first(where: { $0.id == t.id }) {
            guard now.isDone else { return }
            if let after = next(after: now) { go(after) } else { dismiss() }
        } else if let after = all.first(where: { $0.id == planned && !$0.isDone }) ?? all.first(where: { !$0.isDone }) {
            // Its last size is given, and it is off the list.
            go(after)
        } else { dismiss() }
    }
}

/// Where the tape goes, drawn on the wall or the corner.
private struct MeasureDiagram: View {
    let plan: KitchenPlan
    let task: KMeasureTask

    var body: some View {
        ZStack {
            if case .square(let a, let b)? = task.parts.first?.what {
                Canvas { ctx, size in corner(&ctx, size, a, b) }
            } else if case .hole? = task.parts.first?.what {
                Canvas { ctx, size in hole(&ctx, size) }
            } else if let w = task.wall, w < plan.wallCount {
                WallElevationCanvas(plan: shown(w), wall: w, selected: nil, flagged: [])
                Canvas { ctx, size in marks(&ctx, size, w) }
            } else {
                Canvas { ctx, size in
                    let x = Double(size.width) / 2
                    arrow(&ctx, CGPoint(x: x, y: Double(size.height) - 20), CGPoint(x: x, y: 20), "floor to ceiling")
                }
            }
        }
        .background(Color.black)
    }

    /// Only as high as what is on the wall, so that it is drawn large, and without the pipes already placed.
    private func shown(_ w: Int) -> KitchenPlan {
        var p = plan
        var top = plan.items.filter { plan.stretch(of: $0, on: w) != nil }.map(\.top).max() ?? 900
        for o in plan.openings where o.wall == w { top = max(top, o.sill + o.height) }
        for part in task.parts {
            if case .wall(_, let level) = part.what { top = max(top, level.height) }
            if case .newService(_, _, let up) = part.what, up { top = max(top, part.now ?? 0) }
            if case .service(_, let up) = part.what, up { top = max(top, part.now ?? 0) }
        }
        p.ceiling = min(plan.ceiling, top + 200)
        p.services = []
        return p
    }

    private func arrow(_ ctx: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ text: String, _ colour: Color = .teal) {
        let dx = b.x - a.x, dy = b.y - a.y, long = max(hypot(dx, dy), 0.1), ux = dx / long, uy = dy / long
        var line = Path()
        line.move(to: a); line.addLine(to: b)
        for (p, s) in [(a, CGFloat(1)), (b, CGFloat(-1))] {
            line.move(to: CGPoint(x: p.x + s * (ux * 7 - uy * 4), y: p.y + s * (uy * 7 + ux * 4)))
            line.addLine(to: p)
            line.addLine(to: CGPoint(x: p.x + s * (ux * 7 + uy * 4), y: p.y + s * (uy * 7 - ux * 4)))
        }
        ctx.stroke(line, with: .color(colour), lineWidth: 2)
        guard !text.isEmpty else { return }
        let words = ctx.resolve(Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.black)), took = words.measure(in: CGSize(width: 300, height: 40))
        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        ctx.fill(Path(roundedRect: CGRect(x: m.x - took.width / 2 - 4, y: m.y - took.height / 2 - 1, width: took.width + 8, height: took.height + 2), cornerRadius: 4), with: .color(colour))
        ctx.draw(words, at: m)
    }

    private func marks(_ ctx: inout GraphicsContext, _ size: CGSize, _ w: Int) {
        let long = plan.wallLength(w), fit = ElevationFit(length: long, ceiling: shown(w).ceiling, size: size)
        var spot: (x: Double?, y: Double?) = (nil, nil)
        for p in task.parts {
            switch p.what {
            case .wall(_, let level):
                let y = min(level == .floor ? 120 : level.height, plan.ceiling - 50)
                arrow(&ctx, fit.pt(0, y), fit.pt(long, y), level == .floor ? "at the floor" : level == .counter ? "90 cm up" : "2 m up")
            case .counterHeight, .size(_, .height):
                let it = plan.items.first { $0.wall == w && $0.kind.hasCounter && $0.standsOnFloor }
                let x = it.map { plan.offset(of: $0) + $0.width / 2 } ?? long / 2
                arrow(&ctx, fit.pt(x, 0), fit.pt(x, it?.top ?? 900), "height")
            case .service(_, let up), .newService(_, _, let up):
                if up { spot.y = p.now } else { spot.x = p.now }
            case .opening(let id, let side):
                guard let o = plan.openings.first(where: { $0.id == id }) else { continue }
                let top = o.sill + o.height, mid = o.sill + o.height / 2
                switch side {
                case .left: arrow(&ctx, fit.pt(0, mid), fit.pt(o.offset, mid), "")
                case .width: arrow(&ctx, fit.pt(o.offset, top), fit.pt(o.offset + o.width, top), "width")
                case .sill: arrow(&ctx, fit.pt(o.offset + o.width / 2, 0), fit.pt(o.offset + o.width / 2, o.sill), "sill")
                case .height: arrow(&ctx, fit.pt(o.offset + o.width * 0.8, o.sill), fit.pt(o.offset + o.width * 0.8, top), "")
                }
            default: break
            }
        }
        if task.id.hasPrefix("service") {
            let it = plan.items.first { task.id.hasSuffix("\($0.id)") }
            let x = spot.x ?? it.map { plan.offset(of: $0) + $0.width / 2 } ?? long / 2, y = spot.y ?? 500
            arrow(&ctx, fit.pt(0, y), fit.pt(x, y), "across")
            arrow(&ctx, fit.pt(x, 0), fit.pt(x, y), "up")
            let c = fit.pt(x, y)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.orange))
        }
    }

    /// The corner from above, with its two marks.
    private func corner(_ ctx: inout GraphicsContext, _ size: CGSize, _ a: Int, _ b: Int) {
        let k = min(Double(size.width) / 1100, Double(size.height) / 800) * 0.85
        let c = CGPoint(x: Double(size.width) / 2 - 400 * k, y: Double(size.height) / 2 - 300 * k)
        let along = CGPoint(x: c.x + 800 * k, y: c.y), down = CGPoint(x: c.x, y: c.y + 600 * k)
        var walls = Path()
        walls.move(to: CGPoint(x: c.x + 950 * k, y: c.y)); walls.addLine(to: c); walls.addLine(to: CGPoint(x: c.x, y: c.y + 700 * k))
        ctx.stroke(walls, with: .color(.white), lineWidth: 5)
        ctx.draw(Text("80 cm on wall \(b + 1)").font(.caption2).foregroundStyle(Color.white), at: CGPoint(x: c.x + 420 * k, y: c.y - 12))
        ctx.draw(Text("60 cm on\nwall \(a + 1)").font(.caption2).foregroundStyle(Color.white), at: CGPoint(x: c.x - 34, y: c.y + 300 * k))
        arrow(&ctx, along, down, "measure this")
        for p in [along, down] { ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.orange)) }
    }

    private func hole(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let r = CGRect(x: Double(size.width) * 0.24, y: Double(size.height) * 0.24, width: Double(size.width) * 0.52, height: Double(size.height) * 0.52)
        ctx.fill(Path(r.insetBy(dx: -50, dy: -26)), with: .color(Color(white: 0.3)))
        ctx.fill(Path(roundedRect: r, cornerRadius: 10), with: .color(.black))
        ctx.stroke(Path(roundedRect: r, cornerRadius: 10), with: .color(.white), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        arrow(&ctx, CGPoint(x: r.minX, y: r.minY + r.height * 0.28), CGPoint(x: r.maxX, y: r.minY + r.height * 0.28), "left to right")
        arrow(&ctx, CGPoint(x: r.maxX - 44, y: r.minY), CGPoint(x: r.maxX - 44, y: r.maxY), "front to back")
    }
}

// MARK: the camera

/// What the camera is looking at, ten times a second.
@MainActor final class WallSight: ObservableObject {
    /// Found once both bottom corners are taken.
    @Published var wall: KSeenWall?
    @Published var first: SIMD3<Double>?
    @Published var isSteady = false
    @Published var hint: String?
    /// Live: along the wall and up, once it is known.
    @Published var reading: KSeenWall.Spot?
    @Published var trouble: String?
    /// Where something was taken, to mark it in the view.
    @Published var taken: [SIMD3<Float>] = []
    /// Counts the times the phone lost its place altogether, as after a call: what was taken before no longer lines up.
    @Published var breaks = 0
    private var steady = KSteady()
    private(set) var eye = SIMD3<Double>(0, 0, 0)

    func see(hit: SIMD3<Double>?, eye: SIMD3<Double>, way: SIMD3<Double>) {
        self.eye = eye
        if let wall {
            let spot = wall.spot(from: eye, towards: way)
            reading = spot
            let side = (spot?.angle ?? 90) < KSeenWall.leastAngle
            steady.add(side ? nil : spot.map { SIMD3($0.along / 1000, $0.up / 1000, 0) })
            hint = spot == nil ? "Point at the wall" : side ? "Stand more in front of it: you see the wall from the side" : nil
        } else {
            steady.add(hit)
            hint = hit == nil ? "Move slowly until the phone finds the wall" : nil
        }
        let now = steady.middle() != nil
        if now != isSteady { isSteady = now }
    }

    func middle() -> SIMD3<Double>? { steady.middle() }
    func clear() { steady = KSteady(); isSteady = false }

    /// Back to the wall's first corner.
    func restart() {
        wall = nil
        first = nil
        reading = nil
        taken = []
        clear()
    }
}

struct CameraWallScreen: View {
    @Binding var plan: KitchenPlan
    let wall: Int
    /// Opened to read the wall's own length.
    var forLength = false
    @Environment(\.dismiss) private var dismiss
    @StateObject private var sight = WallSight()
    /// The phone lost its place while the readings were being looked over: they stand, and nothing can be added to them.
    @State private var isOver = false
    @State private var targets: [Target] = []
    @State private var at = 0
    @State private var note: String?
    @State private var useLength = false
    @State private var light = false

    /// One thing to point at once the wall is known.
    private struct Target: Identifiable {
        enum Kind: Equatable {
            /// A pipe, tap or outlet, and the two numbers it gives.
            case point(along: KMeasureWhat, up: KMeasureWhat)
            case extra(KServiceKind)
            case lowCorner(UUID), highCorner(UUID)
            case newLow, newHigh
        }
        let id = UUID()
        var title: String
        var ask: String
        var kind: Kind
        var spot: P2?
    }

    /// Cameras and a tape rarely agree: with the wall's taped length, what is read along it is stretched to match.
    private var stretch: Double { sight.wall?.stretch(to: taped) ?? 1 }
    private var taped: Double? { plan.isMeasured(wall: wall) || (wall < plan.typed.count && plan.typed[wall] != nil) ? plan.wallLength(wall) : nil }

    private var ask: String {
        if sight.wall == nil { return sight.first == nil ? "Stand facing wall \(wall + 1). Point at its bottom LEFT corner, where it meets the floor." : "Now its bottom RIGHT corner, at the floor." }
        return at < targets.count ? targets[at].ask : ""
    }

    private var reviewing: Bool { sight.wall != nil && at >= targets.count }

    var body: some View {
        ZStack {
            if ARWorldTrackingConfiguration.isSupported {
                WallCamera(sight: sight).ignoresSafeArea()
                if !reviewing { crosshair }
            } else {
                Color.black.ignoresSafeArea()
                Text("Measuring with the camera needs an iPhone with its camera free.").foregroundStyle(.secondary).padding()
            }
            VStack(spacing: 10) {
                HStack {
                    Button("Cancel") { finish() }.buttonStyle(.bordered)
                    Spacer()
                    Button { let on = !light; if Torch.set(on) { light = on } } label: { Image(systemName: light ? "flashlight.on.fill" : "flashlight.off.fill") }.buttonStyle(.bordered)
                }
                if let trouble = sight.trouble { banner(trouble, .orange) }
                if let note { banner(note, .orange) } else if !reviewing, let hint = sight.hint { banner(hint, .yellow) }
                Spacer()
                if reviewing { review } else { controls }
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: gather)
        .onChange(of: sight.breaks) { _, _ in
            if reviewing { isOver = true } else { restart() }
        }
    }

    /// From the first corner again, with nothing taken.
    private func restart() {
        sight.restart()
        for i in targets.indices { targets[i].spot = nil }
        at = 0
        isOver = false
        note = "The camera was interrupted, so this wall starts again: point at its bottom LEFT corner."
    }

    private func finish() {
        _ = Torch.set(false)
        dismiss()
    }

    private func banner(_ text: String, _ colour: Color) -> some View {
        Text(text).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 6).background(colour.opacity(0.92), in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.black)
    }

    private var crosshair: some View {
        ZStack {
            Circle().stroke(sight.isSteady ? Color.green : Color.white, lineWidth: 2).frame(width: 34, height: 34)
            Circle().fill(sight.isSteady ? Color.green : Color.white).frame(width: 4, height: 4)
        }
        .shadow(radius: 2)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Text(ask).font(.headline).multilineTextAlignment(.center)
            if sight.wall != nil, let r = sight.reading {
                Text("\(cmText(KSeenWall.rounded(r.along * stretch))) from the left · \(cmText(KSeenWall.rounded(r.up))) up").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button { take() } label: {
                Text(sight.isSteady ? "Take it" : "Hold still…").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.teal).controlSize(.large).disabled(!sight.isSteady || sight.trouble != nil)
            HStack {
                Button("Back") { back() }.disabled(sight.first == nil && sight.wall == nil)
                Spacer()
                if sight.wall != nil { Button("Not there, skip") { skip() } }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: what there is to point at

    private func gather() {
        guard targets.isEmpty else { return }
        defer { if forLength || targets.isEmpty { useLength = true } }
        for t in plan.measureTasks where t.wall == wall && t.camera == .wall && !t.isDone {
            if t.id.hasPrefix("service"), t.parts.count == 2 {
                targets.append(Target(title: t.title, ask: "\(t.title): point at its middle.", kind: .point(along: t.parts[0].what, up: t.parts[1].what)))
            } else if case .opening(let id, _)? = t.parts.first?.what {
                targets.append(Target(title: t.title, ask: "\(t.title): point at its bottom LEFT corner.", kind: .lowCorner(id)))
                targets.append(Target(title: t.title, ask: "\(t.title): now its top RIGHT corner.", kind: .highCorner(id)))
            }
        }
    }

    private func take() {
        guard let p = sight.middle() else { return }
        note = nil
        if sight.wall == nil {
            if let first = sight.first {
                guard let seen = KSeenWall(left: first, right: p) else { note = "Those two are too close together. Point at the other end of the wall."; return }
                guard seen.isSeenRightWay(from: sight.eye) else {
                    note = "That was the left corner, and the one before it the right. Start with the left one, as you face the wall."
                    sight.first = nil
                    sight.taken = []
                    sight.clear()
                    return
                }
                sight.wall = seen
                if abs(first.y - p.y) > 0.06 { note = "One corner was \(Int(abs(first.y - p.y) * 100)) cm higher than the other. If that was not the floor, press Back." }
                sight.taken.append(SIMD3<Float>(p))
            } else {
                sight.first = p
                sight.taken = [SIMD3<Float>(p)]
            }
        } else if let w = sight.wall, at < targets.count {
            targets[at].spot = P2(p.x * 1000, p.y * 1000)
            sight.taken.append(SIMD3<Float>(w.left + w.axis * p.x + SIMD3(0, p.y, 0)))
            at += 1
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        sight.clear()
    }

    private func skip() {
        guard at < targets.count else { return }
        // A window's or door's two corners go together.
        switch targets[at].kind {
        case .lowCorner, .newLow: at += 2
        case .highCorner, .newHigh:
            if targets[at - 1].spot != nil { targets[at - 1].spot = nil; if !sight.taken.isEmpty { sight.taken.removeLast() } }
            at += 1
        default: at += 1
        }
        at = min(at, targets.count)
        sight.clear()
    }

    private func back() {
        note = nil
        if isOver { restart(); return }
        if sight.wall != nil, at > 0 {
            at -= 1
            // A window's second corner means nothing without its first.
            switch targets[at].kind {
            case .highCorner, .newHigh: if at > 0, targets[at - 1].spot == nil { at -= 1 }
            default: break
            }
            if targets[at].spot != nil { targets[at].spot = nil; if !sight.taken.isEmpty { sight.taken.removeLast() } }
        } else if sight.wall != nil {
            sight.wall = nil
            sight.reading = nil
            if !sight.taken.isEmpty { sight.taken.removeLast() }
        } else {
            sight.first = nil
            sight.taken = []
        }
        sight.clear()
    }

    private func more(_ kind: KServiceKind) { targets.append(Target(title: kind.label, ask: "\(kind.label): point at its middle.", kind: .extra(kind))) }

    private func moreWindow() {
        targets.append(Target(title: "Window", ask: "The window: point at its bottom LEFT corner.", kind: .newLow))
        targets.append(Target(title: "Window", ask: "The window: now its top RIGHT corner.", kind: .newHigh))
    }

    // MARK: looking it over

    private func text(_ i: Int) -> String? {
        guard let s = targets[i].spot else { return nil }
        switch targets[i].kind {
        case .point, .extra: return "\(cmText(KSeenWall.rounded(s.x * stretch))) from the left, \(cmText(KSeenWall.rounded(s.y))) up"
        case .lowCorner, .newLow: return nil
        case .highCorner, .newHigh:
            guard i > 0, let low = targets[i - 1].spot else { return nil }
            return "\(cmText(KSeenWall.rounded((s.x - low.x) * stretch))) wide, \(cmText(KSeenWall.rounded(s.y - low.y))) high, \(cmText(KSeenWall.rounded(low.y))) above the floor"
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wall \(wall + 1), by camera").font(.headline)
            if let seen = sight.wall {
                let own = plan.wallLength(wall)
                Text("The camera makes the wall \(cmText(KSeenWall.rounded(seen.length))). \(taped != nil ? "Your tape" : plan.source == "scan" ? "The room scan" : "The plan") says \(cmText(own)), \(cmText(abs(own - seen.length))) apart.")
                    .font(.footnote).foregroundStyle(abs(own - seen.length) > 60 ? Color.orange : Color.secondary)
                if taped == nil { Toggle("Draw the wall with the camera's length", isOn: $useLength).font(.footnote) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(targets.indices, id: \.self) { i in
                        if let said = text(i) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(targets[i].title).font(.subheadline.weight(.semibold))
                                Text(said).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 190)
            Text("Good to a few cm. The sheet marks these \"camera\" and asks for a tape before cutting.").font(.caption).foregroundStyle(.orange)
            HStack {
                Menu {
                    ForEach(KServiceKind.allCases) { kind in Button(kind.label) { more(kind) } }
                    Button("Window") { moreWindow() }
                } label: { Label("Point at something else", systemImage: "plus") }
                .disabled(isOver)
                Spacer()
                Button("Back") { back() }
            }
            .buttonStyle(.bordered)
            Button { use() } label: { Text("Put these on the plan").fontWeight(.semibold).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(.teal).controlSize(.large)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func use() {
        var p = plan
        let k = stretch
        if useLength, taped == nil, let seen = sight.wall { p.record(.wall(wall, .floor), KSeenWall.rounded(seen.length), by: .camera) }
        let long = p.wallLength(wall)
        func along(_ x: Double) -> Double { KSeenWall.rounded(min(max(x * k, 0), long)) }
        func up(_ y: Double) -> Double { KSeenWall.rounded(max(y, 0)) }
        for (i, t) in targets.enumerated() {
            guard let s = t.spot else { continue }
            switch t.kind {
            case .point(let a, let b):
                p.record(a, along(s.x), by: .camera)
                p.record(b, up(s.y), by: .camera)
            case .extra(let kind):
                let one = KService(kind: kind, wall: wall, offset: along(s.x), height: up(s.y))
                p.services.append(one)
                p.record(.service(one.id, up: false), along(s.x), by: .camera)
                p.record(.service(one.id, up: true), up(s.y), by: .camera)
            case .lowCorner, .newLow: break
            case .highCorner, .newHigh:
                guard i > 0, let low = targets[i - 1].spot, s.x > low.x + 50, s.y > low.y + 50 else { continue }
                var id = UUID()
                if case .highCorner(let old) = t.kind { id = old } else {
                    let new = KOpening(kind: .window, wall: wall, offset: along(low.x), width: 100, sill: 0, height: 100)
                    id = new.id
                    p.openings.append(new)
                }
                let isWindow = p.openings.first { $0.id == id }?.kind == .window
                p.record(.opening(id, .left), along(low.x), by: .camera)
                p.record(.opening(id, .width), along(s.x) - along(low.x), by: .camera)
                if isWindow { p.record(.opening(id, .sill), up(low.y), by: .camera) }
                p.record(.opening(id, .height), up(s.y) - (isWindow ? up(low.y) : 0), by: .camera)
            }
        }
        plan = p
        finish()
    }
}

/// The camera picture, and where its middle points.
private struct WallCamera: UIViewRepresentable {
    @ObservedObject var sight: WallSight

    func makeCoordinator() -> Coordinator { Coordinator(sight: sight) }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            view.environment.sceneUnderstanding.options.insert(.collision)
        }
        let coordinator = context.coordinator
        coordinator.view = view
        view.session.delegate = coordinator
        view.session.run(config)
        coordinator.updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak coordinator] _ in coordinator?.tick() }
        return view
    }

    func updateUIView(_ view: ARView, context: Context) { context.coordinator.mark(sight.taken) }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.updates?.cancel()
        view.session.pause()
    }

    @MainActor final class Coordinator: NSObject, ARSessionDelegate {
        let sight: WallSight
        weak var view: ARView?
        var updates: Cancellable?
        private var last: CFTimeInterval = 0
        private var drawn: [SIMD3<Float>] = []
        private var root: AnchorEntity?

        init(sight: WallSight) { self.sight = sight }

        func tick() {
            let now = CACurrentMediaTime()
            guard now - last > 0.1, let view else { return }
            last = now
            let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            guard let ray = view.ray(through: centre) else { return }
            // The wall is a flat sheet once its ends are known, so only those need a hit.
            let hit = sight.wall == nil ? surface(view, centre, ray.origin, ray.direction) : nil
            sight.see(hit: hit.map { SIMD3<Double>($0) }, eye: SIMD3<Double>(ray.origin), way: SIMD3<Double>(ray.direction))
        }

        private func surface(_ view: ARView, _ centre: CGPoint, _ from: SIMD3<Float>, _ way: SIMD3<Float>) -> SIMD3<Float>? {
            if let hit = view.raycast(from: centre, allowing: .existingPlaneGeometry, alignment: .any).first { return place(hit) }
            if let hit = view.scene.raycast(origin: from, direction: way, length: 8, query: .nearest, mask: .all, relativeTo: nil).first { return hit.position }
            return view.raycast(from: centre, allowing: .estimatedPlane, alignment: .any).first.map(place)
        }

        private func place(_ hit: ARRaycastResult) -> SIMD3<Float> {
            let t = hit.worldTransform.columns.3
            return SIMD3<Float>(t.x, t.y, t.z)
        }

        func mark(_ points: [SIMD3<Float>]) {
            guard points != drawn, let view else { return }
            drawn = points
            if let root { view.scene.removeAnchor(root) }
            let fresh = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
            for p in points {
                let ball = ModelEntity(mesh: .generateSphere(radius: 0.015), materials: [UnlitMaterial(color: .systemOrange)])
                ball.position = p
                fresh.addChild(ball)
            }
            if points.count >= 2 {
                let line = ARContainer.Coordinator.makeLine(color: .systemTeal)
                ARContainer.Coordinator.stretch(line, from: points[0], to: points[1])
                fresh.addChild(line)
            }
            view.scene.addAnchor(fresh)
            root = fresh
        }

        nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
            let text: String?
            switch camera.trackingState {
            case .normal: text = nil
            case .notAvailable: text = "The camera can't follow the room"
            case .limited(.excessiveMotion): text = "Slower"
            case .limited(.insufficientFeatures): text = "Too plain or too dark to follow: step back, or turn the light on"
            case .limited(.initializing): text = "Starting: move the phone slowly from side to side"
            case .limited: text = "Finding the room again: point where you were"
            }
            Task { @MainActor in self.sight.trouble = text }
        }

        nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
            let text = "The camera stopped: \(error.localizedDescription)"
            Task { @MainActor in self.sight.trouble = text }
        }

        nonisolated func sessionWasInterrupted(_ session: ARSession) {
            // After a pause what was taken may no longer line up.
            Task { @MainActor in
                self.sight.trouble = "Paused"
                self.sight.breaks += 1
            }
        }
    }
}
