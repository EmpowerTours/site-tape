import ARKit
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
    /// The AR session it was measured in, so it can be drawn on a scan from
    /// the same session. Missing on areas saved before scans existed.
    var frameID: UUID?

    /// m² along the slope: the surface that was actually poured.
    var squareMetres: Float { surfaceArea(corners) }
}

/// A saved LiDAR scan. The points live in `plyFile`; this is the summary.
struct ScanRecord: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var createdAt: Date
    var durationSeconds: Double
    /// The AR session it was made in.
    var frameID: UUID
    var pointCount: Int
    var plyFile: String
    /// Where the phone went, one point every 25 cm.
    var path: [SIMD3<Float>]
    var boundsMin: SIMD3<Float>
    var boundsMax: SIMD3<Float>
    /// ARKit's map of the site, for picking the session up again later.
    var worldMapFile: String?
    /// ARKit's live LiDAR mesh at the end of the scan, coloured from the points.
    var meshFile: String?
    /// Pads from other sessions placed on this scan, one entry per session.
    var alignments: [PadAlignment]?

    var plyURL: URL { SurveyStore.scansDirectory.appendingPathComponent(plyFile) }
    var worldMapURL: URL? { worldMapFile.map { SurveyStore.scansDirectory.appendingPathComponent($0) } }
    var meshURL: URL? { meshFile.map { SurveyStore.scansDirectory.appendingPathComponent($0) } }
}

enum MeasureMode: String, CaseIterable, Identifiable {
    case tape = "Tape"
    case area = "Area"
    case scan = "Scan"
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
    /// Trace edge: points are added by themselves as the crosshair moves.
    @Published private(set) var tracing = false
    /// Finished areas, oldest first.
    @Published var areas: [MeasuredArea] = [] { didSet { saveAreas() } }

    // Scan
    /// The phone has LiDAR depth, which Scan needs.
    @Published var depthAvailable = false
    @Published var isScanning = false
    @Published var isSavingScan = false
    @Published var scanStartedAt: Date?
    @Published var scanPointCount = 0
    @Published var scanFull = false
    @Published var scanPath: [SIMD3<Float>] = []
    @Published var scanCoverage: [SIMD2<Int32>] = []
    @Published var scanError: String?
    @Published var scans: [ScanRecord] = [] { didSet { saveScans() } }
    private(set) var scanBuilder = VoxelCloudBuilder()
    var scanTick = 0
    /// A stopped scan whose save failed, kept so the user can try again.
    private var unsavedScan: PendingScan?
    var hasUnsavedScan: Bool { unsavedScan != nil }

    private struct PendingScan {
        let id: UUID
        let cloud: PointCloud
        let bounds: (min: SIMD3<Float>, max: SIMD3<Float>)
        let path: [SIMD3<Float>]
        let started: Date
        let stopped: Date
        let frame: UUID
        var worldMap: Data?
        /// The live mesh; colours are filled in from `colours` while saving.
        var mesh: ColouredMesh?
        let colours: VoxelCloudBuilder?
    }

    static let scansDirectory: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("scans", isDirectory: true)
    private let scansURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("scans.json")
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

    /// The world frame of the current AR session. Changes when a saved site
    /// is picked up again (it takes that scan's frame) or started fresh.
    @Published private(set) var frameID = UUID()

    /// Set by the AR view so the store can read the site map and restart.
    weak var session: ARSession?
    var restartSession: ((ARWorldMap?) -> Void)?
    /// Name of the scan whose site we are trying to recognise, if any.
    @Published var relocalizingSite: String?
    private var relocalizeTarget: UUID?

    private let fileURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("survey.json")

    private let areasURL: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("areas.json")

    init() { load(); loadAreas(); loadScans() }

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

    /// Starts Trace edge: from here a point is added every 30 cm the
    /// crosshair moves, until stopped or the outline comes back to its start.
    func startTrace() {
        guard mode == .area else { return }
        tracing = true
        if let c = crosshair, draftCorners.last.map({ simd_distance($0, c) >= 0.05 }) ?? true {
            draftCorners.append(c)
        }
    }

