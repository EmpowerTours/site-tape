import SceneKit
import SwiftUI
import UIKit
import simd

/// Saved scans, newest first.
struct ScansView: View {
    @ObservedObject var store: SurveyStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: ScanRecord?

    var body: some View {
        NavigationStack {
            List {
                if store.scans.isEmpty {
                    Text("No scans yet. Switch to Scan, tap Start and walk slowly.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.scans.reversed()) { scan in
                    NavigationLink {
                        ScanDetailView(store: store, scan: scan)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(scan.name).font(.headline)
                            Text(scan.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(scanSummary(scan))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { pendingDelete = scan }
                    }
                }
            }
            .navigationTitle("Scans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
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

struct ScanDetailView: View {
    @ObservedObject var store: SurveyStore
    let scan: ScanRecord
    @State private var view = 0
    @State private var cloud: PointCloud?
    @State private var topImage: UIImage?
    @State private var loadError: String?
    @State private var shareItems: [URL] = []
    @State private var showShare = false
    @State private var exportError: String?

    /// Areas measured in the same AR session, so they line up with the scan.
    private var areas: [MeasuredArea] { store.areas.filter { $0.frameID == scan.frameID } }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $view) {
                Text("3D").tag(0)
                Text("Top").tag(1)
            }
            .pickerStyle(.segmented)
            .padding()

            ZStack {
                Color.black
                if let loadError {
                    Text(loadError).foregroundStyle(.white).padding()
                } else if let cloud {
                    if view == 0 {
                        PointCloudSceneView(cloud: cloud, path: scan.path)
                    } else if let topImage {
                        ZoomableImage(image: topImage)
                    } else {
                        ProgressView("Drawing the top view…").tint(.white).foregroundStyle(.white)
                    }
                } else {
                    ProgressView("Loading \(scan.pointCount.formatted()) points…").tint(.white).foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                Text(scanSummary(scan)).font(.footnote)
                Text(view == 0 ? "Drag to turn, pinch to zoom. The yellow line is your walk."
                               : areas.isEmpty ? "Pinch to zoom. Pads measured in the same session would be drawn here."
                                               : "Pinch to zoom. \(areas.count) pad(s) from this session are drawn in yellow.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { export() } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(cloud == nil || topImage == nil)
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareItems) }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportError ?? "") }
        .task { await load() }
    }

    private var caption: String {
        "\(scan.name) · \(scan.createdAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private func load() async {
        guard cloud == nil else { return }
        let url = scan.plyURL
        let areas = self.areas
        let path = scan.path
        let caption = self.caption
        do {
            let loaded = try await Task.detached(priority: .userInitiated) { try PLY.read(url) }.value
            cloud = loaded
            let image = await Task.detached(priority: .userInitiated) {
                TopDownImage.render(loaded, areas: areas, path: path, caption: caption)
            }.value
            if let image { topImage = image } else { loadError = "Could not draw the top view of this scan." }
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
        let walkPath: [SIMD3<Float>]
        let areas: [ExportArea]
        let pointsFile: String
    }

    private func export() {
        do {
            let dir = FileManager.default.temporaryDirectory
            let stem = scan.name.replacingOccurrences(of: " ", with: "-").lowercased()
            var items: [URL] = []

            let ply = dir.appendingPathComponent("site-tape-\(stem).ply")
            try? FileManager.default.removeItem(at: ply)
            try FileManager.default.copyItem(at: scan.plyURL, to: ply)
            items.append(ply)

            if let png = topImage?.pngData() {
                let url = dir.appendingPathComponent("site-tape-\(stem)-top.png")
                try png.write(to: url, options: .atomic)
                items.append(url)
            }

            let summary = ExportSummary(
                scan: scan.name, createdAt: scan.createdAt, durationSeconds: scan.durationSeconds,
                pointCount: scan.pointCount, boundsMin: scan.boundsMin, boundsMax: scan.boundsMax,
                walkPath: scan.path,
                areas: areas.map { ExportArea(name: $0.name, squareMetres: $0.squareMetres, corners: $0.corners) },
                pointsFile: ply.lastPathComponent)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let json = dir.appendingPathComponent("site-tape-\(stem).json")
            try encoder.encode(summary).write(to: json, options: .atomic)
            items.append(json)

            shareItems = items
            showShare = true
        } catch {
            exportError = error.localizedDescription
        }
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

/// Top-down picture with the walk, any same-session pads, a scale bar and a caption.
enum TopDownImage {
    static func render(_ cloud: PointCloud, areas: [MeasuredArea], path: [SIMD3<Float>], caption: String) -> UIImage? {
        guard let r = TopDownRaster.make(cloud) else { return nil }
        let bytes = r.pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let base = CGImage(width: r.width, height: r.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                 bytesPerRow: r.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: false,
                                 intent: .defaultIntent) else { return nil }
        let size = CGSize(width: r.width, height: r.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let u = CGFloat(max(r.width, r.height)) / 600

        func pt(_ p: SIMD3<Float>) -> CGPoint {
            CGPoint(x: CGFloat((p.x - r.originX) / r.metresPerPixel), y: CGFloat((p.z - r.originZ) / r.metresPerPixel))
        }
        func text(_ s: String, at p: CGPoint, size: CGFloat, color: UIColor = .white) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: color,
                .strokeColor: UIColor.black,
                .strokeWidth: -3,
            ]
            let str = NSAttributedString(string: s, attributes: attrs)
            let w = str.size()
            str.draw(at: CGPoint(x: p.x - w.width / 2, y: p.y - w.height / 2))
        }

        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            UIImage(cgImage: base).draw(in: CGRect(origin: .zero, size: size))

            if path.count > 1 {
                cg.setStrokeColor(UIColor.systemYellow.withAlphaComponent(0.7).cgColor)
                cg.setLineWidth(1.2 * u)
                cg.setLineDash(phase: 0, lengths: [5 * u, 4 * u])
                cg.addLines(between: path.map(pt))
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])
            }

            for area in areas where area.corners.count >= 3 {
                cg.setStrokeColor(UIColor.systemYellow.cgColor)
                cg.setLineWidth(2 * u)
                cg.addLines(between: area.corners.map(pt))
                cg.closePath()
                cg.strokePath()
                let c = area.corners.reduce(SIMD3<Float>(repeating: 0), +) / Float(area.corners.count)
                text("\(area.name) \(String(format: "%.2f", area.squareMetres)) m²", at: pt(c), size: 9 * u)
            }

            // Scale bar: a round length about a fifth of the picture's width.
            let target = Float(r.width) * r.metresPerPixel / 5
            let bar = [1, 2, 5, 10, 20, 50, 100].map(Float.init).last(where: { $0 <= target }) ?? 1
            let barPx = CGFloat(bar / r.metresPerPixel)
            let y0 = size.height - 14 * u
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 12 * u, y: y0, width: barPx, height: 2.5 * u))
            text("\(Int(bar)) m", at: CGPoint(x: 12 * u + barPx / 2, y: y0 - 8 * u), size: 9 * u)
            let label = NSAttributedString(string: caption, attributes: [
                .font: UIFont.systemFont(ofSize: 10 * u, weight: .semibold),
                .foregroundColor: UIColor.white,
                .strokeColor: UIColor.black,
                .strokeWidth: -3,
            ])
            label.draw(at: CGPoint(x: 12 * u, y: 10 * u))
        }
    }
}

/// An image you can pinch to zoom and drag around.
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .black
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 8
        scroll.delegate = context.coordinator
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        context.coordinator.imageView = imageView
        return scroll
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {}

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
}
