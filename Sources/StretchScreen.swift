import SceneKit
import SwiftUI
import UIKit
import simd

// The fingers on a wall, on its drawing and in the 3D view: one finger moves
// what it takes hold of, two stretch it. What they do to it is worked out in
// WallCabinets.swift.

/// Between points on the screen and millimetres on a wall.
struct WallLens {
    /// Along the wall and up from the floor, under a point of the screen.
    var mm: (CGPoint) -> P2
    /// Where that is on the screen, so far `out` from the wall.
    var pt: (P2, Double) -> CGPoint
    /// Points for a millimetre, near what is held.
    var scale: Double
}

enum FingerPhase {
    /// One or two fingers took hold. Comes again when a second one joins.
    case down([CGPoint])
    case moved([CGPoint])
    case up
    case cancelled
}

/// What the 3D view needs to know while an item is moved and stretched in it.
struct RoomHold {
    var item: UUID
    /// A finger is on it now.
    var live: Bool
    var depth: Bool
    var unit: KLengthUnit
    var catches: [KCatch]
    var onTap: (UUID?) -> Void
    var onPhase: (FingerPhase, WallLens) -> Void
}

/// Lies over a wall's drawing or the 3D view: takes the fingers, and draws the handles, the live sizes and the lines
/// that edges catch on.
final class StretchPad: UIView {
    weak var room: SCNView?
    var onPhase: ((FingerPhase, WallLens) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    var onLayout: (() -> Void)?
    /// On a wall's drawing, its scale and place.
    var fit: ElevationFit?

    private var plan: KitchenPlan?
    private var item: KItem?
    private var wall = 0
    private var depth = false
    private var unit = KLengthUnit.cm
    private var catches: [KCatch] = []
    private var changing: Set<KMeasure> = []

    private var touching: [UITouch] = []
    private var start: [CGPoint] = []
    private enum State { case idle, waiting, one, two, done }
    private var state = State.idle
    private var lens: WallLens?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityIdentifier = "stretch-pad"
        accessibilityLabel = "The wall. Every size can be typed below it."
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
        setNeedsDisplay()
    }

    func show(_ plan: KitchenPlan, _ hold: RoomHold) {
        show(plan, item: hold.item, wall: plan.items.first { $0.id == hold.item }?.wall ?? 0, depth: hold.depth, unit: hold.unit, catches: hold.catches, live: hold.live)
    }

    func show(_ plan: KitchenPlan, item id: UUID?, wall: Int, depth: Bool, unit: KLengthUnit, catches: [KCatch], live: Bool) {
        let now = id.flatMap { id in plan.items.first { $0.id == id } }
        if live, let was = item, let now, was.id == now.id {
            if abs(was.width - now.width) > 0.01 { changing.insert(.width) }
            if abs(was.height - now.height) > 0.01 { changing.insert(.height) }
            if abs(was.depth - now.depth) > 0.01 { changing.insert(.depth) }
        } else if !live { changing = [] }
        self.plan = plan
        item = now
        self.wall = wall
        self.depth = depth
        self.unit = unit
        self.catches = catches
        setNeedsDisplay()
    }

    // MARK: the lens

    /// For the wall's drawing, or for the 3D view on the plane of the item's front.
    private func makeLens() -> WallLens? {
        if let fit {
            return WallLens(mm: { let p = fit.mm($0); return P2(p.along, p.up) }, pt: { p, _ in fit.pt(p.x, p.y) }, scale: fit.scale)
        }
        guard let view = room, let plan, let item, let w = item.wall, w >= 0, w < plan.wallCount else { return nil }
        let f = plan.frame(w), out = item.gap + item.depth
        func world(_ p: P2, _ out: Double) -> SCNVector3 {
            let at = f.point(p.x, out)
            return SCNVector3(Float(at.x / 1000), Float(p.y / 1000), Float(at.y / 1000))
        }
        func screen(_ p: P2, _ out: Double) -> CGPoint {
            let q = view.projectPoint(world(p, out))
            return CGPoint(x: CGFloat(q.x), y: CGFloat(q.y))
        }
        func onWall(_ at: CGPoint) -> P2 {
            let a = view.unprojectPoint(SCNVector3(Float(at.x), Float(at.y), 0)), b = view.unprojectPoint(SCNVector3(Float(at.x), Float(at.y), 1))
            // The ray through the finger, met with the plane of the front.
            let from = P2(Double(a.x), Double(a.z)) * 1000, to = P2(Double(b.x), Double(b.z)) * 1000
            let da = f.out(from) - out, db = f.out(to) - out
            let t = abs(da - db) > 1e-6 ? da / (da - db) : 0
            return P2(f.along(from + (to - from) * t), (Double(a.y) + (Double(b.y) - Double(a.y)) * t) * 1000)
        }
        let middle = P2(item.offset + item.width / 2, item.mount + item.height / 2)
        let p = screen(middle - P2(100, 0), out), q = screen(middle + P2(100, 0), out)
        return WallLens(mm: onWall, pt: screen, scale: max(Double(hypot(p.x - q.x, p.y - q.y)) / 200, 0.01))
    }

