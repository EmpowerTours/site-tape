import ARKit
import Combine
import RealityKit
import SwiftUI
import UIKit

/// The camera view. Raycasts from the screen centre ~10 times a second and
/// keeps one marker entity per pin of the current AR session.
struct ARContainer: UIViewRepresentable {
    @ObservedObject var store: SurveyStore

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let coordinator = context.coordinator
        coordinator.arView = arView

        let config = Self.makeConfiguration()
        let store = store
        let lidar = config.sceneReconstruction == .mesh
        let depth = config.frameSemantics.contains(.sceneDepth)
        DispatchQueue.main.async {
            store.lidarActive = lidar
            store.depthAvailable = depth
        }
        store.session = arView.session
        store.restartSession = { [weak arView, weak coordinator] map in
            guard let arView else { return }
            let config = Self.makeConfiguration()
            config.initialWorldMap = map
            coordinator?.sawRelocalizing = false
            arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        }
        if config.sceneReconstruction == .mesh {
            // Lets us raycast straight against the LiDAR mesh when ARKit has no plane yet.
            arView.environment.sceneUnderstanding.options.insert(.collision)
        }
        arView.session.delegate = coordinator
        arView.session.run(config)

        let coaching = ARCoachingOverlayView()
        coaching.session = arView.session
        coaching.goal = .horizontalPlane
        coaching.activatesAutomatically = true
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coaching.frame = arView.bounds
        arView.addSubview(coaching)

