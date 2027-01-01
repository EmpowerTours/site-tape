import Foundation
import simd

// How the hinges and handles look, where they go, what to drill and the steps, drawn from their makers' numbers. The
// drawings are this app's own. Every number says where it was read; one the maker does not give stays open, to be
// measured on the part itself.

/// A line in both languages: the app reads in English, the workshop's pages in Spanish.
struct KSay: Codable, Equatable, Hashable {
    var en: String
    var es: String
    init(_ en: String, _ es: String) { self.en = en; self.es = es }
    /// A number reads the same in both.
    init(_ both: String) { self.init(both, both) }
    func text(_ spanish: Bool) -> String { spanish ? es : en }
}

/// A drawing in millimetres, y upwards.
struct KArt: Codable, Equatable {
    enum Ink: String, Codable { case board, door, metal, dark, hole, ghost, line, move }
    struct Shape: Codable, Equatable {
        var points: [P2]
        var closed = true
        var ink: Ink
    }
    /// A length written beside the line from `a` to `b`, `off` millimetres to its left going from a to b.
    struct Dim: Codable, Equatable {
        var a: P2
        var b: P2
        var off: Double
        var text: KSay
    }
    struct Note: Codable, Equatable {
        enum Side: String, Codable { case middle, left, right }
        var at: P2
        var text: KSay
        var side = Side.middle
        /// A number in a circle, explained in `key`.
        var badge = false
    }
    var title: KSay
    var lo: P2
    var hi: P2
    var shapes: [Shape] = []
    var dims: [Dim] = []
    var notes: [Note] = []
    var key: [KSay] = []

    mutating func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ ink: Ink, round r: Double = 0) {
        guard r > 0 else { return put([P2(x0, y0), P2(x1, y0), P2(x1, y1), P2(x0, y1)], ink) }
        var p: [P2] = []
        for (c, from) in [(P2(x1 - r, y0 + r), -90.0), (P2(x1 - r, y1 - r), 0), (P2(x0 + r, y1 - r), 90), (P2(x0 + r, y0 + r), 180)] {
            for k in 0...6 {
                let a: Double = (from + Double(k) * 15) * Double.pi / 180
                p.append(c + P2(cos(a), sin(a)) * r)
            }
        }
        put(p, ink)
    }
    mutating func put(_ points: [P2], _ ink: Ink, closed: Bool = true) { shapes.append(Shape(points: points, closed: closed, ink: ink)) }
    mutating func disc(_ c: P2, _ across: Double, _ ink: Ink) {
        put((0..<36).map { c + P2(cos(Double($0) * .pi / 18), sin(Double($0) * .pi / 18)) * (across / 2) }, ink)
    }
    /// A screw's head with its cross.
    mutating func screw(_ c: P2, _ across: Double = 8) {
        disc(c, across, .dark)
        let r = across * 0.3
        put([c - P2(r, 0), c + P2(r, 0)], .ghost, closed: false)
        put([c - P2(0, r), c + P2(0, r)], .ghost, closed: false)
    }
    mutating func arrow(_ a: P2, _ b: P2, both: Bool = true) {
        let d = simd_normalize(b - a), n = P2(-d.y, d.x), s = min(simd_length(b - a) * 0.35, 9)
        put([a, b], .move, closed: false)
        put([b - d * s + n * s * 0.55, b, b - d * s - n * s * 0.55], .move, closed: false)
        if both { put([a + d * s + n * s * 0.55, a, a + d * s - n * s * 0.55], .move, closed: false) }
    }
    mutating func dim(_ a: P2, _ b: P2, _ off: Double, _ text: KSay) { dims.append(Dim(a: a, b: b, off: off, text: text)) }
    mutating func note(_ at: P2, _ text: KSay, _ side: Note.Side = .middle) { notes.append(Note(at: at, text: text, side: side)) }
    mutating func badge(_ n: Int, _ at: P2, to: P2? = nil) {
        if let to { put([at, to], .line, closed: false) }
        notes.append(Note(at: at, text: KSay("\(n)"), badge: true))
    }
}

struct KSpec: Codable, Equatable {
    var what: KSay
    /// nil when its maker or shop does not say: to be measured on the part.
    var value: KSay?
}

/// One part explained: the app's sheet and the printed page are both made from it.
struct KGuide: Codable, Equatable {
    var name: KSay
    var about: KSay
    var art: [KArt] = []
    var specs: [KSpec] = []
    var steps: [KSay] = []
    var notes: [KSay] = []
    /// Where the numbers were read, and when.
    var sources: [KSay] = []
}

// MARK: products