    // MARK: fingers

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard state != .done, state != .two else { return }
        for t in touches where touching.count < 2 { touching.append(t) }
        start = touching.map { $0.location(in: self) }
        guard let l = makeLens() else { return }
        lens = l
        if touching.count == 1 {
            state = .waiting
        } else {
            state = .two
            onPhase?(.down(start), l)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let lens else { return }
        let now = touching.map { $0.location(in: self) }
        switch state {
        case .waiting:
            // A finger that only trembles is a tap.
            guard let a = start.first, let b = now.first, hypot(a.x - b.x, a.y - b.y) >= 7 else { return }
            state = .one
            onPhase?(.down(start), lens)
            onPhase?(.moved(now), lens)
        case .one, .two: onPhase?(.moved(now), lens)
        case .idle, .done: break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if state == .waiting, let at = start.first { onTap?(at) }
        finish(touches, .up)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, .cancelled) }

    /// The first finger to lift ends it: one left alone would make the item jump to it.
    private func finish(_ touches: Set<UITouch>, _ how: FingerPhase) {
        if state == .one || state == .two, let lens, touching.contains(where: touches.contains) { onPhase?(how, lens) }
        if touching.contains(where: touches.contains) { state = .done }
        touching.removeAll(where: touches.contains)
        if touching.isEmpty { state = .idle; lens = nil }
    }

    // MARK: drawing

    /// Where the handles are: in the middle of each edge that can be pulled.
    static func handles(of it: KItem) -> [(KHold, P2)] {
        guard it.canStretch else { return [] }
        let x = it.offset + it.width / 2, y = it.mount + it.height / 2
        return [(.left, P2(it.offset, y)), (.right, P2(it.offset + it.width, y)), (.top, P2(x, it.top))] + (it.hangs ? [(.bottom, P2(x, it.mount))] : [])
    }

    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext(), let plan, let lens = makeLens(), wall < plan.wallCount else { return }
        let length = plan.wallLength(wall), teal = UIColor.systemTeal, line = UIColor.systemYellow

        for c in catches where c.way != .out {
            let out = item.map { $0.gap + $0.depth } ?? 0
            let a = c.way == .upright ? P2(c.at, 0) : P2(0, c.at), b = c.way == .upright ? P2(c.at, plan.ceiling) : P2(length, c.at)
            g.setStrokeColor(line.cgColor)
            g.setLineWidth(1.5)
            g.setLineDash(phase: 0, lengths: [5, 4])
            g.move(to: lens.pt(a, out))
            g.addLine(to: lens.pt(b, out))
            g.strokePath()
            g.setLineDash(phase: 0, lengths: [])
        }

        guard let it = item, it.corner == nil, it.wall == wall else { return }
        let out = it.gap + it.depth
        let ring = [P2(it.offset, it.mount), P2(it.offset + it.width, it.mount), P2(it.offset + it.width, it.top), P2(it.offset, it.top)].map { lens.pt($0, out) }
        g.setStrokeColor(teal.cgColor)
        g.setLineWidth(2.5)
        g.addLines(between: ring + [ring[0]])
        g.strokePath()
        guard it.canStretch else { return }

