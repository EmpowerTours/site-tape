import Foundation
import simd

// A made-to-measure cabinet as somebody builds it: every board with its size
// and its place, the doors and how they open, the hardware, and the drawings a
// workshop needs. The 3D view, the drawings and the cut list all come from the
// same boards, so they cannot disagree. No UIKit, so Tests/main.swift checks it.
//
// Lengths are MILLIMETRES, like the rest of the plan. An item's own frame has x
// from its left edge as you face it, y up from its bottom and z out from the wall.

// MARK: how cabinets are built

/// What nobody has to measure but somebody has to choose. These are usual
/// values; the sheet names each one so the workshop can change it.
struct KCabinetStyle: Codable, Equatable {
    /// Sides, floors, shelves: melamine-faced particle board is sold in 16 mm.
    var board = 16.0
    /// Doors and drawer fronts.
    var front = 18.0
    var back = 6.0
    /// Toe kick: 10 cm high and set back 7.5 cm from the doors.
    var kickHeight = 100.0
    var kickRecess = 75.0
    var worktop = 40.0
    /// How far the worktop passes the doors.
    var overhang = 20.0
    /// Between doors.
    var gap = 3.0
    var handle = KHandleStyle.bar
    /// Materials, colours and hardware of the piece it is used for (`KitchenPlan.cabinetStyle(for:)`). Not saved with
    /// these sizes: the room and each piece keep their own choices.
    var finish = KFinishing()

    private enum CodingKeys: String, CodingKey { case board, front, back, kickHeight, kickRecess, worktop, overhang, gap, handle }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys, _ usual: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? usual }
        let usual = KCabinetStyle()
        board = read(.board, usual.board)
        front = read(.front, usual.front)
        back = read(.back, usual.back)
        kickHeight = read(.kickHeight, usual.kickHeight)
        kickRecess = read(.kickRecess, usual.kickRecess)
        worktop = read(.worktop, usual.worktop)
        overhang = read(.overhang, usual.overhang)
        gap = read(.gap, usual.gap)
        handle = (try? c.decodeIfPresent(KHandleStyle.self, forKey: .handle)) ?? .bar
    }

    /// A number still being typed ("1" on the way to "18") must not break a drawing.
    var safe: KCabinetStyle {
        var s = self
        s.board = min(max(board, 9), 40)
        s.front = min(max(front, 9), 40)
        s.back = min(max(back, 3), 25)
        s.kickHeight = min(max(kickHeight, 0), 250)
        s.kickRecess = min(max(kickRecess, 0), 150)
        s.worktop = min(max(worktop, 0), 120)
        s.overhang = min(max(overhang, 0), 100)
        s.gap = min(max(gap, 1), 10)
        return s
    }

    /// What was typed past what a cabinet can be built with, and the value the drawings and the cut list use instead.
    var limited: [String] {
        let s = safe
        let all: [(String, KeyPath<KCabinetStyle, Double>)] = [("Box board", \.board), ("Door board", \.front), ("Back board", \.back), ("Toe kick height", \.kickHeight),
                                                               ("Toe kick set back", \.kickRecess), ("Worktop thickness", \.worktop), ("Worktop past the doors", \.overhang), ("Between doors", \.gap)]
        return all.compactMap { name, at in
            let typed = self[keyPath: at], used = s[keyPath: at]
            guard abs(typed - used) > 0.01 else { return nil }
            return "\(name): the sheet uses \(cmText(used)), not \(cmText(typed)). That is the \(typed > used ? "most" : "least") it can be."
        }
    }

    /// Between the box and the back of the doors: the hinge and the bumpers.
    static let bumper = 2.0
    static let rail = 100.0
    static let post = 60.0
    /// A shelf stays this far behind the front of the box.
    static let shelfSetback = 20.0
    /// A telescopic slide takes 12.7 mm each side, and a little for fitting.
    static let slides = 26.0
    static let slideLengths = [550.0, 500, 450, 400, 350, 300, 250]
    /// The widest a shelf of ordinary board spans before it sags under dishes.
    static let shelfSpan = 800.0
    static let thickShelf = 25.0
    /// The largest sheet of board on sale: 1.83 x 2.44 m. Most shops stock 1.22 x 2.44.
    static let sheet = (long: 2440.0, wide: 1830.0)
    /// Two doors that meet in an inside corner start this far from it, so each clears the other's handle.
    static let cornerClear = 60.0
    /// A straight front narrower than this gets a fixed panel, not a door.
    static let narrowestDoor = 200.0
}

enum KFront: String, Codable, CaseIterable, Identifiable {
    case doors, drawerDoor, drawers, open
    var id: String { rawValue }
    var label: String {
        switch self {
        case .doors: return "Doors"
        case .drawerDoor: return "A drawer over doors"
        case .drawers: return "Three drawers"
        case .open: return "Open, no doors"
        }
    }
}

/// What the person chose for one cabinet. nil means the usual for its kind and size.
struct KCabinetBuild: Codable, Equatable {
    var front: KFront?
    var doors: Int?
    var shelves: Int?
    /// Where a single door hangs, as you face it.
    var hinge: KSide?
    // Optional, so rooms saved before these existed still load.
    /// How many drawers stand one over the other where it has drawers.
    var drawers: Int? = nil
    /// What each section of a closet, a bookcase or a TV unit holds, from left to right.
    var sections: [KSection]? = nil
    /// What a desk stands on.
    var support: KSupport? = nil
}

// MARK: a size that may still have to be measured

extension KCornerSize {
    /// The letter that stands for it on the workshop's drawings.
    var letra: String {
        switch self {
        case .along: return "A"
        case .depth: return "FA"
        case .sideAlong: return "B"
        case .sideDepth: return "FB"
        case .curve: return "R"
        case .height: return "H"
        }
    }
}

/// Centimetres with one decimal and no unit: "44.8".
func tallerCm(_ mm: Double) -> String {
    let v = mm.rounded() / 10
    return abs(v - v.rounded()) < 0.05 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
}

/// A board's size, and how it follows from the cabinet's own sizes. When one
/// of those has not been measured the sheet gives the sum and not a number.
struct KSize: Equatable {
    var mm: Double
    private var rest: Double
    private var share: [KCornerSize: Double] = [:]
    private var value: [KCornerSize: Double] = [:]
    /// Chosen by that size and not in proportion to it, as a slide's length by the depth.
    private var after: Set<KCornerSize> = []

    init(_ mm: Double) {
        self.mm = mm
        rest = mm
    }

    init(_ which: KCornerSize, _ mm: Double) {
        self.mm = mm
        rest = 0
        share = [which: 1]
        value = [which: mm]
    }

    static func picked(_ mm: Double, by size: KSize) -> KSize {
        var s = KSize(mm)
        s.after = size.after.union(size.share.keys)
        return s
    }

    private static func join(_ a: KSize, _ b: KSize, _ k: Double) -> KSize {
        var s = a
        s.mm += b.mm * k
        s.rest += b.rest * k
        for (which, n) in b.share {
            s.share[which, default: 0] += n * k
            s.value[which] = b.value[which]
        }
        s.share = s.share.filter { abs($0.value) > 1e-9 }
        s.after.formUnion(b.after)
        return s
    }

    static func + (a: KSize, b: KSize) -> KSize { join(a, b, 1) }
    static func - (a: KSize, b: KSize) -> KSize { join(a, b, -1) }
    static func + (a: KSize, b: Double) -> KSize { join(a, KSize(b), 1) }
    static func - (a: KSize, b: Double) -> KSize { join(a, KSize(b), -1) }
    static func * (a: KSize, k: Double) -> KSize { join(KSize(0), a, k) }

    func isKnown(_ missing: [KCornerSize]) -> Bool {
        !missing.contains { after.contains($0) || share[$0] != nil }
    }

    /// "44.8", or "H − 14" while the height is missing.
    func text(_ missing: [KCornerSize]) -> String {
        if isKnown(missing) { return tallerCm(mm) }
        if missing.contains(where: { after.contains($0) }) { return "POR MEDIR" }
        var plus: [String] = [], minus: [String] = [], left = rest
        for which in KCornerSize.allCases {
            guard let k = share[which] else { continue }
            guard missing.contains(which) else {
                left += k * (value[which] ?? 0)
                continue
            }
            let size = abs(k)
            var term = which.letra
            if abs(size - 1) > 1e-6 {
                let under = 1 / size
                term = abs(under - under.rounded()) < 1e-6 ? "\(term)/\(Int(under.rounded()))" : String(format: "%.2f", size) + " × " + term
            }
            if k < 0 { minus.append(term) } else { plus.append(term) }
        }
        // What is added goes first, so it reads "49.2 − R/2" and not "−R/2 + 49.2".
        if left >= 0.5 { plus.append(tallerCm(left)) } else if left <= -0.5 { minus.append(tallerCm(-left)) }
        var out = plus.joined(separator: " + ")
        for term in minus { out += out.isEmpty ? "−" + term : " − " + term }
        return out
    }
}

// MARK: boards

/// How a board moves when the cabinet is opened.
enum KMove: Equatable {
    /// Turns about an upright line at `hinge` (x, z). `along` runs from there to its free edge, `out` away from the cabinet.
    case swing(hinge: P2, along: P2, out: P2)
    case slide(out: P2, by: Double)
}

struct KPanel: Equatable {
    enum Role: String {
        case side, floor, top, rail, back, divider, post, shelf, door, drawerFront, drawerBox, kick, strip, curve
        /// A drawer's front behind a door, a desk's top and its legs.
        case innerFront, tabletop, leg
        /// Made of the doors' board, in front of the box.
        var isFront: Bool { [.door, .drawerFront, .strip, .curve].contains(self) }
    }
    enum Board: String { case carcass, front, back, thick, panel, glass, top, wood }

    var role: Role
    /// As the cut list has it.
    var name: String
    var length: KSize
    var width: KSize
    var thick: Double
    var board: Board
    /// Which edges get edge banding.
    var edges: String
    var note = ""
    /// Its place in the item's own frame.
    var lo: SIMD3<Double>
    var hi: SIMD3<Double>
    /// From above, for a board that is not a rectangle.
    var outline: [P2] = []
    var move: KMove? = nil
    /// 0 when it belongs to the front along the item's own wall, 1 to the front along the wall a corner cabinet turns onto.
    var arm = 0

    /// From above, all round it.
    var plan: [P2] {
        outline.isEmpty ? [P2(lo.x, lo.z), P2(hi.x, lo.z), P2(hi.x, hi.z), P2(lo.x, hi.z)] : outline
    }

    /// The same outline with the cabinet opened: 0 closed, 1 all the way (a right angle).
    func plan(open: Double) -> [P2] {
        guard open > 0, let move else { return plan }
        switch move {
        case .swing(let hinge, let along, let out):
            let a = open * Double.pi / 2
            return plan.map { p in
                let d = p - hinge, x = simd_dot(d, along), z = simd_dot(d, out)
                return hinge + along * (x * cos(a) - z * sin(a)) + out * (x * sin(a) + z * cos(a))
            }
        case .slide(let out, let by):
            return plan.map { $0 + out * (by * open) }
        }
    }
}

struct KHardware: Equatable {
    var name: String
    var count: Int
    var note = ""
}

/// One piece to cut: a board, or one of the pieces a framed door is put together from.
struct KCut: Equatable {
    var name: String
    var length: KSize
    var width: KSize
    var thick: Double
    var board: KPanel.Board
    var edges: String
    var note: String
}

/// One line of the cut list.
struct KCutRow: Equatable {
    var mark: String
    var name: String
    var count: Int
    var length: String
    var width: String
    var thick: Double
    var board: KPanel.Board
    /// What it is cut from, with its thickness in centimetres and its colour once there is one.
    var material: String
    var edges: String
    var note: String
    var known: Bool
}

// MARK: a drawing for the sheet

struct KDrawing: Equatable {
    enum Look { case cut, seen, front, hidden, swing, worktop, sink, wall }
    struct Shape: Equatable {
        var points: [P2]
        var closed = true
        var look: Look
    }
    /// A length written beside the line from `a` to `b`. `off` is how many lines of writing away it stands; its sign says on which side.
    struct Dim: Equatable {
        var a: P2
        var b: P2
        var text: String
        var known = true
        var off: Double
    }
    struct Note: Equatable {
        var at: P2
        var text: String
        var known = true
    }
    var title: String
    var shapes: [Shape] = []
    var dims: [Dim] = []
    var notes: [Note] = []
    /// y grows down the page, out from the wall. Otherwise y grows up from the floor.
    var fromAbove = false

    var box: (lo: P2, hi: P2) {
        var lo = P2(Double.infinity, Double.infinity), hi = P2(-Double.infinity, -Double.infinity)
        for p in shapes.flatMap(\.points) {
            lo = P2(min(lo.x, p.x), min(lo.y, p.y))
            hi = P2(max(hi.x, p.x), max(hi.y, p.y))
        }
        return shapes.isEmpty ? (P2(0, 0), P2(1, 1)) : (lo, hi)
    }
}

// MARK: the cabinet

struct KCabinet: Equatable {
    var panels: [KPanel] = []
    var hardware: [KHardware] = []
    /// For the sheet, in Spanish.
    var notes: [String] = []
    var missing: [KCornerSize]
    var style: KCabinetStyle
    /// Rods for clothes: both ends, in the item's own frame.
    var rods: [(a: SIMD3<Double>, b: SIMD3<Double>)] = []
    /// Legs in sight, where each stands from above, when it has no toe kick.
    var legs: [P2] = []
    /// What a structure like this needs somebody qualified to look at, for the sheet and for the app.
    var professional: [(es: String, en: String)] = []
    /// What was found wrong while it was put together (`buildFaults` adds what its boards show).
    var faults: [(es: String, en: String)] = []
    /// No kitchen cabinet: its drawings show every board, since some of it stands open.
    var isFurniture = false
    /// On the wall, clear of the floor.
    var hangs = false
    /// Whole width, height and depth, as x, y and z are. A corner cabinet: along its own wall, and of the part there.
    var size: SIMD3<Double>
    /// A corner cabinet's part along the other wall: how long and how deep.
    var side: P2? = nil
    /// The corner is at x = 0.
    var atLeft = true
    /// The box without worktop and toe kick, from its underside to its top.
    var bottom: Double
    var top: Double

    var isCorner: Bool { side != nil }
    var doors: [KPanel] { panels.filter { $0.role == .door } }

    /// The door a front really gets: one too small for a frame is a plain board, and a drawer never has glass.
    func doorStyle(_ p: KPanel) -> KDoorStyle {
        guard p.role == .door || p.role == .drawerFront, p.outline.isEmpty else { return .flat }
        let asked = style.finish.door.value
        let wide = p.role == .door ? p.width.mm : p.length.mm, high = p.role == .door ? p.length.mm : p.width.mm
        guard asked.hasFrame else { return asked }
        if p.role == .door { return min(wide, high) >= KDoorStyle.smallestFrame ? asked : .flat }
        return high >= 180 && wide >= KDoorStyle.smallestFrame ? .framed : .flat
    }

    /// How wide the rails of a framed front are.
    func rail(of p: KPanel) -> Double { p.role == .door ? KDoorStyle.rail : KDoorStyle.drawerRail }

    /// What one board is cut as. A framed front is five pieces: two stiles, two rails between them and a loose panel or a glass.
    func cuts(_ p: KPanel) -> [KCut] {
        let f = style.finish
        let grain = f.frontTone.value?.isWood == true && p.board == .front
        func with(_ note: String, _ more: String) -> String { note.isEmpty ? more : note + "; " + more }
        let made = doorStyle(p)
        guard made.hasFrame else {
            var note = p.note
            if grain, [.door, .strip].contains(p.role) { note = with(note, "veta a lo largo") }
            if grain, p.role == .drawerFront { note = with(note, "veta a lo ancho") }
            if made == .grooved { note = with(note, "ranuras verticales de \(tallerCm(KDoorStyle.grooveWide)) cm a cada \(tallerCm(KDoorStyle.grooveEvery)) cm") }
            return [KCut(name: p.name, length: p.length, width: p.width, thick: p.thick, board: p.board, edges: f.edges(p.board, p.edges), note: note)]
        }
        // A door is listed by its height, a drawer's front by its width.
        let high = p.role == .door ? p.length : p.width, wide = p.role == .door ? p.width : p.length
        let rail = rail(of: p), into = KDoorStyle.groove, what = p.role == .door ? "puerta" : "frente de cajón"
        let whole = "\(what) armad\(p.role == .door ? "a" : "o") de \(high.text(missing)) × \(wide.text(missing))"
        let inner = high - 2 * rail, across = wide - 2 * rail
        // Solid wood moves: its panel is cut short so it has room in the groove.
        let loose = f.frontMaterial.value == .parota ? 2 * (into - 3) : 2 * into - 1
        let edges = f.edges(.front, p.edges)
        var out = [KCut(name: "Larguero de \(what)", length: high, width: KSize(rail), thick: p.thick, board: .front, edges: edges, note: with(whole, p.note.isEmpty ? "parado" : p.note)),
                   KCut(name: "Larguero de \(what)", length: high, width: KSize(rail), thick: p.thick, board: .front, edges: edges, note: with(whole, p.note.isEmpty ? "parado" : p.note))]
        for _ in 0..<2 {
            out.append(KCut(name: "Cabezal de \(what)", length: across + 2 * into, width: KSize(rail), thick: p.thick, board: .front, edges: edges, note: with(whole, "espiga de \(tallerCm(into)) cm en cada punta")))
        }
        if made == .glass {
            out.append(KCut(name: "Vidrio de \(what)", length: inner + loose, width: across + loose, thick: KDoorStyle.glassThick, board: .glass, edges: "", note: with(whole, "cantos pulidos; medir la puerta ya armada antes de pedirlo")))
        } else {
            out.append(KCut(name: "Tablero de \(what)", length: inner + loose, width: across + loose, thick: KDoorStyle.panel, board: .panel, edges: "", note: with(whole, "suelto en la ranura, sin pegar")))
        }
        return out
    }

    /// Pieces of one name and size on one line, lettered in the order they are put together.
    var cutList: [KCutRow] {
        var rows: [KCutRow] = []
        for p in panels.flatMap(cuts) {
            let length = p.length.text(missing), width = p.width.text(missing)
            if let i = rows.firstIndex(where: { $0.name == p.name && $0.length == length && $0.width == width && $0.thick == p.thick && $0.note == p.note }) {
                rows[i].count += 1
                continue
            }
            let n = rows.count
            rows.append(KCutRow(mark: n < 26 ? String(UnicodeScalar(UInt8(97 + n))) : "\(n + 1)", name: p.name, count: 1, length: length, width: width,
                                thick: p.thick, board: p.board, material: style.finish.material(p.board, thick: p.thick), edges: p.edges, note: p.note,
                                known: p.length.isKnown(missing) && p.width.isKnown(missing)))
        }
        return rows
    }

