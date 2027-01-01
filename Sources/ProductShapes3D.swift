import SceneKit
import SwiftUI
import UIKit
import simd

/// Turns a product's solids (`KItem.productParts`) into SceneKit nodes, in the
/// item's own frame and in metres.
enum ProductShapes {
    private static func paint(_ colour: UIColor, shine: CGFloat = 0.25, hard: CGFloat = 0.25, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = colour.withAlphaComponent(alpha)
        m.specular.contents = UIColor(white: shine, alpha: 1)
        m.shininess = hard
        m.isDoubleSided = true
        if alpha < 1 {
            m.transparency = alpha
            m.writesToDepthBuffer = false
        }
        return m
    }

    /// Front and sides of each finish.
    private static func colours(_ finish: KFinish) -> (front: UIColor, side: UIColor) {
        switch finish {
        case .steel: return (UIColor(red: 0.74, green: 0.75, blue: 0.76, alpha: 1), UIColor(red: 0.42, green: 0.43, blue: 0.45, alpha: 1))
        case .silver: return (UIColor(red: 0.66, green: 0.67, blue: 0.69, alpha: 1), UIColor(red: 0.46, green: 0.47, blue: 0.49, alpha: 1))
        case .blackSteel: return (UIColor(red: 0.23, green: 0.23, blue: 0.25, alpha: 1), UIColor(red: 0.15, green: 0.15, blue: 0.16, alpha: 1))
        case .black: return (UIColor(white: 0.09, alpha: 1), UIColor(white: 0.07, alpha: 1))
        case .white: return (UIColor(white: 0.95, alpha: 1), UIColor(white: 0.90, alpha: 1))
        }
    }

