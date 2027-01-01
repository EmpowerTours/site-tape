import Foundation
import simd

// Made-to-measure furniture that is no kitchen cabinet: closets, bookcases, TV
// units and desks. They are worked out with the same boards, doors, drawers and
// hardware as the cabinets (Cabinets.swift), so the 3D view, the drawings and the
// cut list come from one place. No UIKit, so Tests/main.swift checks it.

/// What one section of a closet, a bookcase or a TV unit holds.
enum KSection: String, Codable, CaseIterable, Identifiable {
    case hanging, twoRods, shelves, drawers, doors
    var id: String { rawValue }

    var label: String {
        switch self {
        case .hanging: return "Long clothes: one rod"
        case .twoRods: return "Short clothes: two rods"
        case .shelves: return "Shelves"
        case .drawers: return "Drawers"
        case .doors: return "Doors with a shelf"
        }
    }

    static func offered(for kind: KItemKind) -> [KSection] {
        kind == .closet ? [.hanging, .twoRods, .shelves, .drawers] : [.shelves, .doors, .drawers]
    }
}

/// What a desk or a table stands on.
enum KSupport: String, Codable, CaseIterable, Identifiable {
    case panels, legs
    var id: String { rawValue }
    var label: String { self == .panels ? "Side panels" : "Four wooden legs" }
}

/// What is usual for furniture, in millimetres. The sheet says each one where it is used.
enum KFurniture {
    /// A closet is made of boxes no wider than this, so each goes through a door and two people lift it.
    static let widestModule = 1100.0
    /// Books bend a 16 mm shelf longer than this; past it the shelf is 25 mm.
    static let bookSpan = 600.0
    static let widestSection = 800.0
    /// Over the clothes, for boxes and bags.
    static let overRod = 300.0
    /// From the shelf above it to the middle of a rod.
    static let underShelf = 60.0
    /// Two rods need this much inside: about 95 cm for each row of shirts.
    static let forTwoRods = 1900.0
    /// Clothes on a hanger are about this deep.
    static let hanger = 550.0
    static let innerDrawer = 200.0
    static let pedestal = 400.0
    static let leg = 60.0
    static let apron = 90.0
    /// A desk's apron and its boards are this far in from the edge of its top.
    static let inset = 30.0
}

extension KItem {
    /// The sections of a closet, a bookcase or a TV unit: as chosen, or the usual ones for its width.
    var sections: [KSection] {
        guard kind.isFurniture, kind != .desk else { return [] }
        let offered = KSection.offered(for: kind)
        if let chosen = build?.sections, !chosen.isEmpty { return chosen.prefix(8).map { offered.contains($0) ? $0 : .shelves } }
        let n = max(1, min(8, Int((width / (kind == .closet ? KFurniture.widestModule : KFurniture.widestSection)).rounded(.up))))
        switch kind {
        case .closet:
            let usual: [KSection] = [.hanging, .drawers, .twoRods]
            return (0..<n).map { usual[$0 % 3] }
        case .media:
            // What is watched and played stands in the middle, in the open.
            return n == 1 ? [.drawers] : n == 2 ? [.shelves, .drawers] : (0..<n).map { $0 == 0 ? .drawers : $0 == n - 1 ? .doors : .shelves }
        default:
            return Array(repeating: .shelves, count: n)
        }
    }
}

extension KMaterial {
    /// A desk's top of this board: as thick as it is sold for that, or two boards glued.
    var tabletop: Double {
        switch self {
        case .melamine: return 30
        case .lacquer: return 25
        case .plywood: return 36
        case .parota: return 40
        }
    }
}

extension KCabinet {
    /// nil when the sizes leave nothing to build.
    static func furniture(_ it: KItem, style: KCabinetStyle) -> KCabinet? {
        guard it.width.isFinite, it.depth.isFinite, it.height.isFinite, it.width < 8000, it.height < 4000, it.depth < 2000 else { return nil }
        return it.kind == .desk ? desk(it, style) : unit(it, style)
    }

    // MARK: closets, bookcases and TV units