    /// Square metres to cut of each material, without waste. Only when every size is known.
    var boardAreas: [(material: String, m2: Double)] {
        var out: [(material: String, m2: Double)] = []
        for p in panels.flatMap(cuts) {
            guard p.length.isKnown(missing), p.width.isKnown(missing) else { return [] }
            let m2 = p.length.mm * p.width.mm / 1_000_000, name = style.finish.material(p.board, thick: p.thick)
            if let i = out.firstIndex(where: { $0.material == name }) { out[i].m2 += m2 } else { out.append((name, m2)) }
        }
        return out
    }

    /// Its boards' weight, without hardware, worktop or what goes in it.
    var kilos: Double {
        panels.flatMap(cuts).reduce(0) { $0 + $1.length.mm * $1.width.mm * $1.thick * 1e-9 * style.finish.density($1.board) }
    }

    /// What one door weighs.
    func kilos(of p: KPanel) -> Double {
        cuts(p).reduce(0) { $0 + $1.length.mm * $1.width.mm * $1.thick * 1e-9 * style.finish.density($1.board) }
    }

    static func == (a: KCabinet, b: KCabinet) -> Bool {
        a.panels == b.panels && a.hardware == b.hardware && a.notes == b.notes && a.missing == b.missing && a.style == b.style && a.size == b.size
    }
}

/// Puts the boards of a cabinet together. `arm` 0 runs along the item's own
/// wall and arm 1, on a corner cabinet, along the next one; on both, "along"
/// is counted from the cabinet's left end or from the corner, and "out" from the wall.
struct KBuilder {
    let s: KCabinetStyle
    var panels: [KPanel] = []
    /// The item's width when the corner is at its right end, so everything is turned over left to right.
    var mirror: Double?

    init(_ style: KCabinetStyle, mirror: Double? = nil) {
        s = style
        self.mirror = mirror
    }

    func spot(_ arm: Int, _ along: Double, _ out: Double) -> P2 {
        let x = arm == 0 ? along : out, z = arm == 0 ? out : along
        return P2(mirror.map { $0 - x } ?? x, z)
    }

    func way(_ arm: Int, _ along: Double, _ out: Double) -> P2 { spot(arm, along, out) - spot(arm, 0, 0) }

    mutating func put(_ role: KPanel.Role, _ name: String, arm: Int = 0, along: (Double, Double), up: (Double, Double), out: (Double, Double),
                      _ length: KSize, _ width: KSize, _ thick: Double, _ board: KPanel.Board = .carcass, edges: String = "", note: String = "", move: KMove? = nil) {
        let a = spot(arm, along.0, out.0), b = spot(arm, along.1, out.1)
        panels.append(KPanel(role: role, name: name, length: length, width: width, thick: thick, board: board, edges: edges, note: note,
                             lo: SIMD3(min(a.x, b.x), up.0, min(a.y, b.y)), hi: SIMD3(max(a.x, b.x), up.1, max(a.y, b.y)), move: move, arm: arm))
    }

    /// A level or curved board given by its outline in the corner's own directions.
    mutating func shape(_ role: KPanel.Role, _ name: String, _ outline: [P2], up: (Double, Double), _ length: KSize, _ width: KSize, _ thick: Double,
                        _ board: KPanel.Board = .carcass, edges: String = "", note: String = "", move: KMove? = nil) {
        let points = outline.map { spot(0, $0.x, $0.y) }
        var lo = points[0], hi = points[0]
        for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        panels.append(KPanel(role: role, name: name, length: length, width: width, thick: thick, board: board, edges: edges, note: note,
                             lo: SIMD3(lo.x, up.0, lo.y), hi: SIMD3(hi.x, up.1, hi.y), outline: points, move: move))
    }

    /// A door on a front at `face` from its wall, from `along.0` to `along.1`. `atStart`: hung where it starts.
    mutating func door(arm: Int, along: (Double, Double), up: (Double, Double), face: Double, atStart: Bool, _ height: KSize, _ width: KSize, half: Bool, wide: Bool = false) {
        let hinge = spot(arm, atStart ? along.0 : along.1, face), run = way(arm, atStart ? 1 : -1, 0), out = way(arm, 0, 1)
        put(.door, "Puerta", arm: arm, along: along, up: up, out: (face - s.front, face), height, width, s.front, .front, edges: "4 cantos",
            note: half ? "bisagra de media cubierta" : wide ? "bisagra de cubierta total, 155°" : "bisagra de cubierta total", move: .swing(hinge: hinge, along: run, out: out))
    }

    /// Drawers one over the other, highest first. `front`: their fronts along the cabinet; `inner`: the box's clear inside there.
    /// `behind`: they stand inside, behind a door or in an open closet, with fronts of the box's own board.
    mutating func drawers(arm: Int, front: (Double, Double), inner: (Double, Double), up: (Double, Double), heights: [KSize], back: Double, box: Double, face: Double,
                          _ wide: KSize, _ clear: KSize, _ deep: KSize, behind: Bool = false) {
        let room = box - back - 10
        guard let slide = KCabinetStyle.slideLengths.first(where: { $0 <= room }) else { return }
        let length = KSize.picked(slide, by: deep), t = s.board
        var y = up.1
        for h in heights {
            let out = way(arm, 0, 1)
            let move = KMove.slide(out: out, by: slide * 0.75)
            let low = y - h.mm
            if behind {
                put(.innerFront, "Frente de cajón interior", arm: arm, along: front, up: (low, y), out: (face - t, face), wide, h, t, edges: "4 cantos", note: "con recorte de 10 × 3 cm arriba para la mano", move: move)
            } else {
                put(.drawerFront, "Frente de cajón", arm: arm, along: front, up: (low, y), out: (face - s.front, face), wide, h, s.front, .front, edges: "4 cantos", move: move)
            }
            let boxHigh = min(200, ((h.mm - 50) / 10).rounded(.down) * 10), high = KSize.picked(boxHigh, by: h)
            let a = inner.0 + KCabinetStyle.slides / 2, b = inner.1 - KCabinetStyle.slides / 2, floor = low + 25, z = (box - slide, box)
            if boxHigh >= 50, b - a > 4 * t {
                put(.drawerBox, "Costado de cajón", arm: arm, along: (a, a + t), up: (floor, floor + boxHigh), out: z, length, high, t, edges: "1 largo", move: move)
                put(.drawerBox, "Costado de cajón", arm: arm, along: (b - t, b), up: (floor, floor + boxHigh), out: z, length, high, t, edges: "1 largo", move: move)
                let across = clear - KCabinetStyle.slides - 2 * t
                put(.drawerBox, "Frente interior y trasera de cajón", arm: arm, along: (a + t, b - t), up: (floor, floor + boxHigh), out: (z.1 - t, z.1), across, high, t, edges: "1 largo", move: move)
                put(.drawerBox, "Frente interior y trasera de cajón", arm: arm, along: (a + t, b - t), up: (floor, floor + boxHigh), out: (z.0, z.0 + t), across, high, t, edges: "1 largo", move: move)
                put(.drawerBox, "Fondo de cajón", arm: arm, along: (a, b), up: (floor - s.back, floor), out: z, length, clear - KCabinetStyle.slides, s.back, .back, note: "sobrepuesto por abajo", move: move)
            }
            y = low - s.gap
        }
    }
}

extension KCabinet {
    /// Hinges for one door by its weight, as hinge makers count them (two up to 6 kg, three up to 12), and by its height.
    static func hinges(width: Double, height: Double, thick: Double, density: Double = 750) -> Int {
        hinges(width: width, height: height, kg: width * height * thick * density * 1e-9 + 0.2)
    }

    static func hinges(width: Double, height: Double, kg: Double) -> Int {
        var n = kg <= 6 ? 2 : kg <= 12 ? 3 : kg <= 17 ? 4 : 5
        if width > 600 { n += 1 }
        if height > 900 { n = max(n, 3) }
        if height > 1600 { n = max(n, 4) }
        return n
    }

    static let sharedNote = "Dos puertas cuelgan de la misma división: poner las bisagras de una 3.2 cm más arriba, para que los tornillos de sus placas no se encuentren dentro del tablero"

    /// Whether two doors hang back to back on one upright.
    var sharesDivision: Bool {
        let at = doors.compactMap { d -> P2? in if case .swing(let hinge, _, _)? = d.move { return hinge } else { return nil } }
        return at.indices.contains { i in at[(i + 1)...].contains { simd_distance($0, at[i]) < 2 * KCabinetStyle().board } }
    }

    /// From the door's edge to the middle of the hinge's cup, for those two on a 0 mm plate. Their sheets give how far the door
    /// covers the side as a fixed 11 mm, or 1.5 mm for the half one, plus what is left between the cup and the edge, which may
    /// be 3 to 7 mm. nil when this board needs another plate, and for a hinge whose sheet was not read.
    static func cupCentre(half: Bool, style s: KCabinetStyle, hinge other: KHinge? = nil) -> Double? {
        let hinge = other ?? s.finish.hinge.value
        // A shop's own brand gives no sizes: another maker's must not stand in for them.
        let part = s.finish.hingePart(half: half)
        if part.plate == nil, hinge == s.finish.hinge.value { return part.shop?.centre }
        guard hinge != .wide || !half else { return nil }
        let covers = (half ? s.board / 2 : s.board) - s.gap / 2, edge = covers - (half ? 1.5 : 11)
        return hinge.edge.contains(edge) ? edge + 17.5 : nil
    }

    static let banded = "4 cantos"

    /// The first drawer's front, over the others.
    static let topDrawer = 140.0

    /// Drawer fronts one over the other, highest first: a shallow one of 14 cm on top, the rest alike. Three unless another
    /// number was asked for, and then as many of those as are at least 10 cm high. nil when they would leave part of the
    /// front open.
    static func drawerStack(_ high: KSize, gap g: Double, count: Int?) -> [KSize]? {
        var n = min(max(count ?? 3, 1), 8)
        if n == 1 { return [high] }
        let least = count == nil ? 3 : 2
        while n >= least {
            let rest = (high - topDrawer - Double(n - 1) * g) * (1 / Double(n - 1))
            if rest.mm >= 100 { return [KSize(topDrawer)] + Array(repeating: rest, count: n - 1) }
            n -= 1
        }
        return nil
    }

    /// The usual cup hinges are for doors of 16 to 24 mm: their cup goes up to 13 mm into the door. Any other door needs
    /// another hinge, so none is named and no hole is given.
    static func hingesFit(_ s: KCabinetStyle) -> Bool { s.front >= KHinge.thinnest && s.front <= KHinge.thickest }

    func hingeCount(_ door: KPanel) -> Int {
        KCabinet.hinges(width: door.width.mm, height: door.length.mm, kg: kilos(of: door) + 0.2)
    }

    /// Hinges, slides, handles and shelf pins for the boards it has.
    /// `wide`: hinges on doors with drawers behind them, which have to clear the opening.
    mutating func addHardware(full: Int, half: Int, wide: Int = 0, pins: Int) {
        let f = style.finish
        var plates = 0, other = 0
        let usual = f.hinge.value
        for (half, count, hinge) in [(false, full, usual), (true, half, usual), (false, wide, KHinge.wide)] where count > 0 {
            guard KCabinet.hingesFit(style) else {
                hardware.append(KHardware(name: "Bisagra \(half ? "de media cubierta" : "de cubierta total") con su placa, para puerta de \(tallerCm(style.front)) cm: POR ELEGIR", count: count, note: "no barrenar antes de tenerla"))
                continue
            }
            if hinge == .wide, usual == .push {
                // No 155° one without a spring was read, so its maker's sheet gives the holes.
                hardware.append(KHardware(name: "Bisagra de cazoleta 35 mm, recta (cubierta total), 155°, sin resorte: POR ELEGIR, por ejemplo Blum 70T7550.TL", count: count, note: "donde hay cajones detrás de la puerta. Barrenar según su propia hoja"))
                other += count
                continue
            }
            if let shop = f.hingePart(half: half).shop, hinge == usual {
                let open = shop.missing.count
                hardware.append(KHardware(name: "Bisagra \(half ? "semicurva (media cubierta)" : "recta (cubierta total)"): \(shop.line)", count: count,
                                          note: (shop.platesInBox == true ? "trae placa y tornillos" : "ver si trae placa y tornillos") + (open > 0 ? ". La tienda no da todos los barrenos: medirlos en la pieza y probar en un retazo" : "")))
            } else {
                hardware.append(KHardware(name: hinge.name(half: half, chosen: f.hinge.by == .chosen && hinge == usual), count: count,
                                          note: hinge == .wide && usual != .wide ? "donde hay cajones detrás de la puerta: a 155° la puerta deja libre todo el hueco" : ""))
                // With another board the hinge's own sheet may ask for a higher plate.
                if KCabinet.cupCentre(half: half, style: style, hinge: hinge) != nil { plates += count } else { other += count }
            }
        }
        if plates > 0 { hardware.append(KHardware(name: "Placa de montaje para esas bisagras, 0 mm, para atornillar. \(f.hinge.by == .chosen ? "Elegida" : "Sugerida"): Blum 173H7100 o equivalente", count: plates)) }
        if other > 0 { hardware.append(KHardware(name: "Placa de montaje para tablero de \(tallerCm(style.board)) cm: POR ELEGIR", count: other, note: "la que pida la hoja de la bisagra")) }
        if plates + other > 0 { hardware.append(KHardware(name: "Tornillo para aglomerado, 3.5 × 15 mm", count: 4 * (plates + other), note: "2 en cada cazoleta y 2 en cada placa")) }
        if f.handle.value == .none, !doors.isEmpty { hardware.append(KHardware(name: "Pulsador para abrir la puerta al empujar", count: doors.count, note: "va detrás de la puerta, del lado que abre")) }
        for inside in [false, true] {
            let fronts = panels.filter { $0.role == (inside ? .innerFront : .drawerFront) }
            guard !fronts.isEmpty, let slide = panels.first(where: { $0.role == .drawerBox }) else { continue }
            // Behind a door there is nothing to push: those drawers are pulled by their cut-out.
            let kind: KSlide = inside && f.slide.value == .push ? .soft : f.slide.value
            hardware.append(KHardware(name: "\(kind.nombre), \(slide.length.text(missing)) cm", count: fronts.count, note: "12.7 mm de holgura por lado"))
        }
        // One line for each size of handle.
        var grips: [(name: String, count: Int)] = []
        for p in panels {
            guard let grip = grip(p) else { continue }
            var name = grip.nombre + (f.metal.value.map { ", \($0.nombre)" } ?? "")
            // The shop's own, wherever it fits. A front too small for it gets the app's shorter one.
            if let own = f.handlePart, grip.isLike(own, holes: f.barHoles.value, long: f.barLong) {
                name = "Jaladera: \(own.line)" + (own.missing.contains(.holes) ? ". Medir en la pieza la distancia entre tornillos antes de perforar" : own.holes.map { ", \(tallerCm($0)) cm entre tornillos" + (own.fromName == true ? " según su nombre: confirmar en la pieza antes de perforar" : "") } ?? "")
            }
            if let i = grips.firstIndex(where: { $0.name == name }) { grips[i].count += 1 } else { grips.append((name, 1)) }
        }
        for g in grips { hardware.append(KHardware(name: g.name, count: g.count, note: (f.handle.by == .chosen ? "" : "sugerida; ") + "medir la que se compre antes de barrenar")) }
        if pins > 0 { hardware.append(KHardware(name: "Soporte de repisa de 5 mm", count: pins)) }
    }

    /// Levelling feet behind a toe kick, or legs in sight.
    mutating func stand(feet: Int) {
        let high = tallerCm(bottom)
        guard style.finish.feet.value == .legs else {
            hardware.append(KHardware(name: "Pata niveladora de \(high) cm", count: feet))
            return
        }
        let pairs = max(2, feet / 2), x0 = 60.0, x1 = size.x - 60
        for k in 0..<pairs {
            let x = x0 + (x1 - x0) * Double(k) / Double(pairs - 1)
            legs += [P2(x, 60), P2(x, size.z - style.front - 60)]
        }
        hardware.append(KHardware(name: "Pata metálica a la vista de \(high) cm, con regatón nivelador" + (style.finish.metal.value.map { ", \($0.nombre)" } ?? ""), count: legs.count))
    }

    private static let noDrawersNote = "Sin cajones: no caben en este fondo, ancho o alto, así que lleva puertas"

    /// Whether a drawer fits: a slide in the depth of the box, and a box between its two slides.
    static func drawerFits(deep: Double, clear: Double, board: Double) -> Bool {
        deep - 10 >= (KCabinetStyle.slideLengths.last ?? 0) && clear - KCabinetStyle.slides > 4 * board
    }

    // MARK: along one wall