/// A hinge as it is bought. One sold for the whole side and one for half of it are two products.
struct KHingePart: Codable, Equatable {
    var model: String
    var half: Bool
    var opens: Int
    var soft: Bool
    /// The plate to buy with it, or nil when it comes in the box.
    var plate: String?
    /// The least and the most between the cup and the door's edge, how far it covers the side beyond that, and the cup's
    /// depth. nil when its maker publishes none of it.
    var drill: Drill?
    /// The shop's own, with whatever was measured on it.
    var shop: KShopPart?
    struct Drill: Codable, Equatable {
        var least: Double
        var most: Double
        var covers: Double
        var deep: Double
        /// How far the arm stands off the side, how deep it reaches in, and how much of the opening the open door takes.
        var arm: Double?
        var reach: Double?
        var takes: Double?
    }

    static let plateModel = "173H7100"

    static func blum(_ hinge: KHinge, half: Bool) -> KHingePart {
        KHingePart(model: "Blum \(hinge.model(half: half))", half: half, opens: hinge.opens, soft: hinge == .soft || hinge == .wide, plate: "Blum \(plateModel)",
                   drill: hinge == .wide ? (half ? nil : Drill(least: 3, most: 8, covers: 11, deep: 11.7)) : Drill(least: 3, most: 7, covers: half ? 1.5 : 11, deep: 13, arm: half ? 31 : 21.5, reach: 66.5, takes: half ? 21.5 : 12))
    }

    /// Home Depot México's, read on its page on December 31, 2026: 110°, listed as soft close, plate and four screws in the
    /// box. Neither its page nor its maker's gives drilling. Its arm is the straight one, for a door that covers the side.
    static let handyHome = KHingePart(shop: KShopPart.known.first { $0.kind == .hinge }!, half: false)
}

extension KHingePart {
    init(shop p: KShopPart, half: Bool) {
        self.init(model: [p.brand, p.model.isEmpty ? p.sku : p.model].filter { !$0.isEmpty }.joined(separator: " "), half: half, opens: p.opens ?? 110, soft: p.soft ?? false, plate: nil, drill: nil, shop: p)
    }
}

// MARK: drawings of a hinge