    func stopTrace() {
        if tracing { tracing = false }
    }

    /// Called about ten times a second by the AR view.
    func traceTick() {
        guard tracing, mode == .area, let c = crosshair else { return }
        guard let last = draftCorners.last else {
            draftCorners.append(c)
            return
        }
        guard simd_distance(last, c) >= 0.3 else { return }
        // Back at the start after going round: the outline is closed.
        if draftCorners.count >= 10, let first = draftCorners.first, simd_distance(first, c) < 0.4 {
            tracing = false
            return
        }
        draftCorners.append(c)
    }

    /// Replaces an area's corners (after editing it on a scan).
    @discardableResult
    func updateArea(_ id: UUID, corners: [SIMD3<Float>]) -> Bool {
        guard corners.count >= 3, let i = areas.firstIndex(where: { $0.id == id }) else { return false }
        let before = areas[i].corners
        areas[i].corners = corners
        if !areasSaved {
            areas[i].corners = before
            return false
        }
        return true
    }

    func undoCorner() {
        if !draftCorners.isEmpty { draftCorners.removeLast() }
    }

    /// Saves the corners dropped so far as a finished area and clears them.
    /// Returns false, keeping the corners, if the file could not be written.
    @discardableResult
    func finishArea() -> Bool {
        stopTrace()
        guard draftCorners.count >= 3 else { return false }
        let taken = Set(areas.map(\.name))
        var n = areas.count + 1
        while taken.contains("Area \(n)") { n += 1 }
        let area = MeasuredArea(name: "Area \(n)", corners: draftCorners, frameID: frameID)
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

    // MARK: scan

    var scanWalkedMetres: Float {
        zip(scanPath, scanPath.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
    }

    func startScan() {
        guard depthAvailable, !isScanning, !isSavingScan else { return }
        scanBuilder.reset()
        scanPath = []
        scanCoverage = []
        scanPointCount = 0
        scanFull = false
        scanTick = 0
        scanStartedAt = Date()
        isScanning = true
    }

    /// Records the phone's position and refreshes the on-screen counters
    /// about twice a second.
    func noteCameraPosition(_ p: SIMD3<Float>) {
        if let last = scanPath.last {
            if simd_distance(last, p) >= 0.25 { scanPath.append(p) }
        } else {
            scanPath.append(p)
        }
        scanTick += 1
        if scanTick % 10 == 0 {
            scanPointCount = scanBuilder.cloud.count
            scanFull = scanBuilder.isFull
            scanCoverage = scanBuilder.coverageCells
        }
    }

    /// Stops scanning and writes the points, and ARKit's map of the site, in
    /// the background.
    func stopScan() {
        guard isScanning else { return }
        isScanning = false
        // Hand the filled builder to the save (it colours the mesh) and start a fresh one.
        let used = scanBuilder
        scanBuilder = VoxelCloudBuilder()
        let cloud = used.cloud
        scanPointCount = cloud.count
        let mesh = LiveMesh.capture(session?.currentFrame)
        guard let bounds = cloud.bounds else {
            scanError = "No points were captured. Keep the ground within about 5 m of the phone and move slowly."
            return
        }
        var pending = PendingScan(id: UUID(), cloud: cloud, bounds: bounds, path: scanPath,
                                  started: scanStartedAt ?? Date(), stopped: Date(), frame: frameID,
                                  worldMap: nil, mesh: mesh, colours: used)
        guard let session else { save(pending); return }
        isSavingScan = true
        session.getCurrentWorldMap { map, _ in
            let data = map.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            DispatchQueue.main.async {
                pending.worldMap = data
                self.save(pending)
            }
        }
    }

    // MARK: picking a site up again

    /// Restarts AR with the scan's site map. Once ARKit recognises the place,
    /// new pins, pads and scans share that scan's coordinates.
    /// Returns an explanation if the site can't be picked up, nil once started.
    func continueSite(_ scan: ScanRecord) -> String? {
        guard !isScanning, let url = scan.worldMapURL, let restartSession else {
            return "This scan has no saved site map, so it can't be continued."
        }
        do {
            let data = try Data(contentsOf: url)
            guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
                return "The site map for \(scan.name) could not be read."
            }
            draftCorners = []
            crosshair = nil
            relocalizeTarget = scan.frameID
            relocalizingSite = scan.name
            restartSession(map)
            return nil
        } catch {
            return "The site map for \(scan.name) could not be read: \(error.localizedDescription)"
        }
    }

    /// ARKit found the saved site: switch to that scan's coordinates.
    func didRelocalize() {
        guard let target = relocalizeTarget else { return }
        frameID = target
        relocalizeTarget = nil
        relocalizingSite = nil
        draftCorners = []
    }

    /// Gives up on the saved site and starts new coordinates.
    func startFresh() {
        relocalizeTarget = nil
        relocalizingSite = nil
        draftCorners = []
        crosshair = nil
        frameID = UUID()
        restartSession?(nil)
    }

    var isRelocalizing: Bool { relocalizeTarget != nil }

    // MARK: pads on scans

    /// Saves an area measured on a scan, in that scan's coordinates.
    @discardableResult
    func addArea(corners: [SIMD3<Float>], frameID: UUID) -> MeasuredArea? {
        guard corners.count >= 3 else { return nil }
        let taken = Set(areas.map(\.name))
        var n = areas.count + 1
        while taken.contains("Area \(n)") { n += 1 }
        let area = MeasuredArea(name: "Area \(n)", corners: corners, frameID: frameID)
        areas.append(area)
        guard areasSaved else {
            areas.removeAll { $0.id == area.id }
            return nil
        }
        return area
    }

    /// Records (or with nil, removes) where one session's pads sit on a scan.
    /// Returns false, leaving things as they were, if it could not be saved.
    /// Pads saved before sessions were recorded (no frameID) all move together.
    @discardableResult
    func setAlignment(_ alignment: PadAlignment?, group: UUID?, on scanID: UUID) -> Bool {
        guard let i = scans.firstIndex(where: { $0.id == scanID }) else { return false }
        let before = scans[i].alignments
        // Replace the placement with the same reach; nil clears the whole group.
        var list = (before ?? []).filter { old in
            guard old.group == group else { return true }
            guard let alignment else { return false }
            return !(old.scope == alignment.scope && old.anchorArea == alignment.anchorArea)
        }
        if let alignment { list.append(alignment) }
        scans[i].alignments = list
        if !scansSaved {
            scans[i].alignments = before
            return false
        }
        return true
    }

    /// Pads to draw on a scan, moved into its coordinates.
    func areasOnScan(_ scan: ScanRecord) -> [MeasuredArea] {
        let current = scans.first(where: { $0.id == scan.id }) ?? scan
        var out = areas.filter { $0.frameID == current.frameID }
        let placements = current.alignments ?? []
        for area in areas where area.frameID != current.frameID {
            guard let a = Self.placement(for: area, in: placements) else { continue }
            var moved = area
            moved.corners = area.corners.map(a.apply)
            out.append(moved)
        }
        return out
    }

    /// The most specific placement for a pad: its own, else the latest
    /// "this and later" that started at or before it, else the group's.
    static func placement(for area: MeasuredArea, in list: [PadAlignment]) -> PadAlignment? {
        let mine = list.filter { $0.group == area.frameID && $0.covers(id: area.id, createdAt: area.createdAt) }
        if let own = mine.first(where: { $0.scope == .only }) { return own }
        if let later = mine.filter({ $0.scope == .fromHere }).max(by: { ($0.anchorDate ?? .distantPast) < ($1.anchorDate ?? .distantPast) }) {
            return later
        }
        return mine.first { $0.scope == .all }
    }

    /// Tries again to save a scan whose save failed.
    func retrySaveScan() {
        guard let pending = unsavedScan, !isSavingScan else { return }
        save(pending)
    }

    func discardUnsavedScan() {
        unsavedScan = nil
    }

    private func save(_ pending: PendingScan) {
        isSavingScan = true
        unsavedScan = nil
        let file = "scan-\(pending.id.uuidString).ply"
        let url = Self.scansDirectory.appendingPathComponent(file)
        let mapFile = "scan-\(pending.id.uuidString).arworldmap"
        let meshFile = "scan-\(pending.id.uuidString)-mesh.ply"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try FileManager.default.createDirectory(at: Self.scansDirectory, withIntermediateDirectories: true)
                try PLY.write(pending.cloud, to: url)
            }
            // The site map and mesh are extras: a scan still saves without them.
            var mapSaved = false, meshSaved = false
            if case .success = result, let map = pending.worldMap {
                mapSaved = (try? map.write(to: Self.scansDirectory.appendingPathComponent(mapFile), options: .atomic)) != nil
            }
            if case .success = result, var mesh = pending.mesh, mesh.indices.count >= 3 {
                if mesh.colors.count != mesh.vertices.count {
                    let grey = SIMD3<UInt8>(140, 140, 140)
                    mesh.colors = mesh.vertices.map { pending.colours?.colour(near: $0) ?? grey }
                }
                meshSaved = (try? MeshPLY.encode(mesh).write(to: Self.scansDirectory.appendingPathComponent(meshFile), options: .atomic)) != nil
            }
            DispatchQueue.main.async {
                self.isSavingScan = false
                if case .failure(let error) = result {
                    self.unsavedScan = pending
                    self.scanError = "Could not save the scan: \(error.localizedDescription). Free some storage and try again."
                    return
                }
                let taken = Set(self.scans.map(\.name))
                var n = self.scans.count + 1
                while taken.contains("Scan \(n)") { n += 1 }
                let record = ScanRecord(
                    id: pending.id, name: "Scan \(n)", createdAt: pending.started,
                    durationSeconds: pending.stopped.timeIntervalSince(pending.started), frameID: pending.frame,
                    pointCount: pending.cloud.count, plyFile: file, path: pending.path,
                    boundsMin: pending.bounds.min, boundsMax: pending.bounds.max,
                    worldMapFile: mapSaved ? mapFile : nil, meshFile: meshSaved ? meshFile : nil, alignments: nil)
                self.scans.append(record)
                if !self.scansSaved {
                    // The list could not be written, so the scan would vanish on relaunch.
                    self.scans.removeAll { $0.id == record.id }
                    try? FileManager.default.removeItem(at: url)
                    try? FileManager.default.removeItem(at: Self.scansDirectory.appendingPathComponent(mapFile))
                    try? FileManager.default.removeItem(at: Self.scansDirectory.appendingPathComponent(meshFile))
                    self.unsavedScan = pending
                    self.scanError = "Could not save the scan list. Free some storage and try again."
                }
            }
        }
    }

    func deleteScan(_ id: UUID) {
        guard let scan = scans.first(where: { $0.id == id }) else { return }
        scans.removeAll { $0.id == id }
        if scansSaved {
            try? FileManager.default.removeItem(at: scan.plyURL)
            if let map = scan.worldMapURL { try? FileManager.default.removeItem(at: map) }
            if let mesh = scan.meshURL { try? FileManager.default.removeItem(at: mesh) }
        } else {
            // Keep the file so the list on disk still points at something.
            scans.append(scan)
            scans.sort { $0.createdAt < $1.createdAt }
            scanError = "Could not update the scan list, so the scan was kept."
        }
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
    var areasSaved = true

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

    /// Whether the last write of scans.json worked.
    private var scansSaved = true

    private func saveScans() {
        do {
            let data = try JSONEncoder().encode(scans)
            try data.write(to: scansURL, options: .atomic)
            scansSaved = true
        } catch {
            scansSaved = false
            print("Site Tape: could not save the scan list: \(error)")
        }
    }

    private func loadScans() {
        guard let data = try? Data(contentsOf: scansURL),
              let saved = try? JSONDecoder().decode([ScanRecord].self, from: data) else { return }
        scans = saved
    }

    private func loadAreas() {
        guard let data = try? Data(contentsOf: areasURL),
              let saved = try? JSONDecoder().decode([MeasuredArea].self, from: data) else { return }
        areas = saved
    }
}