    /// `hinge` is where a single door hangs. nil when the sizes leave no cabinet to build.
    static func plain(_ it: KItem, style: KCabinetStyle, hinge: KSide = .left, blocked: Bool = false) -> KCabinet? {
        let s = style.safe, t = s.board
        let w = it.width, d = it.depth, h = it.height
        let carries = it.kind.hasCounter && it.standsOnFloor
        let kick = it.standsOnFloor && it.kind != .wallCabinet ? s.kickHeight : 0, cover = carries ? s.worktop : 0
        let W = KSize(.along, w), F = KSize(.depth, d), H = KSize(.height, h)
        let BH = H - cover - kick, y0 = kick, y1 = h - cover
        guard w.isFinite, d.isFinite, h.isFinite, w < 6000, h < 4000, d < 2000 else { return nil }

        var b = KBuilder(s)
        var c = KCabinet(missing: it.missingSizes, style: s, size: SIMD3(w, h, d), bottom: y0, top: y1)
        // A strip that closes a gap.
        if it.kind == .filler, w >= 10, w < 150, y1 - y0 > 100, d > 100 {
            b.put(.strip, "Ajuste (tira)", along: (0, w), up: (y0, y1 - 3), out: (d - s.front, d), BH - 3, W, s.front, .front, edges: "2 largos", note: "cortar en obra a la medida real del hueco")
            if kick > 0 { b.put(.kick, "Zoclo", along: (0, w), up: (0, kick), out: (d - s.kickRecess - t, d - s.kickRecess), W, KSize(kick), t, edges: "1 largo") }
            c.panels = b.panels
            return c
        }
        guard w >= 150, d >= 200, y1 - y0 >= 200 else { return nil }

        let sinks = it.kind == .sink || it.kind == .vanity
        let onEdge = it.kind.isSetIntoCabinet || it.kind == .vanity
        let closedTop = !onEdge && (it.kind == .tall || it.kind == .wallCabinet)
        var front = it.build?.front ?? .doors
        if onEdge, front != .open { front = .doors }
        if blocked { front = .open }
        let deepFront = front == .open ? 0 : s.front + bumper
        // Nothing behind a sink but rails: the pipes come through there.
        // What hangs has its back set in between the sides: a hanger needs that room behind it.
        let hung = it.kind == .wallCabinet, recess = hung ? KHanger.recess : 0
        let back = sinks ? 0 : it.kind == .island ? s.front : recess + s.back
        let face = d, box = d - deepFront
        let SD = F - deepFront - back
        guard box - back >= 150 else { return nil }
        // Drawers that no slide fits would leave a front with nothing behind it: it gets doors instead, and says so.
        var noDrawers = false
        if front == .drawers || front == .drawerDoor, 
           !drawerFits(deep: box - back, clear: w - 2 * t, board: t) || (front == .drawers ? drawerStack(BH - 3, gap: s.gap, count: it.build?.drawers) == nil : y1 - 3 - y0 < 400) { front = .doors; noDrawers = true }

        // Sides, floor, back.
        for x in [0, w - t] {
            b.put(.side, "Costado", along: (x, x + t), up: (y0, y1), out: (hung ? 0 : back, box), BH, hung ? F - deepFront : SD, t, edges: banded)
        }
        // Doors side by side, a divider after every two.
        let wanted = it.build?.doors.map { min(max($0, 1), 6) }
        let count = front == .drawers ? 1 : (wanted ?? (w <= 600 ? 1 : w <= 1200 ? 2 : 2 * Int((w / 1200).rounded(.up))))
        let per = W * (1 / Double(count))
        var bays: [(a: Double, b: Double, clear: KSize, from: Int, to: Int)] = []
        var k = 0, start = t
        while k < count {
            let to = min(k + 2, count), last = to == count
            let end = last ? w - t : per.mm * Double(to) - t / 2
            // A side takes its whole thickness, a divider half of it.
            let taken: Double = (k == 0 ? t : t / 2) + (last ? t : t / 2)
            bays.append((a: start, b: end, clear: per * Double(to - k) - taken, from: k, to: to))
            start = end + t
            k = to
        }
        if front == .drawerDoor, bays.contains(where: { !drawerFits(deep: box - back, clear: $0.b - $0.a, board: t) }) { front = .doors; noDrawers = true }
        let deepTop = box - back < 2 * rail + 60
        b.put(.floor, "Piso", along: (t, w - t), up: (y0, y0 + t), out: (back, box), W - 2 * t, SD, t, edges: banded)
        if closedTop || (deepTop && !onEdge) {
            b.put(.top, "Techo", along: (t, w - t), up: (y1 - t, y1), out: (back, box), W - 2 * t, SD, t, edges: banded)
        } else if onEdge {
            // On edge behind the doors, so the bowls or the hob go down past it.
            b.put(.rail, "Travesaño de canto", along: (t, w - t), up: (y1 - rail, y1), out: (box - t, box), W - 2 * t, KSize(rail), t, edges: banded, note: "frente, parado, para librar la pieza que se empotra")
            if sinks {
                b.put(.rail, "Travesaño trasero", along: (t, w - t), up: (y1 - rail, y1), out: (0, t), W - 2 * t, KSize(rail), t, edges: banded, note: "uno arriba y uno abajo; el resto queda abierto para la tubería")
                b.put(.rail, "Travesaño trasero", along: (t, w - t), up: (y0 + t, y0 + t + rail), out: (0, t), W - 2 * t, KSize(rail), t, edges: banded, note: "uno arriba y uno abajo; el resto queda abierto para la tubería")
            }
        } else {
            for z in [back, box - rail] {
                b.put(.rail, "Travesaño superior", along: (t, w - t), up: (y1 - t, y1), out: (z, z + rail), W - 2 * t, KSize(rail), t, edges: banded, note: "acostado")
            }
        }
        if it.kind == .island {
            b.put(.back, "Respaldo a la vista", along: (0, w), up: (y0, y1), out: (0, back), W, BH, back, .front, edges: "4 cantos")
        } else if hung {
            b.put(.back, "Respaldo", along: (t, w - t), up: (y0, y1), out: (recess, back), W - 2 * t, BH, s.back, .back,
                  note: "entre costados, metido \(tallerCm(recess)) cm por atrás, contra piso y techo; recortar sus dos esquinas de arriba para los colgadores, según su hoja")
        } else if !sinks {
            b.put(.back, "Respaldo", along: (0, w), up: (y0, y1), out: (0, back), W, BH, back, .back, note: "sobrepuesto por atrás")
        }
        let under = onEdge ? rail : t
        for bay in bays.dropLast() {
            let low = y1 - (onEdge ? rail : t)
            b.put(.divider, "División", along: (bay.b, bay.b + t), up: (y0 + t, low), out: (sinks ? t : back, box), BH - t - (onEdge ? rail : t), sinks ? SD - t : SD, t, edges: banded)
        }

        // Fronts.
        let frontHigh = BH - 3
        var doorsTop = y1 - 3, doorHigh = frontHigh
        let g = s.gap
        let doorWide = per - g
        func fronts(_ k: Int) -> (Double, Double) { (per.mm * Double(k) + g / 2, per.mm * Double(k + 1) - g / 2) }
        var drawerRows = 0
        if front == .drawers || front == .drawerDoor {
            let heights = front == .drawers ? drawerStack(frontHigh, gap: g, count: it.build?.drawers) ?? [] : [KSize(topDrawer)]
            drawerRows = heights.count
            for bay in bays {
                let a = fronts(bay.from).0, e = fronts(bay.to - 1).1
                b.drawers(arm: 0, front: (a, e), inner: (bay.a, bay.b), up: (y0, y1 - 3), heights: heights, back: back, box: box, face: face,
                          per * Double(bay.to - bay.from) - g, bay.clear, F)
            }
            if front == .drawerDoor {
                doorsTop -= topDrawer + g
                doorHigh = frontHigh - topDrawer - g
            }
        }
        var hingeCount = 0, halves = 0
        if front == .doors || front == .drawerDoor {
            for bay in bays {
                for k in bay.from..<bay.to {
                    let pair = bay.to - bay.from == 2
                    let atStart = pair ? k == bay.from : (count == 1 ? hinge == .left : false)
                    // Hung on a divider that carries another door too, it covers half of it.
                    let half = atStart ? k > 0 : k < count - 1
                    b.door(arm: 0, along: fronts(k), up: (y0, doorsTop), face: face, atStart: atStart, doorHigh, doorWide, half: half)
                    let n = c.hingeCount(b.panels[b.panels.count - 1])
                    if half { halves += n } else { hingeCount += n }
                }
            }
        }

        // Shelves, evenly between the floor and what is over them.
        let usual: Int
        switch it.kind {
        case .sink, .vanity: usual = 0
        case .wallCabinet: usual = y1 - y0 < 500 ? 1 : 2
        case .tall: usual = max(1, Int((y1 - y0) / 400) - 1)
        default: usual = 1
        }
        let shelves = sinks || front == .drawers ? 0 : min(max(it.build?.shelves ?? usual, 0), 10)
        let ceiling = front == .drawerDoor && drawerRows > 0 ? doorsTop - 20 : y1 - under
        var pins = 0
        if ceiling - (y0 + t) > 150 {
            for bay in bays where bay.b - bay.a > 50 {
                let thick = bay.b - bay.a > shelfSpan ? thickShelf : t
                for k in 0..<shelves {
                    let y = y0 + t + (ceiling - y0 - t) * Double(k + 1) / Double(shelves + 1)
                    b.put(.shelf, "Repisa", along: (bay.a + 1, bay.b - 1), up: (y - thick / 2, y + thick / 2), out: (back, box - shelfSetback),
                          bay.clear - 2, SD - shelfSetback, thick, thick > t ? .thick : .carcass, edges: banded, note: "móvil, sobre 4 soportes")
                    pins += 4
                }
            }
        }
        if kick > 0, s.finish.feet.value == .kick {
            b.put(.kick, "Zoclo", along: (0, w), up: (0, kick), out: (face - s.kickRecess - t, face - s.kickRecess), W, KSize(kick), t, edges: "1 largo", note: "con clips a las patas")
        }
        c.panels = b.panels
        if noDrawers { c.notes.append(noDrawersNote) }

        c.addHardware(full: hingeCount, half: halves, pins: pins)
        let feet = 2 * (Int((w / 900).rounded(.up)) + 1)
        if kick > 0 { c.stand(feet: feet) }
        if hung {
            let heavy = c.kilos >= 2 * KHanger.kilos
            c.hardware.append(KHardware(name: "Colgador ajustable con su riel a la pared" + (heavy ? ": POR ELEGIR, para más de \(Int(c.kilos)) kg" : ", por ejemplo \(KHanger.name)"), count: 2,
                                        note: heavy ? "más lo que se guarde" : "uno en cada costado, arriba; \(Int(KHanger.kilos)) kg cada uno según su fabricante"))
            if heavy {
                c.faults.append((es: "Vacío pesa \(Int(c.kilos.rounded())) kg, más de los \(Int(2 * KHanger.kilos)) kg de un par de colgadores \(KHanger.name) (\(Int(KHanger.kilos)) cada uno): hacerlo en dos muebles",
                                 en: "empty it weighs \(Int(c.kilos.rounded())) kg, more than the \(Int(2 * KHanger.kilos)) kg of a pair of \(KHanger.name) hangers (\(Int(KHanger.kilos)) each); make it in two"))
            }
            c.askAboutHanging()
        }
        if it.kind == .tall, h >= 750 { c.hardware.append(KHardware(name: "Escuadra antivuelco con su taquete", count: 2)) }
        if c.sharesDivision { c.notes.append(sharedNote) }
        if sinks { c.notes.append("Sin respaldo ni repisa: queda libre para las tinas, el céspol y las llaves de agua") }
        if blocked { c.notes.append("Sin puerta: su frente queda tapado por el mueble de la otra pared") }
        return c
    }

    private static var bumper: Double { KCabinetStyle.bumper }
    private static var rail: Double { KCabinetStyle.rail }
    private static var shelfSetback: Double { KCabinetStyle.shelfSetback }
    private static var shelfSpan: Double { KCabinetStyle.shelfSpan }
    private static var thickShelf: Double { KCabinetStyle.thickShelf }

    // MARK: round a corner

    /// A cabinet that turns a square corner in one piece. `hangAtEnd` says for each part whether the door
    /// at its far end hangs there: not where it would open against a fridge. nil when the sizes leave nothing to build.
    static func cornered(_ it: KItem, style: KCabinetStyle, hangAtEnd: [Bool] = [true, true]) -> KCabinet? {
        guard let corner = it.corner else { return nil }
        let s = style.safe, t = s.board, back = s.back
        let carries = it.kind.hasCounter && it.standsOnFloor
        let kick = it.standsOnFloor && it.kind != .wallCabinet ? s.kickHeight : 0, cover = carries ? s.worktop : 0
        // Of each part: how long from the corner, and how deep.
        let long = [KSize(.along, it.width), KSize(.sideAlong, corner.length)]
        let deep = [KSize(.depth, it.depth), KSize(.sideDepth, corner.depth)]
        let H = KSize(.height, it.height), BH = H - cover - kick
        let y0 = kick, y1 = it.height - cover
        // Open, with no doors, the box comes as far as the doors would.
        let isOpen = it.build?.front == .open
        let D = isOpen ? 0 : s.front + bumper
        guard min(it.depth, corner.depth) - D - back >= 200, y1 - y0 >= 200, max(it.width, corner.length) < 6000, it.height < 4000 else { return nil }
        // The straight front each part has beyond the other's depth.
        let free = [long[0] - deep[1], long[1] - deep[0]]
        guard free[0].mm >= 30, free[1].mm >= 30 else { return nil }
        let largest = min(free[0].mm, free[1].mm)
        let curved = corner.curved && (corner.radius ?? largest) > 5
        let radius = min(corner.radius ?? largest, largest)
        let R = curved ? KSize(.curve, radius) : KSize(0)
        let r = R.mm
        let run = [free[0] - R, free[1] - R]
        var hasDoors = run.map { $0.mm >= KCabinetStyle.narrowestDoor }
        if isOpen { hasDoors = [false, false] }
        let lead = hasDoors[0] && hasDoors[1] && r < KCabinetStyle.cornerClear ? KSize(KCabinetStyle.cornerClear) - R : KSize(0)

        var b = KBuilder(s, mirror: corner.atLeft ? nil : it.width)
        var c = KCabinet(missing: corner.missing, style: s, size: SIMD3(it.width, it.height, it.depth), side: P2(corner.length, corner.depth),
                         atLeft: corner.atLeft, bottom: y0, top: y1)
        /// Along each part from the corner: where the box's front line is on the other part, where the curve ends.
        let box = [deep[0].mm - D, deep[1].mm - D]
        let bend = [deep[1].mm + r, deep[0].mm + r]
        let centre = P2(deep[1].mm + r, deep[0].mm + r)
        // Fine enough that a large curve's straight steps stay within a fraction of a millimetre of it.
        let steps = max(16, min(96, Int(r / 20)))

        /// The edge at the inside corner of a level board that stays `set` behind the box's front: an arc about the curve's own
        /// centre, or a square corner. From the first part's front line to the second's, cut off where the board ends.
        func inner(_ set: Double, _ end0: Double, _ end1: Double) -> [P2] {
            let v = box[0] - set, u = box[1] - set
            guard r > 0.5 else { return [P2(u, v)] }
            let q = r + D + set
            var points: [P2] = []
            for k in 0...steps {
                let a = Double.pi * 1.5 - Double(k) / Double(steps) * Double.pi / 2
                points.append(centre + P2(cos(a), sin(a)) * q)
            }
            // Where the arc runs past the board's own end it is cut there.
            if centre.x > end0 {
                points = points.filter { $0.x < end0 - 0.01 }
                let dx = centre.x - end0
                points.insert(P2(end0, centre.y - max(0, q * q - dx * dx).squareRoot()), at: 0)
            }
            if centre.y > end1 {
                points = points.filter { $0.y < end1 - 0.01 }
                let dy = centre.y - end1
                points.append(P2(centre.x - max(0, q * q - dy * dy).squareRoot(), end1))
            }
            return points
        }
        /// An L from the corner to `end0` along the first part and `end1` along the second.
        func ell(_ set: Double, _ end0: Double, _ end1: Double) -> [P2] {
            [P2(back, back), P2(end0, back), P2(end0, box[0] - set)] + inner(set, end0, end1) + [P2(box[1] - set, end1), P2(back, end1)]
        }
        func ellNote(_ set: Double) -> String {
            let first = (deep[0] - D - back - set).text(c.missing), second = (deep[1] - D - back - set).text(c.missing)
            return "en L: brazos de \(first) y \(second) de fondo" + (curved ? ", esquina interior con radio \((R + D + set).text(c.missing))" : "")
        }
        let end = [long[0].mm - t, long[1].mm - t]

        // The box.
        for arm in 0..<2 {
            b.put(.side, "Costado", arm: arm, along: (end[arm], long[arm].mm), up: (y0, y1), out: (back, box[arm]), BH, deep[arm] - D - back, t, edges: banded)
        }
        b.put(.back, "Respaldo", arm: 0, along: (0, long[0].mm), up: (y0, y1), out: (0, back), long[0], BH, back, .back, note: "sobrepuesto por atrás")
        b.put(.back, "Respaldo", arm: 1, along: (back, long[1].mm), up: (y0, y1), out: (0, back), long[1] - back, BH, back, .back, note: "sobrepuesto por atrás")
        let whole = [long[0] - t - back, long[1] - t - back], first = whole[0].mm >= whole[1].mm ? 0 : 1
        b.shape(.floor, "Piso en L", ell(0, end[0], end[1]), up: (y0, y0 + t), whole[first], whole[1 - first], t, edges: banded, note: ellNote(0))

        // On top: rails along both walls and both fronts, and a gusset that carries the curve.
        let flat = "acostado"
        b.put(.rail, "Travesaño superior", arm: 0, along: (back, end[0]), up: (y1 - t, y1), out: (back, back + rail), whole[0], KSize(rail), t, edges: banded, note: flat)
        b.put(.rail, "Travesaño superior", arm: 1, along: (back + rail, end[1]), up: (y1 - t, y1), out: (back, back + rail), whole[1] - rail, KSize(rail), t, edges: banded, note: flat)
        let past = [min(bend[0] + lead.mm, end[0]), min(bend[1] + lead.mm, end[1])]
        let pastSize = [bend[0] + lead.mm <= end[0] ? deep[1] + R + lead : long[0] - t, bend[1] + lead.mm <= end[1] ? deep[0] + R + lead : long[1] - t]
        let web = [box[1] - rail, box[0] - rail]
        let gusset = [P2(web[0], web[1]), P2(past[0], web[1]), P2(past[0], box[0])] + inner(0, past[0], past[1]) + [P2(box[1], past[1]), P2(web[0], past[1])]
        b.shape(.rail, "Costilla de esquina", gusset, up: (y1 - t, y1), pastSize[0] - deep[1] + D + rail, pastSize[1] - deep[0] + D + rail, t, edges: banded,
                note: curved ? "esquina recortada con radio \((R + D).text(c.missing))" : "esquina recortada a escuadra")
        for arm in 0..<2 where end[arm] - past[arm] > 1 {
            b.put(.rail, "Travesaño superior", arm: arm, along: (past[arm], end[arm]), up: (y1 - t, y1), out: (box[arm] - rail, box[arm]), long[arm] - t - pastSize[arm], KSize(rail), t, edges: banded, note: flat)
        }

        // The curve itself, fixed to the gusset, the floor and what stands at each side of it.
        let frontHigh = BH - 3
        let anyDoor = hasDoors.contains(true)
        let curveOpens = curved && !anyDoor && r >= 200 && !isOpen
        if curved, !isOpen {
            var strip: [P2] = []
            for (k, q) in [(0, r), (1, r + s.front)] {
                let arc = (0...steps).map { n -> P2 in
                    let a = Double.pi * 1.5 - Double(n) / Double(steps) * Double.pi / 2
                    return centre + P2(cos(a), sin(a)) * q
                }
                strip += k == 0 ? arc : arc.reversed()
            }
            let sweep = R * (Double.pi / 2), sweepBack = (R + s.front) * (Double.pi / 2)
            let said = "cara cóncava con radio \(R.text(c.missing)); desarrollo \(sweep.text(c.missing)) por la cara y \(sweepBack.text(c.missing)) por atrás"
            var move: KMove?
            if curveOpens {
                // It hangs at the end of the second part's front and turns out into the room.
                let hinge = b.spot(0, deep[1].mm, bend[1])
                move = .swing(hinge: hinge, along: b.way(0, 0, -1), out: b.way(0, 1, 0))
            }
            b.shape(curveOpens ? .door : .curve, curveOpens ? "Puerta curva" : "Panel curvo fijo", strip, up: (y0, y1 - 3), frontHigh, sweep, s.front, .front, edges: "4 cantos", note: said, move: move)
        }

        var full = 0, halves = 0, pins = 0, dividers: [[Double]] = [[], []]
        if curveOpens { full += max(3, hinges(width: r * Double.pi / 2, height: frontHigh.mm, thick: s.front, density: s.finish.frontMaterial.value.density)) }
        var stops: [KSize] = [long[0] - t, long[1] - t]      // where the corner's own compartment ends on each part
        var bays: [(arm: Int, a: Double, b: Double, clear: KSize)] = [], drawerBays: Set<Int> = []
        for arm in 0..<2 {
            let from = bend[arm] + lead.mm, face = deep[arm].mm, width = run[arm] - lead
            if lead.mm > 0 {
                b.put(.strip, "Poste de esquina", arm: arm, along: (bend[arm], from), up: (y0, y1 - 3), out: (face - s.front, face), frontHigh, lead, s.front, .front, edges: "2 largos",
                      note: "fijo; separa las puertas para que no choquen las jaladeras")
            }
            guard hasDoors[arm] else {
                // Too narrow for a door it is closed. One that was asked to be open stays open.
                if width.mm > 3, !isOpen {
                    b.put(.strip, "Frente fijo", arm: arm, along: (from, long[arm].mm), up: (y0, y1 - 3), out: (face - s.front, face), frontHigh, width, s.front, .front, edges: "4 cantos")
                }
                continue
            }
            // A post where the doors start: it ends the curve, and holds the rail.
            b.put(.post, "Poste", arm: arm, along: (from - t, from), up: (y0 + t, y1 - t), out: (box[arm] - KCabinetStyle.post, box[arm]), BH - 2 * t, KSize(KCabinetStyle.post), t, edges: banded, note: "donde empieza la puerta")
            let asked = it.build?.doors.map { min(max($0, 1), 6) }
            let count = asked ?? max(1, Int((width.mm / 600).rounded(.up)))
            let per = width * (1 / Double(count)), g = s.gap
            // A divider between each two doors: both can hang on it.
            for k in 1..<max(count, 1) {
                let mid = from + per.mm * Double(k)
                b.put(.divider, "División", arm: arm, along: (mid - t / 2, mid + t / 2), up: (y0 + t, y1 - t), out: (back, box[arm]), BH - 2 * t, deep[arm] - D - back, t, edges: banded, note: "de ella cuelgan puertas")
                dividers[arm].append(mid)
            }
            let start = arm == 0 ? deep[1] + R + lead : deep[0] + R + lead
            for (k, mid) in dividers[arm].enumerated() {
                let last = k == dividers[arm].count - 1
                let next = last ? end[arm] : dividers[arm][k + 1] - t / 2
                let clear = last ? long[arm] - t - (start + per * Double(k + 1)) - t / 2 : per - t
                bays.append((arm, mid + t / 2, next, clear))
            }
            if !dividers[arm].isEmpty { stops[arm] = start + per - t / 2 }
            let heights = drawerStack(frontHigh, gap: g, count: it.build?.drawers)
            let stack = it.build?.front == .drawers && count >= 2 && heights != nil && (bays.last.map { $0.arm == arm && drawerFits(deep: box[arm] - back, clear: $0.b - $0.a, board: t) } ?? false)
            if stack { drawerBays.insert(bays.count - 1) }
            for k in 0..<count {
                let along = (from + per.mm * Double(k) + g / 2, from + per.mm * Double(k + 1) - g / 2)
                if stack, k == count - 1, let bay = bays.last, let heights {
                    b.drawers(arm: arm, front: along, inner: (bay.a, bay.b), up: (y0, y1 - 3), heights: heights, back: back, box: box[arm], face: face,
                              per - g, bay.clear, deep[arm])
                    continue
                }
                // The first opens away from the corner. The last hangs at the end, unless something there stops it.
                let atStart = k == count - 1 && !hangAtEnd[arm]
                let half = atStart ? k > 0 : k < count - 1
                b.door(arm: arm, along: along, up: (y0, y1 - 3), face: face, atStart: atStart, frontHigh, per - g, half: half)
                let n = c.hingeCount(b.panels[b.panels.count - 1])
                if half { halves += n } else { full += n }
            }
        }

        // Shelves: one L in the corner, put in while the box is assembled, and loose ones beyond the dividers.
        let shelves = min(max(it.build?.shelves ?? 1, 0), 6)
        let clearance = y1 - y0 - 2 * t, set = isOpen ? shelfSetback : KCabinetStyle.post + 2
        if clearance > 200, min(box[0], box[1]) - back - set > 100 {
            for k in 0..<shelves {
                let y = y0 + t + clearance * Double(k + 1) / Double(shelves + 1)
                let a = stops[0] - back, e = stops[1] - back, longer = a.mm >= e.mm
                b.shape(.shelf, "Repisa en L", ell(set, stops[0].mm, stops[1].mm), up: (y - t / 2, y + t / 2), longer ? a : e, longer ? e : a, t, edges: banded,
                        note: ellNote(set) + "; fija, se coloca al armar, sobre listones en las dos paredes")
                for (n, bay) in bays.enumerated() where bay.b - bay.a > 50 && !drawerBays.contains(n) {
                    b.put(.shelf, "Repisa", arm: bay.arm, along: (bay.a + 1, bay.b - 1), up: (y - t / 2, y + t / 2), out: (back, box[bay.arm] - shelfSetback), bay.clear - 2, deep[bay.arm] - D - back - shelfSetback, t,
                          edges: banded, note: "móvil, sobre 4 soportes")
                    pins += 4
                }
            }
        }
        if kick > 0 {
            let q = s.kickRecess
            b.put(.kick, "Zoclo", arm: 0, along: (deep[1].mm - q, long[0].mm), up: (0, kick), out: (deep[0].mm - q - t, deep[0].mm - q), free[0] + q, KSize(kick), t, edges: "1 largo", note: "con clips a las patas")
            b.put(.kick, "Zoclo", arm: 1, along: (deep[0].mm - q - t, long[1].mm), up: (0, kick), out: (deep[1].mm - q - t, deep[1].mm - q), free[1] + q + t, KSize(kick), t, edges: "1 largo", note: "con clips a las patas")
        }
        c.panels = b.panels

        c.addHardware(full: full, half: halves, pins: pins)
        if kick > 0 {
            let along = free.map { 2 * Int(max(1, ($0.mm / 700).rounded(.up))) }
            c.hardware.append(KHardware(name: "Pata niveladora de \(tallerCm(kick)) cm", count: 4 + along[0] + along[1]))
        }
        if it.build?.front == .drawerDoor || (it.build?.front == .drawers && drawerBays.isEmpty) { c.notes.append(noDrawersNote) }
        c.notes.append("Una sola caja en L: no lleva costados donde se juntan las dos partes, así el rincón se alcanza por la puerta")
        if anyDoor { c.notes.append("La puerta junto a la esquina abre hacia el lado contrario, para poder meter la mano hasta el rincón") }
        if curved, !curveOpens, !isOpen {
            c.notes.append("El panel curvo va fijo" + (r < 150 ? ". Es una curva cerrada: el taller decide cómo hacerla (triplay o MDF flexible en capas sobre molde, o pieza maciza)" : ""))
        }
        if !anyDoor, !curveOpens, !isOpen { c.notes.append("No queda frente recto para una puerta: falta decidir cómo se abre") }
        if c.sharesDivision { c.notes.append(sharedNote) }
        c.notes.append("Armado en una pieza: comprobar que pasa por la puerta de la casa o armarlo en obra")
        return c
    }