    private static func unit(_ it: KItem, _ style: KCabinetStyle) -> KCabinet? {
        let s = style.safe, t = s.board, g = s.gap, back = s.back
        let w = it.width, d = it.depth, h = it.height
        let closet = it.kind == .closet, media = it.kind == .media
        let hung = it.mount > 5
        let foot = hung ? 0 : s.kickHeight
        let asked = it.sections, n = asked.count
        // A closet is one box for each section; the others share their uprights, up to the length of a sheet.
        let boxes = closet ? n : min(n, max(1, Int((w / 2400).rounded(.up))))
        let cover = media ? s.front : 0
        let y0 = foot, y1 = h, yTop = h - cover
        guard n > 0, w / Double(n) >= 250, d >= 200, yTop - y0 >= 200 else { return nil }
        let W = KSize(.along, w), F = KSize(.depth, d), H = KSize(.height, h)
        let BH = H - cover - foot

        // Where no slide fits there are no drawers: a front with nothing behind it would be left, or a hole.
        let room = d - s.front - KCabinetStyle.bumper - back - (closet ? t : 0)
        let fits = n > 0 && KCabinet.drawerFits(deep: room, clear: w / Double(n) - 2 * t, board: t)
        let plan = asked.map { $0 == .drawers && !fits ? (closet ? KSection.shelves : .doors) : $0 }
        // Whether each section has a front of its own over the box.
        let closed = closet && it.build?.front != .open
        func covered(_ k: KSection) -> Bool { closet ? closed : k == .doors || k == .drawers }
        let fronts = plan.contains(where: covered)
        let deepFront = fronts ? s.front + KCabinetStyle.bumper : 0
        let box = d - deepFront, SD = F - deepFront - back
        guard box - back >= 150 else { return nil }

        var b = KBuilder(s)
        var c = KCabinet(missing: it.missingSizes, style: s, size: SIMD3(w, h, d), bottom: y0, top: y1)
        c.isFurniture = true
        if plan != asked { c.notes.append("Sin cajones: no caben en este fondo o ancho, así que lleva repisas") }
        var full = 0, half = 0, wide = 0, pins = 0, feet = 0
        var first = 0
        for k in 0..<boxes {
            let count = n / boxes + (k < n % boxes ? 1 : 0), here = Array(plan[first..<(first + count)])
            let per = W * (1 / Double(n)), x0 = per.mm * Double(first), bw = per.mm * Double(count), BW = per * Double(count)
            first += count
            feet += 2 * (Int((bw / 900).rounded(.up)) + 1)
            // The box.
            for x in [x0, x0 + bw - t] { b.put(.side, "Costado", along: (x, x + t), up: (y0, yTop), out: (back, box), BH, SD, t, edges: banded) }
            b.put(.floor, "Piso", along: (x0 + t, x0 + bw - t), up: (y0, y0 + t), out: (back, box), BW - 2 * t, SD, t, edges: banded)
            b.put(.top, "Techo", along: (x0 + t, x0 + bw - t), up: (yTop - t, yTop), out: (back, box), BW - 2 * t, SD, t, edges: banded)
            b.put(.back, "Respaldo", along: (x0, x0 + bw), up: (y0, yTop), out: (0, back), BW, BH, back, .back, note: "sobrepuesto por atrás" + (fronts ? "" : "; a la vista, del color de la caja"))
            if media { b.put(.tabletop, "Cubierta del mueble", along: (x0, x0 + bw), up: (yTop, y1), out: (0, d), BW, F, cover, .front, edges: banded) }
            for i in 1..<max(count, 1) {
                let mid = x0 + per.mm * Double(i)
                b.put(.divider, "División", along: (mid - t / 2, mid + t / 2), up: (y0 + t, yTop - t), out: (back, box), BH - 2 * t, SD, t, edges: banded)
            }
            let low = y0 + t, high = yTop - t
            for (i, section) in here.enumerated() {
                let a = i == 0 ? x0 + t : x0 + per.mm * Double(i) + t / 2, e = i == count - 1 ? x0 + bw - t : x0 + per.mm * Double(i + 1) - t / 2
                let clear = per - ((i == 0 ? t : t / 2) + (i == count - 1 ? t : t / 2))
                let span = (x0 + per.mm * Double(i) + g / 2, x0 + per.mm * Double(i + 1) - g / 2)
                let heavy = it.kind == .shelving ? KFurniture.bookSpan : KCabinetStyle.shelfSpan
                let thick = e - a > heavy ? KCabinetStyle.thickShelf : t
                let setback = covered(section) ? KCabinetStyle.shelfSetback : 0

                func shelf(_ y: Double, fixed: Bool) {
                    b.put(.shelf, fixed ? "Repisa fija" : "Repisa", along: fixed ? (a, e) : (a + 1, e - 1), up: (y - thick / 2, y + thick / 2), out: (back, box - setback),
                          fixed ? clear : clear - 2, SD - setback, thick, thick > t ? .thick : .carcass, edges: banded, note: fixed ? "atornillada a los costados" : "móvil, sobre 4 soportes")
                    if !fixed { pins += 4 }
                }
                /// Shelves evenly between two heights. In a tall open piece the middle one is fixed, or its sides bow out.
                func shelves(_ from: Double, _ to: Double, _ usual: Double, stiff: Bool = false) {
                    let many = min(max(it.build?.shelves ?? max(0, Int((to - from) / usual) - 1), 0), 12)
                    for j in 0..<many { shelf(from + (to - from) * Double(j + 1) / Double(many + 1), fixed: stiff && to - from > 1500 && j == many / 2) }
                }
                func rod(_ y: Double) {
                    let z = (back + box) / 2
                    c.rods.append((SIMD3(a, y, z), SIMD3(e, y, z)))
                }

                switch section {
                case .hanging, .twoRods:
                    let over = high - KFurniture.overRod
                    guard over - low > 700 else { shelves(low, high, 350); break }
                    shelf(over, fixed: true)
                    rod(over - thick / 2 - KFurniture.underShelf)
                    if section == .twoRods, high - low >= KFurniture.forTwoRods { rod(low + (over - low) / 2 - KFurniture.underShelf / 2) }
                case .shelves:
                    shelves(low, high, it.kind == .closet ? 350 : 320, stiff: !covered(section))
                case .doors:
                    shelves(low, high, 300)
                case .drawers where closet:
                    // Behind the doors, from the floor of the box up, with a board over them and shelves from there.
                    let many = min(max(it.build?.drawers ?? 3, 1), 8), each = KFurniture.innerDrawer
                    let stack = min(many, max(1, Int((high - low - 400) / (each + g))))
                    let to = low + g + Double(stack) * (each + g)
                    guard to + 300 < high else { shelves(low, high, 350); break }
                    b.drawers(arm: 0, front: (a + 2, e - 2), inner: (a, e), up: (low, to - g), heights: Array(repeating: KSize(each), count: stack), back: back, box: box - t, face: box, clear - 4, clear, F, behind: true)
                    shelf(to + thick / 2, fixed: true)
                    shelves(to + thick, high, 350)
                case .drawers:
                    let many = min(max(it.build?.drawers ?? max(1, Int(((yTop - y0) / 220).rounded())), 1), 8)
                    var stack = many
                    while stack > 1, (yTop - y0 - 3 - Double(stack - 1) * g) / Double(stack) < 100 { stack -= 1 }
                    let each = (BH - 3 - Double(stack - 1) * g) * (1 / Double(stack))
                    b.drawers(arm: 0, front: span, inner: (a, e), up: (y0, yTop - 3), heights: Array(repeating: each, count: stack), back: back, box: box, face: d, per - g, clear, F)
                }

                // Doors: two where one would be wider than 60 cm.
                guard covered(section), closet || section == .doors else { continue }
                let pair = span.1 - span.0 > 600
                let many = pair ? 2 : 1, one = (per * (1 / Double(many))) - g
                // Drawers behind a door come out only past a hinge that clears the opening.
                let opensWide = closet && section == .drawers
                for j in 0..<many {
                    let from = x0 + per.mm * Double(i) + per.mm / Double(many) * Double(j) + g / 2
                    let atStart = pair ? j == 0 : it.build?.hinge.map { $0 == .left } ?? (k < max(1, boxes - 1) || boxes == 1 ? i < max(1, count - 1) || count == 1 : false)
                    let onDivider = atStart ? i > 0 : i < count - 1
                    b.door(arm: 0, along: (from, from + one.mm), up: (y0, yTop - 3), face: d, atStart: atStart, BH - 3, one, half: onDivider, wide: opensWide)
                    let many = c.hingeCount(b.panels[b.panels.count - 1])
                    if opensWide { wide += many } else if onDivider { half += many } else { full += many }
                }
            }
            if foot > 0, s.finish.feet.value == .kick {
                b.put(.kick, "Zoclo", along: (x0, x0 + bw), up: (0, foot), out: (d - min(s.kickRecess, 50) - t, d - min(s.kickRecess, 50)), BW, KSize(foot), t, edges: "1 largo", note: "con clips a las patas")
            }
        }
        c.panels = b.panels

        c.addHardware(full: full, half: half, wide: wide, pins: pins)
        for _ in c.rods {
            let size = closet ? (W * (1 / Double(n)) - 2 * t).text(c.missing) : ""
            let name = "Tubo para colgar ropa de \(size) cm, con sus dos soportes"
            if let i = c.hardware.firstIndex(where: { $0.name == name }) { c.hardware[i].count += 1 } else { c.hardware.append(KHardware(name: name, count: 1)) }
        }
        // Each box stands on its own.
        if foot > 0 { c.stand(feet: feet) }
        if boxes > 1 { c.notes.append("Son \(boxes) cajas, unidas entre sí por los costados con tornillo y tuerca al colocarlas") }
        if !hung, h >= 750 {
            c.hardware.append(KHardware(name: "Escuadra antivuelco con su taquete", count: 2 * boxes))
            c.notes.append("Fijarlo a la pared con las escuadras antes de usarlo: un mueble alto se va hacia adelante si alguien se cuelga o abre varios cajones")
        }
        if c.doors.contains(where: { $0.length.mm > 1800 }) { c.notes.append("Puertas de más de 1.8 m: llevan tensor por dentro para que no se panden") }
        // In a closet the doors of two boxes meet too, but each hangs on its own side.
        if !closet, c.sharesDivision { c.notes.append(sharedNote) }
        if hung {
            c.hardware.append(KHardware(name: "Riel de colgar a lo largo del mueble, con su contra", count: boxes))
            c.askAboutHanging()
        }
        return c
    }

