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

/// Photograph the box of something already bought; the AI reads its
/// measurements and it goes into the room at that size.
struct BoxScreen: View {
    let onAdd: (KItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var reading: BoxReading?
    @State private var busy = false
    @State private var problem: String?

    private func cm(_ mm: Double) -> String { mm > 0 ? cmText(mm) : "not printed" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotoSource(image: $image)
                } footer: {
                    Text("Photograph the side of the box that shows the measurements, straight on and in good light.")
                }
                Section {
                    Button {
                        read()
                    } label: {
                        Label(reading == nil ? "Read the box" : "Read it again", systemImage: "text.viewfinder")
                    }
                    .disabled(image == nil || busy)
                    if busy {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading the measurements")
                        }
                    }
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
                if let reading {
                    let item = KItem(box: reading, wall: nil)
                    Section {
                        LabeledContent("What it is", value: reading.name.isEmpty ? item.kind.label : reading.name)
                        if !reading.brand.isEmpty { LabeledContent("Brand", value: reading.brand) }
                        if !reading.model.isEmpty { LabeledContent("Model", value: reading.model) }
                        LabeledContent("Width", value: cm(reading.width))
                        LabeledContent("Depth", value: cm(reading.depth))
                        LabeledContent("Height", value: cm(reading.height))
                        if reading.minBase > 0 { LabeledContent("Needs a cabinet at least", value: cmText(reading.minBase)) }
                        if !reading.mounting.isEmpty { LabeledContent("Fitting", value: reading.mounting) }
                        ForEach(reading.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    } header: {
                        Text("Read from the box")
                    } footer: {
                        Text("Check these against the box. Only what is printed is used; nothing is estimated.")
                    }
                    Section {
                        Button {
                            onAdd(item)
                            dismiss()
                        } label: {
                            Label("Add it to the room", systemImage: "plus")
                        }
                    } footer: {
                        if item.kind == .sink || item.kind == .cooktop {
                            Text("It goes in as the cabinet that carries it, \(cmText(item.width)) wide. A generated design keeps it and builds the other cabinets around it.")
                        } else {
                            Text("It goes in at its printed size. A generated design keeps it and builds the cabinets around it.")
                        }
                    }
                }
            }
            .navigationTitle("Read a product's box")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func read() {
        guard let image else { return }
        busy = true
        problem = nil
        Task { @MainActor in
            do {
                reading = try await BoxService.read(image: image)
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

/// The item sheet's section for a piece that was read from its box.
struct OwnPieceSection: View {
    let own: KOwnPiece

    var body: some View {
        Section {
            if !own.brand.isEmpty { LabeledContent("Brand", value: own.brand) }
            if !own.model.isEmpty { LabeledContent("Model", value: own.model) }
            if own.widthMM > 0, own.depthMM > 0 {
                LabeledContent("Its own size", value: "\(cmText(own.widthMM)) × \(cmText(own.depthMM))")
            }
            if own.minBaseMM > 0 { LabeledContent("Needs a cabinet at least", value: cmText(own.minBaseMM)) }
            if !own.mounting.isEmpty { LabeledContent("Fitting", value: own.mounting) }
            ForEach(own.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Already bought, read from its box")
        }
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
            let outside = pt(f.point(f.length / 2, 0) - f.normal * (14 / Double(scale)))
            write("Pared \(w + 1) · \(cm(f.length))", at: outside, size: 8, colour: .darkGray, centred: true)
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
            write("\(name) \(cm(o.width)) × \(cm(o.height))", at: CGPoint(x: r.midX, y: r.midY), size: 7, colour: .gray, centred: true)
            if o.sill > 0 {
                write("a \(cm(o.sill)) del piso", at: CGPoint(x: r.midX, y: r.midY + 9), size: 6, colour: .gray, centred: true)
            }
        }

        let here = plan.items.filter { plan.stretch(of: $0, on: w) != nil }
        for it in here {
            guard let span = plan.stretch(of: it, on: w) else { continue }
            let r = box(span.a, it.mount, span.length, it.height)
            let missing = it.corner?.toMeasure ?? []
            let lengthKnown = !missing.contains(it.wall == w ? .along : .sideAlong)
            let made = numbers[it.id]
            g.setFillColor((made != nil ? madeFill : otherFill).cgColor)
            g.setStrokeColor(UIColor.darkGray.cgColor)
            g.setLineWidth(0.8)
            g.fill(r)
            g.stroke(r)
            if made != nil, it.corner == nil, it.width > 600 {
                // Two doors.
                g.setLineWidth(0.4)
                g.beginPath()
                g.move(to: CGPoint(x: r.midX, y: r.minY))
                g.addLine(to: CGPoint(x: r.midX, y: r.maxY))
                g.strokePath()
            }
            if let made {
                write("\(made)", at: CGPoint(x: r.midX, y: r.midY - 6), size: 11, bold: true, centred: true)
                if r.width > 30 {
                    write("\(lengthKnown ? cm(span.length) : "por medir") × \(missing.contains(.height) ? "alto por medir" : cm(it.height))",
                          at: CGPoint(x: r.midX, y: r.midY + 7), size: 7, centred: true)
                }
            } else if r.width > 26 {
                write(it.kind.nombre, at: CGPoint(x: r.midX, y: r.midY), size: 6, colour: .darkGray, centred: true)
            }
        }

        // The run along the ground and the run hung above it, each as a chain of lengths.
        func chain(_ row: [KItem], y: CGFloat) {
            guard !row.isEmpty else { return }
            var edges: Set<Double> = [0, f.length]
            for it in row {
                guard let span = plan.stretch(of: it, on: w) else { continue }
                edges.insert(max(0, min(f.length, span.a)))
                edges.insert(max(0, min(f.length, span.b)))
            }
            let marks = edges.sorted()
            g.setStrokeColor(UIColor.black.cgColor)
            g.setLineWidth(0.5)
            g.beginPath()
            g.move(to: CGPoint(x: left, y: y))
            g.addLine(to: CGPoint(x: left + CGFloat(f.length) * scale, y: y))
            for m in marks {
                let x = left + CGFloat(m) * scale
                g.move(to: CGPoint(x: x, y: y - 4))
                g.addLine(to: CGPoint(x: x, y: y + 4))
            }
            g.strokePath()
            for k in 1..<marks.count {
                let length = marks[k] - marks[k - 1]
                let wide = CGFloat(length) * scale
                if length >= 5 {
                    // A gap too narrow for its number has it one line lower.
                    write(cm(length), at: CGPoint(x: left + CGFloat(marks[k - 1]) * scale + wide / 2, y: y + (wide > 14 ? 10 : 19)), size: 7, centred: true)
                }
            }
        }
        chain(here.filter { $0.standsOnFloor }, y: ground + 12)
        chain(here.filter { !$0.standsOnFloor }, y: ground - CGFloat(plan.ceiling) * scale - 22)

        // Heights at the left edge: the ceiling, and the tops and bottoms of what is there.
        var levels: Set<Double> = [plan.ceiling]
        for it in here where it.corner?.toMeasure.contains(.height) != true {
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
        guard let corner = it.corner, let w = it.wall, let side = plan.cornerSide(it), let shape = plan.cornerShape(it),
              shape.outline.count > 4 else { return }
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

        let c = edge[0], end = edge[1], endFront = edge[2], sideEnd = edge[edge.count - 1], sideFront = edge[edge.count - 2]
        // The walls behind it, then the cabinet's own edges.
        line([end, c, sideEnd], .black, 4)
        let curve = shape.curve.map(flat)
        line([end, endFront, curve.first ?? flat(shape.inside)], .darkGray, 1.2)
        line([curve.last ?? flat(shape.inside), sideFront, sideEnd], .darkGray, 1.2)
        let curveKnown = !corner.toMeasure.contains(.curve) && corner.radius != nil
        if !curve.isEmpty { line(curve, curveKnown ? .darkGray : .red, 1.6, dash: curveKnown ? [] : [4, 3]) }

        let middle = (c + endFront + sideFront) / 3
        func size(_ a: P2, _ b: P2, _ mm: Double, _ which: KCornerSize, _ what: String, off: CGFloat) {
            let known = !corner.toMeasure.contains(which)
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
        let tall = !corner.toMeasure.contains(.height)
        write("Alto: " + (tall ? tallerText(it.height) : "POR MEDIR"), at: CGPoint(x: 40, y: 70), size: 10, bold: true, colour: tall ? .black : .red)
    }

    /// Writes the sheet to the temp folder and returns the file.
    static func pdf(for plan: KitchenPlan) throws -> URL {
        let pieces = plan.workshopPieces
        var numbers: [UUID: Int] = [:]
        for piece in pieces { numbers[piece.item.id] = piece.number }
        let room = plan.roomType == .kitchen ? "Cocina" : "Baño"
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

            for w in walls {
                let f = plan.frame(w)
                ctx.beginPage()
                heading("Pared \(w + 1), vista de frente desde dentro del cuarto",
                        "Largo \(cm(f.length)) cm · alto \(cm(plan.ceiling)) cm · cada pieza: número, ancho × alto · abajo y arriba, los largos de cada tramo",
                        plan: plan)
                drawWall(w, plan, numbers: numbers, in: CGRect(x: 80, y: 110, width: page.width - 160, height: page.height - 200), g)
            }

            for piece in pieces where piece.item.corner != nil {
                ctx.beginPage()
                heading("Pieza \(piece.number): \(piece.what)", "Vista desde arriba · las dos paredes en negro · largos medidos desde la esquina", plan: plan)
                drawCorner(piece.item, plan, in: CGRect(x: 230, y: 120, width: page.width - 460, height: page.height - 220), g)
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
    let plan: KitchenPlan
    @Environment(\.dismiss) private var dismiss
    @State private var sharedFile: WorkshopSharedFile?
    @State private var problem: String?
    @State private var town = 0
    @State private var copied = false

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
        let room = plan.roomType == .kitchen ? "una cocina" : "un baño"
        return "Hola, buenas tardes. Busco cotización para fabricar e instalar los muebles de \(room): \(count) piezas a la medida. Le envío el plano en PDF con las medidas de cada pieza. ¿Lo pueden fabricar? ¿Qué materiales manejan, cuánto costaría y en cuánto tiempo lo entregan? Gracias."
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
                        }
                    }
                } header: {
                    Text("What the workshop builds")
                } footer: {
                    Text("Cabinets only, width × depth × height. Store products are bought, so they are not listed. The sheet is written in Spanish.")
                }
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
                    Text("The plan from above, each wall from the front with every length, each corner cabinet by itself, and the numbered list. Send it by WhatsApp or email.")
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
        }
    }
}
