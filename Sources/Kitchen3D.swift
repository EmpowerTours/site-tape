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

    /// The middle of the room's corners.
    static func middle(of plan: KitchenPlan) -> P2 {
        guard !plan.corners.isEmpty else { return P2(0, 0) }
        var middle = P2(0, 0)
        for c in plan.corners { middle += c }
        return middle / Double(plan.corners.count)
    }

    /// Standing anywhere and looking any way. `heading` is in degrees: 0 looks
    /// along the plan's x, and it grows clockwise as the plan is drawn.
    static func at(_ spot: P2, heading: Double, in plan: KitchenPlan) -> GuideView {
        let a = heading * Double.pi / 180
        let dir = P2(cos(a), sin(a))
        // The wall stood nearest to, and the wall looked at.
        var near = -1, nearOut = Double.infinity, seen = -1, seenFar = Double.infinity
        for w in 0..<plan.wallCount {
            let f = plan.frame(w)
            let along = f.along(spot), out = abs(f.out(spot))
            if along >= -1, along <= f.length + 1, out < nearOut {
                nearOut = out
                near = w
            }
            let closing = -simd_dot(dir, f.normal)
            if closing > 1e-6 {
                let t = f.out(spot) / closing
                let hit = f.along(spot + dir * t)
                if t > 0, hit >= 0, hit <= f.length, t < seenFar {
                    seenFar = t
                    seen = w
                }
            }
        }
        var said = "standing inside the room"
        if near >= 0 {
            let f = plan.frame(near)
            let along = String(format: "%.1f", f.along(spot) / 1000), out = String(format: "%.1f", nearOut / 1000)
            said = "standing \(along) m along wall index \(near) from its left end and \(out) m out from it"
        }
        if seen >= 0 { said += ", looking towards wall index \(seen)" }
        return GuideView(id: -1, label: "Where I choose on the plan", said: said, eye: spot, target: spot + dir * 3000)
    }
}

extension KitchenPlan {
    /// Whether a person can stand here: inside the room and not inside something on the floor.
    func canStand(_ p: P2) -> Bool {
        if closed, corners.count >= 3, !pointInside(p, corners) { return false }
        return !items.contains { $0.standsOnFloor && pointInside(p, outline(of: $0)) }
    }
}

/// The room in 3D: floor, walls with their door and window openings cut out,
/// and every item at its real size and height. Toilets, tubs, showers and known
/// appliances are built in their own shape, and a product whose 3D model has been made is shown as that
/// model. Drag to orbit, pinch to zoom, two fingers to pan, tap an item to open it.
struct Room3DView: UIViewRepresentable {
    let plan: KitchenPlan
    let selected: UUID?
    /// Every cabinet's doors and drawers open, to see inside.
    var opened = false
    /// Lit and seen from in front of the made-to-measure pieces, for choosing colours and hardware.
    var showcase = false
    /// Called with the item that was tapped.
    var onTap: ((UUID) -> Void)? = nil
    /// Set while an item is moved and stretched with the fingers: the view stands still in front of its wall and the
    /// fingers work on the item.
    var hold: RoomHold? = nil

    final class Coordinator: NSObject {
        var holding = false
        /// One item was drawn again by itself, so what depends on it, as a neighbour's hinges, is behind.
        var partly = false
        var pad: StretchPad?
        /// The eye the person had before, to go back to.
        var ownEye: SCNNode?
        /// The eye in front of the wall, and which wall and room it was put there for.
        var frontEye: SCNNode?
        var facing: Int?
        var fittedTo = CGSize.zero
        /// Where a showcase is seen from, in plan millimetres. Walls between it and the room are left out.
        var seenFrom: P2?
        var shown: KitchenPlan?
        var picked: UUID?
        var world = SCNNode()
        /// Drawn as a finished room: solid walls, a ceiling and the chosen tiles.
        var finished = false
        var opened = false
        var onTap: ((UUID) -> Void)?

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard !holding, let view = gesture.view as? SCNView, let id = item(at: gesture.location(in: view), in: view) else { return }
            onTap?(id)
        }

