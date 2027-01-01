import SwiftUI
import UIKit
import simd

// MARK: reading a product's box

/// Sends a photo of a product's box to the server, which reads the printed
/// measurements. The key for the AI service lives on that server.
enum BoxService {
    static let endpoint = URL(string: "https://web-production-4d59e.up.railway.app/read-box")!

    static func read(image: UIImage) async throws -> BoxReading {
        guard let photo = SketchService.dataURL(image) else {
            throw SketchService.Failure(message: "The photo could not be prepared.")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["image": photo])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let reading = try? JSONDecoder().decode(BoxReading.self, from: data) {
            return reading
        }
        let object = try? JSONSerialization.jsonObject(with: data)
        let said = (object as? [String: Any])?["error"] as? String
        throw SketchService.Failure(message: said ?? "The server could not read the box (\(status)).")
    }
}

/// The item sheet's section for something the person owns.
struct OwnPieceSection: View {
    let own: KOwnPiece

    var body: some View {
        Section {
            if !own.brand.isEmpty { LabeledContent("Brand", value: own.brand) }
            if !own.model.isEmpty { LabeledContent("Model", value: own.model) }
            if own.widthMM > 0, own.depthMM > 0 {
                LabeledContent("Its own size", value: "\(cmText(own.widthMM)) × \(cmText(own.depthMM))" + (own.heightMM > 0 ? " × \(cmText(own.heightMM))" : ""))
                ForEach(whence, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            }
            if let whole = own.depthWithHandlesMM { LabeledContent("Depth with handles", value: cmText(whole)) }
            if own.minBaseMM > 0 { LabeledContent("Needs a cabinet at least", value: cmText(own.minBaseMM)) }
            if !own.mounting.isEmpty { LabeledContent("Fitting", value: own.mounting) }
            ForEach(own.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            if let url = own.url, let link = URL(string: url), link.scheme == "https" {
                Link(destination: link) { Label("Open the page its sizes came from", systemImage: "safari") }
            }
        } header: {
            Text("Already bought")
        } footer: {
            if let source = own.source { Text(source + ".") }
        }
    }

    /// Where the sizes came from: one line when it is the same for all three.
    private var whence: [String] {
        guard let w = own.widthFrom, let d = own.depthFrom, let h = own.heightFrom else { return [] }
        if w == d, d == h { return ["Its sizes are \(w.label)"] }
        return ["Width: \(w.label)", "Depth: \(d.label)", "Height: \(h.label)"]
    }
}

// MARK: the sheet for the workshop

/// The room's cabinets as a PDF a cabinet maker can quote and build from:
/// the plan from above, each wall seen from the front, and the list of pieces.
/// It is written in Spanish, for workshops in Mexico. Sizes are centimetres.
enum WorkshopSheet {
    enum ExportError: LocalizedError {
        case emptyPDF
        var errorDescription: String? { "Could not create the workshop PDF. Please try again." }
    }

    static let page = CGRect(x: 0, y: 0, width: 842, height: 595)   // A4 on its side, in points

    private static func cm(_ mm: Double) -> String {
        let v = (mm / 10 * 10).rounded() / 10
        return abs(v - v.rounded()) < 0.05 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
    }

    private static func write(_ text: String, at p: CGPoint, size: CGFloat = 9, bold: Bool = false,
                              colour: UIColor = .black, centred: Bool = false) {
        let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour]
        let string = text as NSString
        let took = string.size(withAttributes: attributes)
        let at = centred ? CGPoint(x: p.x - took.width / 2, y: p.y - took.height / 2) : p
        string.draw(at: at, withAttributes: attributes)
    }

    private static func heading(_ title: String, _ under: String, plan: KitchenPlan) {
        write(title, at: CGPoint(x: 40, y: 28), size: 16, bold: true)
        write(under, at: CGPoint(x: 40, y: 50), size: 10, colour: .darkGray)
        let day = DateFormatter()
        day.dateFormat = "dd/MM/yyyy"
        write("\(plan.name) · \(day.string(from: Date())) · Medidas en centímetros. Verificar en obra antes de cortar.",
              at: CGPoint(x: 40, y: page.height - 30), size: 8, colour: .darkGray)
    }

    private static let madeFill = UIColor(red: 1.0, green: 0.93, blue: 0.70, alpha: 1)
    private static let otherFill = UIColor(white: 0.90, alpha: 1)

    /// The room from above, each piece to build carrying its number.
    private static func drawPlan(_ plan: KitchenPlan, numbers: [UUID: Int], in area: CGRect, _ g: CGContext) {
        guard plan.corners.count >= 2 else { return }
        var lo = plan.corners[0], hi = plan.corners[0]
        for c in plan.corners {
            lo = P2(min(lo.x, c.x), min(lo.y, c.y))
            hi = P2(max(hi.x, c.x), max(hi.y, c.y))
        }
        let span = hi - lo
        let scale = min(area.width / CGFloat(max(span.x, 1)), area.height / CGFloat(max(span.y, 1)))
        let left = area.midX - CGFloat(span.x) * scale / 2, top = area.midY - CGFloat(span.y) * scale / 2
        func pt(_ p: P2) -> CGPoint {
            CGPoint(x: left + CGFloat(p.x - lo.x) * scale, y: top + CGFloat(p.y - lo.y) * scale)
        }

        for it in plan.items {
            let shape = plan.outline(of: it)
            guard shape.count >= 4 else { continue }
            let made = numbers[it.id]
            g.beginPath()
            g.move(to: pt(shape[0]))
            for p in shape.dropFirst() { g.addLine(to: pt(p)) }
            g.closePath()
            g.setFillColor((made != nil ? madeFill : otherFill).cgColor)
            g.setStrokeColor(UIColor.darkGray.cgColor)
            g.setLineWidth(0.6)
            g.drawPath(using: .fillStroke)
            let box = plan.footprint(it)
            let middle = pt((box[0] + box[2]) / 2)
            if let made {
                write("\(made)", at: middle, size: 9, bold: true, centred: true)
            } else {
                write(it.kind.nombre, at: middle, size: 6, colour: .darkGray, centred: true)
            }
        }

        g.setStrokeColor(UIColor.black.cgColor)
        g.setLineWidth(2.2)
        g.beginPath()
        g.move(to: pt(plan.corners[0]))
        for c in plan.corners.dropFirst() { g.addLine(to: pt(c)) }
        if plan.closed { g.closePath() }
        g.strokePath()

        // Doors, windows and passages: a light gap in the wall line.
        for o in plan.openings {
            guard let ends = plan.footprintOf(o) else { continue }
            g.setStrokeColor((o.kind == .window ? UIColor.systemBlue : UIColor.white).cgColor)
            g.setLineWidth(o.kind == .window ? 1.4 : 3.2)
            g.beginPath()
            g.move(to: pt(ends.a))
            g.addLine(to: pt(ends.b))
            g.strokePath()
        }

        for w in 0..<plan.wallCount {
            let f = plan.frame(w)
            // Far enough out that the words clear the wall, however it lies.
            let text = "Pared \(w + 1) · \(cm(f.length))", took = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 8)])
            let clear = abs(f.normal.x) * Double(took.width) / 2 + abs(f.normal.y) * Double(took.height) / 2 + 6
            let outside = pt(f.point(f.length / 2, 0) - f.normal * (clear / Double(scale)))
            write(text, at: outside, size: 8, colour: .darkGray, centred: true)
        }
    }

    /// One wall seen from inside the room, with what stands against it.
    private static func drawWall(_ w: Int, _ plan: KitchenPlan, numbers: [UUID: Int], in area: CGRect, _ g: CGContext) {
        let f = plan.frame(w)
        let scale = min(area.width / CGFloat(max(f.length, 1)), area.height / CGFloat(max(plan.ceiling, 1)))
        let left = area.midX - CGFloat(f.length) * scale / 2, ground = area.maxY
        func box(_ offset: Double, _ bottom: Double, _ width: Double, _ height: Double) -> CGRect {
            CGRect(x: left + CGFloat(offset) * scale, y: ground - CGFloat(bottom + height) * scale,
                   width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        }

        g.setStrokeColor(UIColor.black.cgColor)
        g.setLineWidth(1.4)
        g.stroke(box(0, 0, f.length, plan.ceiling))

        for o in plan.openings where o.wall == w {
            let r = box(o.offset, o.sill, o.width, min(o.height, plan.ceiling - o.sill))
            g.setFillColor(UIColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 1).cgColor)
            g.setStrokeColor(UIColor.gray.cgColor)
            g.setLineWidth(0.8)
            g.fill(r)
            g.stroke(r)
            let name = o.kind == .window ? "Ventana" : (o.kind == .door ? "Puerta" : "Paso")
            let sure = plan.isMeasured(opening: o)
            write("\(name) \(cm(o.width)) × \(cm(o.height))" + (sure ? "" : ", confirmar"), at: CGPoint(x: r.midX, y: r.midY), size: 7, colour: sure ? .gray : .red, centred: true)
            if o.sill > 0 {
                write("a \(cm(o.sill)) del piso", at: CGPoint(x: r.midX, y: r.midY + 9), size: 6, colour: sure ? .gray : .red, centred: true)
            }
        }

        let here = plan.items.filter { plan.stretch(of: $0, on: w) != nil }
        for it in here {
            guard let span = plan.stretch(of: it, on: w) else { continue }
            let r = box(span.a, it.mount, span.length, it.height)
            let missing = it.missingSizes
            let lengthKnown = !missing.contains(it.wall == w ? .along : .sideAlong)
            let made = numbers[it.id]
            g.setFillColor((made != nil ? madeFill : otherFill).cgColor)
            g.setStrokeColor(UIColor.darkGray.cgColor)
            g.setLineWidth(0.8)
            g.fill(r)
            g.stroke(r)
            if made != nil, let cabinet = plan.cabinet(it) {
                // Its doors, each pointing at its hinges.
                for shape in cabinet.frontDrawing(it.wall == w ? 0 : 1).shapes where shape.look != .hidden || !shape.closed {
                    g.setLineWidth(0.4)
                    g.setLineDash(phase: 0, lengths: shape.look == .hidden ? [2, 2] : [])
                    g.beginPath()
                    for (i, p) in shape.points.enumerated() {
                        let at = CGPoint(x: r.minX + CGFloat(p.x) * scale, y: r.maxY - CGFloat(p.y) * scale)
                        if i == 0 { g.move(to: at) } else { g.addLine(to: at) }
                    }
                    if shape.closed { g.closePath() }
                    g.strokePath()
                }
                g.setLineDash(phase: 0, lengths: [])
            }
            if let made {
                // Lower down when pipes are marked in it.
                let pipes = plan.services.contains { $0.wall == w && $0.offset > span.a && $0.offset < span.b && $0.height > it.mount && $0.height < it.top }
                let mid = pipes ? r.maxY - r.height * 0.24 : r.midY
                // On its own colour, so the lines of the doors don't run through it.
                g.setFillColor(madeFill.cgColor)
                g.fill(CGRect(x: r.midX - min(r.width / 2 - 1, 30), y: mid - 13, width: min(r.width - 2, 60), height: 25))
                write("\(made)", at: CGPoint(x: r.midX, y: mid - 6), size: 11, bold: true, centred: true)
                if r.width > 30 {
                    write("\(lengthKnown ? cm(span.length) : "por medir") × \(missing.contains(.height) ? "alto por medir" : cm(it.height))",
                          at: CGPoint(x: r.midX, y: mid + 7), size: 7, centred: true)
                }
            } else if r.width > 26 {
                write(it.kind.nombre, at: CGPoint(x: r.midX, y: r.midY), size: 6, colour: .darkGray, centred: true)
            }
        }

        // Pipes, taps and outlets, with how far along and how far up.
        for s in plan.services where s.wall == w {
            let p = CGPoint(x: left + CGFloat(s.offset) * scale, y: ground - CGFloat(s.height) * scale)
            let sure = plan.measure(.service(s.id, up: false))?.by.isExact == true && plan.measure(.service(s.id, up: true))?.by.isExact == true
            let ink = sure ? UIColor.systemBlue : UIColor.red
            g.setStrokeColor(ink.cgColor)
            g.setLineWidth(1)
            g.strokeEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
            g.beginPath()
            g.move(to: CGPoint(x: p.x - 5, y: p.y)); g.addLine(to: CGPoint(x: p.x + 5, y: p.y))
            g.move(to: CGPoint(x: p.x, y: p.y - 5)); g.addLine(to: CGPoint(x: p.x, y: p.y + 5))
            g.strokePath()
            label("\(s.kind.nombre) \(cm(s.offset)) · \(cm(s.height))" + (sure ? "" : ", confirmar"), at: CGPoint(x: p.x, y: p.y + (s.kind == .water ? -10 : 10)), upright: false, size: 6, colour: ink, g)
        }

        // The run along the ground and the run hung above it, each as a chain of lengths.
        func chain(_ row: [KItem], y: CGFloat) {
            guard !row.isEmpty else { return }
            let steps = plan.chain(of: row, on: w)
            g.setStrokeColor(UIColor.black.cgColor)
            g.setLineWidth(0.5)
            g.beginPath()
            g.move(to: CGPoint(x: left, y: y))
            g.addLine(to: CGPoint(x: left + CGFloat(f.length) * scale, y: y))
            for m in [0] + steps.map(\.span.b) {
                let x = left + CGFloat(m) * scale
                g.move(to: CGPoint(x: x, y: y - 4))
                g.addLine(to: CGPoint(x: x, y: y + 4))
            }
            g.strokePath()
            for step in steps where step.span.length >= 5 {
                let wide = CGFloat(step.span.length) * scale
                // A gap too narrow for its number has it one line lower.
                let room: CGFloat = step.known ? 14 : 40
                write(step.known ? cm(step.span.length) : "POR MEDIR",
                      at: CGPoint(x: left + CGFloat(step.span.a) * scale + wide / 2, y: y + (wide > room ? 10 : 19)),
                      size: 7, colour: step.known ? .black : .red, centred: true)
            }
        }
        chain(here.filter { $0.standsOnFloor }, y: ground + 12)
        chain(here.filter { !$0.standsOnFloor }, y: ground - CGFloat(plan.ceiling) * scale - 22)

        // Heights at the left edge: the ceiling, and the tops and bottoms of what is there.
        var levels: Set<Double> = [plan.ceiling]
        for it in here where !it.missingSizes.contains(.height) {
            levels.insert(it.top)
            if it.mount > 0 { levels.insert(it.mount) }
        }
        var last = CGFloat.infinity
        for level in levels.sorted(by: >) {
            let y = ground - CGFloat(level) * scale
            if abs(last - y) < 9 { continue }
            last = y
            write(cm(level), at: CGPoint(x: left - 16, y: y), size: 7, colour: .darkGray, centred: true)
        }
    }

    /// A corner cabinet by itself from above, with every size on it. One that nobody
    /// has measured is written in red as POR MEDIR, and its curve is dashed.
    private static func drawCorner(_ it: KItem, _ plan: KitchenPlan, in area: CGRect, _ g: CGContext) {
        guard let corner = it.corner, let w = it.wall, let side = plan.cornerSide(it), let shape = plan.cornerShape(it) else { return }
        let missing = corner.missing
        // Turned so its own wall is at the top, as it is seen from above.
        let f = plan.frame(w)
        func flat(_ p: P2) -> P2 { P2(f.along(p), f.out(p)) }
        let edge = shape.outline.map(flat)
        var lo = edge[0], hi = edge[0]
        for p in edge {
            lo = P2(min(lo.x, p.x), min(lo.y, p.y))
            hi = P2(max(hi.x, p.x), max(hi.y, p.y))
        }
        let scale = min(area.width / CGFloat(max(hi.x - lo.x, 1)), area.height / CGFloat(max(hi.y - lo.y, 1)))
        let left = area.midX - CGFloat(hi.x - lo.x) * scale / 2, top = area.midY - CGFloat(hi.y - lo.y) * scale / 2
        func pt(_ p: P2) -> CGPoint {
            CGPoint(x: left + CGFloat(p.x - lo.x) * scale, y: top + CGFloat(p.y - lo.y) * scale)
        }
        func line(_ points: [P2], _ colour: UIColor, _ width: CGFloat, dash: [CGFloat] = []) {
            guard let first = points.first else { return }
            g.saveGState()
            g.setStrokeColor(colour.cgColor)
            g.setLineWidth(width)
            g.setLineDash(phase: 0, lengths: dash)
            g.beginPath()
            g.move(to: pt(first))
            for p in points.dropFirst() { g.addLine(to: pt(p)) }
            g.strokePath()
            g.restoreGState()
        }
        g.beginPath()
        g.move(to: pt(edge[0]))
        for p in edge.dropFirst() { g.addLine(to: pt(p)) }
        g.closePath()
        g.setFillColor(madeFill.cgColor)
        g.fillPath()

        let c = flat(shape.corner), end = flat(shape.end), endFront = flat(shape.endFront)
        let sideEnd = flat(shape.sideEnd), sideFront = flat(shape.sideEndFront)
        // The walls behind it, then the cabinet's own edges.
        line([end, c, sideEnd], .black, 4)
        let curve = shape.curve.map(flat)
        if let from = curve.first, let to = curve.last {
            line([end, endFront, from], .darkGray, 1.2)
            line([to, sideFront, sideEnd], .darkGray, 1.2)
        } else {
            line(edge + [edge[0]], .darkGray, 1.2)
        }
        let curveKnown = !missing.contains(.curve)
        if !curve.isEmpty { line(curve, curveKnown ? .darkGray : .red, 1.6, dash: curveKnown ? [] : [4, 3]) }

        let middle = (c + endFront + sideFront) / 3
        func size(_ a: P2, _ b: P2, _ mm: Double, _ which: KCornerSize, _ what: String, off: CGFloat) {
            let known = !missing.contains(which)
            let mid = pt((a + b) / 2), inner = pt(middle)
            // Outside the cabinet: away from its middle, square to the edge.
            let along = b - a
            let toMiddle = P2(Double(inner.x - mid.x), Double(inner.y - mid.y))
            var away = P2(-along.y, along.x) / max(simd_length(along), 1e-6)
            if simd_dot(away, toMiddle) > 0 { away = P2(-away.x, -away.y) }
            write("\(what): " + (known ? tallerText(mm) : "POR MEDIR"),
                  at: CGPoint(x: mid.x + CGFloat(away.x) * off, y: mid.y + CGFloat(away.y) * off),
                  size: 10, bold: true, colour: known ? .black : .red, centred: true)
        }
        size(c, end, it.width, .along, "Pared \(w + 1)", off: abs(end.x - c.x) > 1 ? 16 : 90)
        size(c, sideEnd, corner.length, .sideAlong, "Pared \(side.wall + 1)", off: 90)
        size(end, endFront, it.depth, .depth, "Fondo", off: 70)
        size(sideEnd, sideFront, corner.depth, .sideDepth, "Fondo", off: 16)
        if corner.curved {
            let at = pt(flat(shape.inside))
            let towards: CGFloat = pt(end).x < pt(c).x ? -1 : 1
            let text = curveKnown ? "Radio: \(tallerText(corner.radius ?? 0))" : "Radio de la curva: POR MEDIR"
            write(text, at: CGPoint(x: at.x + towards * 120, y: at.y + 34), size: 10, bold: true,
                  colour: curveKnown ? .black : .red, centred: true)
        }
        let tall = !missing.contains(.height)
        write("Alto: " + (tall ? tallerText(it.height) : "POR MEDIR"), at: CGPoint(x: 40, y: 70), size: 10, bold: true, colour: tall ? .black : .red)
    }

    // MARK: drawings of one cabinet

    /// Text over as many lines as it needs. Returns how high it came out.
    @discardableResult
    private static func paragraph(_ text: String, at p: CGPoint, width: CGFloat, size: CGFloat = 9, bold: Bool = false, colour: UIColor = .black) -> CGFloat {
        let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour]
        let string = text as NSString, room = CGSize(width: width, height: 1000)
        let took = string.boundingRect(with: room, options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
        string.draw(with: CGRect(x: p.x, y: p.y, width: width, height: took.height + 2), options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
        return took.height
    }

    /// How high a paragraph will be, to start a new page before it and not through it.
    private static func high(_ text: String, width: CGFloat, size: CGFloat) -> CGFloat {
        (text as NSString).boundingRect(with: CGSize(width: width, height: 1000), options: [.usesLineFragmentOrigin], attributes: [.font: UIFont.systemFont(ofSize: size)], context: nil).height
    }

    /// A small label on white, along a line that may stand upright.
    private static func label(_ text: String, at p: CGPoint, upright: Bool, size: CGFloat, colour: UIColor, _ g: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: colour == .red ? .semibold : .regular), .foregroundColor: colour]
        let string = text as NSString, took = string.size(withAttributes: attributes)
        g.saveGState()
        g.translateBy(x: p.x, y: p.y)
        if upright { g.rotate(by: -.pi / 2) }
        g.setFillColor(UIColor.white.cgColor)
        g.fill(CGRect(x: -took.width / 2 - 1, y: -took.height / 2 + 1, width: took.width + 2, height: took.height - 2))
        string.draw(at: CGPoint(x: -took.width / 2, y: -took.height / 2), withAttributes: attributes)
        g.restoreGState()
    }

    /// One drawing with its lengths, as large as it fits in `area`.
    private static func draw(_ d: KDrawing, in area: CGRect, size: CGFloat = 7, _ g: CGContext) {
        write(d.title, at: CGPoint(x: area.minX, y: area.minY), size: 9, bold: true)
        let line: CGFloat = size + 7
        // Room for the lengths written at each side.
        var left: CGFloat = 6, right: CGFloat = 6, above: CGFloat = 16, below: CGFloat = 6
        for m in d.dims where m.off != 0 {
            let run = m.b - m.a, page = d.fromAbove ? P2(run.x, run.y) : P2(run.x, -run.y)
            let away = P2(-page.y, page.x) * (m.off > 0 ? 1 : -1), need = CGFloat(abs(m.off)) * line + 9
            if abs(away.x) > abs(away.y) {
                if away.x < 0 { left = max(left, need) } else { right = max(right, need) }
            } else if away.y < 0 { above = max(above, need + 12) } else { below = max(below, need) }
        }
        let inside = CGRect(x: area.minX + left, y: area.minY + above, width: max(20, area.width - left - right), height: max(20, area.height - above - below))
        let (lo, hi) = d.box
        let scale = min(inside.width / CGFloat(max(hi.x - lo.x, 1)), inside.height / CGFloat(max(hi.y - lo.y, 1)))
        let x0 = inside.midX - CGFloat(hi.x - lo.x) * scale / 2, y0 = inside.midY - CGFloat(hi.y - lo.y) * scale / 2
        func pt(_ p: P2) -> CGPoint {
            CGPoint(x: x0 + CGFloat(p.x - lo.x) * scale, y: y0 + CGFloat(d.fromAbove ? p.y - lo.y : hi.y - p.y) * scale)
        }
        for shape in d.shapes {
            guard let first = shape.points.first else { continue }
            var fill: UIColor?, stroke = UIColor.darkGray, width: CGFloat = 0.6, dash: [CGFloat] = []
            switch shape.look {
            case .cut: fill = UIColor(red: 0.93, green: 0.82, blue: 0.60, alpha: 1); stroke = .black; width = 0.7
            case .seen: fill = UIColor(red: 1.0, green: 0.97, blue: 0.90, alpha: 1)
            case .front: fill = madeFill; stroke = .black
            case .worktop: fill = UIColor(white: 0.88, alpha: 1)
            case .sink: stroke = .systemBlue; width = 1
            case .hidden: stroke = .gray; width = 0.5; dash = [3, 2]
            case .swing: stroke = .systemBlue; width = 0.5; dash = [2, 2]
            case .wall: stroke = .black; width = 2.4
            }
            g.saveGState()
            g.beginPath()
            g.move(to: pt(first))
            for p in shape.points.dropFirst() { g.addLine(to: pt(p)) }
            if shape.closed { g.closePath() }
            g.setStrokeColor(stroke.cgColor)
            g.setLineWidth(width)
            g.setLineDash(phase: 0, lengths: dash)
            if let fill, shape.closed {
                g.setFillColor(fill.cgColor)
                g.drawPath(using: .fillStroke)
            } else {
                g.strokePath()
            }
            g.restoreGState()
        }
        for m in d.dims {
            let a = pt(m.a), b = pt(m.b), dx = b.x - a.x, dy = b.y - a.y, long = hypot(dx, dy)
            guard long > 0.5 else { continue }
            let n = CGPoint(x: -dy / long, y: dx / long), off = CGFloat(m.off) * line
            let p = CGPoint(x: a.x + n.x * off, y: a.y + n.y * off), q = CGPoint(x: b.x + n.x * off, y: b.y + n.y * off)
            let colour = m.known ? UIColor.black : UIColor.red
            g.saveGState()
            g.setStrokeColor(UIColor.gray.cgColor)
            g.setLineWidth(0.4)
            g.beginPath()
            if m.off != 0 {
                let s: CGFloat = m.off > 0 ? 1 : -1
                for (from, to) in [(a, p), (b, q)] {
                    g.move(to: CGPoint(x: from.x + n.x * 3 * s, y: from.y + n.y * 3 * s))
                    g.addLine(to: CGPoint(x: to.x + n.x * 3 * s, y: to.y + n.y * 3 * s))
                }
            }
            g.move(to: p)
            g.addLine(to: q)
            g.strokePath()
            g.restoreGState()
            let upright = abs(dy) > abs(dx)
            let took = (m.text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size)]).width
            // A length too short for its number has it beside the line, further out.
            let aside: CGFloat = took + 4 > long ? (m.off < 0 ? -1 : 1) * (size + 1) : 0
            label(m.text, at: CGPoint(x: (p.x + q.x) / 2 + n.x * aside, y: (p.y + q.y) / 2 + n.y * aside), upright: upright, size: size, colour: colour, g)
        }
        for note in d.notes { label(note.text, at: pt(note.at), upright: false, size: size, colour: note.known ? .darkGray : .red, g) }
    }

    static func material(_ row: KCutRow) -> String {
        row.material
    }

    /// The boards to cut, the hardware and the notes of one cabinet.
    private static func cutPages(_ piece: WorkshopPiece, _ cabinet: KCabinet, plan: KitchenPlan, _ ctx: UIGraphicsPDFRendererContext) {
        let columns: [(String, CGFloat)] = [("", 40), ("Pieza", 58), ("Cant.", 212), ("Largo", 250), ("Ancho", 336), ("Material", 422), ("Cubrecanto", 510), ("Notas", 580)]
        var y: CGFloat = 0, inTable = true
        func start(_ more: Bool) {
            ctx.beginPage()
            heading("Pieza \(piece.number): lista de corte" + (more ? " (sigue)" : ""), "\(piece.what) · medidas de la pieza terminada", plan: plan)
            if inTable { for (name, x) in columns { write(name, at: CGPoint(x: x, y: 72), size: 8, bold: true) } }
            y = inTable ? 86 : 74
        }
        start(false)
        func need(_ h: CGFloat) { if y + h > page.height - 40 { start(true) } }
        for row in cabinet.cutList {
            let noteHigh = row.note.isEmpty ? 0 : (row.note as NSString).boundingRect(with: CGSize(width: page.width - 40 - 580, height: 500), options: [.usesLineFragmentOrigin],
                                                                                       attributes: [.font: UIFont.systemFont(ofSize: 7)], context: nil).height
            let materialHigh = (material(row) as NSString).boundingRect(with: CGSize(width: 84, height: 500), options: [.usesLineFragmentOrigin],
                                                                        attributes: [.font: UIFont.systemFont(ofSize: 8)], context: nil).height
            let bandHigh = (row.edges as NSString).boundingRect(with: CGSize(width: 66, height: 500), options: [.usesLineFragmentOrigin],
                                                                attributes: [.font: UIFont.systemFont(ofSize: 8)], context: nil).height
            let tall = max(13, noteHigh + 4, materialHigh + 4, bandHigh + 4)
            need(tall)
            let red = UIColor.red
            write(row.mark, at: CGPoint(x: 40, y: y), size: 9, bold: true)
            write(row.name, at: CGPoint(x: 58, y: y), size: 9)
            write("\(row.count)", at: CGPoint(x: 212, y: y), size: 9, bold: true)
            for (text, x) in [(row.length, CGFloat(250)), (row.width, CGFloat(336))] {
                let formula = text.contains { $0.isLetter }
                write(text, at: CGPoint(x: x, y: y), size: formula ? 8 : 9, bold: !formula, colour: formula ? red : .black)
            }
            paragraph(material(row), at: CGPoint(x: 422, y: y + 1), width: 84, size: 8)
            paragraph(row.edges.isEmpty ? "–" : row.edges, at: CGPoint(x: 510, y: y + 1), width: 66, size: 8)
            if !row.note.isEmpty { paragraph(row.note, at: CGPoint(x: 580, y: y + 1), width: page.width - 40 - 580, size: 7, colour: .darkGray) }
            y += tall
            ctx.cgContext.setStrokeColor(UIColor(white: 0.85, alpha: 1).cgColor)
            ctx.cgContext.setLineWidth(0.4)
            ctx.cgContext.beginPath()
            ctx.cgContext.move(to: CGPoint(x: 40, y: y - 1))
            ctx.cgContext.addLine(to: CGPoint(x: page.width - 40, y: y - 1))
            ctx.cgContext.strokePath()
        }
        inTable = false
        if cabinet.cutList.contains(where: { !$0.known }) {
            need(38)
            y += 3
            let letters = cabinet.isCorner ? "A y B son los largos desde la esquina, FA y FB sus fondos, R el radio de la curva y H el alto con cubierta" : "A es el ancho, FA el fondo y H el alto con cubierta"
            y += paragraph("En rojo: depende de una medida que falta. Con ella, la cuenta da la pieza en centímetros. No cortar antes. \(letters).", at: CGPoint(x: 40, y: y), width: page.width - 80, size: 8, bold: true, colour: .red) + 4
        }
        let areas = cabinet.boardAreas
        if !areas.isEmpty {
            need(16)
            y += paragraph("Tablero sin desperdicio: " + areas.map { "\(String(format: "%.2f", $0.m2)) m² de \($0.material.hasPrefix("MDF") ? $0.material : $0.material.prefix(1).lowercased() + $0.material.dropFirst())" }.joined(separator: " · "),
                           at: CGPoint(x: 40, y: y + 2), width: page.width - 80, size: 8, colour: .darkGray) + 6
        }
        if !cabinet.hardware.isEmpty {
            need(28)
            write("Herrajes", at: CGPoint(x: 40, y: y + 4), size: 10, bold: true)
            y += 18
            for h in cabinet.hardware {
                need(24)
                y += max(12, paragraph("\(h.count) × \(h.name)" + (h.note.isEmpty ? "" : " (\(h.note))"), at: CGPoint(x: 40, y: y), width: page.width - 80, size: 9) + 1)
            }
        }
        // What cannot be made as drawn, and what somebody qualified has to look at.
        let faults = cabinet.buildFaults.map(\.es), care = cabinet.professional.map(\.es)
        for (title, lines) in [("Revisar antes de hacerlo", faults), ("Que lo revise un profesional", care)] where !lines.isEmpty {
            need(30)
            write(title, at: CGPoint(x: 40, y: y + 4), size: 10, bold: true, colour: .red)
            y += 18
            for line in lines {
                need(24)
                y += paragraph("• " + line, at: CGPoint(x: 40, y: y), width: page.width - 80, size: 8.5) + 2
            }
        }
        // A corner cabinet's own sizes are on its drawings and in the list at the end.
        let said = (cabinet.isCorner ? [] : piece.notes) + cabinet.notes
        if !said.isEmpty {
            need(18 + high("• " + (said.first ?? ""), width: page.width - 80, size: 8.5))
            write("Notas", at: CGPoint(x: 40, y: y + 4), size: 10, bold: true)
            y += 18
            for note in said {
                need(high("• " + note, width: page.width - 80, size: 8.5))
                y += paragraph("• " + note, at: CGPoint(x: 40, y: y), width: page.width - 80, size: 8.5) + 2
            }
        }
    }

    /// The drawings of one cabinet, then its cut list.
    private static func cabinetPages(_ piece: WorkshopPiece, _ cabinet: KCabinet, plan: KitchenPlan, _ ctx: UIGraphicsPDFRendererContext) {
        let g = ctx.cgContext
        let half = CGSize(width: (page.width - 100) / 2, height: (page.height - 120) / 2)
        func cell(_ k: Int) -> CGRect { CGRect(x: 40 + CGFloat(k % 2) * (half.width + 20), y: 74 + CGFloat(k / 2) * (half.height + 6), width: half.width, height: half.height) }
        let title = "Pieza \(piece.number): \(piece.what)"
        if cabinet.isCorner {
            ctx.beginPage()
            heading(title, "Visto desde arriba, cortado sobre el piso · paredes en negro · largos desde la esquina · en azul, cómo abre cada puerta", plan: plan)
            draw(cabinet.topDrawing(title: "Planta"), in: CGRect(x: 60, y: 74, width: page.width - 120, height: page.height - 120), size: 9, g)
            ctx.beginPage()
            heading(title, "Cada frente visto desde dentro del cuarto · la línea punteada apunta a las bisagras", plan: plan)
            // The part with the doors first.
            let arms = cabinet.doors.contains { $0.arm == 1 } && !cabinet.doors.contains { $0.arm == 0 } ? [1, 0] : [0, 1]
            let walls = [(piece.item.wall ?? 0) + 1, (plan.cornerSide(piece.item)?.wall ?? 0) + 1]
            draw(cabinet.frontDrawing(arms[0], title: "Frente sobre la pared \(walls[arms[0]])"), in: cell(0), g)
            draw(cabinet.insideDrawing(arms[0], title: "Por dentro, pared \(walls[arms[0]])"), in: cell(1), g)
            draw(cabinet.frontDrawing(arms[1], title: "Frente sobre la pared \(walls[arms[1]])"), in: cell(2), g)
            draw(cabinet.sideDrawing(arms[0], title: "Corte de lado, pared \(walls[arms[0]])"), in: cell(3), g)
            let shaped = cabinet.shapedDrawings
            if !shaped.isEmpty {
                ctx.beginPage()
                heading("Pieza \(piece.number): tableros con forma", "Extendidos, vistos desde arriba · las letras son las de la lista de corte", plan: plan)
                for (k, d) in shaped.prefix(4).enumerated() { draw(d, in: cell(k), g) }
            }
        } else {
            ctx.beginPage()
            heading(title, "Ancho × fondo × alto: \(piece.size) · la línea punteada apunta a las bisagras", plan: plan)
            draw(cabinet.frontDrawing(), in: cell(0), g)
            draw(cabinet.insideDrawing(), in: cell(1), g)
            draw(cabinet.topDrawing(), in: cell(2), g)
            draw(cabinet.sideDrawing(), in: cell(3), g)
        }
        cutPages(piece, cabinet, plan: plan, ctx)
    }

    /// Colours, materials and hardware, each with who decided it, so a suggestion is never bought as an order.
    private static func finishesPage(_ plan: KitchenPlan, _ pieces: [WorkshopPiece], _ ctx: UIGraphicsPDFRendererContext) {
        let room = plan.roomFinishing, style = plan.cabinetStyle.safe
        let built = pieces.filter { plan.cabinet($0.item) != nil }, counters = built.contains { $0.item.kind.hasCounter && $0.item.standsOnFloor }
        let columns: [(String, CGFloat)] = [("", 40), ("Qué", 66), ("Cómo va", 220), ("Quién lo decidió", 600)]
        var y: CGFloat = 0
        func start(_ more: Bool) {
            ctx.beginPage()
            heading("Acabados y herrajes" + (more ? " (sigue)" : ""), plan.look.map { "Propuesta de la app: \($0.nombre). En rojo, lo que el cliente todavía no confirma: no comprar material antes" } ?? "En rojo, lo que el cliente todavía no confirma: no comprar material antes", plan: plan)
            for (name, x) in columns { write(name, at: CGPoint(x: x, y: 76), size: 9, bold: true) }
            y = 94
        }
        start(false)
        func row(_ r: KFinishRow) {
            let high = (r.value as NSString).boundingRect(with: CGSize(width: 366, height: 500), options: [.usesLineFragmentOrigin], attributes: [.font: UIFont.systemFont(ofSize: 9.5)], context: nil).height
            if y + high + 8 > page.height - 44 { start(true) }
            if let tint = r.tint {
                let g = ctx.cgContext
                g.setFillColor(UIColor(red: tint.r, green: tint.g, blue: tint.b, alpha: 1).cgColor)
                g.setStrokeColor(UIColor.gray.cgColor)
                g.setLineWidth(0.5)
                g.addRect(CGRect(x: 41, y: y + 1, width: 17, height: 11))
                g.drawPath(using: .fillStroke)
            }
            write(r.what, at: CGPoint(x: 66, y: y), size: 9.5)
            paragraph(r.value, at: CGPoint(x: 220, y: y), width: 366, size: 9.5, bold: true, colour: r.open ? .red : .black)
            write(r.open ? "Nadie todavía" : r.by.nombre, at: CGPoint(x: 600, y: y), size: 9.5, colour: r.by == .chosen ? .black : .red)
            y += high + 7
        }
        for r in room.rows(counters: counters, style: style) { row(r) }
        for piece in built {
            let own = plan.finishing(piece.item), carries = piece.item.kind.hasCounter && counters
            var apart = own.differences(from: room, counters: carries, style: plan.cabinetStyle(for: piece.item).safe, room: style)
            if piece.item.kind == .desk, let top = own.top.value { apart.append(KFinishRow(what: "Cubierta", value: "\(top.nombre), \(cm(own.topMM ?? top.thickness)) cm de grueso", by: own.top.by, tint: top.tint)) }
            guard !apart.isEmpty else { continue }
            if y + 50 > page.height - 44 { start(true) }
            y += 6
            write("Solo en la pieza \(piece.number): \(piece.what)", at: CGPoint(x: 40, y: y), size: 10.5, bold: true)
            y += 18
            for r in apart { row(r) }
        }
        if y + 40 > page.height - 44 { start(true) }
        y += 4
        paragraph("Los colores son aproximados: pedir muestra. Los costados que queden a la vista van del color de las cajas, salvo que el cliente pida el de las puertas. Las bisagras nombradas son un ejemplo: sirve otra equivalente, taladrada según su propia hoja.",
                  at: CGPoint(x: 40, y: y), width: page.width - 80, size: 8.5, colour: .darkGray)
    }

    /// A hinge or a handle with its drawings, sizes and steps.
    private static func guidePage(_ guide: KGuide, _ plan: KitchenPlan, _ ctx: UIGraphicsPDFRendererContext) {
        ctx.beginPage()
        heading(guide.name.es, guide.about.es, plan: plan)
        let g = ctx.cgContext, left: CGFloat = 40, across = (page.width - 80 - 24) / 3
        // Three drawings in a row, two rows at most.
        var y: CGFloat = 74
        for start in stride(from: 0, to: guide.art.count, by: 3) {
            var deepest = y
            for (k, art) in guide.art[start..<min(start + 3, guide.art.count)].enumerated() {
                let x = left + CGFloat(k) * (across + 12), high = ArtDrawer.height(art, width: across, most: 124)
                write(art.title.es, at: CGPoint(x: x, y: y), size: 8.5, bold: true)
                ArtDrawer.draw(art, in: CGRect(x: x, y: y + 14, width: across, height: high), size: 7, spanish: true, g)
                var under = y + 16 + high
                for line in art.key { under += paragraph(line.es, at: CGPoint(x: x, y: under), width: across, size: 7) }
                deepest = max(deepest, under)
            }
            y = deepest + 8
        }
        // Sizes on the left, steps on the right.
        let half = (page.width - 80 - 24) / 2
        var a = y, b = y
        write("Medidas", at: CGPoint(x: left, y: a), size: 9.5, bold: true)
        a += 15
        for s in guide.specs {
            let one = paragraph(s.what.es, at: CGPoint(x: left, y: a), width: half * 0.48, size: 7.5, colour: .darkGray)
            let two = paragraph(s.value?.es ?? "medir en la pieza: ______", at: CGPoint(x: left + half * 0.5, y: a), width: half * 0.5, size: 7.5, bold: true, colour: s.value == nil ? .red : .black)
            a += max(one, two) + 2
        }
        write("Cómo se instala", at: CGPoint(x: left + half + 24, y: b), size: 9.5, bold: true)
        b += 15
        for (i, s) in guide.steps.enumerated() { b += paragraph("\(i + 1). \(s.es)", at: CGPoint(x: left + half + 24, y: b), width: half, size: 7.5) + 2 }
        for s in guide.notes { b += paragraph(s.es, at: CGPoint(x: left + half + 24, y: b), width: half, size: 7.5, bold: true) + 2 }
        var end = max(a, b) + 2
        for s in guide.sources { end += paragraph(s.es, at: CGPoint(x: left, y: end), width: page.width - 80, size: 6.5, colour: .darkGray) }
    }

    /// What has to be settled before cutting, and the usual values the sheet is drawn with.
    private static func beforePage(_ plan: KitchenPlan, _ ctx: UIGraphicsPDFRendererContext) {
        ctx.beginPage()
        heading("Antes de cortar", "Lo que falta medir o confirmar en obra, y los valores usuales con que está dibujado este plano", plan: plan)
        var y: CGFloat = 78
        func row(_ text: String) {
            if y + high(text, width: page.width - 80, size: 9.5) > page.height - 40 {
                ctx.beginPage()
                heading("Antes de cortar (sigue)", "", plan: plan)
                y = 78
            }
            y += paragraph(text, at: CGPoint(x: 40, y: y), width: page.width - 80, size: 9.5) + 5
        }
        write("Medir o confirmar", at: CGPoint(x: 40, y: y), size: 11, bold: true, colour: .red)
        y += 18
        for (i, m) in plan.beforeCutting.enumerated() { row("\(i + 1). \(m.es)") }
        // The heading goes to the next page with its first line, never alone at the foot of this one.
        y += 8
        if y + 18 + high("• " + (plan.cabinetDefaults.first ?? ""), width: page.width - 80, size: 9.5) > page.height - 40 {
            ctx.beginPage()
            heading("Antes de cortar (sigue)", "", plan: plan)
            y = 78
        }
        write("Valores usuales: el cliente o el taller los puede cambiar", at: CGPoint(x: 40, y: y), size: 11, bold: true)
        y += 18
        for text in plan.cabinetDefaults { row("• " + text) }
    }

    /// Where each number came from, so nobody cuts to one the phone only saw.
    private static func originPage(_ plan: KitchenPlan, _ ctx: UIGraphicsPDFRendererContext) {
        var y = page.height
        for o in plan.origins {
            if y > page.height - 56 {
                ctx.beginPage()
                heading("De dónde sale cada medida", "Cinta y láser sirven para cortar. El escaneo y la cámara del teléfono fallan por unos centímetros: en rojo, confirmar antes de cortar", plan: plan)
                for (name, x) in [("Medida", CGFloat(40)), ("Valor", 300), ("Tomada con", 620)] { write(name, at: CGPoint(x: x, y: 76), size: 9, bold: true) }
                y = 94
            }
            let sure = o.by?.isExact == true
            write(o.es, at: CGPoint(x: 40, y: y), size: 9.5)
            write(o.value, at: CGPoint(x: 300, y: y), size: 9.5, bold: true, colour: sure ? .black : .red)
            write((o.by?.nombre ?? "puesta a ojo") + (sure ? "" : ": confirmar"), at: CGPoint(x: 620, y: y), size: 9.5, colour: sure ? .black : .red)
            y += 17
        }
    }

    /// Writes the sheet to the temp folder and returns the file.
    static func pdf(for plan: KitchenPlan) throws -> URL {
        let pieces = plan.workshopPieces
        var numbers: [UUID: Int] = [:]
        for piece in pieces { numbers[piece.item.id] = piece.number }
        let room = plan.roomType.nombre
        let walls = (0..<plan.wallCount).filter { w in plan.items.contains { plan.stretch(of: $0, on: w) != nil && numbers[$0.id] != nil } }

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HHmm"
        let safe = plan.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: " ", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("taller-\(safe)-\(stamp.string(from: Date())).pdf")

        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { ctx in
            let g = ctx.cgContext

            ctx.beginPage()
            heading("Plano para taller: \(plan.name)",
                    "\(room) · \(pieces.count) piezas a fabricar (en amarillo, numeradas) · altura del techo \(cm(plan.ceiling)) cm · vista desde arriba",
                    plan: plan)
            drawPlan(plan, numbers: numbers, in: CGRect(x: 70, y: 90, width: page.width - 140, height: page.height - 160), g)

            if pieces.contains(where: { plan.cabinet($0.item) != nil }) {
                beforePage(plan, ctx)
                originPage(plan, ctx)
                finishesPage(plan, pieces, ctx)
            }
            for guide in plan.hingeGuides(pieces.map(\.item)) + plan.barGuides(pieces.map(\.item)) { guidePage(guide, plan, ctx) }

            for w in walls {
                let f = plan.frame(w)
                ctx.beginPage()
                heading("Pared \(w + 1), vista de frente desde dentro del cuarto",
                        "Largo \(cm(f.length)) cm · alto \(cm(plan.ceiling)) cm · cada pieza: número, ancho × alto · abajo y arriba, los largos de cada tramo",
                        plan: plan)
                drawWall(w, plan, numbers: numbers, in: CGRect(x: 80, y: 110, width: page.width - 160, height: page.height - 200), g)
            }

            for piece in pieces {
                if let cabinet = plan.cabinet(piece.item) {
                    cabinetPages(piece, cabinet, plan: plan, ctx)
                    continue
                }
                guard piece.item.corner != nil else { continue }
                ctx.beginPage()
                heading("Pieza \(piece.number): \(piece.what)", "Vista desde arriba · las dos paredes en negro · largos medidos desde la esquina", plan: plan)
                drawCorner(piece.item, plan, in: CGRect(x: 230, y: 120, width: page.width - 460, height: page.height - 220), g)
            }

            if let worktop = plan.worktopDrawing {
                ctx.beginPage()
                heading("Cubierta" + (plan.roomFinishing.top.value.map { ": \($0.nombre.lowercased())" } ?? ""), "Vista desde arriba · grueso \(cm(plan.cabinetStyle.safe.worktop)) cm · en azul, el contorno de la pieza que se empotra: el hueco se corta con su plantilla", plan: plan)
                let notes = plan.roomFinishing.top.value?.sheetNotes ?? []
                draw(worktop, in: CGRect(x: 60, y: 74, width: page.width - 120, height: page.height - 130 - CGFloat(notes.count) * 13), size: 8, g)
                for (i, line) in notes.enumerated() { write("• " + line, at: CGPoint(x: 60, y: page.height - 44 - CGFloat(notes.count - i) * 13), size: 8.5) }
            }

            // The list, on as many pages as it needs.
            var y = page.height
            for piece in pieces {
                let tall = CGFloat(16 + 11 * piece.notes.count)
                if y + tall > page.height - 44 {
                    ctx.beginPage()
                    heading("Lista de piezas a fabricar", "Ancho × fondo × alto, en centímetros", plan: plan)
                    write("No.", at: CGPoint(x: 40, y: 76), size: 9, bold: true)
                    write("Pieza", at: CGPoint(x: 80, y: 76), size: 9, bold: true)
                    write("Pared", at: CGPoint(x: 470, y: 76), size: 9, bold: true)
                    write("Ancho × fondo × alto", at: CGPoint(x: 540, y: 76), size: 9, bold: true)
                    y = 94
                }
                write("\(piece.number)", at: CGPoint(x: 40, y: y), size: 10, bold: true)
                write(piece.what, at: CGPoint(x: 80, y: y), size: 10)
                write(piece.item.wall.map { "\($0 + 1)" } ?? "libre", at: CGPoint(x: 470, y: y), size: 10)
                write(piece.size, at: CGPoint(x: 540, y: y), size: 10)
                var line = y + 13
                for note in piece.notes {
                    write(note, at: CGPoint(x: 92, y: line), size: 8, colour: .darkGray)
                    line += 11
                }
                y += tall
            }
            if pieces.isEmpty {
                ctx.beginPage()
                heading("Lista de piezas a fabricar", "Este cuarto todavía no tiene gabinetes.", plan: plan)
            }
        }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw ExportError.emptyPDF
        }
        return url
    }
}

