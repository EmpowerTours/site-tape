import Metal
import SceneKit
import SwiftUI
import simd

/// A spot inside the room to draw it from: where the eye is and what it looks at, in plan millimetres.
struct GuideView: Identifiable, Equatable {
    let id: Int
    let label: String
    /// The same thing in English, for the server that describes the picture.
    let said: String
    let eye: P2
    let target: P2

    /// Standing just inside each door, then just inside each corner, looking at the middle of the room.
    static func all(for plan: KitchenPlan) -> [GuideView] {
        guard plan.wallCount >= 1, !plan.corners.isEmpty else { return [] }
        var middle = P2(0, 0)
        for c in plan.corners { middle += c }
        middle /= Double(plan.corners.count)
        var views: [GuideView] = []
        for o in plan.openings where o.kind != .window && o.wall >= 0 && o.wall < plan.wallCount {
            let f = plan.frame(o.wall)
            views.append(GuideView(id: views.count, label: "From the \(o.kind == .door ? "door" : "passage") in wall \(o.wall + 1)",
                                   said: "standing in the \(o.kind.rawValue) in wall index \(o.wall), looking into the room",
                                   eye: f.point(o.offset + o.width / 2, 250), target: middle))
        }
        if plan.closed {
            for (i, c) in plan.corners.enumerated() {
                let into = middle - c
                let far = simd_length(into)
                if far < 600 { continue }
                let before = (i + plan.corners.count - 1) % plan.corners.count
                views.append(GuideView(id: views.count, label: "From the corner of walls \(before + 1) and \(i + 1)",
                                       said: "standing in the corner where wall index \(before) meets wall index \(i), looking at the middle of the room",
                                       eye: c + into / far * 350, target: middle))
            }
        }
        if views.isEmpty {
            let f = plan.frame(0)
            views.append(GuideView(id: 0, label: "Facing wall 1", said: "standing back from wall index 0, facing it",
                                   eye: f.point(f.length / 2, max(2500, f.length)), target: f.point(f.length / 2, 0)))
        }
        return views
    }
}

/// The room in 3D: floor, walls with their door and window openings cut out,
/// and every item at its real size and height. A store product carries its
/// catalogue photo on its front; toilets, tubs and showers are built in their
/// own shape. Drag to orbit, pinch to zoom, two fingers to pan, tap an item
/// to open it. These are stand-ins at true size, not models of the products.
struct Room3DView: UIViewRepresentable {
    let plan: KitchenPlan
    let selected: UUID?
    /// Called with the item that was tapped.
    var onTap: ((UUID) -> Void)? = nil