        /// The item drawn at a point of the view.
        func item(at point: CGPoint, in view: SCNView) -> UUID? {
            for hit in view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
                var node: SCNNode? = hit.node
                while let n = node {
                    if let name = n.name, let id = UUID(uuidString: name) { return id }
                    node = n.parent
                }
            }
            return nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Tile photos already fetched, by address, and the ones on their way.
    private static var photos: [String: UIImage] = [:]
    private static var fetching: Set<String> = []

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
                if let plan = c.shown { rebuild(c, plan, c.picked, finished: c.finished, opened: c.opened) }
            }
        }.resume()
    }

    /// One tile's photo with a thin joint round it, ready to repeat across a surface.
    private static var tileFaces: [String: UIImage] = [:]

    private static func tileFace(_ address: String, _ photo: UIImage) -> UIImage {
        if let done = tileFaces[address] { return done }
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let face = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.62, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            photo.draw(in: CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2))
        }
        tileFaces[address] = face
        return face
    }

    /// The tile laid at its real size over a face `across` by `up` millimetres.
    /// nil until its photo has arrived; the room is drawn again when it does.
    private static func tiles(_ tile: KTile?, across: Double, up: Double, for c: Coordinator) -> SCNMaterial? {
        guard let tile, tile.widthMM > 10, tile.lengthMM > 10, !tile.image.isEmpty else { return nil }
        guard let photo = photos[tile.image] else {
            fetch(tile.image, for: c)
            return nil
        }
        let m = SCNMaterial()
        m.diffuse.contents = tileFace(tile.image, photo)
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(across / tile.lengthMM), Float(up / tile.widthMM), 1)
        m.isDoubleSided = true
        return m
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

    // MARK: modern narrow bathroom look (the reference video)

    private static func glow(_ colour: UIColor) -> SCNMaterial {
        let m = material(colour)
        m.emission.contents = colour
        m.lightingModel = .constant
        return m
    }

    /// A box in an item's own frame: x along its width from its left end, y up
    /// from its bottom, z out from the wall (metres). Given by its centre.
    private static func piece3D(_ w: Double, _ h: Double, _ d: Double, _ x: Double, _ y: Double, _ z: Double,
                                _ m: SCNMaterial, round: Double = 0.003) -> SCNNode {
        let box = SCNBox(width: CGFloat(max(w, 0.002)), height: CGFloat(max(h, 0.002)), length: CGFloat(max(d, 0.002)),
                         chamferRadius: CGFloat(max(0, min(round, w / 2, h / 2, d / 2))))
        box.materials = [m]
        let n = SCNNode(geometry: box)
        n.position = SCNVector3(Float(x), Float(y), Float(z))
        return n
    }

    /// True when the mirror drawn above this vanity would cover part of a window on its wall.
    private static func mirrorOverWindow(_ it: KItem, in plan: KitchenPlan) -> Bool {
        guard it.kind == .vanity, let wall = it.wall, let mirror = vanityMirrorHeights(it) else { return false }
        return plan.openings.contains { o in
            o.kind == .window && o.wall == wall
                && it.offset < o.offset + o.width - 5 && o.offset < it.offset + it.width - 5
                && mirror.bottom < o.sill + o.height - 5 && o.sill < mirror.top - 5
        }
    }

    /// The modern bathroom's fixtures in the reference video's finishes, in the
    /// item's own frame with y measured from the item's bottom. nil for other kinds.
    private static func modernShape(_ it: KItem, w: Double, d: Double, mirrorOverWindow: Bool = false) -> [SCNNode]? {
        let stone = material(UIColor(red: 0.84, green: 0.83, blue: 0.80, alpha: 1))
        let shelfGrey = material(UIColor(red: 0.40, green: 0.41, blue: 0.42, alpha: 1))
        let white = material(UIColor(white: 0.96, alpha: 1))
        let dark = material(UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1))
        let wood = material(UIColor(red: 0.50, green: 0.36, blue: 0.24, alpha: 1))
        let mirror = material(UIColor(red: 0.80, green: 0.84, blue: 0.86, alpha: 1))
        let warm = glow(UIColor(red: 1.0, green: 0.80, blue: 0.52, alpha: 1))
        let glass = material(UIColor(red: 0.78, green: 0.88, blue: 0.92, alpha: 1), alpha: 0.25)
        let chrome = material(UIColor(white: 0.78, alpha: 1))
        let base = it.mount / 1000
        switch it.kind {
        case .vanity:
            // Floating stone counter with a basin, an open shelf below, light under the counter,
            // and a mirror with a warm light above. y is measured from the underside (mount).
            let top = it.height / 1000
            let counter = 0.15
            var parts = [piece3D(w, counter, d, w / 2, top - counter / 2, d / 2, stone),
                         piece3D(w * 0.42, 0.006, d * 0.55, w / 2, top + 0.002, d * 0.52, white, round: 0.002),
                         piece3D(w * 0.9, 0.012, 0.012, w / 2, top - counter - 0.012, d - 0.04, warm, round: 0),
                         piece3D(w, 0.035, d * 0.92, w / 2, 0.30 - base, d * 0.46, shelfGrey),
                         piece3D(w, 0.10, 0.02, w / 2, 0.37 - base, 0.01, shelfGrey, round: 0)]
            let mirrorBottom = top + 0.20, mirrorTop = min(top + 1.15, 2.05 - base)
            if mirrorTop > mirrorBottom + 0.2, !mirrorOverWindow {
                parts.append(piece3D(w + 0.03, mirrorTop - mirrorBottom + 0.03, 0.012, w / 2, (mirrorTop + mirrorBottom) / 2, 0.006, warm, round: 0))
                parts.append(piece3D(w, mirrorTop - mirrorBottom, 0.014, w / 2, (mirrorTop + mirrorBottom) / 2, 0.012, mirror, round: 0))
            }
            return parts
        case .toilet:
            // Wall-hung bowl with no tank, and the flush plate of the concealed cistern on the wall.
            let seat = it.height / 1000
            let bowl = piece3D(w * 0.92, seat * 0.62, d * 0.92, w / 2, seat * 0.66, d * 0.5, white, round: 0.06)
            let lid = piece3D(w * 0.94, 0.025, d * 0.9, w / 2, seat - 0.012, d * 0.5, white, round: 0.01)
            let plate = piece3D(0.22, 0.15, 0.012, w / 2, 1.0, 0.006, chrome, round: 0.004)
            let button = piece3D(0.07, 0.04, 0.006, w / 2, 1.0, 0.014, dark, round: 0.002)
            return [bowl, lid, plate, button]
        case .shower:
            // Low light tray and a glass screen in a black frame across the front.
            let h = it.height / 1000
            let tray = 0.03
            var parts = [piece3D(w, tray, d, w / 2, tray / 2, d / 2, stone, round: 0.002),
                         piece3D(w, h - tray, 0.012, w / 2, tray + (h - tray) / 2, d - 0.006, glass, round: 0)]
            for x in [0.015, w / 2, w - 0.015] {
                parts.append(piece3D(0.03, h - tray, 0.03, x, tray + (h - tray) / 2, d - 0.006, dark, round: 0))
            }
            parts.append(piece3D(w, 0.03, 0.03, w / 2, h - 0.015, d - 0.006, dark, round: 0))
            parts.append(piece3D(w, 0.025, 0.025, w / 2, tray + 0.012, d - 0.006, dark, round: 0))
            parts.append(piece3D(0.015, 0.35, 0.02, w / 2 + 0.08, 1.05, d + 0.012, dark, round: 0.005))
            // Rain head on the end wall.
            let arm = SCNCylinder(radius: 0.012, height: 0.3)
            arm.materials = [chrome]
            let armNode = SCNNode(geometry: arm)
            armNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            armNode.position = SCNVector3(Float(w * 0.25), Float(min(h - 0.1, 2.0)), 0.15)
            parts.append(armNode)
            let head = SCNCylinder(radius: 0.11, height: 0.015)
            head.materials = [chrome]
            let headNode = SCNNode(geometry: head)
            headNode.position = SCNVector3(Float(w * 0.25), Float(min(h - 0.1, 2.0)), 0.3)
            parts.append(headNode)
            return parts
        case .tall:
            // Dark framed glass display cabinet with lit wood shelves.
            let h = it.height / 1000
            var parts = [piece3D(w, h, d, w / 2, h / 2, d / 2, dark, round: 0.002),
                         piece3D(w - 0.06, h - 0.06, 0.006, w / 2, h / 2, d + 0.001, glass, round: 0),
                         piece3D(0.015, h - 0.06, 0.012, w / 2, h / 2, d + 0.004, dark, round: 0)]
            var y = 0.35
            while y < h - 0.2 {
                parts.append(piece3D(w - 0.05, 0.018, d - 0.04, w / 2, y, d / 2, wood, round: 0))
                parts.append(piece3D(w - 0.08, 0.008, 0.008, w / 2, y + 0.03, d - 0.03, warm, round: 0))
                y += 0.38
            }
            return parts
        case .niche:
            return nicheShape(w: w, h: it.height / 1000, shelves: it.nicheShelfCount)
        case .wallCabinet where it.name == KitchenPlan.litCabinetName:
            return litCabinetShape(w: w, d: d, h: it.height / 1000)
        default:
            return nil
        }
    }

    /// A lit niche with wood shelves, in the item's own frame (metres). Drawn just in
    /// front of the wall, as the recess cannot be cut out of the wall.
    private static func nicheShape(w: Double, h: Double, shelves: Int) -> [SCNNode] {
        let dark = material(UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1))
        let wood = material(UIColor(red: 0.52, green: 0.37, blue: 0.25, alpha: 1))
        let warm = glow(UIColor(red: 1.0, green: 0.80, blue: 0.52, alpha: 1))
        let nicheBack = glow(UIColor(red: 0.62, green: 0.46, blue: 0.30, alpha: 1))
        var parts = [piece3D(w, h, 0.014, w / 2, h / 2, 0.007, nicheBack, round: 0),
                     piece3D(0.025, h, 0.03, 0.0125, h / 2, 0.015, dark, round: 0),
                     piece3D(0.025, h, 0.03, w - 0.0125, h / 2, 0.015, dark, round: 0),
                     piece3D(w, 0.025, 0.03, w / 2, 0.0125, 0.015, dark, round: 0),
                     piece3D(w, 0.025, 0.03, w / 2, h - 0.0125, 0.015, dark, round: 0)]
        for k in 0..<max(0, shelves) {
            let y = 0.3 + 0.32 * Double(k)
            parts.append(piece3D(max(0.01, w - 0.05), 0.016, 0.022, w / 2, y + 0.008, 0.015, wood, round: 0))
        }
        parts.append(piece3D(max(0.01, w - 0.06), 0.01, 0.008, w / 2, h - 0.035, 0.006, warm, round: 0))
        return parts
    }

    /// The lit glass cabinet above the toilet, in the item's own frame (metres).
    private static func litCabinetShape(w: Double, d: Double, h: Double) -> [SCNNode] {
        let dark = material(UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1))
        let wood = material(UIColor(red: 0.52, green: 0.37, blue: 0.25, alpha: 1))
        let warm = glow(UIColor(red: 1.0, green: 0.80, blue: 0.52, alpha: 1))
        let glass = material(UIColor(red: 0.78, green: 0.88, blue: 0.92, alpha: 1), alpha: 0.25)
        var parts = [piece3D(w, h, d, w / 2, h / 2, d / 2, dark, round: 0.002),
                     piece3D(w - 0.05, h - 0.05, 0.006, w / 2, h / 2, d - 0.002, glass, round: 0),
                     piece3D(0.014, h - 0.05, 0.008, w / 2, h / 2, d + 0.002, dark, round: 0)]
        var y = 0.3
        while y < h - 0.15 {
            parts.append(piece3D(w - 0.04, 0.016, d - 0.02, w / 2, y + 0.008, d / 2, wood, round: 0))
            parts.append(piece3D(w - 0.06, 0.008, 0.008, w / 2, y + 0.022, 0.024, warm, round: 0))
            y += 0.3
        }
        return parts
    }

    /// Niches, towel rail, blinds, wood panels and the lit glass cabinet of the modern bathroom,
    /// placed from the laid-out fixtures so they follow the measured room.
    private static func modernDetails(_ plan: KitchenPlan) -> [SCNNode] {
        guard let vanity = plan.items.first(where: { $0.kind == .vanity && $0.name == "Floating vanity" }), let vw = vanity.wall,
              let toilet = plan.items.first(where: { $0.kind == .toilet }),
              let shower = plan.items.first(where: { $0.kind == .shower }), let sw = shower.wall,
              vw >= 0, vw < plan.wallCount, sw >= 0, sw < plan.wallCount else { return [] }
        let dark = material(UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1))
        let wood = material(UIColor(red: 0.52, green: 0.37, blue: 0.25, alpha: 1))
        let warm = glow(UIColor(red: 1.0, green: 0.80, blue: 0.52, alpha: 1))
        let nicheBack = glow(UIColor(red: 0.62, green: 0.46, blue: 0.30, alpha: 1))
        let white = material(UIColor(white: 0.95, alpha: 1))
        let glass = material(UIColor(red: 0.78, green: 0.88, blue: 0.92, alpha: 1), alpha: 0.25)
        let blind = material(UIColor(white: 0.22, alpha: 1))
        let ceiling = plan.ceiling
        let entrance = (sw + 2) % 4
        var nodes: [SCNNode] = []

        func span(_ it: KItem, on wall: Int) -> (Double, Double) {
            let f = plan.frame(wall)
            let xs = plan.footprint(it).map { f.along($0) }
            return (xs.min() ?? 0, xs.max() ?? 0)
        }
        func box(_ wall: Int, _ a: Double, _ b: Double, out: Double, thick: Double, bottom: Double, top: Double, _ m: SCNMaterial) {
            guard b - a > 1, top - bottom > 1 else { return }
            let f = plan.frame(wall)
            nodes.append(slab(start: f.point(a, 0), axis: f.axis, normal: f.normal, along: b - a,
                              thick: thick, up: top - bottom, out: out, bottom: bottom, m))
        }
        /// True when a door, passage or window takes up this part of the wall.
        func busy(_ wall: Int, _ a: Double, _ b: Double, bottom: Double, top: Double) -> Bool {
            plan.openings.contains { o in
                o.wall == wall && a < o.offset + o.width + 30 && o.offset - 30 < b
                    && bottom < o.sill + o.height + 30 && o.sill - 30 < top
            }
        }
        /// A tall lit niche with wood shelves, standing just in front of the wall.
        func niche(_ wall: Int, _ a: Double, _ b: Double, bottom: Double, top: Double) {
            box(wall, a, b, out: 0, thick: 14, bottom: bottom, top: top, nicheBack)
            box(wall, a, a + 25, out: 0, thick: 30, bottom: bottom, top: top, dark)
            box(wall, b - 25, b, out: 0, thick: 30, bottom: bottom, top: top, dark)
            box(wall, a, b, out: 0, thick: 30, bottom: bottom, top: bottom + 25, dark)
            box(wall, a, b, out: 0, thick: 30, bottom: top - 25, top: top, dark)
            var y = bottom + 300
            while y < top - 200 {
                box(wall, a + 25, b - 25, out: 4, thick: 22, bottom: y, top: y + 16, wood)
                y += 320
            }
            box(wall, a + 30, b - 30, out: 2, thick: 8, bottom: top - 40, top: top - 30, warm)
        }

        let len = plan.wallLength(vw)
        let v = span(vanity, on: vw), t = span(toilet, on: vw)
        let entranceAtLeft = plan.neighbour(of: vw, atLeft: true)?.wall == entrance
        // Where the shower screen meets the vanity wall: the front edge of the
        // shower's footprint. The shower's span on this wall runs from the screen
        // back to the shower wall, so its end toward the entrance is the screen.
        let screen = span(shower, on: vw)
        let screenAt = plan.showerGlassMeets(wall: vw) ?? (entranceAtLeft ? screen.0 : screen.1)
        let toiletFar = entranceAtLeft ? t.1 : t.0
        let vanityFar = entranceAtLeft ? v.1 : v.0

        // Rooms laid out before niches and the lit cabinet became items still get them drawn here.
        let nichesAreItems = plan.items.contains { $0.kind == .niche }
        let cabinetIsItem = plan.items.contains { $0.kind == .wallCabinet && $0.name == KitchenPlan.litCabinetName }

        // Lit glass cabinet above the toilet, beside the mirror, as in the video.
        let cabW = 500.0, cabBottom = 1250.0, cabTop = min(2250, ceiling - 100)
        let cabA = entranceAtLeft ? vanityFar + 20 : vanityFar - 20 - cabW
        let cabB = cabA + cabW
        if !cabinetIsItem, cabTop > cabBottom + 300, cabA > 0, cabB < len, !busy(vw, cabA, cabB, bottom: cabBottom, top: cabTop),
           !plan.wallSpanCrossesShowerGlass(wall: vw, a: cabA, b: cabB, depth: 180) {
            box(vw, cabA, cabB, out: 0, thick: 180, bottom: cabBottom, top: cabTop, dark)
            box(vw, cabA + 25, cabB - 25, out: 176, thick: 6, bottom: cabBottom + 25, top: cabTop - 25, glass)
            box(vw, (cabA + cabB) / 2 - 7, (cabA + cabB) / 2 + 7, out: 178, thick: 8, bottom: cabBottom + 25, top: cabTop - 25, dark)
            var y = cabBottom + 300
            while y < cabTop - 150 {
                box(vw, cabA + 20, cabB - 20, out: 10, thick: 160, bottom: y, top: y + 16, wood)
                box(vw, cabA + 30, cabB - 30, out: 20, thick: 8, bottom: y + 18, top: y + 26, warm)
                y += 300
            }
        }

        // Lit niche on the vanity wall between the toilet and the shower screen.
        let gapA = min(toiletFar, screenAt), gapB = max(toiletFar, screenAt)
        let nicheTop = min(2200, ceiling - 150)
        if gapB - gapA >= 420 {
            let mid = (gapA + gapB) / 2
            if !nichesAreItems, !busy(vw, mid - 180, mid + 180, bottom: 900, top: nicheTop),
               !plan.wallSpanCrossesShowerGlass(wall: vw, a: mid - 180, b: mid + 180, depth: 30) {
                niche(vw, mid - 180, mid + 180, bottom: 900, top: nicheTop)
            }
        }

        // The other long wall: a lit niche in the shower, a towel rail, and wood panels by the entrance.
        if let other = (0..<plan.wallCount).first(where: { $0 != vw && $0 != sw && $0 != entrance }) {
            let olen = plan.wallLength(other)
            let oLeftIsEntrance = plan.neighbour(of: other, atLeft: true)?.wall == entrance
            func oOffset(_ a: Double, _ width: Double) -> Double { oLeftIsEntrance ? a : olen - a - width }
            // Middle of the shower's depth, at the shower end.
            let nicheFrom = max(200, shower.depth / 2 - 180)
            let nicheA = oOffset(olen - nicheFrom - 360, 360)
            if !nichesAreItems, olen - shower.depth > 0, !busy(other, nicheA, nicheA + 360, bottom: 900, top: nicheTop),
               !plan.wallSpanCrossesShowerGlass(wall: other, a: nicheA, b: nicheA + 360, depth: 30) {
                niche(other, nicheA, nicheA + 360, bottom: 900, top: nicheTop)
            }
            // Towel rail: three black bars with a white towel, level with the toilet.
            let of = plan.frame(other)
            let txs = plan.footprint(toilet).map { of.along($0) }
            let toiletMid = ((txs.min() ?? 0) + (txs.max() ?? 0)) / 2
            let railA = min(max(0, toiletMid - 300), max(0, olen - 600))
            if !busy(other, railA, railA + 600, bottom: 900, top: 1700) {
                for y in [1500.0, 1300.0, 1100.0] {
                    box(other, railA, railA + 600, out: 60, thick: 18, bottom: y, top: y + 18, dark)
                }
                box(other, railA + 80, railA + 520, out: 50, thick: 30, bottom: 1120, top: 1500, white)
            }
            // Vertical wood panels on the entrance end of this wall, unless the tall cabinet is there.
            let panelW = min(700.0, olen * 0.3)
            let panelA = oOffset(0, panelW)
            let cabinetThere = plan.items.contains { $0.kind == .tall && $0.wall == other }
            if !cabinetThere, !busy(other, panelA, panelA + panelW, bottom: 0, top: ceiling) {
                var x = panelA
                while x < panelA + panelW - 10 {
                    box(other, x, x + 50, out: 0, thick: 18, bottom: 0, top: ceiling, wood)
                    x += 80
                }
            }
        }

        // Dark horizontal blinds in every window.
        for o in plan.openings where o.kind == .window && o.wall >= 0 && o.wall < plan.wallCount {
            let top = min(ceiling, o.sill + o.height)
            var y = o.sill + 20
            while y < top - 10 {
                box(o.wall, o.offset + 5, o.offset + o.width - 5, out: 5, thick: 12, bottom: y, top: y + 14, blind)
                y += 45
            }
        }
        return nodes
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
        if showcase, let at = Self.stage(scene, eye, plan) {
            context.coordinator.seenFrom = at.from
            view.defaultCameraController.target = at.target
            view.backgroundColor = UIColor(white: 0.94, alpha: 1)
            view.autoenablesDefaultLighting = false
        }
        view.scene = scene
        context.coordinator.onTap = onTap
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        Self.rebuild(context.coordinator, plan, selected, opened: opened)
        let pad = StretchPad(frame: view.bounds)
        pad.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pad.isHidden = true
        pad.room = view
        view.addSubview(pad)
        context.coordinator.pad = pad
        update(view, context.coordinator)
        return view
    }

    /// Puts the eye in front of what is made to measure, as somebody stands in the room, with a lamp over its shoulder and
    /// light from all round, so a colour reads as it was chosen. nil when there is nothing made.
    fileprivate static func stage(_ scene: SCNScene, _ eye: SCNNode, _ plan: KitchenPlan) -> (from: P2, target: SCNVector3)? {
        var spots: [P2] = [], way = P2(0, 0)
        for it in plan.madePieces {
            spots += plan.outline(of: it)
            if let w = it.wall, w >= 0, w < plan.wallCount { way += plan.frame(w).normal }
            if let c = it.corner, let w = it.wall, c.length > 0 { way += plan.frame(w).axis * (c.atLeft ? 1 : -1) * 0.8 }
        }
        guard let first = spots.first else { return nil }
        if simd_length(way) < 0.2 { way = bounds(plan).centre * 1000 - first }
        let to = simd_length(way) > 1 ? simd_normalize(way) : P2(0, 1), side = P2(-to.y, to.x)
        let across = spots.map { simd_dot($0, side) }, ahead = spots.map { simd_dot($0, to) }
        guard let a = across.min(), let b = across.max(), let near = ahead.max(), let back = ahead.min() else { return nil }
        let middle: P2 = side * ((a + b) / 2) + to * ((near + back) / 2)
        let tall = plan.madePieces.map(\.top).max() ?? 900
        let far = max((b - a) * 0.72, tall * 1.15, 1700)
        let shift: Double = (a + b) / 2 - (b - a) * 0.12
        let straight: P2 = side * shift + to * (near + far)
        let from = plan.clearView(of: middle, from: straight)
        let target = SCNVector3(Float(middle.x / 1000), Float(min(tall * 0.52, 1150) / 1000), Float(middle.y / 1000))
        eye.position = SCNVector3(Float(from.x / 1000), 1.62, Float(from.y / 1000))
        // With the floor level, whatever way the eye looked before.
        eye.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        eye.camera?.fieldOfView = 52
        // Its dark halos hide the colours this view is for. Two lamps give the depth.
        eye.camera?.screenSpaceAmbientOcclusionIntensity = 0

        let all = SCNLight()
        all.type = .ambient
        all.intensity = 470
        let allNode = SCNNode()
        allNode.light = all
        scene.rootNode.addChildNode(allNode)
        let lamp = SCNLight()
        lamp.type = .directional
        lamp.intensity = 520
        lamp.castsShadow = true
        lamp.shadowMode = .forward
        lamp.shadowSampleCount = 12
        lamp.shadowRadius = 9
        lamp.shadowMapSize = CGSize(width: 2048, height: 2048)
        lamp.shadowColor = UIColor(white: 0, alpha: 0.32)
        lamp.orthographicScale = 4
        lamp.automaticallyAdjustsShadowProjection = true
        let lampNode = SCNNode(), high = from + side * 900
        lampNode.light = lamp
        lampNode.position = SCNVector3(Float(high.x / 1000), 3.6, Float(high.y / 1000))
        lampNode.look(at: target)
        scene.rootNode.addChildNode(lampNode)
        let soft = SCNLight()
        soft.type = .directional
        soft.intensity = 210
        let softNode = SCNNode(), other = from - side * 2200
        softNode.light = soft
        softNode.position = SCNVector3(Float(other.x / 1000), 2.0, Float(other.y / 1000))
        softNode.look(at: target)
        scene.rootNode.addChildNode(softNode)
        return (from, target)
    }

    func updateUIView(_ view: SCNView, context: Context) { update(view, context.coordinator) }

    private func update(_ view: SCNView, _ c: Coordinator) {
        c.onTap = onTap
        let item = hold.flatMap { h in plan.items.first { $0.id == h.item } }
        let was = c.holding, before = c.seenFrom
        c.holding = item != nil
        if c.holding != was || (c.holding && item?.wall != c.facing) { face(item, view, c) }
        // What is held shows its own colours: the lines round it say that it is picked.
        let picked = c.holding ? nil : selected
        // Seen from somewhere else, other walls are in the way.
        let same = c.holding == was && c.seenFrom == before && c.picked == picked && c.opened == opened
        if same, let hold, hold.live, let shown = c.shown, Self.onlyDiffers(hold.item, shown, plan) {
            Self.replace(hold.item, in: c, plan)
        } else if !same || c.shown != plan || (c.partly && hold?.live != true) {
            Self.rebuild(c, plan, picked, opened: opened)
        }
        c.pad?.isHidden = !c.holding
        if let pad = c.pad, let hold, c.holding {
            pad.onPhase = hold.onPhase
            pad.onLayout = { [weak view, weak c] in
                // Its size is only known once it is on the screen.
                guard let view, let c, c.holding, !hold.live, c.fittedTo != view.bounds.size else { return }
                face(item, view, c)
            }
            pad.onTap = { [weak view, weak c] at in
                guard let view, let c else { return }
                hold.onTap(c.item(at: at, in: view))
            }
            pad.show(plan, hold)
        }
    }

    /// Whether two plans are the same but for this item.
    private static func onlyDiffers(_ id: UUID, _ a: KitchenPlan, _ b: KitchenPlan) -> Bool {
        guard a.items.count == b.items.count, let i = a.items.firstIndex(where: { $0.id == id }), b.items[i].id == id else { return false }
        var c = a
        c.items[i] = b.items[i]
        return c == b
    }

    /// Goes to stand in front of the item's wall, a little to one side so its depth shows, or back to where the person was.
    private func face(_ item: KItem?, _ view: SCNView, _ c: Coordinator) {
        view.allowsCameraControl = item == nil
        guard let item, let w = item.wall, w >= 0, w < plan.wallCount, let scene = view.scene else {
            c.facing = nil
            c.seenFrom = nil
            if let eye = c.ownEye { view.pointOfView = eye }
            c.ownEye = nil
            return
        }
        if c.ownEye == nil { c.ownEye = view.pointOfView }
        c.facing = w
        c.fittedTo = view.bounds.size
        let f = plan.frame(w), middle = min(max(item.offset + item.width / 2, 0), f.length)
        let size = view.bounds.size, shape = size.height > 1 ? Double(size.width / size.height) : 0.9
        // All of the wall's height, and about 2.2 m of its length, or more for something wider.
        let tall = max(plan.ceiling, item.top) + 250, wide = max(2200, item.width + 900)
        let half = tan(24 * Double.pi / 180)
        let far = max(tall / 2 / half, wide / 2 / (half * max(shape, 0.3))) + item.gap + item.depth
        // From the side with more room.
        let aside = (middle > f.length / 2 ? -1.0 : 1.0) * far * 0.34
        let from = f.point(middle + aside, far)
        let eye = c.frontEye ?? SCNNode()
        if c.frontEye == nil {
            let camera = SCNCamera()
            camera.zNear = 0.05
            camera.zFar = 100
            camera.fieldOfView = 48
            eye.camera = camera
            scene.rootNode.addChildNode(eye)
            c.frontEye = eye
        }
        let target = f.point(middle, 0), up = Float((tall - 250) / 2000)
        eye.position = SCNVector3(Float(from.x / 1000), up + 0.35, Float(from.y / 1000))
        eye.look(at: SCNVector3(Float(target.x / 1000), up, Float(target.y / 1000)), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        view.pointOfView = eye
        c.seenFrom = from
    }

    /// Middle and size of the room on the floor, in metres.
    fileprivate static func bounds(_ plan: KitchenPlan) -> (centre: SIMD2<Double>, size: SIMD2<Double>) {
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

    /// An outline on the plan (mm) raised into a solid, for what is not a box.
    private static func raised(_ outline: [P2], bottom: Double, up: Double, _ mat: SCNMaterial) -> SCNNode {
        let path = UIBezierPath()
        for (i, p) in outline.enumerated() {
            let at = CGPoint(x: p.x / 1000, y: p.y / 1000)
            if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        path.close()
        let solid = SCNShape(path: path, extrusionDepth: CGFloat(up / 1000))
        solid.materials = [mat]
        let node = SCNNode(geometry: solid)
        // The outline is drawn upright; a quarter turn lays it flat, with its y along the plan's y (SceneKit's z).
        node.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        node.position = SCNVector3(0, Float((bottom + up / 2) / 1000), 0)
        return node
    }

    private static func colour(_ kind: KItemKind) -> UIColor {
        switch kind {
        case .base, .filler, .tall, .island, .wallCabinet, .other, .vanity, .niche, .closet, .shelving, .media, .desk:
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

    /// One item at its real size and place, its nodes named after it so it can be taken out again.
    private static func add(_ it: KItem, to c: Coordinator, _ plan: KitchenPlan, _ selected: UUID?, solid: Bool, opened: Bool, top: SCNMaterial) {
        let modern = plan.modernBath == true && !solid, counterUp = solid ? 40 : plan.cabinetStyle.safe.worktop
        let isPicked = it.id == selected
        let mat = material(isPicked ? UIColor.systemTeal : colour(it.kind), alpha: it.kind == .shower ? 0.35 : 1)
        let fp = plan.footprint(it)
        let across = fp[1] - fp[0], outward = fp[3] - fp[0]
        let wLen = simd_length(across), dLen = simd_length(outward)
        if wLen < 1 || dLen < 1 || it.height < 1 { return }
        let axis = across / wLen, normal = outward / dLen
        let carries = it.kind.hasCounter && it.standsOnFloor && it.height > 60
        let bodyHeight = carries ? it.height - counterUp : it.height

        // An item's own frame: x along its width, y up, z out from the wall.
        func frame() -> SCNNode {
            let group = SCNNode()
            group.name = it.id.uuidString
            group.position = SCNVector3(Float(fp[0].x / 1000), Float(it.mount / 1000), Float(fp[0].y / 1000))
            group.eulerAngles = SCNVector3(0, Float(-atan2(axis.y, axis.x)), 0)
            return group
        }
        // Local z runs out from the wall only when "out" is a quarter turn clockwise from "along".
        let side: Float = simd_dot(normal, P2(-axis.y, axis.x)) >= 0 ? 1 : -1

        // A made-to-measure cabinet, board by board. The to-scale guide keeps plain boxes.
        if !solid, let parts = plan.cabinetParts(it, open: opened ? 0.94 : 0) {
            let group = frame()
            for node in ProductShapes.nodes(parts, finish: it.look?.finish ?? .steel, side: side, picked: isPicked) {
                group.addChildNode(node)
            }
            c.world.addChildNode(group)
            return
        }

        if let shape = plan.cornerShape(it) {
            // One piece round the corner: its outline from above, raised to its height.
            let body = raised(shape.outline, bottom: it.mount, up: bodyHeight, mat)
            body.name = it.id.uuidString
            c.world.addChildNode(body)
            if carries, let over = plan.cornerShape(it, overhang: 20) {
                let counter = raised(over.outline, bottom: it.mount + bodyHeight, up: counterUp, isPicked ? mat : top)
                counter.name = it.id.uuidString
                c.world.addChildNode(counter)
            }
            return
        }

        // A store product whose 3D model has been made is shown as that model, at its published size.
        if !solid, let sku = ProductModels.sku(of: it) {
            ProductModels.shared.watch(c) { [weak c] arrived in
                guard let c else { return false }
                if let plan = c.shown, plan.items.contains(where: { ProductModels.sku(of: $0) == arrived }) {
                    rebuild(c, plan, c.picked, finished: c.finished, opened: c.opened)
                }
                return true
            }
            if let model = ProductModels.shared.placed(sku, width: wLen / 1000, depth: dLen / 1000,
                                                       height: it.height / 1000, outward: side) {
                let group = frame()
                group.addChildNode(model)
                if isPicked {
                    let halo = SCNBox(width: CGFloat(wLen / 1000), height: CGFloat(it.height / 1000),
                                      length: CGFloat(dLen / 1000), chamferRadius: 0)
                    halo.materials = [material(UIColor.systemTeal, alpha: 0.3)]
                    let haloNode = SCNNode(geometry: halo)
                    haloNode.position = SCNVector3(Float(wLen / 2000), Float(it.height / 2000), side * Float(dLen / 2000))
                    group.addChildNode(haloNode)
                }
                c.world.addChildNode(group)
                return
            }
        }

        // A known product in its own shape. The to-scale guide keeps plain boxes: its picture copies the real photo.
        if !solid, let parts = it.productParts {
            let group = frame()
            for node in ProductShapes.nodes(parts, finish: it.look?.finish ?? .steel, side: side, picked: isPicked) {
                group.addChildNode(node)
            }
            c.world.addChildNode(group)
            return
        }

        if !modern, it.kind == .niche {
            let group = frame()
            for part in nicheShape(w: wLen / 1000, h: it.height / 1000, shelves: it.nicheShelfCount) {
                part.position.z *= side
                group.addChildNode(part)
            }
            c.world.addChildNode(group)
            return
        }

        // The modern bathroom's own look: floating vanity with shelf and mirror, wall-hung
        // toilet without a tank, black-framed glass screen, glass cabinet.
        if modern, let parts = modernShape(it, w: wLen / 1000, d: dLen / 1000, mirrorOverWindow: mirrorOverWindow(it, in: plan)) {
            let group = frame()
            for part in parts {
                part.position.z *= side
                group.addChildNode(part)
            }
            c.world.addChildNode(group)
            return
        }

        // Toilets, tubs and showers in their own shape. The to-scale guide keeps plain boxes.
        let fixture = material(isPicked ? UIColor.systemTeal : UIColor(white: 0.96, alpha: 1))
        if !solid, let parts = shape(it.kind, w: wLen / 1000, d: dLen / 1000, h: it.height / 1000, mat: fixture) {
            let group = frame()
            for part in parts {
                part.position.z *= side
                group.addChildNode(part)
            }
            c.world.addChildNode(group)
            return
        }

        let body = slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen,
                        up: bodyHeight, out: 0, bottom: it.mount, mat)
        body.name = it.id.uuidString
        c.world.addChildNode(body)
        if carries {
            let counter = slab(start: fp[0], axis: axis, normal: normal, along: wLen, thick: dLen + 20,
                               up: counterUp, out: 0, bottom: it.mount + bodyHeight, isPicked ? mat : top)
            counter.name = it.id.uuidString
            c.world.addChildNode(counter)
        }
    }

    /// The same room with one item changed, as while a finger moves it: only that item is drawn again.
    fileprivate static func replace(_ id: UUID, in c: Coordinator, _ plan: KitchenPlan) {
        guard let it = plan.items.first(where: { $0.id == id }) else { return }
        for node in c.world.childNodes where node.name == id.uuidString || node.name == airName(id) { node.removeFromParentNode() }
        let top = plan.roomFinishing.topTint.map(ProductShapes.surface) ?? material(UIColor(white: 0.93, alpha: 1))
        add(it, to: c, plan, c.picked, solid: false, opened: c.opened, top: top)
        if c.holding { addAir(it, to: c, plan) }
        c.shown = plan
        c.partly = true
    }

    /// Not an item's own name, so a tap goes through the air to what is behind it.
    private static func airName(_ id: UUID) -> String { "air " + id.uuidString }

    /// The air a fridge needs over it and beside it, as a pale blue space.
    private static func addAir(_ it: KItem, to c: Coordinator, _ plan: KitchenPlan) {
        guard let air = it.air, let w = it.wall, w >= 0, w < plan.wallCount else { return }
        let blue = material(UIColor(red: 0.35, green: 0.70, blue: 1, alpha: 1), alpha: 0.28)
        let f = plan.frame(w), deep = it.gap + it.depth
        func space(_ a: Double, _ along: Double, _ up: Double, _ bottom: Double) {
            let node = slab(start: f.point(a, 0), axis: f.axis, normal: f.normal, along: along, thick: deep, up: up, out: 0, bottom: bottom, blue)
            node.name = airName(it.id)
            c.world.addChildNode(node)
        }
        if let up = air.above { space(it.offset, it.width, up, it.top) }
        if let side = air.beside {
            for a in [it.offset - side, it.offset + it.width] { space(a, side, it.height, it.mount) }
        }
    }

    fileprivate static func rebuild(_ c: Coordinator, _ plan: KitchenPlan, _ selected: UUID?, solid: Bool = false, finished: Bool = false, opened: Bool = false) {
        c.shown = plan
        c.partly = false
        c.opened = opened
        c.picked = selected
        c.finished = finished
        for child in c.world.childNodes { child.removeFromParentNode() }
        guard plan.wallCount >= 1 else { return }

        // Floor: a thin slab under the room's bounding box.
        let box = bounds(plan)
        let floor = SCNBox(width: CGFloat(box.size.x + 0.4), height: 0.02, length: CGFloat(box.size.y + 0.4), chamferRadius: 0)
        let modern = plan.modernBath == true && !solid
        // The modern bathroom's floor is the light stone of the reference video.
        let plainFloor = modern ? material(UIColor(red: 0.88, green: 0.86, blue: 0.82, alpha: 1))
            : c.seenFrom != nil ? material(UIColor(red: 0.74, green: 0.71, blue: 0.67, alpha: 1))
            : material(UIColor(white: finished ? 0.72 : 0.55, alpha: 1))
        floor.materials = [plainFloor]
        if finished, let laid = tiles(plan.floorTile, across: (box.size.x + 0.4) * 1000, up: (box.size.y + 0.4) * 1000, for: c) {
            // A box's faces run front, right, back, left, top, bottom.
            floor.materials = [plainFloor, plainFloor, plainFloor, plainFloor, laid, plainFloor]
        }
        let floorNode = SCNNode(geometry: floor)
        floorNode.name = "floor"
        floorNode.position = SCNVector3(Float(box.centre.x), -0.01, Float(box.centre.y))
        c.world.addChildNode(floorNode)
        if finished {
            let lid = SCNBox(width: CGFloat(box.size.x + 0.4), height: 0.02, length: CGFloat(box.size.y + 0.4), chamferRadius: 0)
            lid.materials = [material(UIColor(white: 0.97, alpha: 1))]
            let lidNode = SCNNode(geometry: lid)
            lidNode.position = SCNVector3(Float(box.centre.x), Float(plan.ceiling / 1000) + 0.01, Float(box.centre.y))
            c.world.addChildNode(lidNode)
        }

        // Walls, built from pieces so doors, passages and windows are real holes.
        let wallMat = material(UIColor(white: finished || c.seenFrom != nil ? 0.93 : 0.86, alpha: 1), alpha: solid || finished || c.seenFrom != nil ? 1 : 0.55)
        // Two-tone walls: light grey below, dusty pink above, meeting at about 120 cm.
        let wallAlpha: CGFloat = solid || finished ? 1 : 0.55
        let lowerWall = material(UIColor(red: 0.80, green: 0.80, blue: 0.78, alpha: 1), alpha: wallAlpha)
        let upperWall = material(UIColor(red: 0.66, green: 0.52, blue: 0.48, alpha: 1), alpha: wallAlpha)
        let band = 1200.0
        let glass = material(UIColor(red: 0.55, green: 0.80, blue: 0.95, alpha: 1), alpha: 0.35)
        let thick = 100.0
        for w in 0..<plan.wallCount {
            let f = plan.frame(w)
            // Seen from behind, a wall would hide the room.
            if let eye = c.seenFrom, f.out(eye) < 50 { continue }
            let holes = plan.openings.filter { $0.wall == w }.sorted { $0.offset < $1.offset }
            var x = 0.0
            func piece(_ from: Double, _ to: Double, _ bottom: Double, _ top: Double, _ mat: SCNMaterial) {
                let a = max(0, from), b = min(f.length, to)
                if b - a < 1 || top - bottom < 1 { return }
                let node = slab(start: f.point(a, 0), axis: f.axis, normal: f.normal, along: b - a,
                                thick: thick, up: top - bottom, out: -thick, bottom: bottom, mat)
                // The wall tile, up to the height it is laid to.
                if finished, mat === wallMat, plan.wallTile != nil {
                    let cut = plan.tiledHeight
                    if bottom < cut - 1, top > cut + 1 {
                        piece(from, to, bottom, cut, mat)
                        piece(from, to, cut, top, mat)
                        return
                    }
                    if top <= cut + 1, let laid = tiles(plan.wallTile, across: b - a, up: top - bottom, for: c) {
                        node.geometry?.materials = [laid, mat, laid, mat, mat, mat]
                    }
                }
                // A wall tile the person chose stays; the paint is for walls without one.
                let tiled = finished && plan.wallTile != nil && top <= plan.tiledHeight + 1
                if modern, mat === wallMat, !tiled {
                    if bottom < band - 1, top > band + 1 {
                        piece(from, to, bottom, band, mat)
                        piece(from, to, band, top, mat)
                        return
                    }
                    node.geometry?.materials = Array(repeating: top <= band + 1 ? lowerWall : upperWall, count: 6)
                }
                c.world.addChildNode(node)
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
        let top = (solid ? nil : plan.roomFinishing.topTint).map(ProductShapes.surface) ?? material(UIColor(white: 0.93, alpha: 1))
        for it in plan.items {
            // What stands on a wall behind the eye would hide the one it looks at.
            if c.holding, let eye = c.seenFrom, let w = it.wall, w >= 0, w < plan.wallCount, plan.frame(w).out(eye) < 50 { continue }
            add(it, to: c, plan, selected, solid: solid, opened: opened, top: top)
        }
        if c.holding { for it in plan.items { addAir(it, to: c, plan) } }
        // A narrow gap between two cabinets: the worktop runs over it, and a strip closes it.
        if !solid {
            let s = plan.cabinetStyle.safe, wood = plan.roomFinishing.frontTint.map(ProductShapes.surface) ?? material(UIColor(red: 0.83, green: 0.70, blue: 0.50, alpha: 1))
            let kickMat = material(UIColor(white: 0.1, alpha: 1))
            for gap in plan.gaps {
                let f = plan.frame(gap.wall), start = f.point(gap.span.a, 0), under = gap.bottom + gap.height - (gap.worktop ? s.worktop : 0)
                if gap.worktop, s.worktop > 0 {
                    c.world.addChildNode(slab(start: start, axis: f.axis, normal: f.normal, along: gap.span.length, thick: gap.depth + s.overhang,
                                              up: s.worktop, out: gap.out, bottom: under, top))
                }
                c.world.addChildNode(slab(start: start, axis: f.axis, normal: f.normal, along: gap.span.length, thick: s.front,
                                          up: max(1, under - gap.bottom - s.kickHeight - 3), out: gap.out + gap.depth - s.front, bottom: gap.bottom + s.kickHeight, wood))
                if gap.bottom < 1, s.kickHeight > 1 {
                    c.world.addChildNode(slab(start: start, axis: f.axis, normal: f.normal, along: gap.span.length, thick: s.board,
                                              up: s.kickHeight, out: gap.out + gap.depth - s.kickRecess - s.board, bottom: 0, kickMat))
                }
            }
        }
        if modern {
            for node in modernDetails(plan) { c.world.addChildNode(node) }
        }
    }
}

/// The finished room seen from inside at eye height: solid walls, a ceiling,
/// the chosen tiles laid at their real size and every item where the plan has
/// it. Drag to look round, tap the floor to walk there.
struct WalkView: UIViewRepresentable {
    let plan: KitchenPlan
    /// Where the eye stands, in plan millimetres.
    @Binding var spot: P2
    /// The way it looks, in degrees: 0 along the plan's x, growing clockwise as the plan is drawn.
    @Binding var heading: Double

    final class Walker: NSObject {
        let holder = Room3DView.Coordinator()
        let eye = SCNNode()
        var parent: WalkView
        /// Looking up (+) or down (-), in radians.
        var pitch = -0.10
        private var headingAtStart = 0.0
        private var pitchAtStart = 0.0
        private var placed: P2?

        init(_ parent: WalkView) { self.parent = parent }

        func place() {
            let a = parent.heading * Double.pi / 180
            let at = SCNVector3(Float(parent.spot.x / 1000), 1.5, Float(parent.spot.y / 1000))
            let to = SCNVector3(at.x + Float(cos(a) * cos(pitch)), at.y + Float(sin(pitch)), at.z + Float(sin(a) * cos(pitch)))
            // A step glides; a look follows the finger at once.
            let step = placed != nil && placed != parent.spot
            placed = parent.spot
            SCNTransaction.begin()
            SCNTransaction.animationDuration = step ? 0.35 : 0
            eye.position = at
            eye.look(at: to)
            SCNTransaction.commit()
        }

        @objc func dragged(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            if gesture.state == .began {
                headingAtStart = parent.heading
                pitchAtStart = pitch
            }
            let moved = gesture.translation(in: view)
            let width = max(Double(view.bounds.width), 1)
            // Pulling the picture to the right turns the eye to the left.
            pitch = min(0.6, max(-0.6, pitchAtStart + Double(moved.y) / width * 1.2))
            parent.heading = headingAtStart - Double(moved.x) / width * 100
            place()
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            guard let floor = hits.first(where: { $0.node.name == "floor" }) else { return }
            let there = P2(Double(floor.worldCoordinates.x) * 1000, Double(floor.worldCoordinates.z) * 1000)
            if parent.plan.canStand(there) { parent.spot = there }
        }
    }

    func makeCoordinator() -> Walker { Walker(self) }

    func makeUIView(context: Context) -> SCNView {
        let walker = context.coordinator
        let view = SCNView()
        let sky = UIColor(red: 0.80, green: 0.89, blue: 0.97, alpha: 1)
        view.backgroundColor = sky
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        scene.background.contents = sky
        scene.rootNode.addChildNode(walker.holder.world)

        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = 100
        camera.fieldOfView = 68
        camera.screenSpaceAmbientOcclusionIntensity = 1.0
        camera.screenSpaceAmbientOcclusionRadius = 0.4
        walker.eye.camera = camera
        scene.rootNode.addChildNode(walker.eye)

        // Soft light everywhere, and a lamp under the ceiling in the middle of the room.
        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = 620
        let fillNode = SCNNode()
        fillNode.light = fill
        scene.rootNode.addChildNode(fillNode)
        let box = Room3DView.bounds(plan)
        let lamp = SCNLight()
        lamp.type = .omni
        lamp.intensity = 480
        let lampNode = SCNNode()
        lampNode.light = lamp
        lampNode.position = SCNVector3(Float(box.centre.x), Float(max(plan.ceiling / 1000 - 0.25, 1.6)), Float(box.centre.y))
        scene.rootNode.addChildNode(lampNode)

        view.scene = scene
        view.pointOfView = walker.eye
        view.addGestureRecognizer(UIPanGestureRecognizer(target: walker, action: #selector(Walker.dragged(_:))))
        view.addGestureRecognizer(UITapGestureRecognizer(target: walker, action: #selector(Walker.tapped(_:))))
        Room3DView.rebuild(walker.holder, plan, nil, finished: true)
        walker.place()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let walker = context.coordinator
        walker.parent = self
        if walker.holder.shown != plan { Room3DView.rebuild(walker.holder, plan, nil, finished: true) }
        walker.place()
    }
}
