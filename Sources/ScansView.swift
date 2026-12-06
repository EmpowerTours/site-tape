import SceneKit
import SwiftUI
import UIKit
import simd

/// Saved scans, newest first.
struct ScansView: View {
    @ObservedObject var store: SurveyStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: ScanRecord?
    @State private var listError: String?

    var body: some View {
        NavigationStack {
            List {
                if store.scans.isEmpty {
                    Text("No scans yet. Switch to Scan, tap Start and walk slowly.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.scans.reversed()) { scan in
                    NavigationLink {
                        ScanDetailView(store: store, scan: scan) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(scan.name).font(.headline)
                            Text(scan.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(scanSummary(scan))
                                .font(.caption).foregroundStyle(.secondary)
                            if scan.worldMapFile == nil {
                                Text("No site map was saved, so this site can't be continued.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { pendingDelete = scan }
                    }
                    .swipeActions(edge: .leading) {
                        if scan.worldMapFile != nil {
                            Button("Continue site") {
                                if let problem = store.continueSite(scan) { listError = problem } else { dismiss() }
                            }
                            .tint(.teal)
                        }
                    }
                }
            }
            .navigationTitle("Scans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert("Can't continue", isPresented: Binding(get: { listError != nil }, set: { if !$0 { listError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(listError ?? "") }
            .confirmationDialog(
                "Delete \(pendingDelete?.name ?? "this scan")?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let id = pendingDelete?.id { store.deleteScan(id) }
                    pendingDelete = nil
                }
            }
        }
    }
}

func scanSummary(_ s: ScanRecord) -> String {
    let size = s.boundsMax - s.boundsMin
    return "\(s.pointCount.formatted()) points · \(String(format: "%.0f × %.0f m", size.x, size.z)) · height range \(String(format: "%.1f", size.y)) m · \(clock(s.durationSeconds))"
}

enum MapTab: String, CaseIterable, Identifiable {
    case threeD = "3D", photo = "Photo", slope = "Slope", contours = "Contours"
    var id: String { rawValue }
}

enum Solid: String, CaseIterable, Identifiable {
    case points = "Points", surface = "Surface", mesh = "LiDAR mesh"
    var id: String { rawValue }
}

enum MapTool: String, CaseIterable, Identifiable {
    case look = "Look", measure = "Measure", height = "Height", place = "Place", edit = "Edit"
    var id: String { rawValue }
}

struct ScanDetailView: View {
    @ObservedObject var store: SurveyStore
    let scan: ScanRecord
    /// Closes the whole Scans sheet (used by Continue this site).
    var closeAll: () -> Void = {}

    @State private var tab: MapTab = .photo
    @State private var tool: MapTool = .look
    @State private var cloud: PointCloud?
    @State private var maps: ScanMaps?
    @State private var loadError: String?
    @State private var mapError: String?
    @State private var hint: String?
    @State private var measure: [SIMD3<Float>] = []
    @State private var heightPoints: [SIMD3<Float>] = []
    @State private var placeAreaID: UUID?
    @State private var placeTaps: [SIMD3<Float>] = []
    @State private var placeScope: PadAlignment.Scope = .all
    @State private var solid: Solid = .surface
    @State private var liveMesh: ColouredMesh?
    @State private var editAreaID: UUID?
    @State private var editCorner: Int?
    @State private var editUndo: [(id: UUID, corners: [SIMD3<Float>])] = []
    @State private var shareItems: [URL] = []
    @State private var showShare = false
    @State private var exportError: String?
    @State private var saveError: String?

    /// The live record, so new placements show at once.
    private var record: ScanRecord { store.scans.first { $0.id == scan.id } ?? scan }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(MapTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.top, 8)

            if tab != .threeD {
                Picker("Tool", selection: $tool) {
                    ForEach(MapTool.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.vertical, 6)
            }

            mapArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            ScrollView {
                panel
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .frame(maxHeight: 240)
        }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Export files", systemImage: "square.and.arrow.up") { export() }
                    .disabled(cloud == nil || (maps == nil && mapError == nil))
                if record.worldMapFile != nil {
                    Button("Continue this site", systemImage: "location.viewfinder") {
                        if let problem = store.continueSite(record) { saveError = problem } else { closeAll() }
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .onChange(of: tool) { _, _ in hint = nil }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareItems) }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportError ?? "") }
        .alert("Could not save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(saveError ?? "") }
        .task { await load() }
    }

    // MARK: map

    @ViewBuilder private var mapArea: some View {
        ZStack {
            Color.black
            if let loadError {
                Text(loadError).foregroundStyle(.white).padding()
            } else if tab == .threeD, let cloud {
                VStack(spacing: 0) {
                    Picker("Show", selection: $solid) {
                        ForEach(Solid.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(8)
                    switch solid {
                    case .points:
                        PointCloudSceneView(cloud: cloud, path: scan.path)
                    case .surface:
                        if let surface = maps?.surface {
                            MeshSceneView(mesh: surface, path: scan.path).id("surface")
                        } else if maps == nil && mapError == nil {
                            ProgressView("Building the surface…").tint(.white).foregroundStyle(.white).frame(maxHeight: .infinity)
                        } else {
                            Text("Could not build a surface for this scan.").foregroundStyle(.white).frame(maxHeight: .infinity)
                        }
                    case .mesh:
                        if let liveMesh {
                            MeshSceneView(mesh: liveMesh, path: scan.path).id("mesh")
                        } else {
                            Text(record.meshFile == nil
                                 ? "This scan was made before the app saved the LiDAR mesh. New scans have it. Use Surface for this one."
                                 : "Loading the mesh…")
                                .foregroundStyle(.white).multilineTextAlignment(.center).padding()
                                .frame(maxHeight: .infinity)
                        }
                    }
                }
            } else if let mapError {
                Text(mapError).foregroundStyle(.white).padding()
            } else if let maps {
                let o = overlay(maps.frame)
                MapView(image: image(maps), unit: maps.frame.unit, shapes: o.shapes, labels: o.labels) { p in
                    tapped(p, maps)
                }
            } else {
                ProgressView(cloud == nil ? "Loading \(scan.pointCount.formatted()) points…" : "Drawing the maps…")
                    .tint(.white).foregroundStyle(.white)
            }
        }
    }

    private func image(_ m: ScanMaps) -> UIImage {
        switch tab {
        case .slope: return m.slope
        case .contours: return m.contours
        default: return m.photo
        }
    }

    /// Pads from another session that the user picked to place.
    private var placeArea: MeasuredArea? { store.areas.first { $0.id == placeAreaID } }

    private var placeFit: (alignment: PadAlignment, rms: Float)? {
        guard let area = placeArea, placeTaps.count >= 2,
              let fit = PadAlignment.fit(old: Array(area.corners.prefix(placeTaps.count)), new: placeTaps, group: area.frameID)
        else { return nil }
        return (fit.alignment.scoped(placeScope, anchor: area.id, date: area.createdAt), fit.rms)
    }

    private var placePreview: PadAlignment? { placeFit?.alignment }

    private func overlay(_ f: MapFrame) -> (shapes: [MapShape], labels: [MapLabel]) {
        var shapes: [MapShape] = []
        var labels: [MapLabel] = []
        if scan.path.count > 1 {
            shapes.append(MapShape(points: scan.path.map { f.pixel($0) }, colour: UIColor.systemYellow.withAlphaComponent(0.6),
                                   width: 1.2, dashed: true))
        }
        for area in store.areasOnScan(record) where area.corners.count >= 3 {
            shapes.append(MapShape(points: area.corners.map { f.pixel($0) }, closed: true, colour: .systemYellow, width: 2))
            labels.append(MapLabel(text: "\(area.name) \(String(format: "%.2f", area.squareMetres)) m²",
                                   at: f.pixel(centroid(area.corners))))
        }
        if let preview = placePreview {
            for area in store.areas where area.frameID == placeArea?.frameID && area.corners.count >= 3
                && preview.covers(id: area.id, createdAt: area.createdAt) {
                let moved = area.corners.map(preview.apply)
                shapes.append(MapShape(points: moved.map { f.pixel($0) }, closed: true, colour: .systemOrange, width: 2, dashed: true))
            }
        }
        if !placeTaps.isEmpty {
            shapes.append(MapShape(points: placeTaps.map { f.pixel($0) }, colour: .systemOrange, width: 2, dots: true))
            for (i, p) in placeTaps.enumerated() {
                labels.append(MapLabel(text: "\(i + 1)", at: f.pixel(p) + CGPoint(x: 0, y: -10 * f.unit), colour: .systemOrange))
            }
        }
        if !measure.isEmpty {
            shapes.append(MapShape(points: measure.map { f.pixel($0) }, closed: measure.count >= 3, colour: .cyan, width: 2.5,
                                   fill: measure.count >= 3 ? UIColor.cyan.withAlphaComponent(0.2) : nil, dots: true))
            if measure.count >= 3 {
                labels.append(MapLabel(text: String(format: "%.2f m²", surfaceArea(measure)),
                                       at: f.pixel(centroid(measure)), colour: .cyan, size: 11))
            }
        }
        if tool == .edit, let area = store.areasOnScan(record).first(where: { $0.id == editAreaID }) {
            shapes.append(MapShape(points: area.corners.map { f.pixel($0) }, closed: true, colour: .cyan, width: 2.5,
                                   fill: UIColor.cyan.withAlphaComponent(0.15), dots: true))
            if let i = editCorner, i < area.corners.count {
                shapes.append(MapShape(points: [f.pixel(area.corners[i])], colour: .systemOrange, width: 2, dots: true))
                labels.append(MapLabel(text: "move", at: f.pixel(area.corners[i]) + CGPoint(x: 0, y: -10 * f.unit), colour: .systemOrange))
            }
        }
        if !heightPoints.isEmpty {
            shapes.append(MapShape(points: heightPoints.map { f.pixel($0) }, colour: .white, width: 2, dashed: true, dots: true))
            for (i, p) in heightPoints.enumerated() {
                labels.append(MapLabel(text: i == 0 ? "A" : "B", at: f.pixel(p) + CGPoint(x: 0, y: -10 * f.unit)))
            }
        }
        return (shapes, labels)
    }

    private func tapped(_ p: CGPoint, _ m: ScanMaps) {
        let w = m.frame.world(p)
        guard let y = m.grid.height(x: w.x, z: w.y) else {
            hint = "Nothing was scanned there."
            return
        }
        let point = SIMD3<Float>(w.x, y, w.y)
        switch tool {
        case .look:
            let slope = m.grid.slope(x: w.x, z: w.y).map { "\(Int($0.rounded()))%" } ?? "unknown"
            hint = String(format: "This spot: +%.2f m above the lowest scanned ground, slope ", y - m.lowest) + slope + "."
        case .measure:
            if let last = measure.last, simd_distance(last, point) < 0.05 { return }
            measure.append(point)
        case .height:
            if heightPoints.count == 2 { heightPoints = [] }
            heightPoints.append(point)
        case .place:
            guard placeArea != nil else {
                hint = "First choose which pad you will tap."
                return
            }
            guard let area = placeArea, placeTaps.count < area.corners.count else {
                hint = "All corners are tapped. Keep it, or Redo."
                return
            }
            placeTaps.append(point)
        case .edit:
            editTap(point)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Edit tool: the first tap picks an area; then a tap near a corner picks
    /// that corner and the next tap moves it there; any other tap adds a point
    /// at that spot, in the side nearest to it.
    private func editTap(_ point: SIMD3<Float>) {
        let p = SIMD2<Float>(point.x, point.z)
        let shown = store.areasOnScan(record)
        guard let area = shown.first(where: { $0.id == editAreaID }) else {
            let hit = shown.first { outlineContains($0.corners, p) }
                ?? shown.compactMap { a in nearestSide(a.corners, to: p).map { (a, $0.distance) } }
                    .filter { $0.1 < 1 }.min { $0.1 < $1.1 }?.0
            if let hit {
                editAreaID = hit.id
                editCorner = nil
                hint = "Editing \(hit.name). Tap where the real edge is to add a point there."
            } else {
                hint = "Tap inside a saved area to edit it."
            }
            return
        }
        var corners = area.corners
        if let i = editCorner, i < corners.count {
            corners[i] = point
            editCorner = nil
        } else if let c = nearestCorner(corners, to: p), c.distance < 0.35 {
            editCorner = c.index
            hint = "Now tap where that corner should be."
            return
        } else if let side = nearestSide(corners, to: p) {
            corners.insert(point, at: side.index + 1)
        }
        commitEdit(area.id, scanCorners: corners)
    }

    /// Saves edited corners, turning them back into the area's own session
    /// first if it was placed on this scan from another one.
    private func commitEdit(_ id: UUID, scanCorners: [SIMD3<Float>]) {
        guard let stored = store.areas.first(where: { $0.id == id }) else { return }
        var own = scanCorners
        if stored.frameID != record.frameID {
            guard let placement = SurveyStore.placement(for: stored, in: record.alignments ?? []) else { return }
            own = scanCorners.map(placement.unapply)
        }
        let before = stored.corners
        if store.updateArea(id, corners: own) {
            editUndo.append((id, before))
            hint = String(format: "%@ is now %.2f m² (%d points).", stored.name, surfaceArea(own), own.count)
        } else {
            saveError = "The change could not be saved. Free some storage and try again."
        }
    }

    // MARK: panel under the map

    @ViewBuilder private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tab == .threeD {
                Text("Drag to turn, pinch to zoom, two fingers to move. The yellow line is your walk.").font(.footnote)
                Text(solid == .surface ? "Surface: solid ground rebuilt from the points, seen from above, so the undersides of rocks and trees are not shown."
                     : solid == .mesh ? "LiDAR mesh: the solid model the phone built while you scanned."
                     : "Points: every point the scan kept.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                switch tool {
                case .look: lookPanel
                case .measure: measurePanel
                case .height: heightPanel
                case .place: placePanel
                case .edit: editPanel
                }
            }
            if let hint {
                Text(hint).font(.footnote.weight(.semibold))
            }
            Text(scanSummary(scan)).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var lookPanel: some View {
        switch tab {
        case .slope:
            ForEach(slopeBands.indices, id: \.self) { i in
                let c = slopeBands[i].colour
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255))
                        .frame(width: 22, height: 14)
                    Text(slopeBands[i].label).font(.footnote)
                }
            }
        case .contours:
            if let maps {
                Text(String(format: "A line every %g m, labelled every %g m. Heights are from the lowest scanned ground.",
                            maps.contourStep, maps.contourStep * 4))
                    .font(.footnote)
            }
        default:
            Text("Tap anywhere to read its height and slope. Pinch to zoom.").font(.footnote)
        }
        Text("Grass is scanned at its top, so overgrown ground reads a little high.")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var measurePanel: some View {
        if measure.count >= 3 {
            Text(String(format: "%.2f m²", surfaceArea(measure)))
                .font(.title2.weight(.bold)).monospacedDigit()
            Text("\(measure.count) corners · \(String(format: "%.2f", perimeter(measure))) m around · flat map \(String(format: "%.2f", flatArea(measure))) m²")
                .font(.footnote).foregroundStyle(.secondary)
            if outlineCrossesItself(measure) {
                Text("Lines cross. Undo and tap the corners in order around the edge.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.red)
            } else if slopeChangesInside(measure) {
                Text("The slope changes inside this outline, so it reads low. Measure each stretch as its own area.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
            }
        } else {
            Text("Tap the corners of the area in order around its edge. Zoom in for exact corners.").font(.footnote)
        }
        HStack {
            Button("Undo") { _ = measure.popLast() }.disabled(measure.isEmpty)
            Button("Clear") { measure = [] }.disabled(measure.isEmpty)
            Spacer()
            Button("Save area") {
                if let area = store.addArea(corners: measure, frameID: record.frameID) {
                    hint = "Saved as \(area.name). It is in the Areas list with your other pads."
                    measure = []
                } else {
                    saveError = "The area could not be saved. Free some storage and try again."
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(measure.count < 3 || outlineCrossesItself(measure))
        }
    }

    @ViewBuilder private var heightPanel: some View {
        if heightPoints.count == 2, let maps {
            let a = heightPoints[0], b = heightPoints[1]
            let rise = b.y - a.y
            let run = horizontalDistance(a, b)
            Text(String(format: "B is %.2f m %@ A", abs(rise), rise >= 0 ? "higher than" : "lower than"))
                .font(.title3.weight(.bold)).monospacedDigit()
            Text(String(format: "%.2f m apart across · slope %.0f%% (%.1f°)", run, run > 0 ? abs(rise) / run * 100 : 0,
                        atan2(abs(rise), max(run, 0.0001)) * 180 / .pi))
                .font(.footnote).foregroundStyle(.secondary)
            ProfileChart(samples: maps.grid.profile(from: SIMD2(a.x, a.z), to: SIMD2(b.x, b.z)))
                .frame(height: 120)
        } else {
            Text("Tap two spots, A then B, to get the height difference and the ground's profile between them.")
                .font(.footnote)
        }
        Button("Clear") { heightPoints = [] }.disabled(heightPoints.isEmpty)
    }

    @ViewBuilder private var editPanel: some View {
        if let area = store.areasOnScan(record).first(where: { $0.id == editAreaID }) {
            Text("\(area.name): \(String(format: "%.2f", area.squareMetres)) m² · \(area.corners.count) points")
                .font(.title3.weight(.bold)).monospacedDigit()
            Text("Tap where the real edge is to add a point there; zoom in on curves. Tap a corner, then tap its right spot, to move it.")
                .font(.footnote)
            if outlineCrossesItself(area.corners) {
                Text("The outline now crosses itself. Undo the last change.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.red)
            }
            HStack {
                Button("Undo") {
                    if let last = editUndo.popLast(), !store.updateArea(last.id, corners: last.corners) {
                        saveError = "The undo could not be saved. Free some storage and try again."
                    }
                }
                .disabled(editUndo.isEmpty)
                Spacer()
                Button("Done") {
                    editAreaID = nil
                    editCorner = nil
                    editUndo = []
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            Text("Tap a saved area on the picture to edit its outline: add points along a curve or move a corner.")
                .font(.footnote)
            if store.areasOnScan(record).isEmpty {
                Text("No areas are on this scan yet. Measure one, or place your older pads first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Pads from sessions other than this scan's.
    private var otherPads: [MeasuredArea] {
        store.areas.filter { $0.frameID != record.frameID && $0.corners.count >= 3 }
    }

    @ViewBuilder private var placePanel: some View {
        if otherPads.isEmpty {
            Text("Every saved pad is already in this scan's coordinates.").font(.footnote)
        } else {
            Menu {
                ForEach(otherPads) { area in
                    Button("\(area.name) · \(String(format: "%.2f", area.squareMetres)) m²") {
                        placeAreaID = area.id
                        placeTaps = []
                        hint = nil
                    }
                }
            } label: {
                Label(placeArea.map { "Pad: \($0.name)" } ?? "Choose a pad you can see on the scan",
                      systemImage: "square.dashed")
            }
            if let area = placeArea {
                HStack(alignment: .top, spacing: 12) {
                    PadDiagram(corners: area.corners).frame(width: 110, height: 110)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tap its corners on the picture in order, 1 to \(area.corners.count). Zoom in first. All \(area.corners.count) gives the best fit; 2 is the minimum.")
                            .font(.footnote)
                        Text("Tapped \(placeTaps.count) of \(area.corners.count).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("Moves", selection: $placeScope) {
                    ForEach(PadAlignment.Scope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(placeScope == .all ? "Moves every older pad with this one. Fine for pads close together."
                     : placeScope == .fromHere ? "Moves this pad and every pad measured after it. Use it where a long walk between pads let the phone drift, like before Area 8."
                     : "Moves only this pad.")
                    .font(.caption).foregroundStyle(.secondary)
                if placeTaps.count >= 2 && placeFit == nil {
                    Text("Those taps are on the same spot. Tap the corners in order.")
                        .font(.footnote).foregroundStyle(.red)
                    Button("Redo") { placeTaps = [] }
                }
                if let fit = placeFit, let preview = placePreview {
                    Text(String(format: "Corners land on average %.2f m from your taps.", fit.rms))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(fit.rms > 0.4 ? .red : .primary)
                    if fit.rms > 0.4 {
                        Text("That is far off. Check the corners were tapped in order, or pick a pad whose corners are easy to see.")
                            .font(.footnote).foregroundStyle(.red)
                    } else if placeTaps.count == 2 {
                        Text("Two corners only check one side. Tap the others for a steadier fit.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Redo") { placeTaps = [] }
                        Spacer()
                        Button("Keep") {
                            if store.setAlignment(preview, group: area.frameID, on: record.id) {
                                hint = "Placed. The pads now show on this scan in yellow."
                                placeTaps = []
                                placeAreaID = nil
                                placeScope = .all
                            } else {
                                saveError = "The placement could not be saved. Free some storage and tap Keep again."
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            if let groups = record.alignments, !groups.isEmpty {
                Button("Remove placed pads", role: .destructive) {
                    for g in groups where !store.setAlignment(nil, group: g.group, on: record.id) {
                        saveError = "The change could not be saved. Free some storage and try again."
                    }
                }
                .font(.footnote)
            }
        }
    }

    // MARK: loading and export

    private func load() async {
        guard cloud == nil else { return }
        let url = scan.plyURL
        do {
            let loaded = try await Task.detached(priority: .userInitiated) { try PLY.read(url) }.value
            cloud = loaded
            if let meshURL = record.meshURL {
                liveMesh = try? await Task.detached(priority: .userInitiated) { try MeshPLY.decode(Data(contentsOf: meshURL)) }.value
            }
            let made = await Task.detached(priority: .userInitiated) { ScanMaps.make(loaded) }.value
            if let made {
                maps = made
            } else {
                mapError = "Could not draw the maps for this scan. The 3D view and the point file still work."
            }
        } catch {
            loadError = "Could not open this scan: \(error.localizedDescription)"
        }
    }

    private struct ExportArea: Encodable {
        let name: String
        let squareMetres: Float
        let corners: [SIMD3<Float>]
    }

    private struct ExportSummary: Encodable {
        let app = "Site Tape"
        let scan: String
        let createdAt: Date
        let durationSeconds: Double
        let pointCount: Int
        let units = "metres"
        let axes = "ARKit world frame: x right, y up (gravity), z toward where the phone first pointed from"
        let boundsMin: SIMD3<Float>
        let boundsMax: SIMD3<Float>
        let lowestGround: Float?
        let contourStep: Float?
        let walkPath: [SIMD3<Float>]
        let areas: [ExportArea]
        let pointsFile: String
    }

    private func export() {
        do {
            let dir = FileManager.default.temporaryDirectory
            let stem = "site-tape-" + scan.name.replacingOccurrences(of: " ", with: "-").lowercased()
            var items: [URL] = []

            let ply = dir.appendingPathComponent("\(stem).ply")
            try? FileManager.default.removeItem(at: ply)
            try FileManager.default.copyItem(at: scan.plyURL, to: ply)
            items.append(ply)
            if let meshURL = record.meshURL {
                let out = dir.appendingPathComponent("\(stem)-lidar-mesh.ply")
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.copyItem(at: meshURL, to: out)
                items.append(out)
            }
            if let surface = maps?.surface {
                let out = dir.appendingPathComponent("\(stem)-surface.ply")
                try MeshPLY.encode(surface).write(to: out, options: .atomic)
                items.append(out)
            }

            let areas = store.areasOnScan(record)
            if let maps {
            // Pads and the walk drawn on each picture; tool drafts left off.
            let f = maps.frame
            var shapes: [MapShape] = []
            var labels: [MapLabel] = []
            if scan.path.count > 1 {
                shapes.append(MapShape(points: scan.path.map { f.pixel($0) }, colour: UIColor.systemYellow.withAlphaComponent(0.6),
                                       width: 1.2, dashed: true))
            }
            for area in areas where area.corners.count >= 3 {
                shapes.append(MapShape(points: area.corners.map { f.pixel($0) }, closed: true, width: 2))
                labels.append(MapLabel(text: "\(area.name) \(String(format: "%.2f", area.squareMetres)) m²",
                                       at: f.pixel(centroid(area.corners))))
            }
            labels.append(MapLabel(text: "\(scan.name) · \(scan.createdAt.formatted(date: .abbreviated, time: .shortened))",
                                   at: CGPoint(x: CGFloat(f.width) / 2, y: 14 * f.unit), size: 10))
            for (name, image) in [("photo", maps.photo), ("slope", maps.slope), ("contours", maps.contours)] {
                guard let png = bake(image, shapes: shapes, labels: labels, unit: f.unit).pngData() else { continue }
                let url = dir.appendingPathComponent("\(stem)-\(name).png")
                try png.write(to: url, options: .atomic)
                items.append(url)
            }
            }

            let summary = ExportSummary(
                scan: scan.name, createdAt: scan.createdAt, durationSeconds: scan.durationSeconds,
                pointCount: scan.pointCount, boundsMin: scan.boundsMin, boundsMax: scan.boundsMax,
                lowestGround: maps?.lowest, contourStep: maps?.contourStep, walkPath: scan.path,
                areas: areas.map { ExportArea(name: $0.name, squareMetres: $0.squareMetres, corners: $0.corners) },
                pointsFile: ply.lastPathComponent)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let json = dir.appendingPathComponent("\(stem).json")
            try encoder.encode(summary).write(to: json, options: .atomic)
            items.append(json)

            shareItems = items
            showShare = true
        } catch {
            exportError = error.localizedDescription
        }
    }
}

func centroid(_ pts: [SIMD3<Float>]) -> SIMD3<Float> {
    pts.reduce(SIMD3<Float>(repeating: 0), +) / Float(max(pts.count, 1))
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
}

/// Height along a line, drawn at true scale when it fits, otherwise stretched
/// up (the label says by how much).
struct ProfileChart: View {
    let samples: [(distance: Float, height: Float?)]

    var body: some View {
        let known = samples.compactMap { s in s.height.map { (s.distance, $0) } }
        let lo = known.map { $0.1 }.min() ?? 0, hi = known.map { $0.1 }.max() ?? 1
        // Unscanned stretches split the line instead of being bridged.
        let runs: [[(Float, Float)]] = samples.reduce(into: [[]]) { acc, s in
            if let h = s.height { acc[acc.count - 1].append((s.distance, h)) } else if !acc[acc.count - 1].isEmpty { acc.append([]) }
        }.filter { $0.count > 1 }
        let run = samples.last?.distance ?? 1
        VStack(alignment: .leading, spacing: 2) {
            Canvas { ctx, size in
                guard known.count > 1, run > 0 else { return }
                let rise = max(hi - lo, 0.01)
                let sx = Double(size.width) / Double(run)
                let sy = min(Double(size.height - 4) / Double(rise), sx * 10)
                func pt(_ d: Float, _ h: Float) -> CGPoint {
                    CGPoint(x: Double(d) * sx, y: Double(size.height) - 2 - Double(h - lo) * sy)
                }
                for run in runs {
                    var ground = Path()
                    ground.move(to: CGPoint(x: Double(run[0].0) * sx, y: Double(size.height)))
                    for (d, h) in run { ground.addLine(to: pt(d, h)) }
                    ground.addLine(to: CGPoint(x: Double(run[run.count - 1].0) * sx, y: Double(size.height)))
                    ground.closeSubpath()
                    ctx.fill(ground, with: .color(.brown.opacity(0.5)))
                    var top = Path()
                    top.move(to: pt(run[0].0, run[0].1))
                    for (d, h) in run.dropFirst() { top.addLine(to: pt(d, h)) }
                    ctx.stroke(top, with: .color(.yellow), lineWidth: 2)
                }
            }
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
            Text(String(format: "Profile A to B: %.1f m across, %.2f m from lowest to highest point", run, hi - lo)
                 + (runs.count > 1 || known.count < samples.count ? ". Gaps are ground that wasn't scanned." : ""))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// A pad's outline with its corners numbered, so you know which to tap.
struct PadDiagram: View {
    let corners: [SIMD3<Float>]

    var body: some View {
        Canvas { ctx, size in
            guard corners.count >= 3 else { return }
            let xs = corners.map(\.x), zs = corners.map(\.z)
            let minX = xs.min()!, maxX = xs.max()!, minZ = zs.min()!, maxZ = zs.max()!
            let span = Double(max(maxX - minX, maxZ - minZ, 0.1))
            let s = (Double(min(size.width, size.height)) - 28) / span
            let ox = (Double(size.width) - Double(maxX - minX) * s) / 2
            let oz = (Double(size.height) - Double(maxZ - minZ) * s) / 2
            func pt(_ c: SIMD3<Float>) -> CGPoint {
                CGPoint(x: ox + Double(c.x - minX) * s, y: oz + Double(c.z - minZ) * s)
            }
            var outline = Path()
            outline.move(to: pt(corners[0]))
            for c in corners.dropFirst() { outline.addLine(to: pt(c)) }
            outline.closeSubpath()
            ctx.fill(outline, with: .color(.gray.opacity(0.3)))
            ctx.stroke(outline, with: .color(.gray), lineWidth: 1.5)
            var side = Path()
            side.move(to: pt(corners[0]))
            side.addLine(to: pt(corners[1]))
            ctx.stroke(side, with: .color(.orange), lineWidth: 3)
            let mid = corners.reduce(SIMD3<Float>(repeating: 0), +) / Float(corners.count)
            let m = pt(mid)
            for (i, c) in corners.enumerated() {
                let p = pt(c)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(i < 2 ? .orange : .gray))
                // Number just outside the corner, away from the middle.
                let dx = p.x - m.x, dy = p.y - m.y, len = max((dx * dx + dy * dy).squareRoot(), 1)
                ctx.draw(Text("\(i + 1)").font(.caption.bold()), at: CGPoint(x: p.x + dx / len * 11, y: p.y + dy / len * 11))
            }
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A solid coloured mesh in SceneKit, lit from above so slopes and edges read.
struct MeshSceneView: UIViewRepresentable {
    let mesh: ColouredMesh
    let path: [SIMD3<Float>]

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.scene = Self.makeScene(mesh: mesh, path: path, view: view)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}

    static func makeScene(mesh: ColouredMesh, path: [SIMD3<Float>], view: SCNView) -> SCNScene {
        let scene = SCNScene()
        guard var lo = mesh.vertices.first, mesh.indices.count >= 3 else { return scene }
        var hi = lo
        for v in mesh.vertices {
            lo = simd_min(lo, v)
            hi = simd_max(hi, v)
        }
        let centre = (lo + hi) / 2
        let root = SCNNode()
        root.simdPosition = -centre
        scene.rootNode.addChildNode(root)

        // Smooth normals: each corner averages the faces around it.
        var normals = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 0), count: mesh.vertices.count)
        var t = 0
        while t + 2 < mesh.indices.count {
            let a = Int(mesh.indices[t]), b = Int(mesh.indices[t + 1]), c = Int(mesh.indices[t + 2])
            if a < normals.count, b < normals.count, c < normals.count {
                let n = simd_cross(mesh.vertices[b] - mesh.vertices[a], mesh.vertices[c] - mesh.vertices[a])
                normals[a] += n; normals[b] += n; normals[c] += n
            }
            t += 3
        }
        let vertexSource = SCNGeometrySource(vertices: mesh.vertices.map { SCNVector3($0.x, $0.y, $0.z) })
        let normalSource = SCNGeometrySource(normals: normals.map { n in
            let l = simd_length(n)
            let u = l > 0 ? n / l : SIMD3<Float>(0, 1, 0)
            return SCNVector3(u.x, u.y, u.z)
        })
        var colours: [Float] = []
        colours.reserveCapacity(mesh.vertices.count * 3)
        for i in 0..<mesh.vertices.count {
            let c = i < mesh.colors.count ? mesh.colors[i] : SIMD3<UInt8>(140, 140, 140)
            colours.append(Float(c.x) / 255); colours.append(Float(c.y) / 255); colours.append(Float(c.z) / 255)
        }
        let colourSource = SCNGeometrySource(
            data: colours.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .color, vectorCount: mesh.vertices.count, usesFloatComponents: true,
            componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<Float>.size * 3)
        let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [vertexSource, normalSource, colourSource], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = UIColor.white
        material.isDoubleSided = true
        geometry.materials = [material]
        root.addChildNode(SCNNode(geometry: geometry))

        if path.count > 1 {
            let pathVertices = path.map { SCNVector3($0.x, $0.y, $0.z) }
            var idx: [UInt32] = []
            for k in 0..<(path.count - 1) { idx.append(UInt32(k)); idx.append(UInt32(k + 1)) }
            let line = SCNGeometry(sources: [SCNGeometrySource(vertices: pathVertices)],
                                   elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
            let yellow = SCNMaterial()
            yellow.lightingModel = .constant
            yellow.diffuse.contents = UIColor.systemYellow
            line.materials = [yellow]
            root.addChildNode(SCNNode(geometry: line))
        }

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 800
        let sunNode = SCNNode()
        sunNode.light = sun
        sunNode.simdEulerAngles = SIMD3<Float>(-.pi / 3, .pi / 5, 0)
        scene.rootNode.addChildNode(sunNode)
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 450
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let size = hi - lo
        let extent = max(size.x, size.z, 4)
        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = Double(extent) * 20
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.simdPosition = SIMD3<Float>(0, extent * 0.6, extent * 0.8)
        scene.rootNode.addChildNode(cameraNode)
        cameraNode.simdLook(at: SIMD3<Float>(0, 0, 0))
        view.pointOfView = cameraNode
        return scene
    }
}

/// The point cloud in SceneKit with orbit, pan and zoom.
struct PointCloudSceneView: UIViewRepresentable {
    let cloud: PointCloud
    let path: [SIMD3<Float>]

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.allowsCameraControl = true
        view.scene = Self.makeScene(cloud: cloud, path: path, view: view)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}

    static func makeScene(cloud: PointCloud, path: [SIMD3<Float>], view: SCNView) -> SCNScene {
        let scene = SCNScene()
        guard let b = cloud.bounds else { return scene }
        let centre = (b.min + b.max) / 2
        let root = SCNNode()
        root.simdPosition = -centre
        scene.rootNode.addChildNode(root)

        // Keep the viewer smooth on very large scans.
        let step = max(1, cloud.count / 800_000)
        var vertices: [SCNVector3] = []
        var colors: [Float] = []
        vertices.reserveCapacity(cloud.count / step + 1)
        colors.reserveCapacity((cloud.count / step + 1) * 3)
        var i = 0
        while i < cloud.count {
            let p = cloud.positions[i], c = cloud.colors[i]
            vertices.append(SCNVector3(p.x, p.y, p.z))
            colors.append(Float(c.x) / 255)
            colors.append(Float(c.y) / 255)
            colors.append(Float(c.z) / 255)
            i += step
        }
        let n = vertices.count
        let vertexSource = SCNGeometrySource(vertices: vertices)
        let colorSource = SCNGeometrySource(
            data: colors.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .color, vectorCount: n, usesFloatComponents: true,
            componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<Float>.size * 3)
        let element = SCNGeometryElement(indices: (0..<UInt32(n)).map { $0 }, primitiveType: .point)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 4
        let geometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.white
        geometry.materials = [material]
        root.addChildNode(SCNNode(geometry: geometry))

        if path.count > 1 {
            let pathVertices = path.map { SCNVector3($0.x, $0.y, $0.z) }
            var idx: [UInt32] = []
            for k in 0..<(path.count - 1) { idx.append(UInt32(k)); idx.append(UInt32(k + 1)) }
            let line = SCNGeometry(sources: [SCNGeometrySource(vertices: pathVertices)],
                                   elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
            let yellow = SCNMaterial()
            yellow.lightingModel = .constant
            yellow.diffuse.contents = UIColor.systemYellow
            line.materials = [yellow]
            root.addChildNode(SCNNode(geometry: line))
        }

        let size = b.max - b.min
        let extent = max(size.x, size.z, 4)
        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = Double(extent) * 20
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.simdPosition = SIMD3<Float>(0, extent * 0.7, extent * 0.9)
        scene.rootNode.addChildNode(cameraNode)
        cameraNode.simdLook(at: SIMD3<Float>(0, 0, 0))
        view.pointOfView = cameraNode
        return scene
    }
}
