import Foundation
import simd

// Which measurements a room still needs, where each one came from, and what
// the camera can read off a wall. No UIKit or ARKit, so Tests/main.swift can
// check it. Millimetres.
//
// A phone's camera and LiDAR read a room to a few centimetres, a tape or a
// laser to a millimetre or two. Both are kept, and told apart everywhere: a
// camera value places a pipe on the plan, only a tape or laser one is cut to.

// MARK: where a number came from

enum KMeasuredBy: String, Codable, CaseIterable, Identifiable {
    case scan, camera, hand, tape, laser
    var id: String { rawValue }

    /// Good enough to cut a board to.
    var isExact: Bool { self != .scan && self != .camera }

    var label: String {
        switch self {
        case .scan: return "room scan"
        case .camera: return "camera"
        case .hand: return "typed"
        case .tape: return "tape"
        case .laser: return "laser"
        }
    }

    /// For the workshop sheet.
    var nombre: String {
        switch self {
        case .scan: return "escaneo"
        case .camera: return "cámara"
        case .hand: return "escrita a mano"
        case .tape: return "cinta"
        case .laser: return "láser"
        }
    }
}

/// How high up a wall its length is taken. Walls lean, so a cabinet is made to the shortest.
enum KWallLevel: String, Codable, CaseIterable {
    case floor, counter, high

    /// Above the floor.
    var height: Double {
        switch self {
        case .floor: return 50
        case .counter: return 900
        case .high: return 2000
        }
    }

    var label: String {
        switch self {
        case .floor: return "At the floor"
        case .counter: return "90 cm up, the worktop"
        case .high: return "At 2 m up"
        }
    }
}

enum KOpeningSide: String, Codable, CaseIterable {
    case left, width, sill, height
    var label: String {
        switch self {
        case .left: return "From the left corner"
        case .width: return "Width"
        case .sill: return "Bottom above the floor"
        case .height: return "Height"
        }
    }
}

/// One number in a room that somebody can measure.
enum KMeasureWhat: Codable, Hashable {
    case wall(Int, KWallLevel)
    /// Across the corner of two walls, from a mark 60 cm along one to a mark 80 cm along the other.
    case square(Int, Int)
    case size(UUID, KCornerSize)
    /// A pipe, tap or outlet: how far along its wall, or how far up.
    case service(UUID, up: Bool)
    case opening(UUID, KOpeningSide)
    /// The hole a sink or hob needs in the worktop.
    case hole(UUID, across: Bool)
    case ceiling
    // Asked for, and kept as one of the above.
    /// A pipe, tap or outlet that is not on the plan yet, for an item.
    case newService(KServiceKind, UUID, up: Bool)
    case counterHeight, counterDepth
}

/// A number somebody measured, and how.
struct KTaken: Codable, Equatable {
    var what: KMeasureWhat
    var mm: Double
    var by: KMeasuredBy
    var at = Date()
    /// What it was measured on: the product a hole was taken from, or the wall a distance runs along. On another it says nothing.
    var of: String? = nil
}

// MARK: reading what is typed