    /// What hangs on a wall is only as safe as the wall.
    mutating func askAboutHanging() {
        let kg = Int((kilos / 5).rounded(.up) * 5)
        professional.append((es: "Va colgado y pesa unos \(kg) kg vacío. Quien lo instale debe revisar de qué es la pared y elegir los taquetes para ese peso más lo que va a llevar",
                             en: "It hangs on the wall and weighs about \(kg) kg empty. Whoever installs it should check what the wall is made of and choose fixings for that plus what goes in it."))
    }

    // MARK: desks and tables

    private static func desk(_ it: KItem, _ style: KCabinetStyle) -> KCabinet? {
        let s = style.safe, f = s.finish, t = s.front
        let w = it.width, d = it.depth, h = it.height
        let T = f.top.value == nil ? f.frontMaterial.value.tabletop : min(max(f.topMM ?? f.top.value?.thickness ?? 30, 15), 80)
        let wanted = it.build?.front == .drawers && w >= 1000
        let pedestal = wanted && KCabinet.drawerFits(deep: d - KFurniture.inset - s.front - bumperGap - s.back, clear: KFurniture.pedestal - 2 * s.board, board: s.board)
        guard w >= 500, d >= 350, h >= 400 else { return nil }
        let W = KSize(.along, w), F = KSize(.depth, d), H = KSize(.height, h)
        let under = h - T, U = H - T, inset = KFurniture.inset
        var b = KBuilder(s)
        var c = KCabinet(missing: it.missingSizes, style: s, size: SIMD3(w, h, d), bottom: 0, top: h)
        c.isFurniture = true
        if wanted, !pedestal { c.notes.append("Sin cajones: no caben en este fondo") }
        b.put(.tabletop, "Cubierta", along: (0, w), up: (under, h), out: (0, d), W, F, T, f.top.value == nil ? .front : .top, edges: banded,
              note: f.top.value == nil && f.frontMaterial.value == .plywood ? "dos tableros de 1.8 cm pegados" : "")
        // The drawers stand at the right, or at the left when asked, and carry that end.
        let atLeft = it.build?.hinge == .left, pw = KFurniture.pedestal, px = atLeft ? 0 : w - pw
        var kneeFrom = 0.0, kneeTo = w
        if pedestal {
            let tb = s.board, face = d - inset, box = face - s.front - bumperGap, back = s.back
            let SD = F - inset - s.front - bumperGap - back, P = KSize(pw)
            for x in [px, px + pw - tb] { b.put(.side, "Costado de cajonera", along: (x, x + tb), up: (0, under), out: (back, box), U, SD, tb, edges: banded) }
            b.put(.floor, "Piso de cajonera", along: (px + tb, px + pw - tb), up: (0, tb), out: (back, box), P - 2 * tb, SD, tb, edges: banded)
            b.put(.back, "Respaldo de cajonera", along: (px, px + pw), up: (0, under), out: (0, back), P, U, back, .back, note: "sobrepuesto por atrás")
            for z in [back, box - 100] { b.put(.rail, "Travesaño superior", along: (px + tb, px + pw - tb), up: (under - tb, under), out: (z, z + 100), P - 2 * tb, KSize(100), tb, edges: banded, note: "acostado; por él se atornilla la cubierta") }
            let many = min(max(it.build?.drawers ?? 3, 1), 6), g = s.gap
            let each = (U - 3 - Double(many - 1) * g) * (1 / Double(many))
            b.drawers(arm: 0, front: (px + g / 2, px + pw - g / 2), inner: (px + tb, px + pw - tb), up: (0, under - 3), heights: Array(repeating: each, count: many), back: back, box: box, face: face, P - g, P - 2 * tb, F)
            if atLeft { kneeFrom = pw } else { kneeTo = w - pw }
        }
        let support = it.build?.support ?? (f.top.value?.kind == .wood || f.frontMaterial.value == .parota ? .legs : .panels)
        let free = pedestal ? W - pw : W
        if support == .panels {
            for (x, needed) in [(0.0, !(pedestal && atLeft)), (w - t, !(pedestal && !atLeft))] where needed {
                b.put(.side, "Costado", along: (x, x + t), up: (0, under), out: (0, d - inset), U, F - inset, t, .front, edges: banded)
                if x == 0 { kneeFrom = t } else { kneeTo = w - t }
            }
            let long = free - (pedestal ? t : 2 * t)
            b.put(.rail, "Faldón trasero", along: (kneeFrom, kneeTo), up: (under - 300, under), out: (40, 40 + t), long, KSize(300), t, .front, edges: banded, note: "parado; evita que se mueva de lado")
            if w > 1200 { b.put(.rail, "Refuerzo de la cubierta", along: (kneeFrom, kneeTo), up: (under - t, under), out: (d - inset - 160, d - inset - 80), long, KSize(80), t, .front, edges: banded, note: "acostado, atornillado a la cubierta") }
        } else {
            let q = KFurniture.leg, a = KFurniture.apron, at = 20.0
            let xs = [inset, w - inset - q].enumerated().filter { !(pedestal && ($0.offset == 0) == atLeft) }.map(\.element)
            let zs = [inset, d - inset - q]
            for x in xs { for z in zs { b.put(.leg, "Pata", along: (x, x + q), up: (0, under), out: (z, z + q), U, KSize(q), q, .wood, note: "madera maciza, con regatón") } }
            let from = pedestal && atLeft ? pw : inset + q, to = pedestal && !atLeft ? w - pw : w - inset - q
            let long = free - (pedestal ? inset + q : 2 * (inset + q)), deep = F - 2 * (inset + q)
            for z in [inset + 8, d - inset - 8 - at] { b.put(.rail, "Faldón largo", along: (from, to), up: (under - a, under), out: (z, z + at), long, KSize(a), at, .wood, note: "parado, entre patas") }
            for x in xs {
                let side = x < w / 2 ? x + 8 : x + q - 8 - at
                b.put(.rail, "Faldón corto", along: (side, side + at), up: (under - a, under), out: (inset + q, d - inset - q), deep, KSize(a), at, .wood, note: "parado, entre patas")
            }
            if pedestal, atLeft { kneeFrom = pw } else { kneeFrom = inset + q }
            if pedestal, !atLeft { kneeTo = w - pw } else { kneeTo = w - inset - q }
        }
        c.panels = b.panels
        c.addHardware(full: 0, half: 0, pins: 0)
        c.hardware.append(KHardware(name: support == .legs ? "Grapa en Z para sujetar la cubierta" : "Escuadra metálica de 3 cm para sujetar la cubierta", count: 2 * max(3, Int((w / 400).rounded(.up))),
                                    note: f.top.value?.kind == .wood || f.frontMaterial.value == .parota ? "deja que la madera maciza se mueva con la humedad" : ""))
        let knees = support == .legs ? under - KFurniture.apron : under
        c.notes.append("Hueco para las piernas: \(tallerCm(kneeTo - kneeFrom)) cm de ancho y \(tallerCm(knees)) cm de alto")
        if kneeTo - kneeFrom > 1800 {
            c.professional.append((es: "La cubierta libra \(tallerCm(kneeTo - kneeFrom)) cm sin apoyo. El carpintero debe decir si lleva pata al centro o refuerzo de metal",
                                   en: "Its top spans \(cmText(kneeTo - kneeFrom)) with nothing under it. Ask the carpenter whether it needs a leg in the middle or a steel bar."))
        }
        if knees < 600 { c.faults.append((es: "Quedan solo \(tallerCm(knees)) cm de alto para las piernas", en: "only \(cmText(knees)) is left above the knees; 60 cm is little, 65 is comfortable")) }
        return c
    }