private struct WorkshopSharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// The cabinets a workshop would build, the sheet to send them, and a way to find workshops nearby.
struct WorkshopScreen: View {
    @Binding var plan: KitchenPlan
    @Environment(\.dismiss) private var dismiss
    @State private var sharedFile: WorkshopSharedFile?
    @State private var problem: String?
    @State private var town = 0
    @State private var copied = false
    @State private var showLook = false
    @State private var floorHeight: Double
    @State private var floorDepth: Double

    /// Opens with the sizes the floor cabinets have now.
    init(plan: Binding<KitchenPlan>) {
        _plan = plan
        let one = plan.wrappedValue.items.first { $0.kind.hasCounter && $0.standsOnFloor && $0.product == nil }
        _floorHeight = State(initialValue: one?.height ?? 0)
        _floorDepth = State(initialValue: one?.depth ?? 0)
    }

    private static let towns = ["Near me", "Chilpancingo", "Acapulco", "Tierra Colorada"]
    private static let searches = [("Cocinas integrales", "cocinas integrales"),
                                   ("Carpinterías", "carpintería muebles a la medida"),
                                   ("Muebles de cocina a la medida", "fabricación de muebles de cocina")]

    private func mapLink(_ words: String) -> URL? {
        let place = town == 0 ? "cerca de mí" : "en \(Self.towns[town]), Guerrero"
        var parts = URLComponents(string: "https://www.google.com/maps/search/")
        parts?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: "\(words) \(place)")]
        return parts?.url
    }

    private var message: String {
        let count = plan.workshopPieces.count
        let room = plan.roomType == .kitchen ? "una cocina" : plan.roomType == .bathroom ? "un baño" : "un cuarto"
        return "Hola, buenas tardes. Busco cotización para fabricar e instalar los muebles de \(room): \(count) piezas a la medida. Le envío el plano en PDF con las medidas de cada pieza. ¿Lo pueden fabricar? ¿Qué materiales manejan, cuánto costaría y en cuánto tiempo lo entregan? Gracias."
    }

    private func style(_ field: WritableKeyPath<KCabinetStyle, Double>) -> Binding<Double> {
        Binding(get: { plan.cabinetStyle[keyPath: field] }, set: { new in
            var s = plan.cabinets ?? KCabinetStyle()
            s[keyPath: field] = new
            plan.cabinets = s == KCabinetStyle() ? nil : s
        })
    }

    /// A thickness that otherwise follows the material.
    private func thickness(_ key: WritableKeyPath<KChoices, Double?>, _ field: KeyPath<KCabinetStyle, Double>) -> Binding<Double> {
        Binding(get: { plan.cabinetStyle[keyPath: field] }, set: { new in
            var c = plan.picks ?? KChoices()
            c[keyPath: key] = new
            plan.picks = c
        })
    }

    /// The usual values every cabinet is drawn with. Changing one works every part out again.
    @ViewBuilder private var standards: some View {
        Section {
            NumberField(label: "Height with the worktop", value: $floorHeight)
            NumberField(label: "Depth", value: $floorDepth)
            Button("Use these for every floor cabinet") { plan.setFloorCabinets(height: floorHeight, depth: floorDepth) }
                .disabled(!plan.hasFloorCabinets || floorHeight < 500 || floorHeight > 1300 || floorDepth < 300 || floorDepth > 1000)
        } header: {
            Text("One height and depth for the floor cabinets")
        } footer: {
            Text("So their fronts and the worktop line up. It counts as your measurement, also on a corner cabinet. An island takes the height and keeps its own depth.")
        }
        Section {
            NumberField(label: "Box board", value: thickness(\.boxMM, \.board))
            NumberField(label: "Door board", value: thickness(\.frontMM, \.front))
            NumberField(label: "Back board", value: style(\.back))
            NumberField(label: "Toe kick height", value: style(\.kickHeight))
            NumberField(label: "Toe kick set back", value: style(\.kickRecess))
            NumberField(label: "Worktop thickness", value: thickness(\.topMM, \.worktop))
            NumberField(label: "Worktop past the doors", value: style(\.overhang))
            ForEach(plan.cabinetStyle.limited, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
            Button { showLook = true } label: { Label("Colors, doors, handles and hinges", systemImage: "paintpalette") }
            if plan.cabinets != nil || plan.picks?.boxMM != nil || plan.picks?.frontMM != nil || plan.picks?.topMM != nil {
                Button("Back to the usual values") {
                    plan.cabinets = nil
                    plan.picks?.boxMM = nil; plan.picks?.frontMM = nil; plan.picks?.topMM = nil
                }
            }
        } header: {
            Text("How the cabinets are built")
        } footer: {
            Text("These are usual values, not measurements. Your workshop may work with others: ask, change them here, and the cut list follows. Doors, drawers and shelves are chosen on each cabinet.")
        }
    }

    var body: some View {
        let pieces = plan.workshopPieces
        NavigationStack {
            Form {
                Section {
                    if pieces.isEmpty {
                        Text("This room has no cabinets yet. Add them from the Add menu, or use Generate a design: it lays out made-to-measure cabinets around what is already in the room.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(pieces, id: \.number) { piece in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(piece.number). \(piece.what)").font(.subheadline.weight(.semibold))
                            Text(piece.size + (piece.item.wall.map { " · wall \($0 + 1)" } ?? " · free-standing"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(piece.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                            if let cabinet = plan.cabinet(piece.item) { CutListView(cabinet: cabinet) }
                        }
                    }
                } header: {
                    Text("What the workshop builds")
                } footer: {
                    Text("Cabinets only, width × depth × height. Store products are bought, so they are not listed. The sheet is written in Spanish.")
                }
                let before = plan.beforeCutting
                if !before.isEmpty {
                    Section {
                        NavigationLink { MeasureList(plan: $plan) } label: { Label("Measure these one by one", systemImage: "ruler") }
                        ForEach(Array(before.enumerated()), id: \.offset) { i, m in
                            Label { Text(m.en).font(.footnote) } icon: { Text("\(i + 1)").font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
                        }
                    } header: {
                        Text("Measure or decide before anybody cuts")
                    } footer: {
                        Text("Type each one in the app and every part is worked out again. What is missing reads POR MEDIR on the sheet.")
                    }
                }
                if plan.hasMadeToMeasure || plan.cabinets != nil { standards }
                Section {
                    Button {
                        do {
                            let url = try WorkshopSheet.pdf(for: plan)
                            problem = nil
                            sharedFile = WorkshopSharedFile(url: url)
                        } catch {
                            problem = error.localizedDescription
                        }
                    } label: {
                        Label("Share the workshop sheet (PDF)", systemImage: "square.and.arrow.up")
                    }
                    .disabled(pieces.isEmpty)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                } footer: {
                    Text("The plan from above, what to measure first, each wall from the front, and for each cabinet its drawings, every board to cut and its hardware, then the worktop. Send it by WhatsApp or email.")
                }
                Section {
                    Picker("Where", selection: $town) {
                        ForEach(0..<Self.towns.count, id: \.self) { Text(Self.towns[$0]).tag($0) }
                    }
                    ForEach(0..<Self.searches.count, id: \.self) { k in
                        if let link = mapLink(Self.searches[k].1) {
                            Link(destination: link) { Label(Self.searches[k].0, systemImage: "map") }
                        }
                    }
                } header: {
                    Text("Find a workshop")
                } footer: {
                    Text("Opens Google Maps with that search, where each business has its phone, photos and reviews. The app does not know or recommend any of them: ask for photos of finished work and a written quote.")
                }
                Section {
                    Text(message).font(.footnote)
                    Button {
                        UIPasteboard.general.string = message
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy the message", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } header: {
                    Text("Message to send with the sheet")
                }
            }
            .navigationTitle("Workshop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .sheet(item: $sharedFile) { file in ShareSheet(items: [file.url]) }
            .sheet(isPresented: $showLook) { LookScreen(plan: $plan, target: nil) }
        }
    }
}

/// A cabinet's boards and hardware, folded until asked for. In Spanish, as the sheet has them.
private struct CutListView: View {
    let cabinet: KCabinet

    var body: some View {
        let rows = cabinet.cutList
        DisclosureGroup("\(rows.map(\.count).reduce(0, +)) boards to cut") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows, id: \.mark) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(row.mark). \(row.count) × \(row.name)")
                            Spacer(minLength: 6)
                            Text("\(row.length) × \(row.width)").monospacedDigit().foregroundStyle(row.known ? Color.primary : Color.red)
                        }
                        Text(WorkshopSheet.material(row)).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
                ForEach(cabinet.hardware, id: \.name) { Text("\($0.count) × \($0.name)").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .font(.caption.weight(.semibold))
    }
}