    /// The door farthest from the corner on one part, to test whether it opens.
    func lastDoor(arm: Int) -> KPanel? { doors.last { $0.arm == arm && $0.outline.isEmpty } }
}

// MARK: handles

/// The handle one front gets, by what fits on it.
enum KGrip: Equatable {
    /// `holes` between its screws.
    case bar(holes: Double, long: Double)
    case knob, cup
    case edge(upright: Bool)

    var nombre: String {
        switch self {
        case .bar(let holes, let long): return "Jaladera de barra: \(tallerCm(holes)) cm entre barrenos, \(tallerCm(long)) cm de largo"
        case .knob: return "Perilla de \(tallerCm(KHandleStyle.knobAcross)) cm"
        case .cup: return "Jaladera de concha, \(tallerCm(KHandleStyle.cupLong)) cm entre tornillos"
        case .edge: return "Perfil de canto, \(tallerCm(KHandleStyle.edgeLong)) cm"
        }
    }

    /// Whether a shop's handle is the one drawn here. `holes` and `long`: what a bar of it is drawn with.
    func isLike(_ part: KShopPart, holes wanted: Double, long whole: Double) -> Bool {
        switch self {
        case .bar(let holes, let long): return part.style ?? .bar == .bar && holes == wanted && long == whole
        case .knob: return part.style == .knob
        case .cup: return part.style == .cup
        case .edge: return part.style == .edge
        }
    }

    var long: Double {
        switch self {
        case .bar(_, let long): return long
        case .knob: return KHandleStyle.knobAcross
        case .cup: return KHandleStyle.cupLong + KHandleStyle.barPast
        case .edge: return KHandleStyle.edgeLong
        }
    }
}

extension KCabinet {
    /// A bar too long for its front gives way to a shorter one, and that to a knob.
    func grip(_ p: KPanel) -> KGrip? {
        guard p.role == .door || p.role == .drawerFront, p.move != nil else { return nil }
        let door = p.role == .door, room = door ? p.length.mm - 120 : p.length.mm - 40
        func bar() -> KGrip {
            let fits = KHandleStyle.barHoles.filter { $0 <= style.finish.barHoles.value && $0 + KHandleStyle.barPast < room }
            if let own = style.finish.handlePart, own.style ?? .bar == .bar, style.finish.barLong < room { return .bar(holes: style.finish.barHoles.value, long: style.finish.barLong) }
            return fits.last.map { .bar(holes: $0, long: $0 + KHandleStyle.barPast) } ?? .knob
        }
        switch style.handle {
        case .none: return nil
        case .bar: return bar()
        case .knob: return .knob
        case .cup: return !door && p.length.mm >= 170 && p.width.mm >= 80 ? .cup : .knob
        case .edge:
            // A curved front has no straight edge to screw it to.
            guard p.outline.isEmpty else { return .knob }
            let upright = door && p.length.mm > 1200
            return upright || (door ? p.width.mm : p.length.mm) >= KHandleStyle.edgeLong + 30 ? .edge(upright: upright) : .knob
        }
    }

    /// From a door's free edge to the middle of its handle: on the middle of a frame's stile, or 4.5 cm in.
    func handleInset(_ p: KPanel) -> Double { doorStyle(p).hasFrame ? rail(of: p) / 2 : 45 }

    /// Where a door's handle is: how far from its hinge.
    func handleSpot(_ p: KPanel) -> (hinge: P2, along: Double)? {
        guard p.role == .door, case .swing(let hinge, let along, _)? = p.move else { return nil }
        let far = p.plan.map { simd_dot($0 - hinge, along) }.max() ?? 0
        return (hinge, max(far - handleInset(p), far / 2))
    }

    /// Where a door's handle starts: high on a floor cabinet's door, low on a hung one's, at hand height on a tall one.
    private func gripLow(_ p: KPanel, _ grip: KGrip) -> Double {
        let long = grip.long, high = p.hi.y - p.lo.y
        if high > 1200 { return p.lo.y + 800 }
        let from = grip == .knob ? 45.0 : 60
        return bottom > 0 || p.lo.y > 0 ? p.hi.y - from - long : p.lo.y + from
    }

    /// The handle on a closed front: along it from its hinge or its left end, and up. nil for none, and for a curved door.
    private func gripBox(_ p: KPanel) -> (x: (Double, Double), y: (Double, Double))? {
        guard let grip = grip(p), p.outline.isEmpty else { return nil }
        let middle = (p.lo.y + p.hi.y) / 2, thin = 12.0
        if p.role == .door {
            guard let at = handleSpot(p) else { return nil }
            let low = gripLow(p, grip), far = p.width.mm
            switch grip {
            case .bar: return ((at.along - thin / 2, at.along + thin / 2), (low, low + grip.long))
            case .knob, .cup: return ((at.along - grip.long / 2, at.along + grip.long / 2), (low, low + grip.long))
            case .edge(let upright):
                if upright { return ((far - 16, far), (low, low + grip.long)) }
                let under = bottom <= 0 && p.lo.y <= 0
                return ((far - 15 - grip.long, far - 15), under ? (p.lo.y, p.lo.y + 16) : (p.hi.y - 16, p.hi.y))
            }
        }
        let wide = p.length.mm, centre = wide / 2, x = (centre - grip.long / 2, centre + grip.long / 2)
        // Above the middle of a deep front, so the eye sees them in one line.
        let y = doorStyle(p).hasFrame ? p.hi.y - rail(of: p) / 2 : min(p.hi.y - 40, middle + 20)
        switch grip {
        case .bar: return (x, (y - thin / 2, y + thin / 2))
        case .knob: return (x, (y - grip.long / 2, y + grip.long / 2))
        case .cup: return (x, (y - KHandleStyle.cupHigh / 2, y + KHandleStyle.cupHigh / 2))
        case .edge: return (x, (p.hi.y - 16, p.hi.y))
        }
    }
}

// MARK: in 3D

/// The directions of a front wherever it has been opened to: `along` it from its hinge or its left end, and `out` of it.
private struct KFace {
    var origin: P2
    var along: P2
    var out: P2

    func at(_ x: Double, _ z: Double) -> P2 { origin + along * x + out * z }

    func solid(_ x: (Double, Double), _ y: (Double, Double), _ z: (Double, Double), _ skin: KPart.Skin, round: Double = 0, tint: KTint? = nil) -> KPart {
        let c = at((x.0 + x.1) / 2, (z.0 + z.1) / 2)
        var part = KPart(shape: .box(SIMD3(x.1 - x.0, y.1 - y.0, z.1 - z.0), round: round), centre: SIMD3(c.x, (y.0 + y.1) / 2, c.y), skin: skin)
        part.turn = -atan2(along.y, along.x)
        part.tint = tint
        return part
    }
}

extension KCabinet {
    /// Every board in its place, for the 3D view. `open` runs from 0, closed, to 1, every door at a right angle.
    func parts(open: Double = 0) -> [KPart] {
        let f = style.finish
        var out: [KPart] = []
        // A dark line shows between two doors, just behind their faces, so it is seen from the side too. Only in the gaps: a
        // framed door's panel lies deeper than that.
        if open <= 0 {
            for p in panels where p.role.isFront && p.outline.isEmpty && !(doorStyle(p) == .glass) {
                let deep = p.arm == 0 ? 2 : 0, along = p.arm == 0 ? 0 : 2, half = style.gap / 2 - 0.1
                var lo = p.lo, hi = p.hi
                if p.arm == 0 || atLeft { hi[deep] -= 3; lo[deep] = hi[deep] - 1 } else { lo[deep] += 3; hi[deep] = lo[deep] + 1 }
                func line(_ from: SIMD3<Double>, _ to: SIMD3<Double>) { out.append(KPart(shape: .box(to - from, round: 0), centre: (from + to) / 2, skin: .seam)) }
                var a = lo, b = hi
                a[along] = lo[along] - half; b[along] = lo[along] + 1
                line(a, b)
                a[along] = hi[along] - 1; b[along] = hi[along] + half
                line(a, b)
                a = lo; b = hi
                a.y = hi.y - 1; b.y = hi.y + 2.5
                line(a, b)
            }
        }
        for p in panels {
            var skin: KPart.Skin, tint: KTint?
            switch p.role {
            case .door, .drawerFront, .strip, .curve: (skin, tint) = (.door, f.frontTint)
            case .side: (skin, tint) = (.cabinet, f.boxTint)
            case .kick: (skin, tint) = (.black, nil)
            case .back where p.board == .front: (skin, tint) = (.cabinet, f.frontTint)
            case .tabletop, .leg: (skin, tint) = (.door, p.board == .top ? f.topTint ?? f.frontTint : f.frontTint)
            default: (skin, tint) = (.board, f.boxTint)
            }
            if p.board == .front { tint = f.frontTint }
            if p.role == .tabletop { tint?.upright = false }
            if !p.outline.isEmpty {
                var part = KPart(shape: .plate(p.plan(open: open), holes: [], thick: p.hi.y - p.lo.y), centre: SIMD3(0, (p.lo.y + p.hi.y) / 2, 0), skin: skin)
                part.tint = tint
                out.append(part)
                continue
            }
            if let face = face(of: p, open: open) {
                out += front(p, face, tint) + handle(of: p, face)
                if open > 0.3 { out += hinges(of: p, face) }
                continue
            }
            var part = KPart(shape: .box(p.hi - p.lo, round: p.role.isFront ? 1.5 : 0), centre: (p.lo + p.hi) / 2, skin: skin)
            if open > 0, case .slide(let way, let by)? = p.move { part.centre += SIMD3(way.x, 0, way.y) * (by * open * share(of: p)) }
            part.tint = tint
            out.append(part)
        }
        for rod in rods {
            let run = rod.b - rod.a, axis = abs(run.x) >= abs(run.z) ? 0 : 2
            out.append(KPart(shape: .tube(radius: 12.5, length: max(abs(run.x), abs(run.z)), axis: axis), centre: (rod.a + rod.b) / 2, skin: .chrome))
        }
        for p in legs {
            var leg = KPart(shape: .tube(radius: 14, length: bottom, axis: 1), centre: SIMD3(p.x, bottom / 2, p.y), skin: .chrome)
            leg.tint = f.metalTint ?? KMetal.black.tint
            out.append(leg)
        }
        return out
    }

    /// Where a door or a drawer's front is, opened so far. nil for anything else.
    private func face(of p: KPanel, open: Double) -> KFace? {
        switch p.move {
        case .swing(let hinge, let along, let out)?:
            guard p.role == .door else { return nil }
            let a = open * Double.pi / 2
            return KFace(origin: hinge, along: along * cos(a) + out * sin(a), out: out * cos(a) - along * sin(a))
        case .slide(let out, let by)?:
            guard p.role == .drawerFront else { return nil }
            // From its end with the smaller x or z, on its outer face.
            let along = P2(abs(out.y), abs(out.x)), outer = simd_dot(out, P2(1, 1)) > 0 ? P2(p.hi.x, p.hi.z) : P2(p.lo.x, p.lo.z)
            let start = along * P2(p.lo.x, p.lo.z) + P2(abs(out.x), abs(out.y)) * outer
            return KFace(origin: start + out * (by * open * share(of: p)), along: along, out: out)
        case nil: return nil
        }
    }