extension KArt {
    private static func turned(_ p: P2, _ degrees: Double) -> P2 {
        let a = degrees * .pi / 180
        return P2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a))
    }

    /// Cut across at the height of the hinge and seen from above, closed or open: the side on the left, the door in front.
    static func hingeFromAbove(_ part: KHingePart, board: Double, door thick: Double, gap: Double, open: Bool) -> KArt {
        // What its maker does not publish is drawn like the common one, and carries no number.
        let like = KHingePart.blum(.soft, half: part.half).drill!, d = part.drill ?? like, takes = d.takes ?? like.takes!
        let covers = (part.half ? board / 2 : board) - gap / 2
        let edge = -covers, cup = edge + (covers - d.covers) + 17.5
        var a = KArt(title: open ? KSay("Open, from above", "Abierta, vista desde arriba") : KSay("Closed, from above", "Cerrada, vista desde arriba"),
                     lo: P2(-58, open ? -92 : -48), hi: P2(104, open ? 104 : 86))
        a.box(-board, 0, 0, 82, .board)
        a.note(P2(-board - 3, 62), KSay("side", "costado"), .right)
        // The plate on the side and the arm over it.
        a.box(0, 15, 3, 70, .dark)
        a.box(3, 24, 8.5, 62, .metal)
        let arm: [P2] = part.half
            ? [P2(5, 65), P2(13, 65), P2(16, 36), P2(23, 14), P2(31, 7), P2(31, 1), P2(14, 1), P2(7, 14)]
            : [P2(5, 65), P2(14, 65), P2(18, 32), P2(21.5, 10), P2(21.5, 1), P2(6, 1), P2(5, 14)]
        func doorParts(_ place: (P2) -> P2, ghost: Bool) {
            func put(_ p: [P2], _ ink: Ink, closed: Bool = true) { a.put(p.map(place), ghost ? .ghost : ink, closed: closed) }
            // From the door's edge by the hinge: along it, and out of its back.
            put([P2(0, 0), P2(92, 0), P2(92, -thick), P2(0, -thick)], .door)
            let m = cup - edge
            put([P2(m - 17.5, 0), P2(m + 17.5, 0), P2(m + 17.5, -d.deep), P2(m - 17.5, -d.deep)], .hole)
            put([P2(m - 15, 1.2), P2(m + 20, 1.2), P2(m + 20, 0), P2(m - 15, 0)], .metal)
        }
        let nose = part.half ? P2(22, 5) : P2(13, 5)
        if open {
            // At its full opening, where the door's back takes `takes` of the way in.
            let corner = P2(takes, -9), turn = -Double(part.opens)
            doorParts({ corner + turned($0, turn) }, ghost: false)
            let m = cup - edge, b1 = corner + turned(P2(m - 9, -5), turn), b2 = corner + turned(P2(m + 6, -7), turn)
            for (p, q) in [(nose + P2(-5, 0), b1), (nose + P2(5, 1), b2)] {
                let n = simd_normalize(P2(-(q - p).y, (q - p).x)) * 2.2
                a.put([p + n, q + n, q - n, p - n], .metal)
                a.disc(p, 4, .dark)
                a.disc(q, 4, .dark)
            }
            a.put(arm, .metal)
            a.put(stride(from: -12.0, through: -Double(part.opens) + 14, by: -6).map { P2(takes, -9) + turned(P2(80, 0), $0) }, .move, closed: false)
            let tip = P2(takes, -9) + turned(P2(80, 0), -Double(part.opens) + 14)
            a.put([tip + P2(9, 4), tip, tip + P2(4, 9)], .move, closed: false)
            a.note(P2(48, 30), KSay("opens \(part.opens)°", "abre \(part.opens)°"), .left)
            if let takes = part.drill?.takes {
                a.dim(P2(0, 78), P2(takes, 78), 6, KSay(mm(takes)))
                a.put([P2(takes, 78), P2(takes, -9)], .ghost, closed: false)
            }
        } else {
            doorParts({ P2(edge, -1.5) + $0 }, ghost: false)
            a.put(arm, .metal)
            if part.half {
                // The neighbour's door on the other half of the division.
                a.put([P2(-board - edge, -1.5), P2(-58, -1.5), P2(-58, -1.5 - thick), P2(-board - edge, -1.5 - thick)], .ghost)
            }
            a.note(P2(edge + 72, -1.5 - thick / 2), KSay("door", "puerta"))
            if let arm = part.drill?.arm, let reach = part.drill?.reach {
                a.dim(P2(0, 65), P2(arm, 65), 8, KSay(mm(arm)))
                a.dim(P2(40, 65), P2(40, -1.5), 0, KSay(mm(reach)))
            }
            if part.drill != nil {
                a.dim(P2(edge, -1.5 - thick), P2(cup, -1.5 - thick), -9, KSay(mm(cup - edge)))
                a.dim(P2(-board - (part.half ? 0 : 0), 82), P2(0, 82), -46, KSay(mm(board)))
            }
        }
        for p in [P2(10, 56), P2(12, 24)] { a.put([p - P2(0, 3), p + P2(0, 3)], .dark, closed: false) }
        return a
    }

    /// As you see it with the door wide open: the plate and arm on the side, the cup's flange on the door's back.
    static func hingeFace(_ part: KHingePart) -> KArt {
        var a = KArt(title: KSay("With the door open, from inside", "Con la puerta abierta, desde adentro"), lo: P2(-98, -58), hi: P2(66, 46))
        a.box(-98, -40, 0, 40, .board)
        a.box(3, -40, 66, 40, .door)
        a.note(P2(-96, 33), KSay("cabinet side", "costado"), .left)
        a.note(P2(64, 33), KSay("door", "puerta"), .right)
        // The plate's wings, one screw in each.
        a.box(-47, -28, -27, 28, .metal, round: 4)
        for y in [-20.0, 20] { a.screw(P2(-37, y)) }
        // The cup and its flange.
        a.disc(P2(24, 0), 35, .hole)
        a.box(20, -28.5, 42, 28.5, .metal, round: 5)
        a.disc(P2(24, 0), 27, .dark)
        for y in [-22.5, 22.5] { a.screw(P2(33.5, y)) }
        // The arm, from the plate into the cup.
        a.put([P2(-72, -9), P2(-72, 9), P2(-10, 11), P2(-2, 8), P2(24, 7), P2(24, -7), P2(-2, -8), P2(-10, -11)], .metal)
        a.screw(P2(-61, 0), 9)
        if part.plate != nil { a.screw(P2(-41, 0), 7) }
        a.screw(P2(-20, 0), 9)
        a.badge(1, P2(-20, -50), to: P2(-20, -5))
        if part.plate != nil { a.badge(2, P2(-41, -50), to: P2(-41, -4)) }
        a.badge(3, P2(-61, -50), to: P2(-61, -5))
        a.badge(4, P2(-88, 20), to: P2(-41, 20))
        a.badge(5, P2(54, 22.5), to: P2(37, 22.5))
        a.key = [KSay("1 Moves the door sideways", "1 Mueve la puerta a los lados"),
                 part.plate != nil ? KSay("2 Cam on the plate: moves it up and down", "2 Leva de la placa: la sube y la baja") : nil,
                 KSay("3 Moves it in and out", "3 La acerca y la aleja"),
                 part.plate != nil ? KSay("4 Two screws hold the plate", "4 Dos tornillos sujetan la placa")
                    : KSay("4 Two screws hold the plate: loosen them to slide it up or down", "4 Dos tornillos sujetan la placa: aflojarlos para subirla o bajarla"),
                 KSay("5 Two screws hold the cup", "5 Dos tornillos sujetan la cazoleta")].compactMap { $0 }
        return a
    }

    /// The back of a door by its corner: one cup and its two screws. `fromEnd` is the hinge's height from the door's end.
    static func cupDrilling(_ part: KHingePart, centre: Double?, fromEnd: Double) -> KArt {
        var a = KArt(title: KSay("Drill the door's back", "Barrenos en la puerta, por atrás"), lo: P2(-34, -6), hi: P2(112, 152))
        a.box(0, 0, 112, 152, .door)
        let c = P2(centre ?? 21.5, fromEnd)
        a.disc(c, 35, .hole)
        for y in [-22.5, 22.5] { a.disc(c + P2(9.5, y), 3.4, .dark) }
        a.put([c - P2(22, 0), c + P2(26, 0)], .line, closed: false)
        a.put([c - P2(0, 22), c + P2(0, 22)], .line, closed: false)
        func read(_ v: Double) -> KSay { part.drill == nil ? KSay("?") : KSay(mm(v)) }
        a.dim(P2(0, c.y + 30), P2(c.x, c.y + 30), 8, centre == nil || part.drill == nil ? KSay("?") : KSay(mm(c.x)))
        a.dim(P2(c.x + 9.5, c.y - 22.5), P2(c.x + 9.5, c.y + 22.5), -26, read(45))
        a.dim(P2(c.x, c.y - 30), P2(c.x + 9.5, c.y - 30), -6, read(9.5))
        a.dim(P2(0, 0), P2(0, c.y), 18, KSay(mm(fromEnd)))
        a.note(P2(70, 14), KSay("bottom edge (and top)", "orilla (abajo y arriba)"))
        a.note(P2(c.x + 22, c.y - 36), part.drill.map { KSay("Ø35 × \(mm($0.deep)) deep", "Ø35 × \(mm($0.deep)) de fondo") } ?? KSay("Ø ? × ? deep", "Ø ? × ? de fondo"), .left)
        return a
    }

    /// The cabinet's side, seen from inside: the plate's two screws.
    static func plateDrilling(_ part: KHingePart, fromEnd: Double) -> KArt {
        var a = KArt(title: KSay("Drill the cabinet's side", "Barrenos en el costado"), lo: P2(-34, -6), hi: P2(112, 152))
        a.box(0, 0, 112, 152, .board)
        for y in [-16.0, 16] { a.disc(P2(37, fromEnd + y), 3.4, .dark) }
        a.put([P2(0, fromEnd), P2(112, fromEnd)], .line, closed: false)
        func read(_ v: Double) -> KSay { part.drill == nil ? KSay("?") : KSay(mm(v)) }
        a.dim(P2(0, fromEnd + 16), P2(37, fromEnd + 16), 14, read(37))
        a.dim(P2(37, fromEnd - 16), P2(37, fromEnd + 16), -18, read(32))
        a.dim(P2(0, 0), P2(0, fromEnd), 18, KSay(mm(fromEnd)))
        a.note(P2(109, fromEnd + 22), KSay("middle of hinge", "centro de bisagra"), .right)
        a.note(P2(8, 70), KSay("front edge", "canto del frente"), .left)
        a.note(P2(60, 10), KSay("bottom of the box", "piso de la caja"))
        return a
    }

    /// The three ways a hung door moves.
    static func adjusting(_ part: KHingePart) -> KArt {
        var a = KArt(title: KSay("Adjust the door", "Ajustar la puerta"), lo: P2(0, -34), hi: P2(246, 84))
        for (k, x) in [0.0, 86, 172].enumerated() {
            a.box(x, 0, x + 66, 74, .board)
            a.box(x + 5, 5, x + 32, 69, .door)
            a.box(x + 34, 5, x + 61, 69, .door)
            a.disc(P2(x + 28, 56), 3, .dark)
            a.disc(P2(x + 38, 56), 3, .dark)
            let m = P2(x + 18.5, 34)
            switch k {
            case 0: a.arrow(m - P2(15, 0), m + P2(15, 0))
            case 1: a.arrow(m - P2(0, 18), m + P2(0, 18))
            default: a.arrow(m + P2(-9, -14), m + P2(11, 14))
            }
        }
        let known = part.drill != nil
        for (x, name, much) in [(33.0, KSay("1 Sideways", "1 A los lados"), "±2 mm"), (119, part.plate != nil ? KSay("2 Up, down", "2 Altura") : KSay("Up, down", "Altura"), "±2 mm"), (205, KSay("3 In, out", "3 Fondo"), "+3, −2 mm")] {
            a.note(P2(x, -11), name)
            a.note(P2(x, -26), KSay(known ? much : "?"))
        }
        return a
    }

    static func mm(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }
}

