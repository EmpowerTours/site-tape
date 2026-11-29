import CoreGraphics
import Foundation
import simd

/// One measured point on the ground, in metres, in the AR world frame of the
/// session that dropped it. Positions from different AR sessions share no
/// origin, so distances are only computed between pins with the same frameID.
struct Pin: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var x: Float
    var y: Float
    var z: Float
    var frameID: UUID
    var createdAt = Date()

    var position: SIMD3<Float> { SIMD3(x, y, z) }
}

/// A finished area measurement. Its size depends only on its own corners, so
/// areas from different AR sessions can be listed and added up together.
struct MeasuredArea: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    /// Corners in the order they were walked, in metres.
    var corners: [SIMD3<Float>]
    var createdAt = Date()

    /// m² along the slope: the surface that was actually poured.
    var squareMetres: Float { surfaceArea(corners) }
}

enum MeasureMode: String, CaseIterable, Identifiable {
    case tape = "Tape"
    case area = "Area"
    var id: String { rawValue }
}

/// Distance across the ground, ignoring height.
func horizontalDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    let dx = a.x - b.x
    let dz = a.z - b.z
    return (dx * dx + dz * dz).squareRoot()
}

/// Holds the survey. Only touched from the main thread (SwiftUI and ARKit's
/// default delegate queue), so it carries no actor annotation.
final class SurveyStore: ObservableObject {
    @Published var pins: [Pin] = [] { didSet { save() } }
    @Published var mode: MeasureMode = .tape
    /// Corners of the area being measured right now. Not saved: they only
    /// mean something inside this launch's AR session.
    @Published var draftCorners: [SIMD3<Float>] = []
    /// Finished areas, oldest first.
    @Published var areas: [MeasuredArea] = [] { didSet { saveAreas() } }
    /// The pin the live tape measures from. Falls back to the last pin.
    @Published var originID: UUID?
    /// Where the centre crosshair hits the ground right now.
    @Published var crosshair: SIMD3<Float>?
    @Published var trackingMessage: String?
    @Published var lidarActive = false
    /// The camera sees very little light.
    @Published var isDark = false
    @Published var torchOn = false
    /// One-line status for troubleshooting, shown under the readout.
    @Published var diagnostics = ""
    /// nil until the user taps the light button; after that we never override them.
    private var torchUserChoice: Bool?

    /// The world frame of this launch's AR session.
    let frameID = UUID()

    private let fileURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("survey.json")

    private let areasURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("areas.json")

    init() { load(); loadAreas() }

    var currentPins: [Pin] { pins.filter { $0.frameID == frameID } }

    var origin: Pin? {
        if let id = originID, let p = currentPins.first(where: { $0.id == id }) { return p }
        return currentPins.last
    }

    /// Pins shown on the plan: the frame of the most recent pin.
    var planPins: [Pin] {
        guard let frame = pins.last?.frameID else { return [] }
        return pins.filter { $0.frameID == frame }
    }

    var hiddenOlderPinCount: Int { pins.count - planPins.count }

    func uniqueName(_ base: String) -> String {
        let taken = Set(pins.map(\.name))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    @discardableResult
    func dropPin(named base: String) -> Bool {
        guard let c = crosshair else { return false }
        let name = uniqueName(base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Pin" : base)
        pins.append(Pin(name: name, x: c.x, y: c.y, z: c.z, frameID: frameID))
        return true
    }

    func undo() {
        guard let last = currentPins.last else { return }
        delete(last.id)
    }

    func delete(_ id: UUID) {
        pins.removeAll { $0.id == id }
        if originID == id { originID = nil }
    }

    func newSession() {
        pins = []
        originID = nil
    }

    // MARK: areas

    var totalSquareMetres: Float { areas.reduce(Float(0)) { $0 + $1.squareMetres } }

    @discardableResult
    func addCorner() -> Bool {
        guard let c = crosshair else { return false }
        // A second tap on a corner that is already there (such as going back
        // to the first one to close the shape) would add a zero-length side.
        if draftCorners.contains(where: { simd_distance($0, c) < 0.05 }) { return false }
        draftCorners.append(c)
        return true
    }

    func undoCorner() {
        if !draftCorners.isEmpty { draftCorners.removeLast() }
    }

    /// Saves the corners dropped so far as a finished area and clears them.
    /// Returns false, keeping the corners, if the file could not be written.
    @discardableResult
    func finishArea() -> Bool {
        guard draftCorners.count >= 3 else { return false }
        let taken = Set(areas.map(\.name))
        var n = areas.count + 1
        while taken.contains("Area \(n)") { n += 1 }
        let area = MeasuredArea(name: "Area \(n)", corners: draftCorners)
        areas.append(area)
        guard areasSaved else {
            areas.removeAll { $0.id == area.id }
            return false
        }
        draftCorners = []
        return true
    }

    func deleteArea(_ id: UUID) {
        areas.removeAll { $0.id == id }
    }

    // MARK: light

    func setTorch(_ on: Bool, byUser: Bool) {
        if byUser { torchUserChoice = on }
        if Torch.set(on) { torchOn = on }
    }

    /// Called ~10 times a second with ARKit's ambient light estimate
    /// (about 1000 in a lit room, near 0 in darkness).
    func updateLight(_ lumens: CGFloat) {
        // Once the torch is on the estimate rises, so only judge darkness with it off.
        guard !torchOn else { return }
        let dark = lumens < 250
        if dark != isDark { isDark = dark }
        if dark && torchUserChoice == nil { setTorch(true, byUser: false) }
    }

    /// Re-light after an interruption; iOS turns the torch off when the camera pauses.
    func reapplyTorch() {
        if torchOn { _ = Torch.set(true) }
    }

    // MARK: persistence

    private func save() {
        do {
            let data = try JSONEncoder().encode(pins)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Site Tape: could not save pins: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([Pin].self, from: data) else { return }
        pins = saved
    }

    /// Whether the last write of areas.json worked.
    private var areasSaved = true

    private func saveAreas() {
        do {
            let data = try JSONEncoder().encode(areas)
            try data.write(to: areasURL, options: .atomic)
            areasSaved = true
        } catch {
            areasSaved = false
            print("Site Tape: could not save areas: \(error)")
        }
    }

    private func loadAreas() {
        guard let data = try? Data(contentsOf: areasURL),
              let saved = try? JSONDecoder().decode([MeasuredArea].self, from: data) else { return }
        areas = saved
    }
}