    /// How high each of a door's hinges sits: 10 cm from its ends and evenly between, with the second of two doors on one
    /// division 3.2 cm higher.
    func hingeHeights(_ p: KPanel) -> [Double] {
        guard p.role == .door, p.outline.isEmpty, case .swing(let at, _, _)? = p.move else { return [] }
        let n = max(2, hingeCount(p)), from = min(100, (p.hi.y - p.lo.y) / 4), step = (p.hi.y - p.lo.y - 2 * from) / Double(n - 1)
        let first = doors.firstIndex { d in
            if case .swing(let h, _, _)? = d.move, d.outline.isEmpty { return simd_distance(h, at) < 2 * KCabinetStyle().board }
            return false
        }
        let second = first.map { doors[$0].lo != p.lo || doors[$0].hi != p.hi } ?? false
        return (0..<n).map { p.lo.y + from + step * Double($0) + (second ? 32 : 0) }
    }

    /// The hinges behind a door that stands open: cup and flange on its back, plate and arm on the cabinet's side.
    private func hinges(of p: KPanel, _ face: KFace) -> [KPart] {
        guard case .swing(let at, let along, let way)? = p.move, p.outline.isEmpty else { return [] }
        let half = p.note.contains("media"), t = p.thick, steel = KMetal.steel.tint, dark = KTint(SIMD3(0.40, 0.42, 0.44), .metal)
        let covers = (half ? style.board / 2 : style.board) - style.gap / 2, cup = KCabinet.cupCentre(half: half, style: style) ?? 21.5
        let shut = KFace(origin: at, along: along, out: way), wide = style.finish.hinge.value == .wide
        var out: [KPart] = []
        for y in hingeHeights(p) {
            out.append(face.solid((cup - 4, cup + 18), (y - 28.5, y + 28.5), (-t - 2, -t), .chrome, round: 1, tint: steel))
            out.append(face.solid((cup - 15, cup + 13), (y - 13, y + 13), (-t - 2.6, -t), .chrome, round: 1, tint: dark))
            out.append(shut.solid((covers, covers + 4), (y - 28, y + 28), (-t - 1.5 - 47, -t - 1.5 - 27), .chrome, round: 1, tint: steel))
            let thick = half ? 24.0 : wide ? 30 : 16
            out.append(shut.solid((covers + 3, covers + thick), (y - 9, y + 9), (-t - 1.5 - 65, -t - 3), .chrome, round: 2, tint: steel))
            // The links between the arm's nose and the cup, wherever the door stands.
            let a = shut.at(covers + thick - 6, -t - 5), b = face.at(cup, -t + 3), run = b - a, long = simd_length(run)
            if long > 4 { out.append(KFace(origin: a, along: run / long, out: P2(-run.y, run.x) / long).solid((0, long), (y - 6, y + 6), (-2.5, 2.5), .chrome, tint: dark)) }
        }
        return out
    }

    /// The pieces of a front as they are seen: a plain board, a frame with its panel set back, grooves, or a glass.
    private func front(_ p: KPanel, _ face: KFace, _ tint: KTint?) -> [KPart] {
        let wide = p.role == .door ? p.width.mm : p.length.mm, y = (p.lo.y, p.hi.y), t = p.thick
        let made = doorStyle(p)
        guard made.hasFrame else {
            var out = [face.solid((0, wide), y, (-t, 0), .door, round: 1.5, tint: tint)]
            if made == .grooved {
                // Every groove in its place, drawn as a dark line on the face.
                let n = max(1, Int((wide / KDoorStyle.grooveEvery).rounded())), step = wide / Double(n)
                let dark = tint.map { KTint(SIMD3($0.r, $0.g, $0.b) * 0.62) }
                for k in 1..<max(n, 1) { out.append(face.solid((step * Double(k) - 2, step * Double(k) + 2), (y.0 + 1, y.1 - 1), (-1, 0.4), .seam, tint: dark)) }
            }
            return out
        }
        let r = rail(of: p)
        var level = tint
        level?.upright = false
        var out = [face.solid((0, r), y, (-t, 0), .door, round: 1.5, tint: tint), face.solid((wide - r, wide), y, (-t, 0), .door, round: 1.5, tint: tint),
                   face.solid((r, wide - r), (y.0, y.0 + r), (-t, 0), .door, round: 0.5, tint: level), face.solid((r, wide - r), (y.1 - r, y.1), (-t, 0), .door, round: 0.5, tint: level)]
        if made == .glass {
            out.append(face.solid((r, wide - r), (y.0 + r, y.1 - r), (-t / 2 - 2, -t / 2 + 2), .clearGlass))
        } else {
            out.append(face.solid((r, wide - r), (y.0 + r, y.1 - r), (-t / 2 - 3, -t / 2 + 1), .door, tint: tint))
        }
        return out
    }

    /// Of a stack, the lowest drawer is drawn out farthest, so each can be looked into.
    private func share(of p: KPanel) -> Double {
        let middle = (p.lo.y + p.hi.y) / 2, high = (middle - bottom) / max(top - bottom, 1)
        return high > 0.7 ? 0.45 : high > 0.35 ? 0.75 : 1
    }

    private func handle(of p: KPanel, _ face: KFace) -> [KPart] {
        guard let grip = grip(p), let spot = gripBox(p) else { return [] }
        let reach = max(style.finish.handlePart?.out ?? style.handle.reach, 14), x = spot.x, y = spot.y, mx = (x.0 + x.1) / 2, my = (y.0 + y.1) / 2, tint = style.finish.metalTint
        switch grip {
        case .bar(let holes, _):
            let r = 6.0, long = grip.long, upright = y.1 - y.0 > x.1 - x.0
            let bar = face.at(mx, reach - r)
            var parts: [KPart] = []
            // A bar lies along x or z, or stands: a drawer's front never turns.
            let axis = upright ? 1 : abs(face.along.x) > 0.5 ? 0 : 2
            var tube = KPart(shape: .tube(radius: r, length: long, axis: axis), centre: SIMD3(bar.x, my, bar.y), skin: .chrome)
            tube.tint = tint
            parts.append(tube)
            for k in [-1.0, 1] {
                let past = k * holes / 2, a = upright ? mx : mx + past, b = upright ? my + past : my
                parts.append(face.solid((a - 4.5, a + 4.5), (b - 4.5, b + 4.5), (0, reach - r), .chrome, round: 2, tint: tint))
            }
            return parts
        case .knob:
            return [face.solid((mx - 6, mx + 6), (my - 6, my + 6), (0, reach - 12), .chrome, tint: tint), face.solid(x, y, (reach - 16, reach), .chrome, round: 7.5, tint: tint)]
        case .cup:
            return [face.solid(x, (y.0 + 6, y.1), (0, reach), .chrome, round: 10, tint: tint), face.solid((x.0 + 5, x.1 - 5), (y.0 + 4, y.0 + 12), (0, reach - 5), .seam)]
        case .edge(let upright):
            let plate = upright ? face.solid((x.1 - 2, x.1 + 1.5), y, (-16, reach), .chrome, tint: tint) : face.solid(x, y.0 <= p.lo.y ? (y.0 - 1.5, y.0 + 2) : (y.1 - 2, y.1 + 1.5), (-16, reach), .chrome, tint: tint)
            let lip = upright ? face.solid(x, y, (reach - 3, reach), .chrome, tint: tint) : face.solid(x, y, (reach - 3, reach), .chrome, tint: tint)
            return [plate, lip]
        }
    }

    /// What a door takes up from above when opened so far: itself and its handle. In the item's own frame.
    func swept(_ p: KPanel, open: Double) -> [[P2]] {
        guard case .swing? = p.move else { return [] }
        let reach = max(style.finish.handlePart?.out ?? style.handle.reach, 14)
        guard p.outline.isEmpty else {
            // A curved door, in short straight steps: its face from the free end to the hinge, and its back the other way.
            let ring = p.plan(open: open), n = ring.count / 2
            guard n >= 2, ring.count == 2 * n else { return [ring] }
            let step = max(1, (n - 1) / 12)
            var cuts = Array(stride(from: 0, to: n - 1, by: step)) + [n - 1]
            if cuts.count > 2, cuts[cuts.count - 1] - cuts[cuts.count - 2] < step { cuts.remove(at: cuts.count - 2) }
            var pieces: [[P2]] = []
            for (a, b) in zip(cuts, cuts.dropFirst()) {
                let behindB = 2 * n - 1 - b, behindA = 2 * n - 1 - a
                pieces.append([ring[a], ring[b], ring[behindB], ring[behindA]])
            }
            if style.handle != .none {
                var k = 0, run = 0.0
                while k < n - 2, run < 45 { run += simd_distance(ring[k], ring[k + 1]); k += 1 }
                let a = ring[k], b = ring[k + 1], back = ring[2 * n - 1 - k]
                let apart: Double = max(simd_distance(a, back), 1e-9)
                let out: P2 = (a - back) * (reach / apart)
                pieces.append([a, b, b + out, a + out])
            }
            return pieces
        }
        guard let face = face(of: p, open: open) else { return [] }
        var pieces = [p.plan(open: open)]
        if let spot = gripBox(p) {
            let z = reach
            pieces.append([face.at(spot.x.0, 0), face.at(spot.x.1, 0), face.at(spot.x.1, z), face.at(spot.x.0, z)])
        }
        return pieces
    }
}

// MARK: drawings for the sheet

extension KCabinet {
    /// Where a point of a front stands from left to right, as you face that front.
    private func across(_ arm: Int, _ p: SIMD3<Double>) -> Double {
        guard let side, arm == 1 else { return p.x }
        // On the next wall the corner is at the right when this one has it at its left.
        return atLeft ? side.x - p.z : p.z
    }

    /// The stretch of a corner cabinet's front that the other part hides, from left to right.
    private func behindOther(_ arm: Int) -> KSpan? {
        guard let side else { return nil }
        let long = frontLength(arm), deep = arm == 0 ? side.y : size.z
        return (arm == 0) == atLeft ? KSpan(a: 0, b: deep) : KSpan(a: long - deep, b: long)
    }

    /// How long a front is.
    func frontLength(_ arm: Int) -> Double { arm == 0 ? size.x : side?.x ?? 0 }

    private func rect(_ arm: Int, _ p: KPanel) -> [P2] {
        let a = across(arm, p.lo), b = across(arm, p.hi)
        return [P2(min(a, b), p.lo.y), P2(max(a, b), p.lo.y), P2(max(a, b), p.hi.y), P2(min(a, b), p.hi.y)]
    }

    /// A handle on a front's drawing: a line for a bar, its outline for anything else.
    private func mark(_ grip: KGrip?, _ x: (Double, Double), _ y: (Double, Double)) -> KDrawing.Shape {
        if case .bar? = grip {
            let mx = (x.0 + x.1) / 2, my = (y.0 + y.1) / 2, upright = y.1 - y.0 > abs(x.1 - x.0)
            return .init(points: upright ? [P2(mx, y.0), P2(mx, y.1)] : [P2(x.0, my), P2(x.1, my)], closed: false, look: .front)
        }
        return .init(points: [P2(x.0, y.0), P2(x.1, y.0), P2(x.1, y.1), P2(x.0, y.1)], look: .seen)
    }

    /// The lengths that are known only as one of the cabinet's own sizes.
    private func text(_ size: KSize) -> (String, Bool) { (size.text(missing), size.isKnown(missing)) }

    private func own(_ which: KCornerSize, _ mm: Double) -> (String, Bool) {
        missing.contains(which) ? ("\(which.letra) = POR MEDIR", false) : (tallerCm(mm), true)
    }

    /// A front with its doors closed. A dashed V points at each door's hinges.
    func frontDrawing(_ arm: Int = 0, title: String = "Frente") -> KDrawing {
        var d = KDrawing(title: title)
        let long = frontLength(arm), height = size.y
        for p in panels where p.role == .kick && p.arm == arm { d.shapes.append(.init(points: rect(arm, p), look: .seen)) }
        if let hidden = behindOther(arm) {
            // The other part of the L comes out of the wall here.
            d.shapes.append(.init(points: [P2(hidden.a, bottom), P2(hidden.b, bottom), P2(hidden.b, top), P2(hidden.a, top)], look: .hidden))
            d.notes.append(.init(at: P2((hidden.a + hidden.b) / 2, (bottom + top) / 2), text: "la otra parte de la L"))
            let deep = arm == 0 ? own(.sideDepth, hidden.length) : own(.depth, hidden.length)
            d.dims.append(.init(a: P2(hidden.a, 0), b: P2(hidden.b, 0), text: deep.0, known: deep.1, off: 1))
        }
        if isFurniture {
            // What stands open, from the back to the front.
            for p in panels.filter({ !$0.role.isFront && ![.back, .kick, .drawerBox, .innerFront].contains($0.role) }).sorted(by: { $0.hi.z < $1.hi.z }) { d.shapes.append(.init(points: rect(arm, p), look: .seen)) }
        }
        for p in legs { d.shapes.append(.init(points: [P2(p.x - 14, 0), P2(p.x + 14, 0), P2(p.x + 14, bottom), P2(p.x - 14, bottom)], look: .seen)) }
        for p in panels where p.role.isFront && (p.arm == arm || !p.outline.isEmpty) {
            let r = rect(arm, p)
            d.shapes.append(.init(points: r, look: .front))
            let made = doorStyle(p)
            if made.hasFrame {
                let q = rail(of: p)
                d.shapes.append(.init(points: [r[0] + P2(q, q), r[1] + P2(-q, q), r[2] + P2(-q, -q), r[3] + P2(q, -q)], look: made == .glass ? .sink : .front))
            }
            if p.role == .drawerFront, let spot = gripBox(p) {
                // A corner cabinet's side front may run from right to left.
                let flip = arm == 1 && atLeft
                d.shapes.append(mark(grip(p), flip ? (r[1].x - spot.x.1, r[1].x - spot.x.0) : (r[0].x + spot.x.0, r[0].x + spot.x.1), spot.y))
            }
            if p.role == .door, p.outline.isEmpty, case .swing(let hinge, _, _)? = p.move {
                let h = across(arm, SIMD3(hinge.x, 0, hinge.y)), left = abs(h - r[0].x) < abs(h - r[1].x)
                let near = left ? r[0].x : r[1].x, far = left ? r[1].x : r[0].x
                d.shapes.append(.init(points: [P2(far, p.lo.y), P2(near, (p.lo.y + p.hi.y) / 2), P2(far, p.hi.y)], closed: false, look: .hidden))
                if let spot = gripBox(p) {
                    let s = far > near ? 1.0 : -1
                    d.shapes.append(mark(grip(p), (near + s * spot.x.0, near + s * spot.x.1), spot.y))
                }
            }
        }
        if !isFurniture, panels.allSatisfy({ !$0.role.isFront }) {
            for p in panels where ![.back, .kick].contains(p.role) { d.shapes.append(.init(points: rect(arm, p), look: .seen)) }
        }
        if height - top > 1 { d.shapes.append(.init(points: [P2(0, top), P2(long, top), P2(long, height), P2(0, height)], look: .worktop)) }
        // Under it: each front, then the whole.
        var seen: [Double] = []
        for p in panels where p.role.isFront && (p.arm == arm || !p.outline.isEmpty) {
            let r = rect(arm, p), key = ((r[0].x + r[1].x) / 2).rounded()
            if seen.contains(key) { continue }
            seen.append(key)
            let said = p.outline.isEmpty ? text(p.role == .drawerFront ? p.length : p.width) : own(.curve, r[1].x - r[0].x)
            if r[1].x - r[0].x > 25 { d.dims.append(.init(a: P2(r[0].x, 0), b: P2(r[1].x, 0), text: said.0, known: said.1, off: 1)) }
        }
        let whole = own(arm == 0 ? .along : .sideAlong, long)
        d.dims.append(.init(a: P2(0, 0), b: P2(long, 0), text: whole.0, known: whole.1, off: 2.4))
        // At its left: toe kick, front, worktop, and the whole height.
        let H = own(.height, height)
        if bottom > 0 { d.dims.append(.init(a: P2(0, bottom), b: P2(0, 0), text: tallerCm(bottom), off: 1)) }
        if let one = panels.first(where: { $0.role == .door || $0.role == .strip || $0.role == .curve }) {
            let t = text(one.length)
            d.dims.append(.init(a: P2(0, one.hi.y), b: P2(0, one.lo.y), text: t.0, known: t.1, off: 1))
        }
        if height - top > 1 { d.dims.append(.init(a: P2(0, height), b: P2(0, top), text: tallerCm(height - top), off: 1)) }
        if let slab = panels.first(where: { $0.role == .tabletop }) { d.dims.append(.init(a: P2(0, slab.hi.y), b: P2(0, slab.lo.y), text: tallerCm(slab.thick), off: 1)) }
        d.dims.append(.init(a: P2(0, height), b: P2(0, 0), text: H.0, known: H.1, off: 2.4))
        return d
    }

    /// The box behind the doors.
    func insideDrawing(_ arm: Int = 0, title: String = "Por dentro, sin puertas") -> KDrawing {
        var d = KDrawing(title: title)
        let long = frontLength(arm)
        for p in legs { d.shapes.append(.init(points: [P2(p.x - 14, 0), P2(p.x + 14, 0), P2(p.x + 14, bottom), P2(p.x - 14, bottom)], look: .seen)) }
        for p in panels where !p.role.isFront && p.role != .back && p.role != .drawerBox {
            // On a corner cabinet only what belongs to this front, or is shared.
            if isCorner, p.outline.isEmpty, p.arm != arm { continue }
            let deep = [.kick, .side, .divider, .post, .leg].contains(p.role)
            d.shapes.append(.init(points: rect(arm, p), look: deep ? .cut : .seen))
        }
        for p in panels where p.role == .drawerFront && p.arm == arm { d.shapes.append(.init(points: rect(arm, p), look: .hidden)) }
        if size.y - top > 1 { d.shapes.append(.init(points: [P2(0, top), P2(long, top), P2(long, size.y), P2(0, size.y)], look: .worktop)) }
        // Clear widths between upright boards.
        var marks: [Double] = []
        for p in panels where (p.role == .side || p.role == .divider) && p.arm == arm {
            let r = rect(arm, p)
            marks += [r[0].x, r[1].x]
        }
        marks.sort()
        if marks.count >= 4 {
            for k in stride(from: 1, to: marks.count - 1, by: 2) {
                let known = !missing.contains(arm == 0 ? .along : .sideAlong) && !(isCorner && missing.contains { [.curve, .depth, .sideDepth].contains($0) })
                if marks[k + 1] - marks[k] > 40 { d.dims.append(.init(a: P2(marks[k], 0), b: P2(marks[k + 1], 0), text: known ? tallerCm(marks[k + 1] - marks[k]) : "POR MEDIR", known: known, off: 1)) }
            }
        }
        // Shelf heights in the compartment at the left, from the inside of the floor. Another one may have other shelves.
        let known = !missing.contains(.height)
        let floor = panels.first { $0.role == .floor }?.hi.y ?? bottom
        var from = floor, last = -1.0
        let shelves = panels.filter { $0.role == .shelf && ($0.arm == arm || !$0.outline.isEmpty) }.map { (p: $0, x: rect(arm, $0)[0].x) }
        let leftmost = shelves.map(\.x).min() ?? 0
        for y in shelves.filter({ $0.x < leftmost + 1 }).map({ ($0.p.lo.y, $0.p.hi.y) }).sorted(by: { $0.0 < $1.0 }) where abs(y.0 - last) > 1 {
            last = y.0
            d.dims.append(.init(a: P2(0, y.0), b: P2(0, from), text: known ? tallerCm(y.0 - from) : "POR MEDIR", known: known, off: 1))
            from = y.1
        }
        if isFurniture, known { d.notes += heights(from: leftmost) }
        let under = panels.filter { ($0.role == .rail || $0.role == .top) && $0.hi.y > top - 1 }.map(\.lo.y).min() ?? panels.filter { $0.role == .top && $0.lo.x < leftmost + 1 }.map(\.lo.y).min() ?? top
        if !shelves.isEmpty || !isFurniture, under > from + 30 { d.dims.append(.init(a: P2(0, under), b: P2(0, from), text: known ? tallerCm(under - from) : "POR MEDIR", known: known, off: 1)) }
        return d
    }