// MARK: a hinge explained

extension KGuide {
    /// `centre` is from the door's edge to the middle of the cup on these boards, nil when nobody has published it.
    static func hinge(_ part: KHingePart, board: Double, door: Double, gap: Double, fromEnd: Double = 100) -> KGuide {
        let covers = (part.half ? board / 2 : board) - gap / 2
        let centre = part.drill.flatMap { d -> Double? in
            let k = covers - d.covers
            return k >= d.least && k <= d.most ? k + 17.5 : nil
        }
        let local = part.plate == nil, unread = part.drill == nil && !local
        var g = KGuide(name: KSay("\(part.model), \(part.half ? "half overlay" : "full overlay")", "\(part.model), \(part.half ? "media cubierta (semicurva)" : "cubierta total (recta)")"),
                       about: part.half
                        ? KSay("For two doors that share one board: each covers half of it, so the arm is bent.", "Para dos puertas que comparten un tablero: cada una cubre la mitad, por eso el brazo es curvo.")
                        : KSay("For a door that covers the whole front edge of the cabinet's side. The arm is straight.", "Para una puerta que cubre todo el canto del costado. El brazo es recto."))
        g.art = [.hingeFace(part), .hingeFromAbove(part, board: board, door: door, gap: gap, open: false), .hingeFromAbove(part, board: board, door: door, gap: gap, open: true),
                 .cupDrilling(part, centre: centre, fromEnd: fromEnd), .plateDrilling(part, fromEnd: fromEnd), .adjusting(part)]
        g.specs = [KSpec(what: KSay("Opens", "Abre"), value: part.shop != nil && part.shop?.opens == nil ? nil : KSay("\(part.opens)°")),
                   KSpec(what: KSay("Closing", "Cierre"), value: part.shop != nil && part.shop?.soft == nil ? nil : part.soft ? (local ? KSay("listed as soft close", "anunciada con cierre suave") : KSay("soft, by itself", "suave, por sí sola")) : KSay("no brake", "sin freno"))]
        if let d = part.drill {
            let at = centre.map { KArt.mm($0) }
            g.specs += [KSpec(what: KSay("Cup hole", "Cazoleta"), value: KSay("Ø35 mm, \(KArt.mm(d.deep)) mm deep", "Ø35 mm, \(KArt.mm(d.deep)) mm de fondo")),
                        KSpec(what: KSay("Its middle, from the door's edge", "Su centro, desde el canto de la puerta"), value: at.map { KSay("\($0) mm") }),
                        KSpec(what: KSay("Cup screws", "Tornillos de la cazoleta"), value: KSay("45 mm apart, 9.5 mm behind its middle", "a 45 mm entre sí, 9.5 mm detrás del centro")),
                        KSpec(what: KSay("Plate", "Placa"), value: KSay("\(part.plate ?? ""), 0 mm, sold separately", "\(part.plate ?? ""), de 0 mm, se compra aparte")),
                        KSpec(what: KSay("Plate screws", "Tornillos de la placa"), value: KSay("37 mm from the front edge, 32 mm apart", "a 37 mm del canto del frente, 32 mm entre sí")),
                        KSpec(what: KSay("All four screws", "Los cuatro tornillos"), value: KSay("3.5 × 15 mm, for chipboard", "3.5 × 15 mm, para aglomerado"))]
            if let takes = d.takes { g.specs.append(KSpec(what: KSay("Open, the door takes", "Abierta, la puerta ocupa"), value: KSay("\(KArt.mm(takes)) mm of the opening", "\(KArt.mm(takes)) mm del hueco"))) }
        } else {
            /// What the page says or somebody measured, and which of the two.
            func read(_ size: KShopPart.Size) -> KSay? {
                guard let p = part.shop, let mm = p[keyPath: size.key] else { return nil }
                let own = p.measured.contains(size.rawValue)
                return KSay("\(KArt.mm(mm)) mm" + (own ? ", measured on the part" : ""), "\(KArt.mm(mm)) mm" + (own ? ", medido en la pieza" : ""))
            }
            g.specs += [KSpec(what: KSay("Plate and screws", "Placa y tornillos"), value: local ? (part.shop?.platesInBox == true ? KSay("in the box", "incluidos") : nil) : KSay("\(part.plate ?? ""), sold separately", "\(part.plate ?? ""), se compra aparte")),
                        KSpec(what: KSay("Cup, across", "Cazoleta, diámetro"), value: read(.cup)),
                        KSpec(what: KSay("Cup, deep", "Cazoleta, fondo"), value: read(.cupDeep)),
                        KSpec(what: KSay("Its middle, from the door's edge", "Su centro, desde el canto de la puerta"), value: read(.centre)),
                        KSpec(what: KSay("Cup screws, apart", "Tornillos de la cazoleta, entre sí"), value: read(.cupScrews)),
                        KSpec(what: KSay("Plate screws from the front edge", "Tornillos de la placa, desde el frente"), value: read(.plateFront)),
                        KSpec(what: KSay("Plate screws, apart", "Tornillos de la placa, entre sí"), value: read(.plateScrews))]
        }
        let cup = part.drill.map { KSay("Drill the Ø35 mm cup \(KArt.mm($0.deep)) mm deep with a depth stop: \(KArt.mm(door - $0.deep)) mm of door is left behind it.", "Hacer la cazoleta de Ø35 mm a \(KArt.mm($0.deep)) mm de fondo, con tope: quedan \(KArt.mm(door - $0.deep)) mm de puerta detrás.") }
            ?? KSay("Measure the cup on the hinge, drill a scrap board first, and hang a test door before you drill the real one.", "Medir la cazoleta en la bisagra, perforar primero un retazo y colgar una puerta de prueba antes de perforar la buena.")
        g.steps = [KSay("Mark the middle of each hinge \(KArt.mm(fromEnd / 10)) cm from the door's top and bottom ends.", "Marcar el centro de cada bisagra a \(KArt.mm(fromEnd / 10)) cm de las orillas de arriba y abajo de la puerta."),
                   cup,
                   KSay("Press the cup in square to the door's edge, predrill 3 mm and put in its two screws.", "Meter la cazoleta a escuadra con el canto, taladrar guía de 3 mm y poner sus dos tornillos."),
                   KSay("On the cabinet's side, at the same height, predrill 3 mm for the plate, 12 mm deep so it does not come out the other face.", "En el costado, a la misma altura, taladrar guía de 3 mm para la placa, 12 mm de fondo para no atravesarlo."),
                   part.plate != nil ? KSay("Screw the plate on with its arrow towards the opening.", "Atornillar la placa con su flecha hacia el frente.") : KSay("Slide the plate off the arm, screw it on through the middle of its slots.", "Separar la placa del brazo y atornillarla por el centro de sus ranuras."),
                   part.plate != nil ? KSay("Hook the front of the arm on the plate, then push its back end until it clicks. To take the door off, open it fully and release that back end.", "Enganchar el frente del brazo en la placa y empujar la parte de atrás hasta que haga clic. Para quitar la puerta, abrirla toda y soltar esa parte de atrás.")
                                     : KSay("Slide the arm back onto the plate and tighten its screw.", "Volver a meter el brazo en la placa y apretar su tornillo."),
                   KSay("Close the door and even out the gaps with the adjusting screws, half a turn at a time.", "Cerrar la puerta y emparejar las separaciones con los tornillos de ajuste, media vuelta cada vez.")]
        if part.half { g.notes.append(KSay("Both doors hang on the same board: set one door's hinges 3.2 cm higher so the plates' screws don't meet inside it.", "Las dos puertas cuelgan del mismo tablero: poner las bisagras de una 3.2 cm más arriba para que los tornillos de las placas no se encuentren adentro.")) }
        if local {
            g.notes.append(KSay("Where it says to measure, neither the shop nor the maker gives the size. Measure it on the hinge you bought. Don't use another brand's.", "Donde dice medir, ni la tienda ni el fabricante dan la medida. Medirla en la bisagra comprada. No usar la de otra marca."))
            let p = part.shop, day = p?.readOn ?? ""
            g.sources = [KSay("\(p?.shop ?? "The shop")\(p?.sku.isEmpty == false ? ", SKU \(p?.sku ?? "")" : "")\(day.isEmpty ? "" : ", page read \(KShopPart.day(day, spanish: false))"). The drawing shows a hinge of its kind and is not to measure.",
                              "\(p?.shop ?? "La tienda")\(p?.sku.isEmpty == false ? ", SKU \(p?.sku ?? "")" : "")\(day.isEmpty ? "" : ", página leída el \(KShopPart.day(day, spanish: true))"). El dibujo es de una bisagra de su tipo y no es para medir.")]
        } else if unread {
            g.sources = [KSay("The app has not read this hinge's own sheet, so it gives no sizes: drill it as Blum's sheet for \(part.model) says.", "La app no ha leído la hoja de esta bisagra, por eso no da medidas: taladrar como diga la hoja de Blum de la \(part.model).")]
        } else if part.opens > 110 {
            g.sources = [KSay("Hinge: Blum's data sheet for 71B7550, read December 31, 2026. Plate: Blum catalogue 2022/2023, page 146. The drawing shows the 110° one's arm; this one's is bulkier.", "Bisagra: hoja de datos de Blum de la 71B7550, leída el 31 de diciembre de 2026. Placa: catálogo Blum 2022/2023, página 146. El dibujo muestra el brazo de la de 110°; el de esta es más grueso.")]
        } else {
            g.sources = [KSay("Hinge: Blum catalogue 2022/2023, pages 74 and 75. Plate: page 146. Number of hinges: page 706.", "Bisagra: catálogo Blum 2022/2023, páginas 74 y 75. Placa: página 146. Cuántas bisagras: página 706."),
                         KSay("Predrilling, steps and adjusting: Blum's assembly leaflet for this hinge. The 12 mm depth is ours, for a \(KArt.mm(board)) mm side.", "Guías, pasos y ajuste: instructivo de montaje de Blum para esta bisagra. El fondo de 12 mm es nuestro, para un costado de \(KArt.mm(board)) mm.")]
        }
        return g
    }
}