    final class Coordinator: NSObject {
        var shown: KitchenPlan?
        var picked: UUID?
        var world = SCNNode()
        var onTap: ((UUID) -> Void)?

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            for hit in view.hitTest(gesture.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
                var node: SCNNode? = hit.node
                while let n = node {
                    if let name = n.name, let id = UUID(uuidString: name) {
                        onTap?(id)
                        return
                    }
                    node = n.parent
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Catalogue photos already fetched, by address, and the ones on their way.
    private static var photos: [String: UIImage] = [:]
    private static var fetching: Set<String> = []

    /// The catalogue photo for an item, if it is a store product that has one.
    private static func photoAddress(_ it: KItem) -> String? {
        guard let product = it.product else { return nil }
        if let image = product.image, !image.isEmpty { return image }
        return Catalog.shared?.items.first { $0.sku == product.sku }?.image
    }

    /// Fetches a photo once, then redraws the room if it is still the one shown.
    private static func fetch(_ address: String, for c: Coordinator) {
        guard photos[address] == nil, !fetching.contains(address), let url = URL(string: address), url.scheme == "https" else { return }
        fetching.insert(address)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let image = data.flatMap { UIImage(data: $0) }
            DispatchQueue.main.async {
                fetching.remove(address)
                guard let image else { return }
                photos[address] = image
                if let plan = c.shown { rebuild(c, plan, c.picked) }
            }
        }.resume()
    }

    /// The photo fitted whole onto a white face of the given proportions, so it is not stretched.
    private static func fitted(_ photo: UIImage, width: Double, height: Double) -> UIImage {
        let longest = 512.0
        let size = width >= height ? CGSize(width: longest, height: max(8, longest * height / width))
                                   : CGSize(width: max(8, longest * width / height), height: longest)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let scale = min(size.width / max(photo.size.width, 1), size.height / max(photo.size.height, 1))
            let w = photo.size.width * scale, h = photo.size.height * scale
            photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
    }

    /// A toilet, tub or shower built from simple solids inside the item's own
    /// width, depth and height (metres). Local x runs along the item's width,
    /// z out from the wall, y up. nil for kinds that stay a box.
    private static func shape(_ kind: KItemKind, w: Double, d: Double, h: Double, mat: SCNMaterial) -> [SCNNode]? {
        func solid(_ geometry: SCNGeometry, _ x: Double, _ y: Double, _ z: Double, _ m: SCNMaterial? = nil) -> SCNNode {
            geometry.materials = [m ?? mat]
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(Float(x), Float(y), Float(z))
            return node
        }
        func box(_ bw: Double, _ bh: Double, _ bd: Double, round: Double = 0.01) -> SCNBox {
            SCNBox(width: CGFloat(bw), height: CGFloat(bh), length: CGFloat(bd), chamferRadius: CGFloat(min(round, bw / 2, bh / 2, bd / 2)))
        }
        switch kind {
        case .toilet:
            let tankDepth = d * 0.28, seatTop = h * 0.55
            let tank = solid(box(w * 0.92, h * 0.48, tankDepth, round: 0.02), w / 2, h * 0.74, tankDepth / 2)
            let foot = solid(box(w * 0.55, seatTop * 0.9, d * 0.5, round: 0.04), w / 2, seatTop * 0.45, tankDepth + d * 0.3)
            let bowl = solid(SCNCylinder(radius: CGFloat(w * 0.46), height: CGFloat(seatTop * 0.35)), w / 2, seatTop * 0.82, tankDepth + d * 0.36)
            bowl.scale = SCNVector3(1, 1, Float((d * 0.72) / max(w * 0.92, 0.01)))
            return [tank, foot, bowl]
        case .tub:
            let water = material(UIColor(red: 0.72, green: 0.84, blue: 0.90, alpha: 1))
            let rim = min(0.08, w * 0.1, d * 0.2)
            return [solid(box(w, h, d, round: 0.05), w / 2, h / 2, d / 2),
                    solid(box(w - 2 * rim, 0.01, d - 2 * rim, round: 0.004), w / 2, h + 0.003, d / 2, water)]
        case .shower:
            let glass = material(UIColor(red: 0.70, green: 0.88, blue: 0.96, alpha: 1), alpha: 0.28)
            let white = material(UIColor(white: 0.95, alpha: 1))
            let chrome = material(UIColor(white: 0.75, alpha: 1))
            let tray = 0.06
            return [solid(box(w, tray, d, round: 0.01), w / 2, tray / 2, d / 2, white),
                    solid(box(w, h - tray, 0.012, round: 0), w / 2, tray + (h - tray) / 2, d - 0.006, glass),
                    solid(box(0.012, h - tray, d, round: 0), w - 0.006, tray + (h - tray) / 2, d / 2, glass),
                    solid(SCNCylinder(radius: 0.012, height: CGFloat(max(h - 0.3, 0.1))), 0.08, tray + max(h - 0.3, 0.1) / 2, 0.05, chrome),
                    solid(SCNCylinder(radius: 0.09, height: 0.015), 0.16, max(h - 0.28, 0.2), 0.16, chrome)]
        default:
            return nil
        }
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(white: 0.10, alpha: 1)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        scene.rootNode.addChildNode(context.coordinator.world)

        // Start looking down into the room from one corner, above head height.
        let box = Self.bounds(plan)
        let span = Float(max(box.size.x, box.size.y, 1.5))
        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = Double(span) * 20
        camera.fieldOfView = 55
        let eye = SCNNode()
        eye.camera = camera
        let centre = SCNVector3(Float(box.centre.x), 1.0, Float(box.centre.y))
        eye.position = SCNVector3(centre.x + span * 0.9, span * 1.1 + 1.0, centre.z + span * 1.1)
        eye.look(at: centre)
        scene.rootNode.addChildNode(eye)
        view.pointOfView = eye
        view.defaultCameraController.target = centre
        view.scene = scene
        context.coordinator.onTap = onTap
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        Self.rebuild(context.coordinator, plan, selected)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTap = onTap
        if context.coordinator.shown != plan || context.coordinator.picked != selected {
            Self.rebuild(context.coordinator, plan, selected)
        }
    }

    /// Middle and size of the room on the floor, in metres.
    private static func bounds(_ plan: KitchenPlan) -> (centre: SIMD2<Double>, size: SIMD2<Double>) {
        var lo = P2(Double.infinity, Double.infinity), hi = P2(-Double.infinity, -Double.infinity)
        for p in plan.corners {
            lo = P2(min(lo.x, p.x), min(lo.y, p.y))
            hi = P2(max(hi.x, p.x), max(hi.y, p.y))
        }
        if plan.corners.isEmpty { lo = P2(0, 0); hi = P2(1000, 1000) }
        return ((lo + hi) / 2000, (hi - lo) / 1000)
    }

    private static func material(_ colour: UIColor, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = colour.withAlphaComponent(alpha)
        m.isDoubleSided = true
        if alpha < 1 { m.transparency = alpha }
        return m
    }

    /// A box `along` x `up` x `thick` (metres) standing on a wall line.
    /// `start` is the plan point (mm) of its left end on the wall, `axis` the
    /// wall's direction, `normal` the way into the room, `out` how far its
    /// back sits from the wall line and `bottom` its height above the floor.
    private static func slab(start: P2, axis: P2, normal: P2, along: Double, thick: Double, up: Double,
                             out: Double, bottom: Double, _ mat: SCNMaterial) -> SCNNode {
        let box = SCNBox(width: CGFloat(along / 1000), height: CGFloat(up / 1000), length: CGFloat(thick / 1000), chamferRadius: 0)
        box.materials = [mat]
        let node = SCNNode(geometry: box)
        let mid = start + axis * (along / 2) + normal * (out + thick / 2)
        node.position = SCNVector3(Float(mid.x / 1000), Float((bottom + up / 2) / 1000), Float(mid.y / 1000))
        // SceneKit turns counter-clockwise about +y; plan y runs along +z.
        node.eulerAngles = SCNVector3(0, Float(-atan2(axis.y, axis.x)), 0)
        return node
    }

    private static func colour(_ kind: KItemKind) -> UIColor {
        switch kind {
        case .base, .filler, .tall, .island, .wallCabinet, .other, .vanity:
            return UIColor(red: 0.80, green: 0.66, blue: 0.45, alpha: 1)
        case .sink, .toilet, .shower, .tub:
            return UIColor(red: 0.90, green: 0.94, blue: 0.98, alpha: 1)
        case .cooktop, .stove:
            return UIColor(red: 0.30, green: 0.30, blue: 0.32, alpha: 1)
        case .fridge, .dishwasher, .microwave, .hood, .washer:
            return UIColor(red: 0.70, green: 0.74, blue: 0.78, alpha: 1)
        }
    }

    /// The room as a still picture from inside, at eye height: solid walls with
    /// their openings and every item as a box at its true size. This is the
    /// to-scale guide an image model turns into a realistic picture.
    static func guide(plan: KitchenPlan, from view: GuideView, size: CGSize = CGSize(width: 1280, height: 960)) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let holder = Coordinator()
        rebuild(holder, plan, nil, solid: true)
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.93, alpha: 1)
        scene.rootNode.addChildNode(holder.world)
        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = 100
        camera.fieldOfView = 68
        let eye = SCNNode()
        eye.camera = camera
        eye.position = SCNVector3(Float(view.eye.x / 1000), 1.5, Float(view.eye.y / 1000))
        eye.look(at: SCNVector3(Float(view.target.x / 1000), 1.0, Float(view.target.y / 1000)))
        scene.rootNode.addChildNode(eye)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = eye
        renderer.autoenablesDefaultLighting = true
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }

    private static func rebuild(_ c: Coordinator, _ plan: KitchenPlan, _ selected: UUID?, solid: Bool = false) {
        c.shown = plan
        c.picked = selected
        for child in c.world.childNodes { child.removeFromParentNode() }
        guard plan.wallCount >= 1 else { return }

        // Floor: a thin slab under the room's bounding box.
        let box = bounds(plan)
        let floor = SCNBox(width: CGFloat(box.size.x + 0.4), height: 0.02, length: CGFloat(box.size.y + 0.4), chamferRadius: 0)
        floor.materials = [material(UIColor(white: 0.55, alpha: 1))]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position = SCNVector3(Float(box.centre.x), -0.01, Float(box.centre.y))
        c.world.addChildNode(floorNode)

        // Walls, built from pieces so doors, passages and windows are real holes.
        let wallMat = material(UIColor(white: 0.86, alpha: 1), alpha: solid ? 1 : 0.55)
        let glass = material(UIColor(red: 0.55, green: 0.80, blue: 0.95, alpha: 1), alpha: 0.35)
        let thick = 100.0
        for w in 0..<plan.wallCount {
            let f = plan.frame(w)
            let holes = plan.openings.filter { $0.wall == w }.sorted { $0.offset < $1.offset }
            var x = 0.0
            func piece(_ from: Double, _ to: Double, _ bottom: Double, _ top: Double, _ mat: SCNMaterial) {
                let a = max(0, from), b = min(f.length, to)
                if b - a < 1 || top - bottom < 1 { return }
                c.world.addChildNode(slab(start: f.point(a, 0), axis: f.axis, normal: f.normal, along: b - a,
                                          thick: thick, up: top - bottom, out: -thick, bottom: bottom, mat))
            }
            for o in holes {
                let from = max(x, o.offset), to = min(f.length, o.offset + o.width)
                if to <= from { continue }
                piece(x, from, 0, plan.ceiling, wallMat)
                piece(from, to, 0, o.sill, wallMat)                                  // under a window
                piece(from, to, min(plan.ceiling, o.sill + o.height), plan.ceiling, wallMat)   // over the opening
                if o.kind == .window { piece(from, to, o.sill, min(plan.ceiling, o.sill + o.height), glass) }
                // An arched top: wall fills the corners above the curve, in narrow strips.
                if o.archRise > 0 {
                    let steps = 18
                    let step = o.width / Double(steps)
                    for k in 0..<steps {
                        let left = o.offset + step * Double(k)
                        let clear = o.sill + o.clearHeight(at: step * (Double(k) + 0.5))
                        piece(left, left + step, clear, min(plan.ceiling, o.sill + o.height), wallMat)
                    }
                }
                x = to
            }
            piece(x, f.length, 0, plan.ceiling, wallMat)
        }

        // Items: one box each, a worktop slab on what carries one.
        let top = material(UIColor(white: 0.93, alpha: 1))
        for it in plan.items {
            let isPicked = it.id == selected
            let mat = material(isPicked ? UIColor.systemTeal : colour(it.kind), alpha: it.kind == .shower ? 0.35 : 1)
            let fp = plan.footprint(it)
            let across = fp[1] - fp[0], outward = fp[3] - fp[0]
            let wLen = simd_length(across), dLen = simd_length(outward)
            if wLen < 1 || dLen < 1 || it.height < 1 { continue }
            let axis = across / wLen, normal = outward / dLen
            let carries = it.kind.hasCounter && it.standsOnFloor && it.height > 60
            let bodyHeight = carries ? it.height - 40 : it.height

            // Toilets, tubs and showers in their own shape. The to-scale guide keeps plain boxes.
            let fixture = material(isPicked ? UIColor.systemTeal : UIColor(white: 0.96, alpha: 1))
            if !solid, let parts = shape(it.kind, w: wLen / 1000, d: dLen / 1000, h: it.height / 1000, mat: fixture) {
                let group = SCNNode()
                group.name = it.id.uuidString
                group.position = SCNVector3(Float(fp[0].x / 1000), Float(it.mount / 1000), Float(fp[0].y / 1000))
                group.eulerAngles = SCNVector3(0, Float(-atan2(axis.y, axis.x)), 0)
                // Local z runs out from the wall only when "out" is a quarter turn clockwise from "along".
                let side: Float = simd_dot(normal, P2(-axis.y, axis.x)) >= 0 ? 1 : -1
                for part in parts {
                    part.position.z *= side
                    group.addChildNode(part)
                }
                c.world.addChildNode(group)
                continue
            }

            let body = slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen,
                            up: bodyHeight, out: 0, bottom: it.mount, mat)
            body.name = it.id.uuidString
            // A store product shows its catalogue photo on the faces along the wall.
            if !solid, !isPicked, let address = photoAddress(it) {
                if let photo = photos[address] {
                    let face = SCNMaterial()
                    face.diffuse.contents = fitted(photo, width: wLen, height: bodyHeight)
                    let side = material(UIColor(white: 0.96, alpha: 1))
                    body.geometry?.materials = [face, side, face, side, side, side]
                } else {
                    fetch(address, for: c)
                }
            }
            c.world.addChildNode(body)
            if carries {
                let counter = slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen + 20,
                                   up: 40, out: 0, bottom: it.mount + bodyHeight, isPicked ? mat : top)
                counter.name = it.id.uuidString
                c.world.addChildNode(counter)
            }
        }
    }
}