    /// Furniture: how high each rod hangs, and each shelf that the lengths at the left do not give, from the floor of the room.
    private func heights(from leftmost: Double) -> [KDrawing.Note] {
        var out: [KDrawing.Note] = []
        for rod in rods {
            out.append(.init(at: P2((rod.a.x + rod.b.x) / 2, rod.a.y - 45), text: "tubo a \(tallerCm(rod.a.y))"))
        }
        let shelves = panels.filter { $0.role == .shelf }
        let first = Set(shelves.filter { $0.lo.x < leftmost + 1 }.map { ($0.lo.y * 10).rounded() })
        for p in shelves where p.lo.x >= leftmost + 1 && !first.contains((p.lo.y * 10).rounded()) {
            out.append(.init(at: P2((p.lo.x + p.hi.x) / 2, p.hi.y + 30), text: "arriba a \(tallerCm(p.hi.y))"))
        }
        return out
    }

    /// Cut from front to back through the middle of the last compartment of a front, seen from its right. The wall is at the left.
    func sideDrawing(_ arm: Int = 0, title: String = "Corte de lado") -> KDrawing {
        var d = KDrawing(title: title)
        let deep = arm == 0 ? size.z : side?.y ?? 0, long = frontLength(arm)
        // Where the cut goes: away from uprights, and on a corner cabinet well away from the corner.
        let uprights = panels.filter { ($0.role == .side || $0.role == .divider) && $0.arm == arm }.map { arm == 0 ? ($0.lo.x, $0.hi.x) : ($0.lo.z, $0.hi.z) }.sorted { $0.0 < $1.0 }
        var at = long / 2
        if isCorner, uprights.count >= 1 {
            let corner = arm == 0 && !atLeft
            let other = arm == 0 ? side?.y ?? 0 : size.z
            // Halfway between the other part's front and the far end's side.
            at = corner ? (uprights[0].1 + (long - other)) / 2 : (uprights[uprights.count - 1].0 + other) / 2
            if let divider = uprights.dropFirst(corner ? 1 : 0).dropLast(corner ? 0 : 1).first(where: { abs(($0.0 + $0.1) / 2 - at) < 40 }) { at = divider.1 + 60 }
        } else if uprights.count > 2 {
            at = (uprights[0].1 + uprights[1].0) / 2
        } else if panels.filter({ $0.role == .door }).count == 2 {
            at = long / 4
        }
        for p in panels {
            let lo = arm == 0 ? p.lo.x : p.lo.z, hi = arm == 0 ? p.hi.x : p.hi.z
            guard lo < at, at < hi, p.outline.isEmpty || !p.role.isFront else { continue }
            var a = arm == 0 ? p.lo.z : p.lo.x, b = arm == 0 ? p.hi.z : p.hi.x
            if arm == 1, !atLeft { (a, b) = (size.x - b, size.x - a) }
            if !p.outline.isEmpty {
                // A level board in L: as deep as this part of it is.
                // An open one has no doors to stay behind.
                let isOpen = !panels.contains { $0.role.isFront }
                let box = isOpen ? deep : deep - style.front - KCabinetStyle.bumper
                a = style.back
                b = p.role == .shelf ? box - (isOpen ? KCabinetStyle.shelfSetback : KCabinetStyle.post + 2) : box
                if p.role == .rail { a = box - KCabinetStyle.rail }
            }
            d.shapes.append(.init(points: [P2(a, p.lo.y), P2(b, p.lo.y), P2(b, p.hi.y), P2(a, p.hi.y)], look: p.role.isFront ? .front : .cut))
        }
        if size.y - top > 1 {
            d.shapes.append(.init(points: [P2(0, top), P2(deep + style.overhang, top), P2(deep + style.overhang, size.y), P2(0, size.y)], look: .worktop))
        }
        d.shapes.append(.init(points: [P2(0, hangs ? -40 : 0), P2(0, size.y + 40)], closed: false, look: .wall))
        if !hangs { d.shapes.append(.init(points: [P2(-20, 0), P2(deep + 60, 0)], closed: false, look: .wall)) }
        let F = own(arm == 0 ? .depth : .sideDepth, deep)
        d.dims.append(.init(a: P2(0, 0), b: P2(deep, 0), text: F.0, known: F.1, off: 1))
        if size.y - top > 1 {
            d.dims.append(.init(a: P2(deep, size.y), b: P2(deep + style.overhang, size.y), text: tallerCm(style.overhang), off: -1))
        }
        if bottom > 0 { d.notes.append(.init(at: P2(deep * 0.42, bottom / 2), text: legs.isEmpty ? "zoclo remetido \(tallerCm(style.kickRecess))" : "patas a la vista")) }
        return d
    }

    /// Cut level just above the floor, seen from above, with the doors' swings.
    func topDrawing(title: String = "Corte visto desde arriba") -> KDrawing {
        var d = KDrawing(title: title)
        d.fromAbove = true
        let y = (panels.first { $0.role == .floor }?.hi.y ?? bottom) + 40
        for p in panels where p.role == .floor { d.shapes.append(.init(points: p.plan, look: .seen)) }
        for p in panels where p.role == .shelf || p.role == .tabletop { d.shapes.append(.init(points: p.plan, look: .hidden)) }
        for p in panels where p.lo.y < y && p.hi.y > y && p.role != .drawerBox {
            d.shapes.append(.init(points: p.plan, look: p.role.isFront ? .front : .cut))
            if p.role == .door, case .swing(let hinge, let along, let out)? = p.move {
                let far = p.plan.map { simd_dot($0 - hinge, along) }.max() ?? 0
                let arc = (0...12).map { k -> P2 in
                    let a = Double(k) / 12 * Double.pi / 2
                    return hinge + (along * cos(a) + out * sin(a)) * far
                }
                d.shapes.append(.init(points: [hinge] + arc.reversed() + [hinge], closed: false, look: .swing))
            }
        }
        if let side {
            let corner = P2(atLeft ? 0 : size.x, 0), end = P2(atLeft ? size.x : 0, 0), down = P2(corner.x, side.x)
            d.shapes.append(.init(points: [end, corner, down], closed: false, look: .wall))
            func X(_ x: Double) -> Double { atLeft ? x : size.x - x }
            let A = own(.along, size.x), B = own(.sideAlong, side.x), FA = own(.depth, size.z), FB = own(.sideDepth, side.y)
            d.dims.append(.init(a: P2(min(corner.x, end.x), 0), b: P2(max(corner.x, end.x), 0), text: "A = \(A.1 ? A.0 : "POR MEDIR")", known: A.1, off: -1.6))
            let s = atLeft ? 1.0 : -1.0
            d.dims.append(.init(a: corner, b: down, text: "B = \(B.1 ? B.0 : "POR MEDIR")", known: B.1, off: 1.6 * s))
            d.dims.append(.init(a: P2(X(size.x), 0), b: P2(X(size.x), size.z), text: "FA = \(FA.1 ? FA.0 : "POR MEDIR")", known: FA.1, off: -1.2 * s))
            d.dims.append(.init(a: P2(min(X(0), X(side.y)), side.x), b: P2(max(X(0), X(side.y)), side.x), text: "FB = \(FB.1 ? FB.0 : "POR MEDIR")", known: FB.1, off: 1.2))
            if let curve = panels.first(where: { $0.role == .curve || ($0.role == .door && !$0.outline.isEmpty) }), !curve.outline.isEmpty {
                let R = own(.curve, curve.width.mm / (Double.pi / 2)), middle = curve.outline[curve.outline.count / 4]
                d.notes.append(.init(at: middle + P2(150 * s, 90), text: R.1 ? "R = \(R.0)" : R.0, known: R.1))
            }
            // Where the uprights stand, from the corner, and the doors.
            for arm in 0..<2 {
                for p in panels where p.role == .divider && p.arm == arm {
                    let at = arm == 0 ? (atLeft ? (p.lo.x + p.hi.x) / 2 : size.x - (p.lo.x + p.hi.x) / 2) : (p.lo.z + p.hi.z) / 2
                    let whole = arm == 0 ? size.x : side.x
                    let known = missing.allSatisfy { $0 == .height }
                    if arm == 0 {
                        d.dims.append(.init(a: P2(min(X(at), end.x), 0), b: P2(max(X(at), end.x), 0), text: known ? "\(tallerCm(whole - at)) al centro de la división" : "POR MEDIR", known: known, off: -0.6))
                    }
                }
            }
        } else {
            d.shapes.append(.init(points: [P2(0, 0), P2(size.x, 0)], closed: false, look: .wall))
            let W = own(.along, size.x), F = own(.depth, size.z)
            d.dims.append(.init(a: P2(0, 0), b: P2(size.x, 0), text: W.0, known: W.1, off: -1))
            d.dims.append(.init(a: P2(0, 0), b: P2(0, size.z), text: F.0, known: F.1, off: 1))
            if let one = panels.first(where: { $0.role == .side }) {
                let t = text(one.width)
                d.dims.append(.init(a: P2(size.x, one.lo.z), b: P2(size.x, one.hi.z), text: "\(t.0) costado", known: t.1, off: -1))
            }
        }
        return d
    }

    /// The boards that are no rectangle, each flat with its sizes.
    var shapedDrawings: [KDrawing] {
        guard side != nil else { return [] }
        var out: [KDrawing] = [], done: [String] = []
        for p in panels where !p.outline.isEmpty && !p.role.isFront && !done.contains(p.name) {
            done.append(p.name)
            let row = cutList.first { $0.name == p.name }
            var d = KDrawing(title: "\(row?.mark ?? ""). \(p.name)")
            d.fromAbove = true
            d.shapes = [.init(points: p.plan, look: .front)]
            let a = P2(p.lo.x, p.lo.z), b = P2(p.hi.x, p.hi.z)
            // Which of its two sizes on the cut list lies across the page.
            let flat = abs(p.length.mm - (b.x - a.x)) <= abs(p.width.mm - (b.x - a.x)), across = text(flat ? p.length : p.width), down = text(flat ? p.width : p.length)
            d.dims.append(.init(a: P2(a.x, a.y), b: P2(b.x, a.y), text: across.0, known: across.1, off: -1))
            d.dims.append(.init(a: P2(atLeft ? a.x : b.x, a.y), b: P2(atLeft ? a.x : b.x, b.y), text: down.0, known: down.1, off: atLeft ? 1 : -1))
            out.append(d)
        }
        return out
    }
}

// MARK: in the plan

extension KitchenPlan {
    /// Whether a made-to-measure cabinet is drawn as boards. Store products are bought as they are, and the
    /// modern bathroom draws its own furniture.
    private func isBuilt(_ it: KItem) -> Bool {
        it.kind.isCabinetry && it.product == nil && modernBath != true
    }

    /// How far the corner a cabinet turns is from square, in degrees.
    func cornerSkew(_ it: KItem) -> Double? {
        guard let w = it.wall, let side = cornerSide(it) else { return nil }
        let c = max(-1, min(1, abs(simd_dot(frame(w).axis, frame(side.wall).axis))))
        return asin(c) * 180 / Double.pi
    }

    /// The cabinet as it is built where it stands: its doors hang so that they open. nil for what no workshop
    /// builds, and for sizes or a corner that leave nothing to build.
    func cabinet(_ it: KItem) -> KCabinet? {
        guard var made = boxed(it) else { return nil }
        if it.kind == .wallCabinet, it.corner != nil { made.askAboutHanging() }
        made.hangs = it.kind == .wallCabinet
        made.professional += hanging(it, made)
        return made
    }

    private func boxed(_ it: KItem) -> KCabinet? {
        guard isBuilt(it) else { return nil }
        let style = cabinetStyle(for: it)
        if it.kind.isFurniture { return KCabinet.furniture(it, style: style) }
        if it.corner != nil {
            guard let skew = cornerSkew(it), skew < 1 else { return nil }
            guard let first = KCabinet.cornered(it, style: style) else { return nil }
            let hang = (0..<2).map { arm -> Bool in
                guard let door = first.lastDoor(arm: arm) else { return true }
                return opens(door, of: first, it) >= 85 && !isBesideDeeper(it, arm: arm)
            }
            return hang.contains(false) ? KCabinet.cornered(it, style: style, hangAtEnd: hang) : first
        }
        let blocked = it.standsOnFloor && it.build?.front == nil && !it.kind.isWorkPlace && (frontClearance(it) ?? 1000) < 50
        let left = KCabinet.plain(it, style: style, hinge: .left, blocked: blocked)
        if let chosen = it.build?.hinge { return chosen == .left ? left : KCabinet.plain(it, style: style, hinge: .right, blocked: blocked) }
        guard let one = left, one.doors.count == 1, let door = one.doors.first,
              let other = KCabinet.plain(it, style: style, hinge: .right, blocked: blocked), let second = other.doors.first else { return left }
        let a = opens(door, of: one, it), b = opens(second, of: other, it)
        if abs(a - b) > 1 { return a > b ? one : other }
        // Both open: the handle goes on the side of what stands out, so the open door is away from it.
        let out = standingOut(beside: it)
        return out.left > out.right + 5 ? other : one
    }

    /// Whether something at the far end of a corner cabinet's front stands out past it, as a fridge does: a door
    /// hung there would open flat against it.
    private func isBesideDeeper(_ it: KItem, arm: Int) -> Bool {
        guard let corner = it.corner, let own = it.wall, let side = cornerSide(it) else { return false }
        let wall = arm == 0 ? own : side.wall, deep = arm == 0 ? it.depth : corner.depth
        guard let span = stretch(of: it, on: wall) else { return false }
        let atRight = arm == 0 ? corner.atLeft : side.atItsLeft, end = atRight ? span.b : span.a
        return items.contains { other in
            guard other.id != it.id, other.wall == wall, other.corner == nil, other.mount < it.top - 1, it.mount < other.top - 1 else { return false }
            let near = atRight ? other.offset - end : end - other.offset - other.width
            return abs(near) < Self.widestFiller && other.gap + (other.own?.depthWithHandlesMM ?? other.depth) > deep + 20
        }
    }

    /// How far what stands at each side of an item reaches past its front.
    private func standingOut(beside it: KItem) -> (left: Double, right: Double) {
        guard let w = it.wall, it.corner == nil else { return (0, 0) }
        var left = 0.0, right = 0.0
        for other in items where other.id != it.id && other.wall == w && other.corner == nil && other.mount < it.top - 1 && it.mount < other.top - 1 {
            let past = other.gap + (other.own?.depthWithHandlesMM ?? other.depth) - it.gap - it.depth
            if abs(other.offset + other.width - it.offset) < 100 { left = max(left, past) }
            if abs(it.offset + it.width - other.offset) < 100 { right = max(right, past) }
        }
        return (left, right)
    }

    /// From an item's own frame, seen from above, to the plan.
    func placing(_ it: KItem) -> (P2) -> P2 {
        let fp = footprint(it)
        let a = fp[1] - fp[0], b = fp[3] - fp[0]
        let x = a / max(simd_length(a), 1e-9), z = b / max(simd_length(b), 1e-9)
        return { p in fp[0] + x * p.x + z * p.y }
    }

    /// How far a door opens before it meets something, in degrees, up to a right angle.
    func opens(_ door: KPanel, of cabinet: KCabinet, _ it: KItem) -> Double { swing(door, of: cabinet, it).degrees }

    /// The same, and what it meets: an item's name, or nil for a wall.
    func swing(_ door: KPanel, of cabinet: KCabinet, _ it: KItem) -> (degrees: Double, hits: String?) {
        let put = placing(it)
        let low = it.mount + door.lo.y, high = it.mount + door.hi.y
        var solid: [(ring: [P2], name: String?)] = []
        for other in items where other.id != it.id && other.mount < high - 1 && low < other.top - 1 && other.kind != .niche {
            // An appliance as deep as it is with its handles.
            var whole = other
            if let reach = other.own?.depthWithHandlesMM, reach > other.depth, other.corner == nil, other.wall != nil { whole.depth = reach }
            for ring in parts(of: whole) { solid.append((ring, other.title)) }
        }
        for w in 0..<wallCount {
            let f = frame(w)
            solid.append(([f.point(0, 0), f.point(f.length, 0), f.point(f.length, -100), f.point(0, -100)], nil))
        }
        for step in 1...18 {
            for piece in cabinet.swept(door, open: Double(step) / 18) {
                let ring = piece.map(put)
                if let hit = solid.first(where: { outlinesOverlap(ring, $0.ring, slack: 2) }) { return (Double(step - 1) * 5, hit.name) }
            }
        }
        return (90, nil)
    }

    /// Every solid of a cabinet with its worktop, and with the sink or hob set into it, in the item's own frame.
    func cabinetParts(_ it: KItem, open: Double = 0) -> [KPart]? {
        guard let cabinet = cabinet(it) else { return nil }
        var parts = cabinet.parts(open: open)
        let s = cabinetStyle(for: it).safe, tint = s.finish.topTint
        if it.kind.isSetIntoCabinet, let set = it.setIntoParts(s) {
            return parts + set.map { part in
                guard part.skin == .worktop else { return part }
                var stone = part
                stone.tint = tint
                return stone
            }
        }
        guard it.height - cabinet.top > 1 else { return parts }
        let y = (it.height + cabinet.top) / 2
        var ring = [P2(0, 0), P2(it.width, 0), P2(it.width, it.depth + s.overhang), P2(0, it.depth + s.overhang)]
        if it.corner != nil {
            guard let shape = cornerShape(it, overhang: s.overhang) else { return parts }
            let fp = footprint(it), x = (fp[1] - fp[0]) / max(simd_distance(fp[0], fp[1]), 1e-9), z = (fp[3] - fp[0]) / max(simd_distance(fp[0], fp[3]), 1e-9)
            ring = shape.outline.map { P2(simd_dot($0 - fp[0], x), simd_dot($0 - fp[0], z)) }
        }
        var slab = KPart(shape: .plate(ring, holes: [], thick: it.height - cabinet.top), centre: SIMD3(0, y, 0), skin: .worktop)
        slab.tint = tint
        parts.append(slab)
        return parts
    }

