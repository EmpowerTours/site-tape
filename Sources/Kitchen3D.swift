import SceneKit
import SwiftUI
import simd

/// The room in 3D: floor, walls with their door and window openings cut out,
/// and every item as a box at its real size and height. Drag to orbit, pinch
/// to zoom, two fingers to pan. Boxes show where things go and how big they
/// are; they are not pictures of the products.
struct Room3DView: UIViewRepresentable {
    let plan: KitchenPlan
    let selected: UUID?

    final class Coordinator {
        var shown: KitchenPlan?
        var picked: UUID?
        var world = SCNNode()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        Self.rebuild(context.coordinator, plan, selected)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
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

    private static func rebuild(_ c: Coordinator, _ plan: KitchenPlan, _ selected: UUID?) {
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
        let wallMat = material(UIColor(white: 0.86, alpha: 1), alpha: 0.55)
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
            c.world.addChildNode(slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen,
                                      up: bodyHeight, out: 0, bottom: it.mount, mat))
            if carries {
                c.world.addChildNode(slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen + 20,
                                          up: 40, out: 0, bottom: it.mount + bodyHeight, isPicked ? mat : top))
            }
        }
    }
}