    private static func material(_ skin: KPart.Skin, finish: KFinish) -> SCNMaterial {
        switch skin {
        case .finish: return paint(colours(finish).front, shine: 0.45, hard: 0.35)
        case .side: return paint(colours(finish).side)
        case .steel: return paint(UIColor(red: 0.76, green: 0.77, blue: 0.78, alpha: 1), shine: 0.55, hard: 0.4)
        case .chrome: return paint(UIColor(white: 0.84, alpha: 1), shine: 0.9, hard: 0.6)
        case .black: return paint(UIColor(white: 0.10, alpha: 1), shine: 0.15)
        case .glossBlack: return paint(UIColor(white: 0.045, alpha: 1), shine: 0.7, hard: 0.7)
        case .window: return paint(UIColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1), shine: 0.8, hard: 0.7)
        case .screen: return paint(UIColor(red: 0.62, green: 0.78, blue: 0.90, alpha: 1), shine: 0.3)
        case .seam: return paint(UIColor(white: 0.16, alpha: 1), shine: 0.05)
        case .clearGlass: return paint(UIColor(red: 0.80, green: 0.88, blue: 0.92, alpha: 1), shine: 0.9, hard: 0.8, alpha: 0.22)
        // As the plain cabinets and worktops of the 3D view are drawn.
        case .cabinet: return paint(UIColor(red: 0.80, green: 0.66, blue: 0.45, alpha: 1), shine: 0)
        case .door: return paint(UIColor(red: 0.83, green: 0.70, blue: 0.50, alpha: 1), shine: 0.08)
        case .board: return paint(UIColor(white: 0.90, alpha: 1), shine: 0)
        case .worktop: return paint(UIColor(white: 0.93, alpha: 1), shine: 0)
        case .inside: return paint(UIColor(red: 0.62, green: 0.63, blue: 0.65, alpha: 1), shine: 0.5, hard: 0.4)
        }
    }

    /// A surface somebody chose: its colour, with a wood's grain, a stone's specks or veins, drawn by the phone.
    static func surface(_ tint: KTint) -> SCNMaterial {
        let m: SCNMaterial
        switch tint.kind {
        case .metal: m = paint(UIColor(red: tint.r, green: tint.g, blue: tint.b, alpha: 1), shine: 0.8, hard: 0.55)
        case .stone, .veined: m = paint(.white, shine: 0.22, hard: 0.5)
        case .wood: m = paint(.white, shine: 0.05)
        case .plain, .glass: m = paint(UIColor(red: tint.r, green: tint.g, blue: tint.b, alpha: 1), shine: 0.07)
        }
        if let drawn = pattern(tint) {
            m.diffuse.contents = drawn
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.diffuse.mipFilter = .linear
        }
        return m
    }

    private static var patterns: [KTint: UIImage] = [:]

    /// The same every time for the same colour. nil for a plain one.
    private static func pattern(_ tint: KTint) -> UIImage? {
        guard [.wood, .stone, .veined].contains(tint.kind) else { return nil }
        if let ready = patterns[tint] { return ready }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func chance() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
        let side: CGFloat = 512
        func shade(_ k: Double, _ alpha: Double) -> CGColor {
            UIColor(red: min(1, tint.r * k), green: min(1, tint.g * k), blue: min(1, tint.b * k), alpha: alpha).cgColor
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            let g = ctx.cgContext
            g.setFillColor(shade(1, 1))
            g.fill(CGRect(x: 0, y: 0, width: side, height: side))
            switch tint.kind {
            case .wood:
                // Lines along the grain that wander a little.
                if !tint.upright { g.translateBy(x: side, y: 0); g.rotate(by: .pi / 2) }
                for _ in 0..<150 {
                    let x = CGFloat(chance()) * side, sway = CGFloat(chance() - 0.5) * 16
                    g.setStrokeColor(shade(chance() < 0.7 ? 0.72 : 1.16, 0.10 + chance() * 0.25))
                    g.setLineWidth(0.6 + CGFloat(chance()) * 3)
                    g.move(to: CGPoint(x: x, y: -4))
                    g.addCurve(to: CGPoint(x: x, y: side + 4), control1: CGPoint(x: x + sway, y: side * 0.33), control2: CGPoint(x: x - sway, y: side * 0.66))
                    g.strokePath()
                }
            case .veined:
                for _ in 0..<7 {
                    // Pale veins on a dark stone, darker ones on a pale one.
                    g.setStrokeColor(tint.r + tint.g + tint.b < 1 ? UIColor(white: 0.85, alpha: 0.18 + chance() * 0.3).cgColor : shade(0.62, 0.20 + chance() * 0.22))
                    g.setLineWidth(1 + CGFloat(chance()) * 5)
                    var at = CGPoint(x: CGFloat(chance()) * side, y: -8)
                    g.move(to: at)
                    while at.y < side {
                        let next = CGPoint(x: at.x + CGFloat(chance() - 0.35) * 90, y: at.y + 40 + CGFloat(chance()) * 60)
                        g.addQuadCurve(to: next, control: CGPoint(x: at.x + CGFloat(chance() - 0.5) * 60, y: (at.y + next.y) / 2))
                        at = next
                    }
                    g.strokePath()
                }
            default:
                for _ in 0..<2600 {
                    let r = 0.6 + CGFloat(chance()) * 1.8
                    g.setFillColor(shade(chance() < 0.5 ? 0.78 : 1.25, 0.35))
                    g.fillEllipse(in: CGRect(x: CGFloat(chance()) * side, y: CGFloat(chance()) * side, width: r, height: r))
                }
            }
        }
        patterns[tint] = image
        return image
    }

    /// `side` is -1 when the item's own z runs towards the wall.
    static func nodes(_ parts: [KPart], finish: KFinish, side: Float = 1, picked: Bool = false) -> [SCNNode] {
        var made: [String: SCNMaterial] = [:]
        return parts.map { part in
            let skin: SCNMaterial, key = part.skin.rawValue + (part.tint.map { "\($0.r) \($0.g) \($0.b) \($0.kind.rawValue) \($0.upright)" } ?? "")
            if let ready = made[key] {
                skin = ready
            } else {
                skin = part.tint.map(surface) ?? material(part.skin, finish: finish)
                // A picked item glows in the picking colour and keeps its shape.
                if picked { skin.emission.contents = UIColor(red: 0, green: 0.28, blue: 0.30, alpha: 1) }
                made[key] = skin
            }
            let at = part.centre / 1000
            let node: SCNNode
            switch part.shape {
            case .box(let size, let round):
                let s = size / 1000
                let box = SCNBox(width: CGFloat(s.x), height: CGFloat(s.y), length: CGFloat(s.z),
                                 chamferRadius: CGFloat(min(round / 1000, s.x / 2, s.y / 2, s.z / 2)))
                box.chamferSegmentCount = 3
                box.materials = [skin]
                node = SCNNode(geometry: box)
                node.position = SCNVector3(Float(at.x), Float(at.y), side * Float(at.z))
                node.eulerAngles = SCNVector3(side * Float(part.tilt), side * Float(part.turn), 0)
            case .tube(let radius, let length, let axis):
                let tube = SCNCylinder(radius: CGFloat(radius / 1000), height: CGFloat(length / 1000))
                tube.radialSegmentCount = 28
                tube.materials = [skin]
                node = SCNNode(geometry: tube)
                node.position = SCNVector3(Float(at.x), Float(at.y), side * Float(at.z))
                if axis == 0 { node.eulerAngles = SCNVector3(0, 0, Float.pi / 2) }
                if axis == 2 { node.eulerAngles = SCNVector3(Float.pi / 2, 0, 0) }
            case .plate(let outline, let holes, let thick):
                let path = UIBezierPath()
                for ring in [outline] + holes {
                    for (i, p) in ring.enumerated() {
                        let q = CGPoint(x: p.x / 1000, y: Double(side) * p.y / 1000)
                        if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
                    }
                    path.close()
                }
                path.usesEvenOddFillRule = true
                let solid = SCNShape(path: path, extrusionDepth: CGFloat(thick / 1000))
                solid.materials = [skin]
                node = SCNNode(geometry: solid)
                // The outline is drawn upright; a quarter turn lays it flat with its y along z.
                node.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
                node.position = SCNVector3(0, Float(at.y), 0)
            case .bow(let outline, let wide, let axis):
                let path = UIBezierPath()
                for (i, p) in outline.enumerated() {
                    let along = p.x / 1000, out = Double(side) * p.y / 1000
                    let q = axis == 0 ? CGPoint(x: along, y: out) : CGPoint(x: out, y: along)
                    if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
                }
                path.close()
                let bar = SCNShape(path: path, extrusionDepth: CGFloat(wide / 1000))
                bar.chamferRadius = 0.003
                bar.materials = [skin]
                node = SCNNode(geometry: bar)
                // Turned so that "out" runs along z: about x for a level bar, about y for an upright one.
                node.eulerAngles = axis == 0 ? SCNVector3(Float.pi / 2, 0, 0) : SCNVector3(0, -Float.pi / 2, 0)
                node.position = axis == 0 ? SCNVector3(0, Float(at.y), 0) : SCNVector3(Float(at.x), 0, 0)
            }
            if part.skin == .clearGlass { node.renderingOrder = 10 }
            return node
        }
    }
}