        coordinator.updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak coordinator] _ in
            coordinator?.tick()
        }
        return arView
    }

    static func makeConfiguration() -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            // LiDAR depth per frame, for Scan mode.
            config.frameSemantics.insert(.sceneDepth)
        }
        return config
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        context.coordinator.syncMarkers(with: store.currentPins)
        // While scanning, show ARKit's live mesh so you can see what is captured.
        if store.isScanning {
            uiView.debugOptions.insert(.showSceneUnderstanding)
        } else {
            uiView.debugOptions.remove(.showSceneUnderstanding)
        }
        context.coordinator.syncArea(corners: store.mode == .area ? store.draftCorners : [],
                                     crosshair: store.mode == .area ? store.crosshair : nil)
    }

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        coordinator.updateSubscription?.cancel()
        _ = Torch.set(false)
        uiView.session.pause()
    }

    final class Coordinator: NSObject, ARSessionDelegate {
        let store: SurveyStore
        weak var arView: ARView?
        var updateSubscription: Cancellable?
        private var markers: [UUID: AnchorEntity] = [:]
        private var areaRoot: AnchorEntity?
        private var areaFixed: Entity?
        private var areaDrawn: [SIMD3<Float>] = []
        private var rubberBand: ModelEntity?
        private var lastRaycast: CFTimeInterval = 0
        private var lastDiag: CFTimeInterval = 0
        private var hits = 0, tries = 0
        private var tracking = "starting"
        private var lumens: CGFloat = -1
        private var frameCount = 0
        /// ARKit reported it was looking for a saved site since the last restart.
        var sawRelocalizing = false

        init(store: SurveyStore) { self.store = store }

        func tick() {
            let now = CACurrentMediaTime()
            guard now - lastRaycast > 0.1, let arView else { return }
            lastRaycast = now
            if let l = arView.session.currentFrame?.lightEstimate?.ambientIntensity {
                lumens = l
                store.updateLight(l)
            }
            let centre = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
            let point = groundPoint(arView, centre)
            tries += 1
            if let point {
                hits += 1
                store.crosshair = point
                store.traceTick()
            } else if store.crosshair != nil {
                store.crosshair = nil
            }
            if now - lastDiag > 0.5 {
                lastDiag = now
                let anchors = arView.session.currentFrame?.anchors ?? []
                let planes = anchors.filter { $0 is ARPlaneAnchor }.count
                let meshes = anchors.filter { $0 is ARMeshAnchor }.count
                let light = lumens < 0 ? "?" : String(Int(lumens))
                store.diagnostics = "track \(tracking) · light \(light) · planes \(planes) · mesh \(meshes) · hits \(hits)/\(tries)"
                hits = 0; tries = 0
            }
        }

        /// ARKit plane/depth raycast first, then the LiDAR mesh.
        private func groundPoint(_ arView: ARView, _ centre: CGPoint) -> SIMD3<Float>? {
            for target in [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane] {
                for alignment in [ARRaycastQuery.TargetAlignment.horizontal, .any] {
                    if let hit = arView.raycast(from: centre, allowing: target, alignment: alignment).first {
                        let t = hit.worldTransform.columns.3
                        return SIMD3<Float>(t.x, t.y, t.z)
                    }
                }
            }
            if let ray = arView.ray(through: centre),
               let hit = arView.scene.raycast(origin: ray.origin, direction: ray.direction, length: 30,
                                              query: .nearest, mask: .all, relativeTo: nil).first {
                return hit.position
            }
            return nil
        }

        func syncMarkers(with pins: [Pin]) {
            guard let arView else { return }
            let wanted = Set(pins.map(\.id))
            for (id, anchor) in markers where !wanted.contains(id) {
                arView.scene.removeAnchor(anchor)
                markers[id] = nil
            }
            for pin in pins where markers[pin.id] == nil {
                let anchor = AnchorEntity(world: pin.position)
                anchor.addChild(Self.makeMarker(name: pin.name))
                arView.scene.addAnchor(anchor)
                markers[pin.id] = anchor
            }
        }

        // MARK: area outline

        /// Draws the outline of the area being measured: a post at each corner,
        /// a yellow line along each side, a fainter line closing the shape, and
        /// a line from the last corner to the crosshair.
        func syncArea(corners: [SIMD3<Float>], crosshair: SIMD3<Float>?) {
            guard let arView else { return }
            if areaRoot == nil {
                if corners.isEmpty { return }
                let root = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
                let fixed = Entity()
                root.addChild(fixed)
                areaFixed = fixed
                let band = Self.makeLine(color: UIColor.white.withAlphaComponent(0.85))
                band.isEnabled = false
                root.addChild(band)
                arView.scene.addAnchor(root)
                areaRoot = root
                rubberBand = band
            }

            if corners != areaDrawn, let areaFixed {
                areaDrawn = corners
                for child in Array(areaFixed.children) { child.removeFromParent() }
                // A traced edge has hundreds of points; posts only for hand-placed ones.
                for c in corners where corners.count <= 40 {
                    let post = Self.makeCornerPost()
                    post.position = c
                    areaFixed.addChild(post)
                }
                if corners.count >= 2 {
                    for i in 0..<(corners.count - 1) {
                        let line = Self.makeLine(color: .systemYellow)
                        Self.stretch(line, from: corners[i], to: corners[i + 1])
                        areaFixed.addChild(line)
                    }
                }
                if corners.count >= 3 {
                    let closing = Self.makeLine(color: UIColor.systemYellow.withAlphaComponent(0.45))
                    Self.stretch(closing, from: corners[corners.count - 1], to: corners[0])
                    areaFixed.addChild(closing)
                }
            }

            if let band = rubberBand {
                if let last = corners.last, let crosshair, simd_distance(last, crosshair) > 0.02 {
                    Self.stretch(band, from: last, to: crosshair)
                    band.isEnabled = true
                } else {
                    band.isEnabled = false
                }
            }
        }

        /// A 1 m long strip lying along +z; `stretch` scales and turns it.
        static func makeLine(color: UIColor) -> ModelEntity {
            ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.03, 0.006, 1)),
                        materials: [UnlitMaterial(color: color)])
        }

        static func stretch(_ line: Entity, from a: SIMD3<Float>, to b: SIMD3<Float>) {
            let delta = b - a
            let length = simd_length(delta)
            guard length > 0.0001 else { return }
            let d = delta / length
            let yaw = atan2(d.x, d.z)
            let pitch = -asin(max(-1, min(1, d.y)))
            line.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
            line.scale = SIMD3<Float>(1, 1, length)
            // Lifted 2 cm so it does not flicker against the ground.
            line.position = (a + b) / 2 + SIMD3<Float>(0, 0.02, 0)
        }

        static func makeCornerPost() -> Entity {
            let yellow = UnlitMaterial(color: .systemYellow)
            let root = Entity()
            let pole = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, 0.3, 0.012)), materials: [yellow])
            pole.position.y = 0.15
            root.addChild(pole)
            let ball = ModelEntity(mesh: .generateSphere(radius: 0.035), materials: [yellow])
            ball.position.y = 0.3
            root.addChild(ball)
            return root
        }

        static func makeMarker(name: String) -> Entity {
            let orange = SimpleMaterial(color: .systemOrange, isMetallic: false)
            let root = Entity()

            let pole = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.015, 0.6, 0.015)), materials: [orange])
            pole.position.y = 0.3
            root.addChild(pole)

            let ball = ModelEntity(mesh: .generateSphere(radius: 0.05), materials: [orange])
            ball.position.y = 0.62
            root.addChild(ball)

            let textMesh = MeshResource.generateText(
                name,
                extrusionDepth: 0.004,
                font: .systemFont(ofSize: 0.12, weight: .semibold),
                containerFrame: .zero,
                alignment: .center,
                lineBreakMode: .byTruncatingTail
            )
            let text = ModelEntity(mesh: textMesh, materials: [SimpleMaterial(color: .white, isMetallic: false)])
            text.position = SIMD3<Float>(-textMesh.bounds.extents.x / 2, 0, 0)

            // Holder so the label turns to face the camera around its centre.
            let label = Entity()
            label.position.y = 0.72
            label.addChild(text)
            if #available(iOS 18.0, *) {
                label.components.set(BillboardComponent())
            }
            root.addChild(label)
            return root
        }

        // MARK: ARSessionDelegate (delivered on the main queue by default)

        func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
            if store.isRelocalizing {
                if case .limited(.relocalizing) = camera.trackingState { sawRelocalizing = true }
                if case .normal = camera.trackingState, sawRelocalizing {
                    sawRelocalizing = false
                    store.didRelocalize()
                }
            }
            switch camera.trackingState {
            case .normal: tracking = "ok"
            case .notAvailable: tracking = "none"
            case .limited(let r): tracking = "limited(\(r))"
            }
            switch camera.trackingState {
            case .normal:
                store.trackingMessage = nil
            case .notAvailable:
                store.trackingMessage = "Tracking not available"
            case .limited(let reason):
                switch reason {
                case .excessiveMotion: store.trackingMessage = "Slow down"
                case .insufficientFeatures:
                    store.trackingMessage = store.isDark || store.torchOn
                        ? "Too dark: light on, aim at the ground 1–3 m ahead"
                        : "Point at textured ground"
                case .initializing: store.trackingMessage = "Starting… move the phone slowly"
                case .relocalizing: store.trackingMessage = "Relocalizing…"
                @unknown default: store.trackingMessage = "Tracking limited"
                }
            }
        }

        func session(_ session: ARSession, didUpdate frame: ARFrame) {
            guard store.isScanning else { return }
            frameCount += 1
            // Every third frame (about 20 a second) is plenty and keeps the phone cool.
            guard frameCount % 3 == 0, case .normal = frame.camera.trackingState else { return }
            store.ingest(frame)
        }

        func sessionWasInterrupted(_ session: ARSession) {
            if store.isScanning {
                // Positions after an interruption no longer line up; keep what we have.
                store.stopScan()
                store.trackingMessage = "Paused. The scan was stopped; saving what was captured"
            } else {
                store.trackingMessage = "Paused. Measurements may shift when it resumes"
            }
        }

        func session(_ session: ARSession, didFailWithError error: Error) {
            store.trackingMessage = "AR stopped: \(error.localizedDescription)"
        }

        func sessionInterruptionEnded(_ session: ARSession) {
            store.reapplyTorch()
        }
    }
}