        if room != nil {
            // From the wall to the front, along the lower edge of the side that is seen.
            let x = lens.pt(P2(it.offset, it.mount), 0).x < ring[0].x ? it.offset : it.offset + it.width
            g.setLineWidth(depth ? 3 : 1.2)
            g.move(to: lens.pt(P2(x, it.mount), it.gap))
            g.addLine(to: lens.pt(P2(x, it.mount), out))
            g.strokePath()
        }
        if !depth {
            for (_, p) in Self.handles(of: it) {
                let c = lens.pt(p, out), r: CGFloat = 9
                let dot = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                g.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.5).cgColor)
                g.setFillColor(UIColor.white.cgColor)
                g.fillEllipse(in: dot)
                g.setShadow(offset: .zero, blur: 0, color: nil)
                g.setLineWidth(3)
                g.strokeEllipse(in: dot)
            }
        }
        // The sizes, outside the edges they belong to.
        let top = mid(ring[2], ring[3]), right = mid(ring[1], ring[2]), left = mid(ring[0], ring[3]), low = mid(ring[0], ring[1])
        pill(unit.text(it.width), CGPoint(x: top.x, y: top.y - 24), changing.contains(.width))
        let atRight = right.x + 84 < bounds.width
        pill(unit.text(it.height), CGPoint(x: atRight ? right.x + 46 : left.x - 46, y: right.y), changing.contains(.height))
        pill("\(unit.text(it.depth)) deep", CGPoint(x: low.x, y: low.y + 24), changing.contains(.depth) || depth)
        if let c = catches.first { pill("At \(c.what)", CGPoint(x: bounds.midX, y: 16), true, line) }
        if depth, room == nil { side(it, plan, g) }
    }

    private func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

    private func pill(_ text: String, _ at: CGPoint, _ strong: Bool, _ colour: UIColor = .systemTeal) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: strong ? 15 : 12, weight: .semibold)
        let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: strong ? UIColor.black : UIColor.white])
        let size = words.size(), w = size.width + 14, h = size.height + 6
        // Never off the edge of the screen.
        let x = min(max(at.x, w / 2 + 3), bounds.width - w / 2 - 3), y = min(max(at.y, h / 2 + 3), bounds.height - h / 2 - 3)
        let box = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
        (strong ? colour : UIColor(white: 0.12, alpha: 0.88)).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: h / 2).fill()
        words.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 3))
    }

    /// The wall from its side, beside the drawing, since a depth cannot be seen from the front.
    private func side(_ it: KItem, _ plan: KitchenPlan, _ g: CGContext) {
        let here = plan.items.filter { $0.wall == wall && $0.corner == nil && ($0.id == it.id || ($0.offset < it.offset + it.width && it.offset < $0.offset + $0.width)) }
        let deep = max(here.map { $0.gap + $0.depth }.max() ?? 600, 600) + 100, size = CGSize(width: 132, height: 150)
        let scale = min((size.width - 20) / CGFloat(deep), (size.height - 30) / CGFloat(plan.ceiling))
        let middle = fit?.pt(it.offset + it.width / 2, 0).x ?? 0
        let box = CGRect(x: middle > bounds.midX ? 6 : bounds.width - size.width - 6, y: bounds.height - size.height - 6, width: size.width, height: size.height)
        UIColor(white: 0.10, alpha: 0.94).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: 10).fill()
        let x0 = box.minX + 10, floor = box.maxY - 10
        g.setStrokeColor(UIColor.white.cgColor)
        g.setLineWidth(2)
        g.move(to: CGPoint(x: x0, y: floor - CGFloat(plan.ceiling) * scale))
        g.addLine(to: CGPoint(x: x0, y: floor))
        g.addLine(to: CGPoint(x: box.maxX - 8, y: floor))
        g.strokePath()
        for one in here.sorted(by: { a, _ in a.id != it.id }) {
            let r = CGRect(x: x0 + CGFloat(one.gap) * scale, y: floor - CGFloat(one.top) * scale, width: CGFloat(one.depth) * scale, height: CGFloat(one.height) * scale)
            (one.id == it.id ? UIColor.systemTeal : UIColor(white: 0.62, alpha: 1)).setFill()
            g.fill(r)
            g.setStrokeColor(UIColor.black.cgColor)
            g.setLineWidth(0.8)
            g.stroke(r)
        }
        NSAttributedString(string: "From the side", attributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.white]).draw(at: CGPoint(x: box.minX + 16, y: box.minY + 3))
    }
}

/// The pad over a wall's drawing.
struct WallPad: UIViewRepresentable {
    let plan: KitchenPlan
    let wall: Int
    let item: UUID?
    let fit: ElevationFit
    let depth: Bool
    let unit: KLengthUnit
    let catches: [KCatch]
    let live: Bool
    let onTap: (CGPoint) -> Void
    let onPhase: (FingerPhase, WallLens) -> Void

    func makeUIView(context: Context) -> StretchPad { StretchPad(frame: .zero) }

    func updateUIView(_ pad: StretchPad, context: Context) {
        pad.fit = fit
        pad.onTap = onTap
        pad.onPhase = onPhase
        pad.show(plan, item: item, wall: wall, depth: depth, unit: unit, catches: catches, live: live)
    }
}

// MARK: under the drawing