// MARK: a handle explained

/// A bar handle as it is bought.
struct KBarPart: Codable, Equatable {
    var name: KSay
    var holes: Double
    var long: Double
    /// How far it stands off the door.
    var out: Double?
    var source: KSay?
    /// Which of the two its shop or somebody with the part in hand gave. The other is only what it is drawn with.
    var holesKnown = true
    var longKnown = true
    /// The distance between its holes comes from its name alone.
    var byName = false

    init(name: KSay, holes: Double, long: Double, out: Double? = nil, source: KSay? = nil) {
        self.name = name; self.holes = holes; self.long = long; self.out = out; self.source = source
    }

    /// `holes`: what it is drawn with while nobody has measured it.
    init(shop p: KShopPart, holes drawn: Double) {
        let holes = p.holes ?? drawn
        let price = p.price.map { "$\(KShopPart.pesos($0))" } ?? ""
        self.init(name: KSay(p.name + (p.sku.isEmpty ? "" : ", SKU \(p.sku)")), holes: holes, long: p.long ?? holes + KHandleStyle.barPast, out: p.out,
                  source: KSay("\(p.shop), page read \(KShopPart.day(p.readOn, spanish: false))\(price.isEmpty ? "" : ": \(price)").", "\(p.shop), página leída el \(KShopPart.day(p.readOn, spanish: true))\(price.isEmpty ? "" : ": \(price)")."))
        holesKnown = p.holes != nil; longKnown = p.long != nil; byName = p.fromName == true
    }