enum KMeasureText {
    /// Millimetres from "283.9", "283,9 cm", "2.839m", "2839 mm" or "111 3/4 in". Centimetres when no unit is written.
    /// A laser meter that types into the phone sends its unit along.
    static func parse(_ text: String) -> Double? {
        var s = text.lowercased().replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        var unit = 10.0
        for (name, size) in [("mm", 1.0), ("cm", 10), ("inches", 25.4), ("inch", 25.4), ("in", 25.4), ("pulg", 25.4), ("\"", 25.4), ("″", 25.4), ("m", 1000)] where s.hasSuffix(name) {
            unit = size
            s = String(s.dropLast(name.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        var total = 0.0
        let words = s.split(separator: " ")
        guard !words.isEmpty, words.count <= 2 else { return nil }
        for (i, word) in words.enumerated() {
            let halves = word.split(separator: "/", omittingEmptySubsequences: false)
            if halves.count == 2, let top = Double(halves[0]), let bottom = Double(halves[1]), bottom > 0 { total += top / bottom }
            else if i == 0, halves.count == 1, let v = Double(word) { total += v }
            else { return nil }
        }
        guard total.isFinite, total >= 0 else { return nil }
        return total * unit
    }
}

// MARK: what is left to measure

/// One line of a measuring step: a number, what the plan has for it now and who measured it.
struct KMeasurePart: Equatable {
    var what: KMeasureWhat
    var label: String
    /// What the plan is drawn with.
    var now: Double?
    var by: KMeasuredBy?
    /// What can be right. Outside it the number was mistyped.
    var range: ClosedRange<Double>

    var isDone: Bool { by?.isExact == true }
}

/// One thing to go and measure.
struct KMeasureTask: Identifiable, Equatable {
    enum Camera: Equatable { case no, wall }
    enum Level: Int { case cut, place }

    var id: String
    var title: String
    /// Where to put the tape, and why.
    var how: String
    var wall: Int?
    /// Whether a cabinet is cut to it, or it only places something on the plan.
    var level: Level
    var camera: Camera
    var parts: [KMeasurePart]

    var isDone: Bool { parts.allSatisfy(\.isDone) }
    var isStarted: Bool { parts.contains { $0.by == .camera || $0.isDone } }
}

extension KitchenPlan {
    /// Who measured a number, as long as it still holds: the plan has that number, on the same wall, for the same product.
    func measure(_ what: KMeasureWhat) -> KTaken? {
        guard let taken = measures?.last(where: { Self.isSame($0.what, what) }), taken.of == ties(what) else { return nil }
        if let now = drawn(what), abs(now - taken.mm) > 0.5 { return nil }
        return taken
    }

    /// The diagonal across a corner is the same one from either wall.
    private static func isSame(_ a: KMeasureWhat, _ b: KMeasureWhat) -> Bool {
        if case .square(let p, let q) = a, case .square(let r, let s) = b { return (p, q) == (r, s) || (p, q) == (s, r) }
        return a == b
    }

    private func ties(_ what: KMeasureWhat) -> String? {
        switch what {
        case .hole(let id, _): return items.first { $0.id == id }.map { it in "\(it.kind.rawValue)|\(it.own?.brand ?? "")|\(it.own?.model ?? "")|\(Int(it.own?.widthMM ?? 0))|\(Int(it.own?.depthMM ?? 0))" }
        case .service(let id, _): return services.first { $0.id == id }.map { "wall \($0.wall)" }
        case .opening(let id, .left): return openings.first { $0.id == id }.map { "wall \($0.wall)" }
        default: return nil
        }
    }

    /// What the plan is drawn with now, for the numbers it keeps as they were measured.
    private func drawn(_ what: KMeasureWhat) -> Double? {
        switch what {
        case .service(let id, let up): return services.first { $0.id == id }.map { up ? $0.height : $0.offset }
        case .opening(let id, let side):
            return openings.first { $0.id == id }.map { o in side == .left ? o.offset : side == .width ? o.width : side == .sill ? o.sill : o.height }
        case .ceiling: return ceiling
        default: return nil
        }
    }

    /// Several numbers said as one are as good as the worst of them. nil when somebody only put one of them there by eye.
    private func worst(_ all: [KMeasuredBy?]) -> KMeasuredBy? {
        let known = all.compactMap { $0 }
        guard known.count == all.count else { return nil }
        return known.first { !$0.isExact } ?? known.first
    }

    /// Who measured each size of a door or window. nil for a usual size nobody gave.
    private func openingParts(_ o: KOpening) -> [(side: KOpeningSide, by: KMeasuredBy?)] {
        KOpeningSide.allCases.filter { o.kind == .window || $0 != .sill }.map { (side: $0, by: measure(.opening(o.id, $0))?.by ?? (o.scanned ? .scan : nil)) }
    }

    /// Whether a door or window is measured well enough to build beside it.
    func isMeasured(opening o: KOpening) -> Bool { openingParts(o).allSatisfy { $0.by?.isExact == true } }

    private func madeHere(_ it: KItem) -> Bool { it.kind.isCabinetry && it.product == nil && modernBath != true }

    /// The heights a wall's length is needed at: also high up when something made to measure stands or hangs there.
    func levels(wall w: Int) -> [KWallLevel] {
        let tall = items.contains { madeHere($0) && $0.top > 1300 && stretch(of: $0, on: w) != nil }
        return tall ? [.floor, .counter, .high] : [.floor, .counter]
    }

    /// Who measured a wall: nil in the "by" of a level nobody did.
    private func wallParts(_ w: Int) -> [KMeasurePart] {
        let kept = KWallLevel.allCases.filter { measure(.wall(w, $0)) != nil }
        // A length typed for the wall as a whole, before there were levels, counts for all of them.
        let whole = w < typed.count && typed[w] != nil && !kept.contains { measure(.wall(w, $0))?.by.isExact == true }
        // With one height taped the wall is drawn to that, so it says nothing about the other heights.
        let taped = kept.contains { measure(.wall(w, $0))?.by.isExact == true }
        return levels(wall: w).map { level in
            let m = measure(.wall(w, level))
            return KMeasurePart(what: .wall(w, level), label: level.label, now: m?.mm ?? (taped ? nil : wallLength(w)),
                                by: whole ? .hand : m?.by ?? (source == "scan" && !taped ? .scan : nil), range: 100...20000)
        }
    }

    /// Whether a wall's length is one to cut to.
    func isMeasured(wall w: Int) -> Bool { wallParts(w).allSatisfy(\.isDone) }

    /// What is connected to a pipe, gas tap or outlet.
    private func uses(_ kind: KItemKind, _ service: KServiceKind) -> Bool {
        switch service {
        case .water, .drain: return [.sink, .dishwasher, .washer].contains(kind)
        case .gas: return [.stove, .cooktop].contains(kind)
        case .outlet: return [.stove, .fridge, .hood, .microwave, .dishwasher, .washer].contains(kind)
        }
    }

    /// The pipe, tap or outlet that serves an item: its own, else one that is nobody's and nearer to it than to anything
    /// else that could use it. One pipe never stands for two items.
    func service(_ kind: KServiceKind, for it: KItem) -> KService? {
        let here = services.filter { $0.kind == kind }
        if let own = here.first(where: { $0.serves == it.id }) { return own }
        // One whose item is gone from the plan is nobody's again.
        let free = here.filter { s in s.serves == nil || !items.contains { $0.id == s.serves } }
        func far(_ s: KService, _ other: KItem) -> Double { other.wall == s.wall ? abs(s.offset - offset(of: other) - other.width / 2) : .infinity }
        let without = items.filter { other in uses(other.kind, kind) && !here.contains { $0.serves == other.id } }
        return free.filter { s in far(s, it) < 1500 && !without.contains { $0.id != it.id && far(s, $0) < far(s, it) } }
            .min { far($0, it) < far($1, it) }
    }

    private func serviceTask(_ kind: KServiceKind, for it: KItem, _ level: KMeasureTask.Level, _ how: String) -> KMeasureTask? {
        guard let w = it.wall, w < wallCount else { return nil }
        // A sink moved to another wall has left its pipes behind: they are asked for where it stands now.
        let s = service(kind, for: it).flatMap { it.kind == .sink && $0.wall != w ? nil : $0 }, at = s?.wall ?? w
        func part(_ up: Bool) -> KMeasurePart {
            // One that is nobody's yet becomes this item's when it is measured for it.
            KMeasurePart(what: s.flatMap { $0.serves == it.id ? .service($0.id, up: up) : nil } ?? .newService(kind, it.id, up: up), label: up ? "Above the floor" : "From the left corner",
                         now: s.map { up ? $0.height : $0.offset }, by: s.flatMap { measure(.service($0.id, up: up))?.by },
                         range: 0...(up ? max(ceiling, 2000) : max(wallLength(at), 500) + 300))
        }
        return KMeasureTask(id: "service-\(kind.rawValue)-\(it.id)", title: "\(kind.label) for \(it.title)", how: "On wall \(at + 1), as you face it. " + how, wall: at, level: level, camera: .wall,
                            parts: [part(false), part(true)])
    }

    /// Everything the cabinets and the workshop sheet need measured, wall by wall, done or not.
    var measureTasks: [KMeasureTask] {
        var out: [KMeasureTask] = []
        let made = items.filter(madeHere)
        for w in 0..<wallCount where made.contains(where: { stretch(of: $0, on: w) != nil }) {
            out.append(KMeasureTask(id: "wall-\(w)", title: "Length of wall \(w + 1)",
                                    how: "From corner to corner, with the wall already plastered or tiled. Walls lean, so take it at each height: the cabinets are made to the shortest.",
                                    wall: w, level: .cut, camera: .wall, parts: wallParts(w)))
        }
        for it in made {
            guard let w = it.wall, let side = cornerSide(it) else { continue }
            let what = KMeasureWhat.square(w, side.wall)
            out.append(KMeasureTask(id: "square-\(w)-\(side.wall)", title: "Is the corner of walls \(w + 1) and \(side.wall + 1) square?",
                                    how: "Mark 60 cm from the corner on wall \(w + 1) and 80 cm on wall \(side.wall + 1), at the floor. Measure straight from one mark to the other: 100 cm is a square corner.",
                                    wall: w, level: .cut, camera: .no,
                                    parts: [KMeasurePart(what: what, label: "Between the two marks", now: measure(what)?.mm, by: measure(what)?.by, range: 850...1130)]))
        }
        // One height and depth for every floor cabinet, so the worktop is level and the fronts line up.
        let floor = made.filter { $0.standsOnFloor && $0.kind.hasCounter && $0.wall != nil }
        if let first = floor.first(where: { !$0.missingSizes.contains(.height) && !usualSizes($0).contains(.height) }) ?? floor.first {
            func open(_ sizes: [KCornerSize]) -> Bool { floor.contains { it in sizes.contains { it.missingSizes.contains($0) || usualSizes(it).contains($0) } } }
            let stove = items.first { $0.kind == .stove }.map { " \($0.title) is \(cmText($0.height)) high: matching it leaves no step beside it." } ?? ""
            out.append(KMeasureTask(id: "counter", title: "Height and depth of the floor cabinets",
                                    how: "You decide these, for every floor cabinet. The height is to the top of the worktop.\(stove) The depth is from the wall to the front of the doors.",
                                    wall: first.wall, level: .cut, camera: .no,
                                    parts: [KMeasurePart(what: .counterHeight, label: "Height with the worktop", now: first.height, by: open([.height]) ? nil : .hand, range: 600...1200),
                                            KMeasurePart(what: .counterDepth, label: "Depth", now: first.depth, by: open([.depth, .sideDepth]) ? nil : .hand, range: 300...900)]))
        }
        for it in made {
            let inFloor = floor.contains { $0.id == it.id }
            // A usual size nobody confirmed is asked for too. Once given it stays in the list, ticked.
            func own(_ sizes: [KCornerSize]) -> [KCornerSize] { sizes.filter { !inFloor || ![.height, .depth, .sideDepth].contains($0) } }
            let sizes = own(it.missingSizes + usualSizes(it)), given = inFloor && it.corner == nil ? [] : own(it.given ?? [])
            let all = KCornerSize.allCases.filter { which in
                if it.corner == nil, [.sideAlong, .sideDepth, .curve].contains(which) { return false }
                return sizes.contains(which) || given.contains(which) || (which == .curve && it.corner?.curved == true)
            }
            guard !all.isEmpty else { continue }
            let w = (it.wall ?? 0) + 1, other = (cornerSide(it)?.wall ?? 0) + 1, most = cornerShape(it)?.largestRadius ?? 0
            let parts = all.map { which -> KMeasurePart in
                var label = "", now = it.width, range = 50.0...6000.0
                switch which {
                case .along: label = it.corner == nil ? "Width" : "Length along wall \(w)"
                case .depth: label = it.corner == nil ? "Depth" : "Depth on wall \(w)"; now = it.depth
                case .sideAlong: label = "Length along wall \(other)"; now = it.corner?.length ?? 0
                case .sideDepth: label = "Depth on wall \(other)"; now = it.corner?.depth ?? 0
                case .curve: label = "Radius of the curve, \(cmText(most)) at most"; now = it.corner?.radius ?? 0; range = 10...max(most + 0.5, 11)
                case .height: label = "Height"; now = it.height
                }
                let missing = sizes.contains(which)
                return KMeasurePart(what: .size(it.id, which), label: label, now: missing && which == .curve ? nil : now, by: missing ? nil : .hand, range: range)
            }
            out.append(KMeasureTask(id: "sizes-\(it.id)", title: "Sizes of \(it.title)",
                                    how: all.contains(.curve) ? "You decide the curve with your workshop: a bigger radius is easier to bend and takes away from the doors." : "Measure the place it goes in, or decide them with your workshop.",
                                    wall: it.wall, level: .cut, camera: .no, parts: parts))
        }
        for it in made where it.kind == .sink {
            if let t = serviceTask(.water, for: it, .cut, "Where the supply comes out of the wall: to the middle of the valve. The workshop keeps its boards clear of it.") { out.append(t) }
            if let t = serviceTask(.drain, for: it, .cut, "Where the drain pipe comes out of the wall: to the middle of the pipe. The workshop keeps its boards clear of it.") { out.append(t) }
        }
        for it in made where it.kind.isSetIntoCabinet && it.own != nil {
            let parts = [true, false].map { across -> KMeasurePart in
                let m = measure(.hole(it.id, across: across)), most = (across ? it.own?.widthMM : it.own?.depthMM) ?? 0
                return KMeasurePart(what: .hole(it.id, across: across), label: across ? "Left to right" : "Front to back", now: m?.mm, by: m?.by, range: 100...max(most, 1200))
            }
            out.append(KMeasureTask(id: "hole-\(it.id)", title: "Hole in the worktop for \(it.title)",
                                    how: "Measure the paper template in its box. With no template, turn it over and measure its body just under the rim, then ask the worktop shop for the play it wants.",
                                    wall: it.wall, level: .cut, camera: .no, parts: parts))
        }
        for o in openings where o.wall < wallCount && items.contains(where: { stretch(of: $0, on: o.wall) != nil }) {
            let over = made.contains { it in stretch(of: it, on: o.wall).map { $0.a < o.offset + o.width && $0.b > o.offset } ?? false }
            let parts = openingParts(o).map { side, by -> KMeasurePart in
                let now = side == .left ? o.offset : side == .width ? o.width : side == .sill ? o.sill : o.height
                return KMeasurePart(what: .opening(o.id, side), label: side.label, now: now, by: by, range: 0...10000)
            }
            out.append(KMeasureTask(id: "opening-\(o.id)", title: "\(o.kind.label) on wall \(o.wall + 1)",
                                    how: o.kind == .window ? "Its clear opening, and how high its sill is: the worktop and the tap have to fit under it." : "Its clear opening, frame included, so no cabinet stands in it.",
                                    wall: o.wall, level: over ? .cut : .place, camera: .wall, parts: parts))
        }
        if items.contains(where: { ($0.kind == .hood || madeHere($0)) && $0.top > 1300 }) {
            out.append(KMeasureTask(id: "ceiling", title: "Height of the ceiling", how: "From the finished floor, where the tall or hung pieces go.",
                                    wall: nil, level: .cut, camera: .no,
                                    parts: [KMeasurePart(what: .ceiling, label: "Floor to ceiling", now: ceiling, by: measure(.ceiling)?.by ?? (source == "scan" ? .scan : nil), range: 1800...6000)]))
        }
        for it in items where it.wall != nil {
            switch it.kind {
            case .stove, .cooktop:
                if let t = serviceTask(.gas, for: it, .place, "Where the gas tap is. Leave it out for an electric one. It has to be within reach and not behind a board.") { out.append(t) }
            case .dishwasher, .washer:
                for kind in [KServiceKind.water, .drain] { if let t = serviceTask(kind, for: it, .place, "To the middle of the valve or pipe.") { out.append(t) } }
            default: break
            }
            if [.stove, .fridge, .hood, .microwave, .dishwasher, .washer].contains(it.kind),
               let t = serviceTask(.outlet, for: it, .place, "To the middle of the outlet it plugs into.") { out.append(t) }
        }
        return out
    }

    // MARK: keeping one

    /// Keeps a measured number and puts it in the plan. A camera value never takes the place of one typed from a tape.
    mutating func record(_ what: KMeasureWhat, _ mm: Double, by: KMeasuredBy) {
        guard mm.isFinite, mm >= 0 else { return }
        var what = what
        if case .newService(let kind, let id, let up) = what {
            guard let it = items.first(where: { $0.id == id }), let w = it.wall else { return }
            if service(kind, for: it) == nil {
                services.append(KService(kind: kind, wall: w, offset: offset(of: it) + it.width / 2, height: kind.usualHeight, serves: id))
            }
            guard let s = service(kind, for: it), let i = services.firstIndex(where: { $0.id == s.id }) else { return }
            services[i].serves = id
            if it.kind == .sink { services[i].wall = w }
            what = .service(s.id, up: up)
        }
        // What the camera reads past the wall's end is its own error. A tape is right, and it is the drawn wall that is short.
        var mm = mm
        if case .service(let id, up: false) = what, !by.isExact, let s = services.first(where: { $0.id == id }) { mm = min(mm, wallLength(s.wall)) }
        if let old = measure(what), old.by.isExact, !by.isExact { return }
        switch what {
        case .wall, .square, .ceiling, .hole, .service, .opening:
            measures = (measures ?? []).filter { !Self.isSame($0.what, what) } + [KTaken(what: what, mm: mm, by: by, of: ties(what))]
        default: break
        }
        switch what {
        case .wall(let w, _): settle(wall: w)
        case .square, .hole, .newService: break
        case .size(let id, let which):
            guard let i = items.firstIndex(where: { $0.id == id }) else { return }
            switch which {
            case .along: items[i].width = mm
            case .depth: items[i].depth = mm
            case .height: items[i].height = mm
            case .sideAlong: items[i].corner?.length = mm
            case .sideDepth: items[i].corner?.depth = mm
            case .curve: items[i].corner?.radius = mm
            }
            items[i].settle(which)
        case .service(let id, let up):
            guard let i = services.firstIndex(where: { $0.id == id }) else { return }
            if up { services[i].height = mm } else { services[i].offset = mm }
        case .opening(let id, let side):
            guard let i = openings.firstIndex(where: { $0.id == id }) else { return }
            switch side {
            case .left: openings[i].offset = mm
            case .width: openings[i].width = mm
            case .sill: openings[i].sill = mm
            case .height: openings[i].height = mm
            }
            if isMeasured(opening: openings[i]) { openings[i].scanned = false }
        case .ceiling: ceiling = mm
        case .counterHeight: setFloorCabinets(height: mm)
        case .counterDepth: setFloorCabinets(depth: mm)
        }
    }

    /// A wall is as long as the shortest it was measured with a tape. With only the camera's it is drawn to that, and stays to be measured.
    private mutating func settle(wall w: Int) {
        guard w >= 0, w < wallCount else { return }
        let all = KWallLevel.allCases.compactMap { measure(.wall(w, $0)) }
        if let exact = all.filter({ $0.by.isExact }).map(\.mm).min() {
            setLength(wall: w, to: exact)
        } else if w >= typed.count || typed[w] == nil, let seen = all.map(\.mm).min() {
            // Drawn to it, then let go again: where taped walls leave no room for it, it is the camera's that gives.
            setLength(wall: w, to: seen)
            clearLength(wall: w)
        }
    }

    /// Forgets how a wall was measured, when its length is typed or cleared as a whole.
    mutating func forgetLevels(wall w: Int) {
        measures?.removeAll { if case .wall(w, _) = $0.what { return true } else { return false } }
    }

    // MARK: what the numbers say

    /// The angle two walls really meet at, in degrees, from the line between the 60 and 80 cm marks.
    func measuredCorner(_ a: Int, _ b: Int) -> Double? {
        guard let m = measure(.square(a, b)) else { return nil }
        let c = (600.0 * 600 + 800 * 800 - m.mm * m.mm) / (2 * 600 * 800)
        return acos(max(-1, min(1, c))) * 180 / Double.pi
    }

    /// How far a corner that is not square leaves the end of a run of `length` from where a square one would have it. nil under 1 cm,
    /// which a filler strip takes up.
    func outOfSquare(_ a: Int, _ b: Int, over length: Double) -> (degrees: Double, off: Double)? {
        guard let angle = measuredCorner(a, b) else { return nil }
        let off = abs(sin((angle - 90) * Double.pi / 180)) * length
        return off >= 10 ? (angle, off) : nil
    }

    /// What is wrong with what was measured: a corner out of square, a leaning wall, a pipe where a board goes.
    var measuredProblems: [(text: String, items: [UUID])] {
        var out: [(text: String, items: [UUID])] = []
        for it in items where madeHere(it) {
            if let w = it.wall, let side = cornerSide(it), let skew = outOfSquare(w, side.wall, over: max(it.width, it.corner?.length ?? 0)) {
                out.append(("Walls \(w + 1) and \(side.wall + 1) meet at \(String(format: "%.1f", skew.degrees))°, not square: \(cmText(skew.off)) off at the end of \(it.title). The workshop has to fit it to the walls.", [it.id]))
            }
            guard it.kind == .sink, let w = it.wall else { continue }
            for kind in [KServiceKind.water, .drain] {
                guard let s = service(kind, for: it), s.wall != w else { continue }
                out.append(("The \(kind.label.lowercased()) for \(it.title) was measured on wall \(s.wall + 1), and it stands on wall \(w + 1). Measure it again where it is now.", [it.id]))
            }
            guard let c = cabinet(it), it.corner == nil else { continue }
            for kind in [KServiceKind.water, .drain] {
                guard let s = service(kind, for: it), s.wall == w, measure(.service(s.id, up: false)) != nil, measure(.service(s.id, up: true)) != nil else { continue }
                let x = s.offset - it.offset, name = kind.label.lowercased()
                if x < 0 || x > it.width {
                    out.append(("The \(name) comes out \(cmText(x < 0 ? -x : x - it.width)) to the \(x < 0 ? "left" : "right") of \(it.title)'s cabinet, not inside it.", [it.id]))
                } else if let board = c.panels.first(where: { !$0.role.isFront && $0.role != .kick && $0.lo.z < 60 && x > $0.lo.x - 30 && x < $0.hi.x + 30 && s.height > $0.lo.y - 30 && s.height < $0.hi.y + 30 }) {
                    out.append(("The \(name) comes out \(cmText(s.height)) up, where the cabinet's \(board.role.english) is. The workshop has to cut a notch there.", [it.id]))
                }
            }
        }
        for w in 0..<wallCount {
            let all = levels(wall: w).compactMap { measure(.wall(w, $0)) }.filter { $0.by.isExact }.map(\.mm)
            if let least = all.min(), let most = all.max(), most - least >= 10 {
                out.append(("Wall \(w + 1) is \(cmText(most - least)) longer at one height than at another. The cabinets go by the shortest, \(cmText(least)).", []))
            }
        }
        return out
    }

    /// Where every number the sheet rests on came from, for the workshop.
    struct Origin: Equatable {
        var es: String
        var value: String
        var by: KMeasuredBy?
    }

    var origins: [Origin] {
        var out: [Origin] = []
        for w in 0..<wallCount where items.contains(where: { madeHere($0) && stretch(of: $0, on: w) != nil }) {
            let parts = wallParts(w)
            if parts.allSatisfy({ $0.by == parts[0].by && $0.now == parts[0].now }) {
                out.append(Origin(es: "Pared \(w + 1), largo", value: "\(tallerCm(wallLength(w))) cm", by: parts[0].by))
            } else {
                for p in parts {
                    guard case .wall(_, let level) = p.what else { continue }
                    let at = level == .floor ? "al piso" : level == .counter ? "a 90 cm" : "a 2 m"
                    out.append(Origin(es: "Pared \(w + 1), largo \(at)", value: p.now.map { "\(tallerCm($0)) cm" } ?? "por medir", by: p.by))
                }
            }
        }
        for it in items where madeHere(it) {
            guard let w = it.wall, let side = cornerSide(it), let angle = measuredCorner(w, side.wall), let m = measure(.square(w, side.wall)) else { continue }
            out.append(Origin(es: "Esquina de las paredes \(w + 1) y \(side.wall + 1)", value: String(format: "%.1f°", angle), by: m.by))
        }
        for s in services.sorted(by: { ($0.wall, $0.offset) < ($1.wall, $1.offset) }) where s.wall < wallCount {
            let a = measure(.service(s.id, up: false))?.by, b = measure(.service(s.id, up: true))?.by
            out.append(Origin(es: "\(s.kind.nombre), pared \(s.wall + 1)", value: "\(tallerCm(s.offset)) cm de la esquina izquierda, \(tallerCm(s.height)) cm del piso",
                              by: worst([a, b])))
        }
        for o in openings where o.wall < wallCount {
            let name = o.kind == .window ? "Ventana" : o.kind == .door ? "Puerta" : "Paso"
            out.append(Origin(es: "\(name), pared \(o.wall + 1)", value: "\(tallerCm(o.width)) × \(tallerCm(o.height)) cm, a \(tallerCm(o.offset)) de la esquina izquierda" + (o.sill > 0 ? " y \(tallerCm(o.sill)) del piso" : ""), by: worst(openingParts(o).map(\.by))))
        }
        for it in items where madeHere(it) && it.kind.isSetIntoCabinet {
            guard let a = measure(.hole(it.id, across: true)), let b = measure(.hole(it.id, across: false)) else { continue }
            out.append(Origin(es: "Hueco de la cubierta para \(it.title)", value: "\(tallerCm(a.mm)) × \(tallerCm(b.mm)) cm", by: worst([a.by, b.by])))
        }
        return out
    }
}

extension KServiceKind {
    /// Where one usually is, until it is measured.
    var usualHeight: Double {
        switch self {
        case .water: return 500
        case .drain: return 400
        case .gas: return 600
        case .outlet: return 1100
        }
    }

    /// For the workshop sheet.
    var nombre: String {
        switch self {
        case .water: return "Toma de agua"
        case .drain: return "Desagüe"
        case .gas: return "Gas"
        case .outlet: return "Contacto"
        }
    }
}

extension KPanel.Role {
    /// What the app calls it in a sentence.
    var english: String {
        switch self {
        case .side, .divider, .post: return "side"
        case .floor: return "floor"
        case .rail, .top: return "rail"
        case .back: return "back"
        case .shelf: return "shelf"
        default: return "board"
        }
    }
}

// MARK: reading a wall with the camera

/// A wall as the camera found it: its two ends at the floor, in ARKit's metres with y up.
/// Everything on the wall is then read where the line of sight meets the wall, which needs
/// no depth of its own, so a pipe, a tiled hole or a window's glass reads as well as plaster.
struct KSeenWall: Equatable {
    let left: SIMD3<Double>
    let axis: SIMD3<Double>
    let normal: SIMD3<Double>
    /// Millimetres between its ends.
    let length: Double

    /// nil when the two ends are too close to tell which way the wall runs.
    init?(left: SIMD3<Double>, right: SIMD3<Double>) {
        let run = SIMD3(right.x - left.x, 0, right.z - left.z), long = simd_length(run)
        guard long.isFinite, long > 0.3 else { return nil }
        self.left = SIMD3(left.x, (left.y + right.y) / 2, left.z)
        axis = run / long
        normal = SIMD3(-axis.z, 0, axis.x)
        length = long * 1000
    }

    /// Whether somebody at `eye` has the wall's left end at their left. False when the two ends were taken the wrong way round.
    func isSeenRightWay(from eye: SIMD3<Double>) -> Bool { simd_dot(eye - left, normal) > 0 }

    struct Spot: Equatable {
        /// From the left end, and up from the floor.
        var along: Double
        var up: Double
        /// Between the line of sight and the wall: 90 is straight on.
        var angle: Double
    }

    /// Where a line of sight meets the wall. nil when it runs along it or away from it.
    func spot(from eye: SIMD3<Double>, towards way: SIMD3<Double>) -> Spot? {
        let size = simd_length(way)
        guard size > 1e-9 else { return nil }
        let d = way / size, into = simd_dot(d, normal), far = simd_dot(left - eye, normal)
        guard abs(into) > 0.02, far / into > 0 else { return nil }
        let at = eye + d * (far / into) - left
        return Spot(along: simd_dot(at, axis) * 1000, up: at.y * 1000, angle: asin(min(1, abs(into))) * 180 / Double.pi)
    }

    /// Below this the wall is seen too much from the side, and a small wobble moves the spot a lot.
    static let leastAngle = 35.0

    /// How much to stretch what the camera reads along the wall so that it agrees with the wall's taped length.
    /// 1 without one, or when the two are so far apart that they are not the same two ends.
    func stretch(to taped: Double?) -> Double {
        guard let taped, taped > 0, abs(taped - length) < max(50, taped * 0.04) else { return 1 }
        return taped / length
    }

    /// To a whole centimetre: the camera knows no better.
    static func rounded(_ mm: Double) -> Double { (mm / 10).rounded() * 10 }
}

/// The last moments of one spot, so that a tap takes their middle and not one shaky reading.
struct KSteady {
    private(set) var seen: [SIMD3<Double>] = []
    static let wanted = 8

    mutating func add(_ p: SIMD3<Double>?) {
        guard let p else { seen = []; return }
        seen.append(p)
        if seen.count > Self.wanted { seen.removeFirst() }
    }

    /// The middle of them, once there are enough within `within` metres of it.
    func middle(within: Double = 0.02) -> SIMD3<Double>? {
        guard seen.count >= Self.wanted else { return nil }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return (s[s.count / 2] + s[(s.count - 1) / 2]) / 2 }
        let m = SIMD3(median(seen.map(\.x)), median(seen.map(\.y)), median(seen.map(\.z)))
        return seen.allSatisfy { simd_distance($0, m) <= within } ? m : nil
    }
}
