import SwiftUI
import simd

/// What is picked in the kitchen editor.
enum KSelection: Equatable, Identifiable {
    case item(UUID)
    case opening(UUID)
    case service(UUID)

    var id: UUID {
        switch self {
        case .item(let id), .opening(let id), .service(let id): return id
        }
    }
}

enum KitchenPaint {
    static let wood = Color(red: 0.80, green: 0.66, blue: 0.45)
    static let steel = Color(red: 0.62, green: 0.68, blue: 0.74)
    static let water = Color(red: 0.42, green: 0.66, blue: 0.90)
    static let heat = Color(red: 0.85, green: 0.45, blue: 0.35)

    static func fill(_ kind: KItemKind) -> Color {
        switch kind {
        case .base, .filler, .tall, .island, .wallCabinet, .other, .niche, .closet, .shelving, .media, .desk: return wood
        case .sink, .toilet, .vanity, .shower, .tub: return water
        case .cooktop, .stove: return heat
        case .fridge, .dishwasher, .microwave, .hood, .washer: return steel
        }
    }

    static func service(_ kind: KServiceKind) -> Color {
        switch kind {
        case .water: return .blue
        case .drain: return .brown
        case .gas: return .yellow
        case .outlet: return .green
        }
    }

    static func letter(_ kind: KServiceKind) -> String {
        switch kind {
        case .water: return "W"
        case .drain: return "D"
        case .gas: return "G"
        case .outlet: return "E"
        }
    }

    static func short(_ it: KItem) -> String {
        let cm = Int((it.width / 10).rounded())
        if let corner = it.corner { return "Corner \(cm)+\(Int((corner.length / 10).rounded()))" }
        if !it.name.isEmpty { return "\(it.name.prefix(8)) \(cm)" }
        switch it.kind {
        case .base: return "B \(cm)"
        case .sink: return "Sink \(cm)"
        case .cooktop: return "Cook \(cm)"
        case .dishwasher: return "DW \(cm)"
        case .filler: return "\(cm)"
        case .stove: return "Stove \(cm)"
        case .fridge: return "Fridge \(cm)"
        case .tall: return "Tall \(cm)"
        case .wallCabinet: return "W \(cm)"
        case .hood: return "Hood \(cm)"
        case .microwave: return "MW \(cm)"
        case .island: return "Island"
        case .toilet: return "WC"
        case .vanity: return "Basin \(cm)"
        case .shower: return "Shower \(cm)"
        case .tub: return "Bath \(cm)"
        case .washer: return "Wash \(cm)"
        case .niche: return "Niche \(cm)"
        case .closet: return "Closet \(cm)"
        case .shelving: return "Books \(cm)"
        case .media: return "TV \(cm)"
        case .desk: return "Desk \(cm)"
        case .other: return "\(cm)"
        }
    }
}

private func outline(_ pts: [CGPoint]) -> Path {
    var path = Path()
    guard let first = pts.first else { return path }
    path.move(to: first)
    for p in pts.dropFirst() { path.addLine(to: p) }
    path.closeSubpath()
    return path
}

// MARK: plan (from above)

/// Fits the room into a view, then applies the user's zoom and pan.
struct PlanFit {
    let scale: Double       // points per mm
    let centre: P2          // plan point shown at the middle of the view
    let middle: CGPoint