    /// Bars of 12.8 cm between holes at Home Depot México, each read on its own page on December 31, 2026.
    static func sold(holes: Double, metal: KMetal?) -> KBarPart? {
        guard holes == 128 else { return nil }
        func rish(_ en: String, _ es: String, _ sku: String, _ price: String) -> KBarPart {
            KBarPart(name: KSay("Rish bar, \(en), SKU \(sku)", "Jaladera de barra Rish, \(es), SKU \(sku)"), holes: 128, long: 190, out: 32,
                     source: KSay("Home Depot México, SKU \(sku), page read December 31, 2026: \(price), 12.8 cm between holes, 19 cm long, 3.2 cm out.", "Home Depot México, SKU \(sku), página leída el 31 de diciembre de 2026: \(price), 12.8 cm entre centros, 19 cm de largo, 3.2 cm de salida."))
        }
        switch metal {
        case .darkGrey?: return rishGrey
        case .black?: return rish("matt black metal", "metal negro mate", "137039", "$88")
        case .chrome?: return rish("bright silver metal", "metal plata brillante", "137141", "$82")
        default: return nil
        }
    }
    static let rishGrey = KBarPart(name: KSay("Rish bar, dark gray metal, SKU 137048", "Jaladera de barra Rish, metal gris oscuro, SKU 137048"), holes: 128, long: 190, out: 37,
                                   source: KSay("Home Depot México, SKU 137048, page read December 31, 2026: $88, 12.8 cm between holes, 19 cm long, 3.7 cm out.", "Home Depot México, SKU 137048, página leída el 31 de diciembre de 2026: $88, 12.8 cm entre centros, 19 cm de largo, 3.7 cm de salida."))
}

