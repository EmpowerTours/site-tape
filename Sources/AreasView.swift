import SwiftUI
import simd

/// Saved areas: each with its outline and side lengths, the total in m², and
/// the amount owed at a price per m².
struct AreasView: View {
    @ObservedObject var store: SurveyStore
    @Environment(\.dismiss) private var dismiss
    /// Kept as text so the field can be empty or half typed.
    @AppStorage("pricePerSquareMetre") private var priceText = ""
    @State private var pendingDelete: MeasuredArea?

    private var price: Double? {
        let v = Double(priceText.replacingOccurrences(of: ",", with: "."))
        return (v ?? 0) > 0 ? v : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if store.areas.isEmpty {
                        Text("No areas saved yet. On the camera screen switch to Area, add the corners, and tap Save.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 200)
                    } else {
                        totalCard
                        ForEach($store.areas) { $area in
                            AreaCard(area: $area, price: price) { pendingDelete = area }
                        }
                        if let file = measurementFile() {
                            ShareLink(item: file) {
                                Label("Send measurement file", systemImage: "doc.badge.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            Text("The file holds every corner, so the numbers can be checked independently.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Areas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: summaryText()) { Image(systemName: "square.and.arrow.up") }
                        .disabled(store.areas.isEmpty)
                }
            }
            .confirmationDialog(
                "Delete \(pendingDelete?.name ?? "this area")?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let id = pendingDelete?.id { store.deleteArea(id) }
                    pendingDelete = nil
                }
            }
        }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Total").font(.headline)
            Text(String(format: "%.2f m²", store.totalSquareMetres))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("\(store.areas.count) area(s)")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("Price per m²")
                Spacer()
                TextField("0.00", text: $priceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                    .textFieldStyle(.roundedBorder)
            }
            if let price {
                HStack {
                    Text("To pay").font(.headline)
                    Spacer()
                    Text(money(Double(store.totalSquareMetres) * price))
                        .font(.title2.weight(.bold)).monospacedDigit()
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private struct FileArea: Encodable {
        let name: String
        let createdAt: Date
        let squareMetres: Float
        let flatSquareMetres: Float
        let perimeterMetres: Float
        let sideMetres: [Float]
        let slopeChangesInside: Bool
        let outlineCrossesItself: Bool
        /// [x, y, z] in metres; y is up.
        let corners: [SIMD3<Float>]
    }

    private struct FilePayload: Encodable {
        let app: String
        let version: String
        let build: String
        let exportedAt: Date
        let units: String
        let totalSquareMetres: Float
        let areas: [FileArea]
    }

    /// Writes every saved area with its corners to a JSON file in the temp folder.
    private func measurementFile() -> URL? {
        let info = Bundle.main
        let payload = FilePayload(
            app: "Site Tape",
            version: info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            build: info.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            exportedAt: Date(),
            units: "metres",
            totalSquareMetres: store.totalSquareMetres,
            areas: store.areas.map { a in
                FileArea(
                    name: a.name,
                    createdAt: a.createdAt,
                    squareMetres: a.squareMetres,
                    flatSquareMetres: flatArea(a.corners),
                    perimeterMetres: perimeter(a.corners),
                    sideMetres: a.corners.indices.map { sideLength(a.corners, $0) },
                    slopeChangesInside: slopeChangesInside(a.corners),
                    outlineCrossesItself: outlineCrossesItself(a.corners),
                    corners: a.corners
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("site-tape-areas.json")
        do {
            try encoder.encode(payload).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Plain text for sending to the crew.
    private func summaryText() -> String {
        let dates = DateFormatter()
        dates.dateStyle = .medium
        dates.timeStyle = .short
        var lines = ["Site Tape areas"]
        for a in store.areas {
            var line = "\(a.name) (\(dates.string(from: a.createdAt))): \(String(format: "%.2f", a.squareMetres)) m²"
            if let price { line += " = \(money(Double(a.squareMetres) * price))" }
            lines.append(line)
        }
        lines.append("Total: \(String(format: "%.2f", store.totalSquareMetres)) m²")
        if let price {
            lines.append("Price per m²: \(money(price))")
            lines.append("To pay: \(money(Double(store.totalSquareMetres) * price))")
        }
        return lines.joined(separator: "\n")
    }
}

/// Two decimals with thousands separators and no currency symbol guesswork.
func money(_ value: Double) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return "$" + (f.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value))
}

struct AreaCard: View {
    @Binding var area: MeasuredArea
    let price: Double?
    let onDelete: () -> Void

    var body: some View {
        let surface = area.squareMetres
        let flat = flatArea(area.corners)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: $area.name)
                    .font(.headline)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
            Text(area.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.2f m²", surface))
                    .font(.title.weight(.bold)).monospacedDigit()
                Spacer()
                if let price {
                    Text(money(Double(surface) * price))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                }
            }
            Text("\(area.corners.count) corners · \(String(format: "%.2f", perimeter(area.corners))) m around")
                .font(.caption).foregroundStyle(.secondary)
            // Only worth showing on a real slope.
            if surface - flat > 0.005 * surface {
                Text(String(format: "On a flat map this is %.2f m²; the bigger number follows the slope.", flat))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if slopeChangesInside(area.corners) {
                Text("The slope changes inside this outline, so this number reads low. Measure each stretch as its own area.")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            if outlineCrossesItself(area.corners) {
                Text("The outline crosses itself, so this number is wrong. Delete it and measure again in order.")
                    .font(.caption.weight(.semibold)).foregroundStyle(.red)
            }

            AreaCanvas(corners: area.corners)
                .frame(height: 240)
                .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding()
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Top-down outline of one area with the length of each side.
struct AreaCanvas: View {
    let corners: [SIMD3<Float>]

    var body: some View {
        Canvas { ctx, size in
            guard corners.count >= 3 else { return }
            let xs = corners.map(\.x), zs = corners.map(\.z)
            let minX = xs.min()!, maxX = xs.max()!
            let minZ = zs.min()!, maxZ = zs.max()!
            let w = Double(max(maxX - minX, 0.01)), h = Double(max(maxZ - minZ, 0.01))
            let margin = 34.0
            let s = min((Double(size.width) - 2 * margin) / w, (Double(size.height) - 2 * margin) / h)
            let ox = (Double(size.width) - w * s) / 2
            let oz = (Double(size.height) - h * s) / 2
            func pt(_ c: SIMD3<Float>) -> CGPoint {
                CGPoint(x: ox + Double(c.x - minX) * s, y: oz + Double(c.z - minZ) * s)
            }

            var outline = Path()
            outline.move(to: pt(corners[0]))
            for c in corners.dropFirst() { outline.addLine(to: pt(c)) }
            outline.closeSubpath()
            ctx.fill(outline, with: .color(.yellow.opacity(0.22)))
            ctx.stroke(outline, with: .color(.yellow), lineWidth: 2)

            let centre = CGPoint(x: Double(size.width) / 2, y: Double(size.height) / 2)
            for i in 0..<corners.count {
                let a = pt(corners[i]), b = pt(corners[(i + 1) % corners.count])
                ctx.fill(Path(ellipseIn: CGRect(x: a.x - 4, y: a.y - 4, width: 8, height: 8)), with: .color(.yellow))
                // Push each label away from the middle so it sits outside the shape.
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let dx = mid.x - centre.x, dy = mid.y - centre.y
                let len = max((dx * dx + dy * dy).squareRoot(), 1)
                let at = CGPoint(x: mid.x + dx / len * 14, y: mid.y + dy / len * 14)
                ctx.draw(Text(String(format: "%.2f m", sideLength(corners, i)))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.white), at: at)
            }
        }
    }
}