    init(plan: KitchenPlan, size: CGSize, zoom: Double, pan: CGSize, margin: Double = 48) {
        var pts = plan.corners
        // Islands only stretch the view when there is no room outline to hold it steady.
        if plan.corners.count < 3 {
            for it in plan.items where it.wall == nil { pts.append(contentsOf: plan.footprint(it)) }
        }
        var lo = P2(Double.infinity, Double.infinity), hi = P2(-Double.infinity, -Double.infinity)
        for p in pts {
            lo = P2(min(lo.x, p.x), min(lo.y, p.y))
            hi = P2(max(hi.x, p.x), max(hi.y, p.y))
        }
        if pts.isEmpty { lo = P2(0, 0); hi = P2(1000, 1000) }
        let spanX = max(hi.x - lo.x, 500), spanY = max(hi.y - lo.y, 500)
        let w = max(Double(size.width) - 2 * margin, 50), h = max(Double(size.height) - 2 * margin, 50)
        scale = min(w / spanX, h / spanY) * zoom
        centre = (lo + hi) / 2
        middle = CGPoint(x: Double(size.width) / 2 + Double(pan.width), y: Double(size.height) / 2 + Double(pan.height))
    }

    func pt(_ p: P2) -> CGPoint {
        CGPoint(x: Double(middle.x) + (p.x - centre.x) * scale, y: Double(middle.y) + (p.y - centre.y) * scale)
    }

    func mm(_ p: CGPoint) -> P2 {
        P2((Double(p.x) - Double(middle.x)) / scale + centre.x, (Double(p.y) - Double(middle.y)) / scale + centre.y)
    }
}

struct KitchenPlanCanvas: View {
    let plan: KitchenPlan
    let selected: KSelection?
    let flagged: Set<UUID>
    var selectedWall: Int? = nil
    let dark: Bool
    let zoom: Double
    let pan: CGSize

    var body: some View {
        Canvas { ctx, size in
            let fit = PlanFit(plan: plan, size: size, zoom: zoom, pan: pan)
            let ink: Color = dark ? .white : .black
            drawRoom(&ctx, fit, ink)
            drawItems(&ctx, fit, ink, hung: false)
            drawItems(&ctx, fit, ink, hung: true)
            drawOpenings(&ctx, fit, ink)
            drawServices(&ctx, fit, ink)
            drawTriangle(&ctx, fit)
            drawWallLabels(&ctx, fit, ink)
        }
    }

