import Foundation
import SwiftUI

/// The saved kitchen plans. One JSON file in Documents, written on every change.
final class KitchenStore: ObservableObject {
    @Published var plans: [KitchenPlan] = [] { didSet { save() } }
    /// Whether the last write of kitchens.json worked.
    @Published private(set) var saved = true

    private let fileURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("kitchens.json")

    init() { load() }

    func uniqueName(_ base: String) -> String {
        if !plans.contains(where: { $0.name == base }) { return base }
        var n = 2
        while plans.contains(where: { $0.name == "\(base) \(n)" }) { n += 1 }
        return "\(base) \(n)"
    }

    @discardableResult
    func add(_ plan: KitchenPlan) -> UUID {
        var p = plan
        p.name = uniqueName(plan.name)
        plans.insert(p, at: 0)
        return p.id
    }

    /// Where rendered pictures kept with rooms are stored.
    static let picturesDirectory: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("room-pictures", isDirectory: true)

    func delete(_ id: UUID) {
        for picture in plans.first(where: { $0.id == id })?.pictures ?? [] {
            try? FileManager.default.removeItem(at: Self.picturesDirectory.appendingPathComponent(picture.file))
        }
        plans.removeAll { $0.id == id }
    }

    func index(of id: UUID) -> Int? { plans.firstIndex { $0.id == id } }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(plans).write(to: fileURL, options: .atomic)
            if !saved { saved = true }
        } catch {
            if saved { saved = false }
            print("Site Tape: could not save kitchens: \(error)")
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? decoder.decode([KitchenPlan].self, from: data) else { return }
        plans = list
    }

    // MARK: export

    enum ExportError: LocalizedError {
        case imageFailed
        var errorDescription: String? { "Could not draw the plan picture." }
    }

    /// Writes the plan picture, the cabinet list and the whole plan to the
    /// temp folder and returns the three files.
    @MainActor
    static func files(for plan: KitchenPlan) throws -> [URL] {
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd_HHmm"
            return f.string(from: Date())
        }()
        let safe = plan.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: " ", with: "-")
        let dir = FileManager.default.temporaryDirectory
        let base = "kitchen-\(safe)-\(stamp)"

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let jsonURL = dir.appendingPathComponent("\(base).json")
        try encoder.encode(plan).write(to: jsonURL, options: .atomic)

        let csvURL = dir.appendingPathComponent("\(base).csv")
        try plan.csv().write(to: csvURL, atomically: true, encoding: .utf8)

        let renderer = ImageRenderer(content:
            KitchenPlanCanvas(plan: plan, selected: nil, flagged: [], dark: false, zoom: 1, pan: .zero)
                .frame(width: 1100, height: 1100)
                .background(Color.white)
        )
        renderer.scale = 2
        guard let png = renderer.uiImage?.pngData() else { throw ExportError.imageFailed }
        let pngURL = dir.appendingPathComponent("\(base).png")
        try png.write(to: pngURL, options: .atomic)

        return [pngURL, csvURL, jsonURL]
    }
}