/// The sizes of what is held, each to be typed exactly, and how the fingers work.
struct StretchBar: View {
    /// The room without what the finger is doing to it now.
    @Binding var plan: KitchenPlan
    /// As it is drawn now.
    let item: KItem
    let problems: [KIssue]
    @Binding var depth: Bool
    @Binding var magnet: Bool
    @Binding var unit: KLengthUnit
    let onDetails: () -> Void

    private enum Field: String, Identifiable { case width, height, depth, up, along; var id: String { rawValue } }
    @State private var typing: Field?
    @State private var text = ""
    @State private var wrong: String?

    private func name(_ f: Field) -> String {
        switch f {
        case .width: return "Width"
        case .height: return "Height"
        case .depth: return "Depth"
        case .up: return "Above the floor"
        case .along: return "From the left"
        }
    }

    private func value(_ f: Field) -> Double {
        switch f {
        case .width: return item.width
        case .height: return item.height
        case .depth: return item.depth
        case .up: return item.mount
        case .along: return item.offset
        }
    }

    private func byEye(_ f: Field) -> Bool {
        switch f {
        case .width: return item.drawnSizes.contains(.along)
        case .height: return item.drawnSizes.contains(.height)
        case .depth: return item.drawnSizes.contains(.depth)
        case .up: return item.drawnSpot?.contains(.up) == true
        case .along: return item.drawnSpot?.contains(.along) == true
        }
    }

    private func set(_ f: Field) {
        guard let mm = unit.parse(text), mm > 0 || f == .up || f == .along, mm < 20_000 else {
            wrong = "\"\(text)\" is not a length. Nothing was changed. Type a number, like 90.8, or with its unit: 35 3/4 in."
            return
        }
        switch f {
        case .width: plan.setExactly(.width, mm, on: item.id)
        case .height: plan.setExactly(.height, mm, on: item.id)
        case .depth: plan.setExactly(.depth, mm, on: item.id)
        case .up: plan.putExactly(.up, mm, on: item.id)
        case .along: plan.putExactly(.along, mm, on: item.id)
        }
    }