    private static var bumperGap: Double { KCabinetStyle.bumper }
}

// MARK: whether it can be made

extension KCabinet {
    /// What cannot be cut, hung or opened as it is drawn, in the words of the sheet and of the app. Empty when it can be built.
    var buildFaults: [(es: String, en: String)] {
        var out = faults
        let long = KCabinetStyle.sheet.long, wide = KCabinetStyle.sheet.wide
        func say(_ es: String, _ en: String) { if !out.contains(where: { $0.en == en }) { out.append((es, en)) } }
        for p in panels {
            for cut in cuts(p) where ![.top, .wood, .glass].contains(cut.board) {
                let a = max(cut.length.mm, cut.width.mm), b = min(cut.length.mm, cut.width.mm)
                if a > long + 0.5 || b > wide + 0.5 {
                    say("\(cut.name) de \(tallerCm(a)) × \(tallerCm(b)) no sale de un tablero de 2.44 m: hacerlo en dos piezas o dos muebles",
                        "its \(Self.english(cut.name)), \(cmText(a)) x \(cmText(b)), does not fit on a 2.44 m sheet; make it in two")
                }
                if a < 20 || b < 20 { say("\(cut.name) queda de \(tallerCm(b)) cm de ancho: cambiar una medida para que no haga falta", "its \(Self.english(cut.name)) comes out \(cmText(b)) wide; change a size so it is not needed") }
            }
            guard p.role == .door else { continue }
            let kg = kilos(of: p)
            if kg > 22 { say("Una puerta pesa \(Int(kg.rounded())) kg, más de lo que cargan cinco bisagras", "one door weighs \(Int(kg.rounded())) kg, more than five hinges carry") }
            if p.width.mm > 650, p.outline.isEmpty { say("Una puerta mide \(tallerCm(p.width.mm)) cm de ancho: ponerla en dos", "one door is \(cmText(p.width.mm)) wide; use two") }
        }
        if !doors.isEmpty, style.front < KHinge.thinnest || style.front > KHinge.thickest {
            say("Puertas de \(tallerCm(style.front)) cm: esta bisagra pide de 1.6 a 2.4 cm", "its doors are \(cmText(style.front)) thick, and these hinges need 1.6 to 2.4 cm")
        }
        if !rods.isEmpty, size.z - style.back - (doors.isEmpty ? 0 : style.front) < KFurniture.hanger - 30 {
            say("Con \(tallerCm(size.z)) cm de fondo los ganchos no caben derechos: pide 55 o más", "it is \(cmText(size.z)) deep, and clothes on hangers need about 55 cm inside")
        }
        return out
    }

    private static func english(_ name: String) -> String {
        let words = [("Frente fijo", "fixed front strip"), ("Poste", "post"), ("Costado", "side"), ("Piso", "floor"), ("Techo", "top"), ("Respaldo", "back"), ("Zoclo", "toe kick"), ("Puerta", "door"), ("Repisa", "shelf"), ("Larguero", "door frame"),
                     ("Cubierta", "top"), ("Travesaño", "rail"), ("Frente", "drawer front"), ("Faldón", "apron"), ("Refuerzo", "brace"), ("División", "divider")]
        return words.first { name.hasPrefix($0.0) }?.1 ?? "board"
    }
}