    // MARK: gaps

    /// A gap between two cabinets on one wall too narrow for anything but a filler strip. The worktop runs over it, unless
    /// both reach past worktop height.
    struct Gap: Equatable {
        var wall: Int
        var span: KSpan
        var left: UUID
        var right: UUID
        /// From the wall to the back of the cabinets, and from there to their fronts.
        var out: Double
        var depth: Double
        /// Off the floor, as the cabinets beside it, and from there up.
        var bottom: Double
        var height: Double
        var worktop: Bool
    }

    static let widestFiller = 60.0

    var gaps: [Gap] {
        var out: [Gap] = []
        for w in 0..<wallCount {
            let row = items.compactMap { it -> (KItem, KSpan)? in
                guard isBuilt(it), !it.kind.isFurniture, it.standsOnFloor, it.kind != .wallCabinet, let span = stretch(of: it, on: w) else { return nil }
                return (it, span)
            }.sorted { $0.1.a < $1.1.a }
            for (a, b) in zip(row, row.dropFirst()) where b.1.a - a.1.b > 5 && b.1.a - a.1.b <= Self.widestFiller {
                // Something else may stand there, as a bottle rack.
                let span = KSpan(a: a.1.b, b: b.1.a)
                if items.contains(where: { it in stretch(of: it, on: w).map { $0.a < span.b - 1 && $0.b > span.a + 1 && it.standsOnFloor } ?? false }) { continue }
                func front(_ it: KItem) -> Double { it.wall == w ? it.gap + it.depth : it.corner?.depth ?? it.depth }
                let back = min(a.0.wall == w ? a.0.gap : 0, b.0.wall == w ? b.0.gap : 0)
                let counters = [a.0, b.0].filter { $0.kind.hasCounter }, high = counters.isEmpty ? [a.0, b.0] : counters, low = max(a.0.mount, b.0.mount)
                out.append(Gap(wall: w, span: span, left: a.0.id, right: b.0.id, out: back, depth: min(front(a.0), front(b.0)) - back,
                               bottom: low, height: (high.map(\.top).min() ?? low) - low, worktop: !counters.isEmpty))
            }
        }
        return out
    }

    // MARK: what is still to be settled before cutting

    /// Sizes that are the app's usual ones and that nobody has typed or confirmed.
    func usualSizes(_ it: KItem) -> [KCornerSize] {
        guard isBuilt(it) else { return [] }
        let usual = it.kind.defaults, given = it.given ?? [], missing = it.missingSizes
        var out: [KCornerSize] = []
        func check(_ which: KCornerSize, _ mm: Double, _ start: Double) {
            if abs(mm - start) < 0.5, !given.contains(which), !missing.contains(which), !it.drawnSizes.contains(which) { out.append(which) }
        }
        check(.depth, it.depth, usual.depth)
        if let corner = it.corner { check(.sideDepth, corner.depth, usual.depth) }
        check(.height, it.height, usual.height)
        return out
    }

    /// Every size of it that is a number but that nobody has typed or confirmed: the usual ones, and the ones set by finger.
    func openSizes(_ it: KItem) -> [KCornerSize] {
        let usual = usualSizes(it), drawn = it.drawnSizes
        return KCornerSize.allCases.filter { usual.contains($0) || drawn.contains($0) }
    }

    /// Colours and materials nobody has chosen, and the ones the app proposed and nobody has confirmed.
    private func undecided(_ made: [KItem]) -> [BeforeCutting] {
        var out: [BeforeCutting] = []
        if let look {
            out.append(BeforeCutting(es: "Acabados y herrajes: «\(look.nombre)» es lo sugerido por la app. Falta que el cliente lo confirme", en: "The look, \(look.name), is the app's suggestion. Confirm it, or change it, in Look and hardware."))
        }
        let counters = made.contains { $0.kind.hasCounter && $0.standsOnFloor }
        var open: [String] = [], en: [String] = []
        for it in made {
            for row in finishing(it).rows(counters: counters && it.kind.hasCounter, style: cabinetStyle(for: it)) where row.open && !open.contains(row.what.lowercased()) {
                open.append(row.what.lowercased())
                en.append(KFinishRow.english[row.what] ?? "")
            }
        }
        if !open.isEmpty {
            out.append(BeforeCutting(es: "Por definir con el cliente: \(open.joined(separator: ", "))", en: "Choose \(en.filter { !$0.isEmpty }.joined(separator: ", ")) in Look and hardware."))
        }
        return out
    }

    struct BeforeCutting: Equatable {
        /// For the sheet.
        var es: String
        /// For the app.
        var en: String
    }

    /// What has to be measured or decided before anybody cuts, in the order it is done on site.
    var beforeCutting: [BeforeCutting] {
        var out: [BeforeCutting] = []
        let made = items.filter(isBuilt)
        guard !made.isEmpty else { return out }
        for w in 0..<wallCount where made.contains(where: { stretch(of: $0, on: w) != nil }) {
            if isMeasured(wall: w) { continue }
            let camera = KWallLevel.allCases.contains { measure(.wall(w, $0))?.by == .camera }, typedOnce = w < typed.count && typed[w] != nil
            let how = typedOnce ? ("medida solo a una altura", "measured at one height only")
                : camera ? ("según la cámara del teléfono, que falla por unos cm", "from the phone's camera, good to a few cm")
                : source == "scan" ? ("según el escaneo, que falla por unos cm", "from the scan, good to a few cm") : ("según el dibujo", "from the drawing")
            let high = levels(wall: w).contains(.high)
            out.append(BeforeCutting(es: "Pared \(w + 1), de esquina a esquina, ya terminada: \(tallerCm(wallLength(w))) cm \(how.0). Medir con cinta o láser al piso\(high ? ", a la altura de la cubierta y arriba" : " y a la altura de la cubierta"), y usar la menor",
                                     en: "Wall \(w + 1), corner to corner, once it is finished: \(cmText(wallLength(w))) \(how.1). Measure with a tape or laser at the floor\(high ? ", at worktop height and higher up" : " and at worktop height"), and use the shortest."))
        }
        for it in made {
            guard let w = it.wall, let side = cornerSide(it) else { continue }
            if let m = measure(.square(w, side.wall)), m.by.isExact {
                guard let skew = outOfSquare(w, side.wall, over: max(it.width, it.corner?.length ?? 0)) else { continue }
                out.append(BeforeCutting(es: "La esquina de las paredes \(w + 1) y \(side.wall + 1) mide \(String(format: "%.1f", skew.degrees))°, no está a escuadra: \(tallerCm(skew.off)) cm de diferencia en el extremo del mueble. Ajustar el mueble a las paredes",
                                         en: "Walls \(w + 1) and \(side.wall + 1) meet at \(String(format: "%.1f", skew.degrees))°, not square: \(cmText(skew.off)) off at the end of the cabinet. Fit it to the walls."))
                continue
            }
            out.append(BeforeCutting(es: "Escuadra de la esquina de las paredes \(w + 1) y \(side.wall + 1): 60 cm sobre una y 80 cm sobre la otra deben dar 100 cm en diagonal",
                                     en: "Whether the corner of walls \(w + 1) and \(side.wall + 1) is square: 60 cm along one and 80 cm along the other should be 100 cm across."))
        }
        for it in made {
            for size in it.missingSizes {
                let w = (it.wall ?? 0) + 1, other = (cornerSide(it)?.wall ?? 0) + 1
                let most = cornerShape(it)?.largestRadius ?? 0
                switch size {
                case .along: out.append(BeforeCutting(es: "\(it.title): largo sobre la pared \(w)", en: "\(it.title): its length along wall \(w)."))
                case .depth: out.append(BeforeCutting(es: "\(it.title): fondo sobre la pared \(w)", en: "\(it.title): its depth on wall \(w)."))
                case .sideAlong: out.append(BeforeCutting(es: "\(it.title): largo sobre la pared \(other)", en: "\(it.title): its length along wall \(other)."))
                case .sideDepth: out.append(BeforeCutting(es: "\(it.title): fondo sobre la pared \(other)", en: "\(it.title): its depth on wall \(other)."))
                case .curve: out.append(BeforeCutting(es: "\(it.title): radio de la curva (\(tallerCm(most)) cm como máximo con estas medidas)", en: "\(it.title): the radius of its curve, \(cmText(most)) at most with these sizes."))
                case .height: out.append(BeforeCutting(es: "\(it.title): alto con cubierta", en: "\(it.title): its height with the worktop."))
                }
            }
        }
        out += undecided(made)
        var depths: [String] = [], heights: [String] = []
        for it in made {
            let usual = usualSizes(it)
            if usual.contains(.depth) || usual.contains(.sideDepth) { depths.append("\(it.title) \(tallerCm(it.depth)) cm") }
            if usual.contains(.height), it.kind.isFurniture {
                out.append(BeforeCutting(es: "\(it.title): alto de \(tallerCm(it.height)) cm, valor usual sin confirmar", en: "\(it.title): \(cmText(it.height)) high, a usual size nobody has confirmed."))
            } else if usual.contains(.height) { heights.append("\(it.title) \(tallerCm(it.height)) cm") }
        }
        out += partsToMeasure
        for it in made { out += drawnToSettle(it) }
        out += hangingToSettle
        if !depths.isEmpty { out.append(BeforeCutting(es: "Fondo, valor usual sin confirmar: \(depths.joined(separator: ", "))", en: "Depth, a usual size nobody has confirmed: \(depths.joined(separator: ", ")).")) }
        if !heights.isEmpty { out.append(BeforeCutting(es: "Alto con cubierta, valor usual sin confirmar: \(heights.joined(separator: ", "))", en: "Height with the worktop, a usual size nobody has confirmed: \(heights.joined(separator: ", ")).")) }
        for gap in gaps {
            let high = gap.height - (gap.worktop ? cabinetStyle.safe.worktop : 0) - cabinetStyle.safe.kickHeight - 3
            out.append(BeforeCutting(es: "Hueco de \(tallerCm(gap.span.length)) cm en la pared \(gap.wall + 1): cambia con la medida real de la pared. Se cierra con una tira de ajuste cortada en obra, de \(tallerCm(high)) cm de alto",
                                     en: "The \(cmText(gap.span.length)) gap on wall \(gap.wall + 1) changes with the wall's real length. A filler strip cut on site closes it."))
        }
        for it in made where it.kind == .sink {
            if let clash = it.sinkClash(cabinetStyle.safe) { out.append(BeforeCutting(es: "\(it.title): \(clash.es)", en: "\(it.title): \(clash.en)")) }
            for (kind, es, en) in [(KServiceKind.water, "la toma de agua", "the water supply"), (.drain, "el desagüe", "the drain")] {
                guard let s = service(kind, for: it) else {
                    out.append(BeforeCutting(es: "\(it.title): dónde sale \(es) en la pared, a lo ancho y a lo alto", en: "\(it.title): where \(en) comes out of the wall, across and up."))
                    continue
                }
                if let w = it.wall, s.wall != w {
                    out.append(BeforeCutting(es: "\(it.title): \(es) se midió en la pared \(s.wall + 1) y el mueble está en la pared \(w + 1). Medir dónde sale en la pared \(w + 1)",
                                             en: "\(it.title): \(en) was measured on wall \(s.wall + 1), and the cabinet is on wall \(w + 1). Measure where it comes out of wall \(w + 1)."))
                    continue
                }
                if measure(.service(s.id, up: false))?.by.isExact == true, measure(.service(s.id, up: true))?.by.isExact == true { continue }
                out.append(BeforeCutting(es: "\(it.title): confirmar con cinta dónde sale \(es): en el plano a \(tallerCm(s.offset)) cm de la esquina izquierda y \(tallerCm(s.height)) cm del piso",
                                         en: "\(it.title): confirm with a tape where \(en) comes out. The plan has it \(cmText(s.offset)) from the left corner and \(cmText(s.height)) up."))
            }
            if it.own != nil {
                if let a = measure(.hole(it.id, across: true)), let b = measure(.hole(it.id, across: false)), a.by.isExact, b.by.isExact { continue }
                out.append(BeforeCutting(es: "\(it.title): hueco de la cubierta con la plantilla o con la tarja en la mano; su medida de corte no está publicada",
                                         en: "\(it.title): the hole in the worktop, from its template or the sink itself; its cut-out size is not published."))
            }
        }
        for o in openings where !isMeasured(opening: o) {
            guard o.wall < wallCount, made.contains(where: { it in stretch(of: it, on: o.wall).map { $0.a < o.offset + o.width && $0.b > o.offset } ?? false }) else { continue }
            let es = o.kind == .window ? "la ventana" : o.kind == .door ? "la puerta" : "el paso"
            out.append(BeforeCutting(es: "Pared \(o.wall + 1): confirmar con cinta \(es)" + (o.sill > 0 ? ", en el plano a \(tallerCm(o.sill)) cm del piso" : ""),
                                     en: "Wall \(o.wall + 1): confirm the \(o.kind.label.lowercased()) with a tape" + (o.sill > 0 ? ". The plan has its bottom \(cmText(o.sill)) up." : ".")))
        }
        if made.contains(where: { $0.top > 1300 }), measure(.ceiling)?.by.isExact != true {
            out.append(BeforeCutting(es: "Altura del techo donde van los muebles altos o colgados: en el plano \(tallerCm(ceiling)) cm, sin confirmar",
                                     en: "The ceiling where the tall or hung cabinets go: the plan has \(cmText(ceiling)), which nobody has confirmed."))
        }
        return out
    }
}

// MARK: a sink's cabinet as wide as it has to be

/// A cabinet made wider for the sink or hob it carries, and what gave up the space.
struct KWidening: Equatable {
    struct Change: Equatable {
        var id: UUID
        var title: String
        var from: Double
        var to: Double
    }
    var need: Double
    var cabinet: Change
    var others: [Change]
    /// The plan with the change made; nil when there is no room.
    var plan: KitchenPlan?
    /// Why there is no room.
    var problem: String?

    private static func size(_ mm: Double) -> String {
        let inches = mm / 25.4
        return cmText(mm) + (abs(inches * 2 - (inches * 2).rounded()) < 0.05 ? " (\(NumberText.inches(inches)) in)" : "")
    }

    /// What it does, before it is done: "Make it 91.4 cm (36 in) and Base cabinet 43.2 cm instead of 53.3 cm".
    var offer: String {
        guard plan != nil else { return problem ?? "" }
        let rest = others.map { "\($0.title) \(Self.size($0.to)) instead of \(cmText($0.from))" }
        return "Make its cabinet \(Self.size(cabinet.to))" + (rest.isEmpty ? ", in the free space beside it" : ", and " + rest.joined(separator: " and "))
    }

    /// What was done.
    var said: String {
        guard plan != nil else { return problem ?? "" }
        let rest = others.map { "\($0.title) went from \(cmText($0.from)) to \(Self.size($0.to))" }
        return "\(cabinet.title) needs a cabinet at least \(cmText(need)) wide, so its cabinet went from \(cmText(cabinet.from)) to \(Self.size(cabinet.to)). "
            + (rest.isEmpty ? "There was free space beside it." : "The space came from beside it: " + rest.joined(separator: ", and ") + ".")
    }
}

enum NumberText {
    /// "36", "17 1/2".
    static func inches(_ v: Double) -> String {
        let halves = Int((v * 2).rounded())
        return halves % 2 == 0 ? "\(halves / 2)" : "\(halves / 2) 1/2"
    }
}

extension KitchenPlan {
    /// The narrowest a cabinet beside a sink is made to give it room.
    static let narrowestNeighbour = 300.0

    /// The narrowest cabinet the piece set into this one can go in, and nil when it is wide enough.
    func neededWidth(_ it: KItem) -> Double? {
        guard it.kind.isSetIntoCabinet, let own = it.own else { return nil }
        let need = max(own.minBaseMM, own.widthFrom == .estimated ? 0 : own.widthMM)
        return need > it.width + 0.5 ? need : nil
    }