    private func drawRoom(_ ctx: inout GraphicsContext, _ fit: PlanFit, _ ink: Color) {
        guard plan.corners.count >= 2 else { return }
        if plan.closed && plan.corners.count >= 3 {
            ctx.fill(outline(plan.corners.map(fit.pt)), with: .color(ink.opacity(0.06)))
        }
        for w in 0..<plan.wallCount {
            let e = plan.wallEnds(w)
            var path = Path()
            path.move(to: fit.pt(e.a))
            path.addLine(to: fit.pt(e.b))
            let colour: Color = selectedWall == w ? .teal : ink
            ctx.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: selectedWall == w ? 7 : 5, lineCap: .round))
        }
    }

    private func drawWallLabels(_ ctx: inout GraphicsContext, _ fit: PlanFit, _ ink: Color) {
        for w in 0..<plan.wallCount {
            let f = plan.frame(w)
            let mid = fit.pt(f.point(f.length / 2, 0))
            let out = CGPoint(x: Double(mid.x) - f.normal.x * 18, y: Double(mid.y) - f.normal.y * 18)
            let typed = w < plan.typed.count && plan.typed[w] != nil
            let text = "\(w + 1) · \(metresText(f.length))\(typed ? " ✓" : "")"
            ctx.draw(Text(text).font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(selectedWall == w ? Color.teal : ink.opacity(0.8)), at: out)
        }
    }

    private func drawItems(_ ctx: inout GraphicsContext, _ fit: PlanFit, _ ink: Color, hung: Bool) {
        for it in plan.items where it.standsOnFloor != hung {
            let shape = outline(plan.outline(of: it).map(fit.pt))
            let isPicked = selected == .item(it.id)
            let bad = flagged.contains(it.id)
            if hung {
                ctx.fill(shape, with: .color(KitchenPaint.fill(it.kind).opacity(0.25)))
                ctx.stroke(shape, with: .color(bad ? .red : ink.opacity(0.7)),
                           style: StrokeStyle(lineWidth: isPicked ? 3 : 1.2, dash: [5, 3]))
            } else {
                ctx.fill(shape, with: .color(KitchenPaint.fill(it.kind).opacity(it.kind == .filler ? 0.35 : 0.85)))
                ctx.stroke(shape, with: .color(bad ? .red : ink.opacity(0.7)), lineWidth: isPicked ? 3 : (bad ? 2 : 1))
            }
            if isPicked { ctx.stroke(shape, with: .color(.teal), lineWidth: 3) }
            if it.corner?.missing.contains(.curve) == true, let curve = plan.cornerShape(it)?.curve, curve.count > 1 {
                // Its radius is not known yet: drawn as large as it fits, dashed.
                var path = Path()
                path.move(to: fit.pt(curve[0]))
                for p in curve.dropFirst() { path.addLine(to: fit.pt(p)) }
                ctx.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 3, dash: [3, 2]))
            }
            let fp = plan.footprint(it)
            let c = fit.pt((fp[0] + fp[2]) / 2)
            // Hung units sit over base units, so their label goes nearer the wall.
            let at = hung ? fit.pt((fp[0] + fp[1]) / 2 + (fp[3] - fp[0]) * 0.28) : c
            if it.width * fit.scale > 26 {
                ctx.draw(Text(KitchenPaint.short(it)).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(dark && hung ? Color.white : Color.black), at: at)
            }
        }
    }

    private func drawOpenings(_ ctx: inout GraphicsContext, _ fit: PlanFit, _ ink: Color) {
        for o in plan.openings where o.wall >= 0 && o.wall < plan.wallCount {
            let f = plan.frame(o.wall)
            let a = fit.pt(f.point(o.offset, 0)), b = fit.pt(f.point(o.offset + o.width, 0))
            var gap = Path()
            gap.move(to: a)
            gap.addLine(to: b)
            let picked = selected == .opening(o.id)
            let background: Color = dark ? .black : .white
            ctx.stroke(gap, with: .color(background), lineWidth: 7)
            switch o.kind {
            case .window:
                ctx.stroke(gap, with: .color(picked ? .teal : .cyan), lineWidth: picked ? 5 : 3)
            case .passage:
                ctx.stroke(gap, with: .color(picked ? .teal : ink.opacity(0.6)), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            case .door:
                ctx.stroke(gap, with: .color(picked ? .teal : .orange), lineWidth: picked ? 4 : 2)
                // The swing, drawn as if it opens into the room from its left end.
                var swing = Path()
                swing.move(to: a)
                for step in 0...8 {
                    let t = Double(step) / 8 * Double.pi / 2
                    let p = f.point(o.offset, 0) + (f.axis * cos(t) + f.normal * sin(t)) * o.width
                    swing.addLine(to: fit.pt(p))
                }
                ctx.stroke(swing, with: .color(Color.orange.opacity(0.55)), lineWidth: 1)
            }
        }
    }

    private func drawServices(_ ctx: inout GraphicsContext, _ fit: PlanFit, _ ink: Color) {
        for s in plan.services {
            guard let p = plan.position(s) else { continue }
            let c = fit.pt(p)
            let picked = selected == .service(s.id)
            let r: Double = picked ? 9 : 7
            let dot = Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: 2 * r, height: 2 * r))
            ctx.fill(dot, with: .color(KitchenPaint.service(s.kind)))
            ctx.stroke(dot, with: .color(picked ? .teal : ink), lineWidth: picked ? 2.5 : 1)
            ctx.draw(Text(KitchenPaint.letter(s.kind)).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.black), at: c)
        }
    }

    private func drawTriangle(_ ctx: inout GraphicsContext, _ fit: PlanFit) {
        guard let tri = plan.workTriangle else { return }
        let pts = [tri.sink, tri.cook, tri.fridge].map(fit.pt)
        ctx.stroke(outline(pts), with: .color(Color.purple.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
    }
}

// MARK: one wall (from inside the room)

struct ElevationFit {
    let scale: Double
    let left: Double
    let floorY: Double
    let ceiling: Double

    init(length: Double, ceiling: Double, size: CGSize, zoom: Double = 1, pan: CGSize = .zero) {
        let side = 24.0, top = 16.0, bottom = 52.0
        let w = max(Double(size.width) - 2 * side, 50), h = max(Double(size.height) - top - bottom, 50)
        let height = max(ceiling, 500)
        let whole = min(w / max(length, 200), h / height)
        scale = whole * zoom
        // Zoomed about the middle of the view, then moved.
        let midX = Double(size.width) / 2, midY = Double(size.height) / 2
        left = ((Double(size.width) - max(length, 200) * whole) / 2 - midX) * zoom + midX + Double(pan.width)
        floorY = (top + height * whole - midY) * zoom + midY + Double(pan.height)
        self.ceiling = height
    }

    /// `along` the wall from its left end, `up` from the floor.
    func pt(_ along: Double, _ up: Double) -> CGPoint {
        CGPoint(x: left + along * scale, y: floorY - up * scale)
    }

    func mm(_ p: CGPoint) -> (along: Double, up: Double) {
        ((Double(p.x) - left) / scale, (floorY - Double(p.y)) / scale)
    }

    func rect(_ along: Double, _ up: Double, _ width: Double, _ height: Double) -> CGRect {
        CGRect(x: left + along * scale, y: floorY - (up + height) * scale, width: width * scale, height: height * scale)
    }
}

struct WallElevationCanvas: View {
    let plan: KitchenPlan
    let wall: Int
    let selected: KSelection?
    let flagged: Set<UUID>
    var zoom = 1.0
    var pan = CGSize.zero

    var body: some View {
        Canvas { ctx, size in
            guard wall >= 0, wall < plan.wallCount else { return }
            let length = plan.wallLength(wall)
            let fit = ElevationFit(length: length, ceiling: plan.ceiling, size: size, zoom: zoom, pan: pan)
            let ink = Color.white

            let face = Path(fit.rect(0, 0, length, fit.ceiling))
            ctx.fill(face, with: .color(ink.opacity(0.07)))
            ctx.stroke(face, with: .color(ink.opacity(0.8)), lineWidth: 1.5)

            for o in plan.openings where o.wall == wall {
                var r = Path(fit.rect(o.offset, o.sill, o.width, o.height))
                if o.archRise > 0 {
                    r = Path()
                    r.move(to: fit.pt(o.offset, o.sill))
                    for k in 0...24 {
                        let x = o.width * Double(k) / 24
                        r.addLine(to: fit.pt(o.offset + x, o.sill + o.clearHeight(at: x)))
                    }
                    r.addLine(to: fit.pt(o.offset + o.width, o.sill))
                    r.closeSubpath()
                }
                let picked = selected == .opening(o.id)
                let colour: Color = o.kind == .window ? .cyan : (o.kind == .door ? .orange : ink.opacity(0.6))
                ctx.fill(r, with: .color(colour.opacity(0.18)))
                ctx.stroke(r, with: .color(picked ? .teal : colour), style: StrokeStyle(lineWidth: picked ? 3 : 1.5, dash: o.kind == .passage ? [4, 4] : []))
                ctx.draw(Text(o.kind.label).font(.system(size: 9)).foregroundStyle(colour),
                         at: fit.pt(o.offset + o.width / 2, o.sill + o.height / 2))
            }

            // Deeper things first so a hood draws over the wall behind it, not under.
            for it in plan.items.sorted(by: { $0.mount < $1.mount }) {
                guard let span = plan.stretch(of: it, on: wall) else { continue }
                let r = Path(fit.rect(span.a, it.mount, span.length, it.height))
                let picked = selected == .item(it.id)
                let bad = flagged.contains(it.id)
                ctx.fill(r, with: .color(KitchenPaint.fill(it.kind).opacity(0.85)))
                ctx.stroke(r, with: .color(picked ? .teal : (bad ? .red : Color.black.opacity(0.7))), lineWidth: picked ? 3 : (bad ? 2 : 1))
                // A made-to-measure cabinet shows its doors and drawers, each door pointing at its hinges.
                if let cabinet = plan.cabinet(it) {
                    for shape in cabinet.frontDrawing(it.wall == wall ? 0 : 1).shapes where shape.look != .hidden || !shape.closed {
                        var line = Path()
                        for (i, p) in shape.points.enumerated() {
                            let at = fit.pt(span.a + p.x, it.mount + p.y)
                            if i == 0 { line.move(to: at) } else { line.addLine(to: at) }
                        }
                        if shape.closed { line.closeSubpath() }
                        ctx.stroke(line, with: .color(Color.black.opacity(shape.look == .hidden ? 0.3 : 0.55)), style: StrokeStyle(lineWidth: 0.8, dash: shape.look == .hidden ? [3, 3] : []))
                    }
                }
                if span.length * fit.scale > 24 {
                    ctx.draw(Text(KitchenPaint.short(it)).font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.black),
                             at: fit.pt((span.a + span.b) / 2, it.mount + it.height / 2))
                }
            }

            // The air a fridge needs, dashed round it.
            for it in plan.items where it.wall == wall {
                guard let air = it.air, let up = air.above, let side = air.beside else { continue }
                ctx.stroke(Path(fit.rect(it.offset - side, it.mount, it.width + 2 * side, it.height + up)), with: .color(.cyan),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }

            for s in plan.services where s.wall == wall {
                let c = fit.pt(s.offset, s.height)
                let picked = selected == .service(s.id)
                let r: Double = picked ? 9 : 7
                let dot = Path(ellipseIn: CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: 2 * r, height: 2 * r))
                ctx.fill(dot, with: .color(KitchenPaint.service(s.kind)))
                ctx.stroke(dot, with: .color(picked ? .teal : ink), lineWidth: picked ? 2.5 : 1)
                ctx.draw(Text(KitchenPaint.letter(s.kind)).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.black), at: c)
            }

            // Dimension chain along the floor: every edge of what stands on it.
            var marks: [Double] = [0, length]
            for it in plan.items where it.standsOnFloor {
                guard let span = plan.stretch(of: it, on: wall) else { continue }
                marks.append(max(0, min(length, span.a)))
                marks.append(max(0, min(length, span.b)))
            }
            marks.sort()
            var edges: [Double] = []
            for m in marks where edges.last == nil || m - edges.last! > 1 { edges.append(m) }
            let baseY = fit.floorY + 10
            var chain = Path()
            chain.move(to: CGPoint(x: fit.left, y: baseY))
            chain.addLine(to: CGPoint(x: fit.left + length * fit.scale, y: baseY))
            for m in edges {
                chain.move(to: CGPoint(x: fit.left + m * fit.scale, y: baseY - 4))
                chain.addLine(to: CGPoint(x: fit.left + m * fit.scale, y: baseY + 4))
            }
            ctx.stroke(chain, with: .color(ink.opacity(0.7)), lineWidth: 1)
            if edges.count >= 2 {
                for i in 0..<(edges.count - 1) {
                    let a = edges[i], b = edges[i + 1]
                    let cm = (b - a) / 10
                    let label = abs(cm - cm.rounded()) < 0.05 ? String(Int(cm.rounded())) : String(format: "%.1f", cm)
                    let y = baseY + (i % 2 == 0 ? 14 : 28)
                    ctx.draw(Text(label).font(.system(size: 10).monospacedDigit()).foregroundStyle(ink.opacity(0.85)),
                             at: CGPoint(x: fit.left + (a + b) / 2 * fit.scale, y: y))
                }
            }
        }
    }
}