/// One product on its own, turning under the finger: what the person compares with the real thing.
struct ProductPreview: UIViewRepresentable {
    let item: KItem

    final class Holder {
        var shown: KItem?
        let world = SCNNode()
        let eye = SCNNode()
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor.secondarySystemBackground
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        scene.rootNode.addChildNode(context.coordinator.world)
        let camera = SCNCamera()
        camera.zNear = 0.02
        camera.zFar = 50
        camera.fieldOfView = 34
        context.coordinator.eye.camera = camera
        scene.rootNode.addChildNode(context.coordinator.eye)
        view.scene = scene
        view.pointOfView = context.coordinator.eye
        draw(context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if context.coordinator.shown != item { draw(context.coordinator) }
    }

    private func draw(_ holder: Holder) {
        let before = holder.shown
        holder.shown = item
        for child in holder.world.childNodes { child.removeFromParentNode() }
        // While a size is still being typed there may be no shape to draw: a plain box holds its place.
        let size = SIMD3(max(item.width, 10), max(item.height, 10), max(item.depth, 10))
        let parts = item.productParts ?? [KPart(shape: .box(size, round: 0), centre: size / 2, skin: .side)]
        for node in ProductShapes.nodes(parts, finish: item.look?.finish ?? .steel) { holder.world.addChildNode(node) }
        // Keep the view the person turned to, unless the product itself changed kind or size.
        if let before, before.kind == item.kind, before.width == item.width, before.height == item.height, before.depth == item.depth { return }
        let w = Float(item.width / 1000), h = Float(item.height / 1000), d = Float(item.depth / 1000)
        let far = max(h, w) * 1.75 + d
        let high: Float = item.kind.isSetIntoCabinet ? 1.25 : 0.45
        let middle = SCNVector3(w / 2, item.kind.isSetIntoCabinet ? h * 0.8 : h / 2, d / 2)
        holder.eye.position = SCNVector3(w / 2 + far * 0.55, middle.y + far * high * 0.6, d / 2 + far)
        holder.eye.look(at: middle)
    }
}