    /// Gives a sink's or a hob's cabinet the width its maker asks for. The space comes from the free wall beside it when the
    /// wall has been measured, then from a made-to-measure cabinet beside it whose width nobody has confirmed. Nothing moves
    /// past what it touches, so nothing overlaps. nil when it is wide enough already.
    func widening(_ id: UUID) -> KWidening? {
        guard let i = items.firstIndex(where: { $0.id == id }), let need = neededWidth(items[i]) else { return nil }
        let it = items[i]
        let same = KWidening.Change(id: id, title: it.title, from: it.width, to: it.width)
        func no(_ why: String) -> KWidening { KWidening(need: need, cabinet: same, others: [], plan: nil, problem: why) }
        func blocks(_ other: KItem) -> Bool { other.id != id && other.mount < it.top - 1 && it.mount < other.top - 1 }
        /// What the wider cabinet would stand in and did not before.
        func meets(_ plan: KitchenPlan) -> KItem? {
            zip(items, plan.items).first { old, new in blocks(old) && !overlap(it, old) && plan.overlap(plan.items[i], new) }?.0
        }
        guard let w = it.wall, w >= 0, w < wallCount, it.corner == nil else {
            // It stands free: no wall and no neighbour to take space from.
            var plan = self
            let wide = (need / 10).rounded(.up) * 10
            plan.items[i].width = wide
            if let hit = meets(plan) { return no("\(it.title) needs a cabinet at least \(cmText(need)) wide, and \(hit.title) is in the way. Move one of them.") }
            func isInside(_ it: KItem) -> Bool { !closed || corners.count < 3 || footprint(it).allSatisfy { pointInside($0, corners) } }
            if isInside(it), !isInside(plan.items[i]) { return no("\(it.title) needs a cabinet at least \(cmText(need)) wide, which would go through the wall beside it. Move it further in.") }
            return KWidening(need: need, cabinet: .init(id: id, title: it.title, from: it.width, to: wide), others: [], plan: plan, problem: nil)
        }
        /// Where something takes up floor the cabinet could grow into, along this wall: also what stands on another wall, or free.
        func taken(_ other: KItem) -> KSpan? {
            if let span = stretch(of: other, on: w) { return span }
            let f = frame(w), rings = parts(of: other).filter { ring in
                let out = ring.map(f.out)
                return (out.min() ?? 0) < it.gap + it.depth - 1 && (out.max() ?? 0) > it.gap + 1
            }
            let along = rings.flatMap { $0.map(f.along) }
            guard let a = along.min(), let b = along.max() else { return nil }
            return KSpan(a: a, b: b)
        }
        let right = it.offset + it.width, length = wallLength(w)
        // What is next to it at each side, and how much free wall there is before that.
        var free = (left: it.offset, right: length - right), next: (left: Int?, right: Int?) = (nil, nil)
        for (j, other) in items.enumerated() where blocks(other) {
            guard let span = taken(other) else { continue }
            if span.b <= it.offset + 1, it.offset - span.b < free.left { free.left = max(0, it.offset - span.b); next.left = j }
            if span.a >= right - 1, span.a - right < free.right { free.right = max(0, span.a - right); next.right = j }
        }
        // No cabinet grows over a doorway, whoever gives the space: how far it can go at each side.
        var reach = (left: Double.infinity, right: Double.infinity), opening: (left: String?, right: String?) = (nil, nil)
        for o in openings where o.wall == w && it.mount < o.sill + o.height - 5 && o.sill < it.top - 5 {
            let name = "the \(o.kind.label.lowercased()) is beside it"
            if o.offset + o.width <= it.offset + 1, it.offset - o.offset - o.width < reach.left { reach.left = max(0, it.offset - o.offset - o.width); opening.left = name }
            if o.offset >= right - 1, o.offset - right < reach.right { reach.right = max(0, o.offset - right); opening.right = name }
        }
        free = (min(free.left, reach.left), min(free.right, reach.right))
        // A scanned wall's free centimetres may not be there: they are left alone unless the wall was measured.
        let measured = source != "scan" || (w < typed.count && typed[w] != nil)
        /// How much a neighbour can give, and why not when it cannot.
        func gives(_ j: Int?, _ most: Double, _ door: String?) -> (Double, String?) {
            guard most > 0.5 else { return (0, door) }
            guard let j else { return (0, nil) }
            let other = items[j]
            guard other.wall == w || other.corner != nil else { return (0, "\(other.title) stands there") }
            guard isBuilt(other), other.own == nil else { return (0, "\(other.title) is not made to measure") }
            guard other.corner == nil else { return (0, "\(other.title) turns the corner") }
            if other.given?.contains(.along) == true { return (0, "you gave \(other.title) its width") }
            let spare = other.width - Self.narrowestNeighbour
            return spare > 0.5 ? (min(spare, most), nil) : (0, "\(other.title) is only \(cmText(other.width)) wide")
        }
        // A neighbour gives only what is left of the way once the free wall is used.
        let left = gives(next.left, reach.left - free.left, opening.left), rightGives = gives(next.right, reach.right - free.right, opening.right)
        let open = measured ? free.left + free.right : 0
        let room = open + left.0 + rightGives.0

        // In whole inches when the cabinets are, as a drawing in inches has them. Otherwise in whole centimetres.
        func inInches(_ mm: Double) -> Bool { let v = mm / 25.4 * 2; return abs(v - v.rounded()) < 0.05 }
        let neighbours = [next.left, next.right].compactMap { $0 }.map { items[$0] }.filter { isBuilt($0) && $0.corner == nil }
        let inches = inInches(it.width) && !neighbours.isEmpty && neighbours.allSatisfy { inInches($0.width) }
        var wide = inches ? (need / 25.4 - 0.01).rounded(.up) * 25.4 : ((need - 0.5) / 10).rounded(.up) * 10
        if wide - it.width > room { wide = need }
        var more = wide - it.width
        guard more <= room + 0.5 else {
            let why = [left.1, rightGives.1].compactMap { $0 }
            return no("\(it.title) needs a cabinet at least \(cmText(need)) wide, \(cmText(need - it.width)) more than it has, and there is no room on wall \(w + 1)"
                      + (why.isEmpty ? "." : ": " + why.joined(separator: ", and ") + ".")
                      + (room > 0.5 ? " Beside it there are \(cmText(room)) to give." : "")
                      + (!measured && free.left + free.right > 5 ? " The scan shows \(cmText(free.left + free.right)) free beside it: type the wall's real length and it can be used." : ""))
        }
        var plan = self, others: [KWidening.Change] = []
        func take(_ amount: Double, left atLeft: Bool, from j: Int?) {
            guard amount > 0.01 else { return }
            if atLeft { plan.items[i].offset -= amount }
            plan.items[i].width += amount
            more -= amount
            guard let j else { return }
            let before = plan.items[j].width
            plan.items[j].width -= amount
            if !atLeft { plan.items[j].offset += amount }
            others.append(.init(id: plan.items[j].id, title: plan.items[j].title, from: before, to: plan.items[j].width))
        }
        if measured {
            take(min(more, free.right), left: false, from: nil)
            take(min(more, free.left), left: true, from: nil)
        }
        // The one with more to spare gives first.
        let order = left.0 >= rightGives.0 ? [true, false] : [false, true]
        for atLeft in order { take(min(more, atLeft ? left.0 : rightGives.0), left: atLeft, from: atLeft ? next.left : next.right) }
        if let hit = meets(plan) { return no("\(it.title) needs a cabinet at least \(cmText(need)) wide, and \(hit.title) is in the way.") }
        return KWidening(need: need, cabinet: .init(id: id, title: it.title, from: it.width, to: plan.items[i].width), others: others, plan: plan, problem: nil)
    }

    /// Whether anything is made to measure, also while its sizes leave no cabinet to draw.
    var hasMadeToMeasure: Bool { items.contains(where: isBuilt) }

    /// Whether there is a made-to-measure floor cabinet to give a height to.
    var hasFloorCabinets: Bool { items.contains { isBuilt($0) && $0.standsOnFloor && $0.kind.hasCounter } }

    /// One height for every made-to-measure floor cabinet, and one depth for those on a wall, so their fronts and worktop
    /// line up. An island has no front to line up with: it keeps its own depth.
    mutating func setFloorCabinets(height: Double? = nil, depth: Double? = nil) {
        for i in items.indices where isBuilt(items[i]) && items[i].standsOnFloor && items[i].kind.hasCounter {
            if let height { items[i].height = height; items[i].settle(.height) }
            if let depth, items[i].wall != nil {
                items[i].depth = depth
                items[i].corner?.depth = depth
                items[i].settle(.depth)
                if items[i].corner != nil { items[i].settle(.sideDepth) }
            }
        }
    }
}

// MARK: the worktop

extension KitchenPlan {
    /// Every worktop from above, with the outline of what is set into it. The wall with the sink is at the top.
    var worktopDrawing: KDrawing? {
        let s = cabinetStyle.safe
        let carriers = items.filter { isBuilt($0) && $0.kind.hasCounter && $0.standsOnFloor }
        guard let lead = carriers.first(where: { $0.kind == .sink }) ?? carriers.first(where: { $0.wall != nil }), let w = lead.wall, w >= 0, w < wallCount else { return nil }
        let f = frame(w)
        func flat(_ p: P2) -> P2 { P2(f.along(p), f.out(p)) }
        var d = KDrawing(title: "Cubierta vista desde arriba")
        d.fromAbove = true
        for it in carriers {
            if let shape = cornerShape(it, overhang: s.overhang) {
                d.shapes.append(.init(points: shape.outline.map(flat), look: .worktop))
                continue
            }
            let put = placing(it), deep = it.depth + s.overhang
            d.shapes.append(.init(points: [P2(0, 0), P2(it.width, 0), P2(it.width, deep), P2(0, deep)].map { flat(put($0)) }, look: .worktop))
        }
        for gap in gaps where gap.worktop {
            let g = frame(gap.wall), deep = gap.out + gap.depth + s.overhang
            d.shapes.append(.init(points: [g.point(gap.span.a, gap.out), g.point(gap.span.b, gap.out), g.point(gap.span.b, deep), g.point(gap.span.a, deep)].map(flat), look: .worktop))
        }
        // Each wall's whole run. A length that hangs on a wall nobody measured, or on a missing size, is not one to cut to.
        for wall in 0..<wallCount {
            let g = frame(wall)
            for span in counterSpans(wall: wall, landingOnly: false) {
                let here = carriers.filter { it in stretch(of: it, on: wall).map { $0.a >= span.a - 1 && $0.b <= span.b + 1 } ?? false }
                guard !here.isEmpty else { continue }
                let sure = here.allSatisfy { !$0.missingSizes.contains($0.wall == wall ? .along : .sideAlong) } && !gaps.contains { $0.wall == wall && $0.span.a >= span.a && $0.span.b <= span.b }
                let a = flat(g.point(span.a, 0)), b = flat(g.point(span.b, 0))
                // Written on the far side of the wall.
                let out = flat(g.point(span.a, -1)) - a, along = b - a
                let sign = simd_dot(P2(-along.y, along.x), out) >= 0 ? 1.0 : -1.0
                d.dims.append(.init(a: a, b: b, text: sure ? tallerCm(span.length) : "≈ \(tallerCm(span.length)), medir en obra", known: sure, off: sign * (wall == w ? 2.2 : 1)))
            }
        }
        for it in carriers where it.kind.isSetIntoCabinet && it.corner == nil {
            guard let own = it.own, own.widthMM > 0, own.depthMM > 0, it.wall == w else { continue }
            let put = placing(it), (a, b) = it.insetCorners(s)
            func at(_ x: Double, _ z: Double) -> P2 { flat(put(P2(x, z))) }
            d.shapes.append(.init(points: [at(a.x, a.y), at(b.x, a.y), at(b.x, b.y), at(a.x, b.y)], look: .sink))
            for bowl in own.look?.bowls ?? [] {
                let front = b.y - bowl.front
                d.shapes.append(.init(points: [at(a.x + bowl.x, front - bowl.depth), at(a.x + bowl.x + bowl.width, front - bowl.depth), at(a.x + bowl.x + bowl.width, front), at(a.x + bowl.x, front)], look: .hidden))
            }
            let across = measure(.hole(it.id, across: true)), deepHole = measure(.hole(it.id, across: false)), middle = at((a.x + b.x) / 2, (a.y + b.y) / 2)
            if let across, let deepHole {
                d.notes.append(.init(at: middle, text: "hueco \(tallerCm(across.mm)) × \(tallerCm(deepHole.mm)) cm, \(across.by.nombre)", known: across.by.isExact && deepHole.by.isExact))
            } else {
                d.notes.append(.init(at: middle, text: "hueco: POR MEDIR", known: false))
            }
            let sure = own.widthFrom != .estimated && own.depthFrom != .estimated
            // From the worktop's left end to it, and its own width.
            if let span = counterSpans(wall: w, landingOnly: false).first(where: { $0.a <= it.offset + 1 && $0.b >= it.offset + it.width - 1 }) {
                let from = it.offset + a.x
                d.dims.append(.init(a: P2(span.a, 0), b: P2(from, 0), text: tallerCm(from - span.a), known: sure, off: -1))
                d.dims.append(.init(a: P2(from, 0), b: P2(from + b.x - a.x, 0), text: sure ? tallerCm(b.x - a.x) : "POR MEDIR", known: sure, off: -1))
            }
            let x = it.offset + a.x + (b.x - a.x) * 0.5, deep = it.depth + s.overhang
            d.dims.append(.init(a: P2(x, b.y), b: P2(x, deep), text: tallerCm(deep - b.y), known: sure, off: 0))
            d.dims.append(.init(a: P2(x, 0), b: P2(x, a.y), text: tallerCm(a.y), known: sure, off: 0))
        }
        let deep = lead.depth + s.overhang, left = stretch(of: lead, on: w).flatMap { span in counterSpans(wall: w, landingOnly: false).first { $0.a <= span.a + 1 && $0.b >= span.b - 1 } }?.a ?? 0
        d.dims.append(.init(a: P2(left, 0), b: P2(left, deep), text: lead.missingSizes.contains(.depth) ? "POR MEDIR" : tallerCm(deep), known: !lead.missingSizes.contains(.depth), off: 1))
        return d
    }

    /// The usual values the sheet is drawn with, for the workshop to check or change.
    var cabinetDefaults: [String] {
        let s = cabinetStyle.safe, f = s.finish, hinge = f.hinge.value
        func cup(_ half: Bool) -> String {
            guard let mm = KCabinet.cupCentre(half: half, style: s) else { return f.hingePart(half: half).plate != nil ? "lo que pida su hoja con este tablero" : "lo que se mida en la bisagra comprada (su fabricante no lo publica)" }
            return mm == mm.rounded() ? "\(Int(mm)) mm" : String(format: "%.1f mm", mm)
        }
        let how = hinge == .plain ? "con resorte" : hinge == .push ? "sin resorte" : "cierre suave"
        let depth = hinge.cup == 13 ? "13" : "11.7"
        let inset = f.door.value.hasFrame ? KDoorStyle.rail / 2 : 45
        let past: Double = 60 + (f.barLong - f.barHoles.value) / 2
        let handles: String
        switch s.handle {
        case .bar: handles = "Jaladeras \(f.handle.by == .chosen ? "elegidas" : "sugeridas, por confirmar"): de barra, \(tallerCm(f.barHoles.value)) cm entre barrenos y \(tallerCm(f.barLong)) cm de largo. En puertas, paradas, a \(tallerCm(inset)) cm del canto que abre, con los barrenos a \(tallerCm(past)) y \(tallerCm(past + f.barHoles.value)) cm de la orilla de arriba (de la de abajo en muebles colgados). En cajones, acostadas y al centro. Más cortas donde no caben. Medir la jaladera antes de barrenar"
        case .knob: handles = "Perillas de 3 cm: a \(tallerCm(inset)) cm del canto que abre y a 6 cm de la orilla de arriba de la puerta (de la de abajo en muebles colgados)"
        case .cup: handles = "Jaladeras de concha al centro de cada cajón, \(tallerCm(KHandleStyle.cupLong)) cm entre tornillos, y perillas de 3 cm en las puertas, a \(tallerCm(inset)) cm del canto que abre y a 6 cm de la orilla"
        case .edge: handles = "Perfil de \(tallerCm(KHandleStyle.edgeLong)) cm atornillado detrás del canto: arriba en puertas bajas y cajones, abajo en muebles colgados, en el canto que abre en puertas altas"
        case .none: handles = "Sin jaladeras: pulsador detrás de cada puerta y correderas que abren al empujar. Dejar libres 3 mm detrás del frente para empujarlo"
        }
        // Those cups go 13 mm into the door: another thickness needs another hinge, so none is named and no hole is given.
        let word = f.hinge.by == .chosen ? "elegidas" : "sugeridas, por confirmar"
        let usual = "de clip, cazoleta de 35 mm, \(hinge.opens)°, \(how)"
        let kinds: String
        switch (f.hingeParts.full, f.hingeParts.half) {
        case (nil, nil): kinds = usual
        case (let p?, nil): kinds = "la recta, \(p.hingeWords); la semicurva, \(usual)"
        case (nil, let p?): kinds = "la recta, \(usual); la semicurva, \(p.hingeWords)"
        case (let p?, let q?): kinds = "la recta, \(p.hingeWords); la semicurva, \(q.hingeWords)"
        }
        // Doors with drawers behind them have a hinge of their own.
        var wide: [String] = []
        if hinge != .wide, madePieces.contains(where: { cabinet($0)?.doors.contains { $0.note.contains("155°") } == true }) {
            if hinge != .push, let mm = KCabinet.cupCentre(half: false, style: s, hinge: .wide) {
                wide = ["Donde hay cajones detrás de una puerta: bisagra recta de 155° (\(KHingePart.blum(.wide, half: false).model)), cazoleta de 11.7 mm de fondo con el centro a \(KArt.mm(mm)) mm del canto; lo demás igual"]
            } else {
                wide = ["Donde hay cajones detrás de una puerta: bisagra recta de 155°, barrenada según su propia hoja"]
            }
        }
        // The holes of the hinges whose sheets were read. One from a shop is drilled from the part itself.
        var cups: [String] = [], bought: [String] = []
        if let p = f.hingeParts.full { bought.append("la recta (\(p.short))") } else { cups.append("a \(cup(false)) del canto en la recta") }
        if let p = f.hingeParts.half { bought.append("la semicurva (\(p.short))") } else { cups.append("a \(cup(true)) en la semicurva") }
        var drill = ""
        if !cups.isEmpty {
            drill = "Barrenos para \(bought.isEmpty ? "esas dos" : "la Blum"), con placa de 0 mm (\(KHingePart.plateModel)): cazoleta de \(depth) mm de fondo con el centro \(cups.joined(separator: " y ")), tornillos a 45 mm entre sí y 9.5 mm más adentro, placa a 37 mm del frente del costado. "
        }
        if !bought.isEmpty { drill += "Barrenos de \(bought.joined(separator: " y de ")): los que se midan en la pieza comprada, probados en un retazo. " }
        drill += "Primera y última bisagra a 10 cm de los extremos de la puerta. Con otra bisagra, los de su propia hoja"
        let hinges: [String] = KCabinet.hingesFit(s) ? [
                "Bisagras \(word): \(kinds). Recta (\(f.hingePart(half: false).model)) donde la puerta cubre todo el costado, semicurva (\(f.hingePart(half: true).model)) donde dos puertas comparten una división. El taller puede poner otra equivalente",
                drill] + wide
            : ["Bisagras: POR ELEGIR. Las usuales de cazoleta (barreno de 13 mm de fondo) son para puertas de 1.6 a 2.4 cm, y estas son de \(tallerCm(s.front)) cm. Elegir una para este grueso y barrenar según su propia hoja"]
        let box: [String] = ["Caja: \(f.boxMaterial.value == .melamine ? "melamina" : f.boxMaterial.value.nombre.lowercased()) de \(tallerCm(s.board)) cm" + (f.boxMaterial.value == .melamine ? " (tablero MDP; en cocina conviene el resistente a la humedad)" : "") + ". Repisas de más de 80 cm de claro: 2.5 cm",
                "Puertas y frentes: \(f.frontMaterial.value.nombre) de \(tallerCm(s.front)) cm, \(f.door.value.nombre), sobrepuestos a la caja, con \(tallerCm(s.gap)) cm entre puertas" + (f.door.value.hasFrame ? ". Marco de \(tallerCm(KDoorStyle.rail)) cm, tablero en ranura de \(tallerCm(KDoorStyle.groove + 1)) cm de fondo; los frentes de menos de 18 cm van de una pieza" : ""),
                "Respaldo: MDF de \(tallerCm(s.back)) cm sobrepuesto por atrás; en gabinetes de pared rectos va entre los costados, metido \(tallerCm(KHanger.recess)) cm, para dejar lugar a los colgadores",
                "Zoclo de \(tallerCm(s.kickHeight)) cm de alto, remetido \(tallerCm(s.kickRecess)) cm, sobre patas niveladoras",
                "Cubierta de \(tallerCm(s.worktop)) cm de grueso que vuela \(tallerCm(s.overhang)) cm; " + (f.top.value?.nombre.lowercased() ?? "material por definir")]
        let rest: [String] = [handles,
                "Las medidas de la lista de corte son de la pieza terminada, con su cubrecanto: descontar el grueso del canto al cortar"]
        return box + hinges + rest
    }
}