    private func chip(_ f: Field) -> some View {
        Button {
            text = unit.field(value(f))
            typing = f
        } label: {
            VStack(spacing: 1) {
                Text(name(f)).font(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    if byEye(f) { Circle().fill(.orange).frame(width: 6, height: 6) }
                    Text(unit.text(value(f))).font(.footnote.monospacedDigit().weight(.semibold))
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityLabel("\(name(f)), \(unit.text(value(f)))\(byEye(f) ? ", set by eye" : "")")
        .accessibilityHint("Type it exactly")
    }

    var body: some View {
        let open = !item.drawnSizes.isEmpty || item.drawnSpot?.isEmpty == false
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if open { Button("Keep these sizes") { confirm() }.tint(.orange) }
                Button("Details", action: onDetails)
            }
            .font(.footnote)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if item.canStretch { chip(.width); chip(.height); chip(.depth) }
                    if item.hangs { chip(.up) }
                    chip(.along)
                }
            }
            HStack(spacing: 8) {
                if item.canStretch {
                    Picker("Fingers change", selection: $depth) {
                        Text("Width, height").tag(false)
                        Text("Depth").tag(true)
                    }
                    .pickerStyle(.segmented)
                } else {
                    Text("Its size is the product's own. Drag it to move it.").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                Button { magnet.toggle() } label: { Image(systemName: magnet ? "dot.squareshape.split.2x2" : "squareshape.split.2x2.dotted") }
                    .tint(magnet ? .teal : .gray)
                    .accessibilityLabel(magnet ? "Edges catch on lines: on" : "Edges catch on lines: off")
                Button(unit == .cm ? "cm" : "in") { unit = unit == .cm ? .inches : .cm }
                    .accessibilityLabel("Units: \(unit.label)")
            }
            .font(.footnote)
            // Always as high, so the drawing keeps its size under the finger when a warning comes or goes.
            VStack(alignment: .leading, spacing: 3) {
                if problems.isEmpty { Label("Nothing in its way", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(problems.prefix(2).enumerated()), id: \.offset) { i, p in
                    Label(p.text + (i == 1 && problems.count > 2 ? " (\(problems.count - 2) more in Checks)" : ""), systemImage: p.level == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(p.level == .error ? .red : .orange)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 66, maxHeight: 66, alignment: .topLeading)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal)
        .padding(.top, 8)
        .alert(typing.map(name) ?? "", isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } }), presenting: typing) { f in
            TextField(unit.label, text: $text).keyboardType(.numbersAndPunctuation)
            Button("Set") { set(f) }
            Button("Cancel", role: .cancel) {}
        } message: { f in
            Text("In \(unit == .cm ? "centimetres" : "inches"), or write the unit: 90.8 cm, 35 3/4 in. " + stays(f))
        }
        .alert("Not changed", isPresented: Binding(get: { wrong != nil }, set: { if !$0 { wrong = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(wrong ?? "") }
    }

    /// What holds still when it is typed.
    private func stays(_ f: Field) -> String {
        switch f {
        case .width: return plan.growsBack(item, .width) ? "Its right edge stays where it is." : "Its left edge stays where it is."
        case .height: return !item.hangs ? "" : plan.growsBack(item, .height) ? "Its top stays where it is." : "Its underside stays where it is."
        case .depth: return ""
        case .up: return "Measured to its underside."
        case .along: return "From the wall's left end, as you face it."
        }
    }

    private func confirm() {
        guard let i = plan.items.firstIndex(where: { $0.id == item.id }) else { return }
        plan.items[i].confirmDrawn()
    }
}

/// Places a new wall cabinet: over or beside a fridge, or anywhere on a wall.
struct WallCabinetMenu: View {
    let plan: KitchenPlan
    /// nil for every wall.
    let wall: Int?
    let onAdd: (KItem) -> Void

    private var offers: [(String, KItem)] {
        var out: [(String, KItem)] = []
        for fridge in plan.items where fridge.kind == .fridge && fridge.wall != nil && (wall == nil || fridge.wall == wall) {
            if let it = plan.cabinetAbove(fridge) { out.append(("Above \(fridge.title)", it)) }
            if let it = plan.cabinetBeside(fridge, atLeft: true) { out.append(("Left of \(fridge.title)", it)) }
            if let it = plan.cabinetBeside(fridge, atLeft: false) { out.append(("Right of \(fridge.title)", it)) }
        }
        return out
    }

    var body: some View {
        Menu {
            let all = offers
            ForEach(all.indices, id: \.self) { i in Button(all[i].0) { onAdd(all[i].1) } }
            ForEach(wall.map { [$0] } ?? Array(0..<plan.wallCount), id: \.self) { w in
                Button(all.isEmpty ? "On wall \(w + 1)" : "Elsewhere on wall \(w + 1)") { onAdd(plan.cabinetOn(wall: w)) }
            }
        } label: { Label("Wall cabinet", systemImage: "plus").lineLimit(1).fixedSize() }
    }
}

// MARK: in an item's own sheet

/// How a hung cabinet is held, by what its wall is made of.
struct HangingSection: View {
    @Binding var plan: KitchenPlan
    let item: KItem

    var body: some View {
        let walls = plan.wallsBehind(item)
        if !walls.isEmpty, let cabinet = plan.cabinet(item) {
            Section {
                // Two for one that turns a corner.
                ForEach(walls, id: \.self) { w in
                    Picker("Wall \(w + 1) is", selection: Binding(get: { plan.wallKind(w) }, set: { new in
                        var all = plan.wallKinds ?? [:]
                        all[w] = new
                        plan.wallKinds = all.isEmpty ? nil : all
                    })) {
                        Text("Not checked yet").tag(KWallKind?.none)
                        ForEach(KWallKind.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                }
                ForEach(Array(cabinet.professional.enumerated()), id: \.offset) { _, p in Text(p.en).font(.footnote) }
                if let url = URL(string: KHanger.url) { Link("\(KHanger.name), the maker's page", destination: url).font(.footnote) }
                if walls.contains(where: { plan.wallKind($0) == .drywall }), let url = URL(string: KHanger.drywallURL) { Link("Home Depot: hanging wall cabinets on studs", destination: url).font(.footnote) }
            } header: {
                Text("Hanging it")
            } footer: {
                Text("Not known to the app: pipes and wires inside the wall, and how strong it is. Look with a detector before anybody drills.")
            }
        }
    }
}

/// The air a fridge's maker asks for.
struct AirSection: View {
    let item: KItem
    var body: some View {
        if let air = item.air {
            Section {
                if let mm = air.behind { LabeledContent("Behind", value: (air.ownManual ? "more than " : "") + cmText(mm)) }
                if let mm = air.above { LabeledContent("Above", value: cmText(mm)) }
                if let mm = air.beside { LabeledContent("Each side", value: cmText(mm)) }
                Text(air.en).font(.footnote)
                ForEach(air.links, id: \.url) { link in
                    if let url = URL(string: link.url) { Link(link.name, destination: url).font(.footnote) }
                }
            } header: { Text("Air it needs") }
        }
    }
}