extension KGuide {
    /// `high` and `wide` are the door's size, `inset` from its opening edge to the handle, `from` its top end to the bar.
    static func bar(_ part: KBarPart, wide: Double, high: Double, door thick: Double, inset: Double = 45, from: Double = 60) -> KGuide {
        var g = KGuide(name: part.name, about: KSay("A straight bar on two posts, each held by one screw from behind the door.", "Una barra recta sobre dos postes, cada uno con un tornillo por atrás de la puerta."))
        let past = (part.long - part.holes) / 2, out = part.out ?? 35, first = from + past, sure = part.holesKnown && part.longKnown
        func cm(_ v: Double) -> String { KArt.mm((v).rounded() / 10) }

        var face = KArt(title: KSay("The handle", "La jaladera"), lo: P2(-10, -24), hi: P2(part.long + 10, out + 38))
        face.box(0, out - 12, part.long, out, .dark, round: 3)
        for x in [past, past + part.holes] { face.box(x - 5, 0, x + 5, out - 12, .metal) }
        face.put([P2(-10, 0), P2(part.long + 10, 0)], .line, closed: false)
        face.dim(P2(past, 0), P2(past + part.holes, 0), -12, part.holesKnown ? KSay("\(KArt.mm(part.holes)) between holes", "\(KArt.mm(part.holes)) entre tornillos") : KSay("? between holes", "? entre tornillos"))
        face.dim(P2(0, out), P2(part.long, out), 12, part.longKnown ? KSay("\(KArt.mm(part.long)) overall", "\(KArt.mm(part.long)) de largo total") : KSay("? overall", "? de largo total"))
        if part.out != nil { face.dim(P2(past + 22, 0), P2(past + 22, out - 12), 0, KSay("\(KArt.mm(out)) out", "\(KArt.mm(out)) de salida")) }

        var place = KArt(title: KSay("Where it goes", "Dónde va"), lo: P2(-70, 0), hi: P2(wide + 90, high + 50))
        place.box(0, 0, wide, high, .door)
        place.box(wide - inset - 6, high - from - part.long, wide - inset + 6, high - from, .dark, round: 3)
        for y in [high - first, high - first - part.holes] { place.disc(P2(wide - inset, y), 12, .metal) }
        for y in [100, high - 100] { place.disc(P2(21, y), 35, .ghost) }
        place.note(P2(wide * 0.42, high * 0.45), KSay("hinges on this side", "bisagras de este lado"))
        place.dim(P2(wide - inset, high), P2(wide, high), 18, KSay("\(cm(inset)) cm"))
        place.dim(P2(wide, high - first), P2(wide, high), -26, sure ? KSay("\(cm(first)) cm") : KSay("?"))
        place.dim(P2(wide, high - first - part.holes), P2(wide, high - first), -26, part.holesKnown ? KSay("\(cm(part.holes)) cm") : KSay("?"))

        var cut = KArt(title: KSay("Cut through the door", "Corte de la puerta"), lo: P2(-44, -8), hi: P2(out + 30, 70))
        cut.box(0, 0, thick, 62, .door)
        cut.box(-0.5, 28.5, thick + 0.5, 33.5, .hole)
        cut.box(-4, 25, 0, 37, .dark)
        cut.box(0, 29, thick + 8, 33, .dark)
        cut.put([P2(thick, 26), P2(thick + out - 12, 26), P2(thick + out - 12, 36), P2(thick, 36)], .ghost)
        cut.box(thick + out - 12, 2, thick + out, 60, .metal, round: 3)
        cut.note(P2(-7, 50), KSay("inside", "adentro"), .right)
        cut.note(P2(-7, 30), KSay("screw", "tornillo"), .right)
        cut.dim(P2(0, 0), P2(thick, 0), -5, KSay(KArt.mm(thick)))
        cut.note(P2(-7, 12), KSay("Ø5 hole", "barreno Ø5"), .right)

        g.art = [face, place, cut]
        g.specs = [KSpec(what: KSay("Between holes", "Entre tornillos"), value: !part.holesKnown ? nil : part.byName ? KSay("\(KArt.mm(part.holes)) mm, from its name only: check it", "\(KArt.mm(part.holes)) mm, solo según su nombre: confirmar") : KSay("\(KArt.mm(part.holes)) mm")),
                   KSpec(what: KSay("Overall length", "Largo total"), value: part.longKnown ? KSay("\(KArt.mm(part.long)) mm") : nil),
                   KSpec(what: KSay("Stands out", "Salida"), value: part.out.map { KSay("\(KArt.mm($0)) mm") }),
                   KSpec(what: KSay("Screws: thread and length", "Tornillos: rosca y largo"), value: nil)]
        let mark = sure ? KSay("Mark the two holes: \(cm(inset)) cm from the opening edge, \(cm(first)) cm and \(cm(first + part.holes)) cm from the door's top.", "Marcar los dos barrenos: a \(cm(inset)) cm del canto que abre, a \(cm(first)) cm y \(cm(first + part.holes)) cm de la orilla de arriba.")
            : KSay("Measure on the handle the distance between its two screws and its whole length, and mark the holes from those: \(cm(inset)) cm from the opening edge, the handle's end \(cm(from)) cm from the door's top.",
                   "Medir en la jaladera la distancia entre sus dos tornillos y su largo, y marcar los barrenos con eso: a \(cm(inset)) cm del canto que abre, con la punta de la jaladera a \(cm(from)) cm de la orilla de arriba.")
        g.steps = [mark,
                   KSay("Check them against the handle in your hand before drilling.", "Comprobarlos con la jaladera en la mano antes de taladrar."),
                   KSay("Clamp a scrap board behind the door and drill Ø5 mm from the front, so the face does not chip.", "Prensar un retazo detrás de la puerta y taladrar Ø5 mm desde el frente, para no astillar la cara."),
                   KSay("Put the screws in from inside, turn both by hand first, then tighten.", "Poner los tornillos desde adentro, arrancar los dos con la mano y luego apretar.")]
        g.notes = [KSay("The shop doesn't say what screws it takes or whether they come with it. Small handles usually take M4; for a \(KArt.mm(thick)) mm door that means about 25 mm long. Try one in the handle first.", "La tienda no dice qué tornillo lleva ni si viene incluido. Las jaladeras chicas suelen llevar M4; para una puerta de \(KArt.mm(thick)) mm serían de unos 25 mm. Probar primero uno en la jaladera.")]
        g.sources = (part.source.map { [$0] } ?? []) + [KSay("Its place on the door and the Ø5 mm hole are this app's usual values, not the maker's.", "El lugar en la puerta y el barreno de Ø5 mm son los valores usuales de la app, no del fabricante.")]
        return g
    }
}
