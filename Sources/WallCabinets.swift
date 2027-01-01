import Foundation
import simd

// Cabinets placed and sized with the fingers: what a finger on a wall does to
// an item, where its edges catch, the air a fridge needs round it, and how
// what hangs is fixed to its wall. No UIKit, so Tests/main.swift checks it.
//
// Lengths are MILLIMETRES. A point on a wall is `along` it from its left end, as you
// face it from inside the room, and `up` from the floor.

// MARK: what is set by finger

/// Where something stands on its wall: along it, or up from the floor.
enum KSpotSide: String, Codable, CaseIterable { case along, up }

/// What a finger takes hold of.
enum KHold: String, CaseIterable, Equatable {
    case move, left, right, top, bottom
}

extension KItem {
    /// Sizes set by finger that nobody has typed or confirmed since.
    var drawnSizes: [KCornerSize] { drawn ?? [] }

    /// Hangs on the wall, so a finger moves it up and down too. Anything else keeps its height above the floor.
    var hangs: Bool {
        guard wall != nil, corner == nil else { return false }
        switch kind {
        case .wallCabinet, .hood, .microwave, .niche: return true
        case .shelving, .media, .other: return mount > 0
        default: return false
        }
    }

    /// Made to measure, so its size is the person's to choose. Something bought is as big as it is.
    var canStretch: Bool { kind.isCabinetry && product == nil && corner == nil && wall != nil }

    /// Marks sizes as chosen by eye: a number on the screen, not yet one to cut to.
    mutating func draw(_ sizes: [KCornerSize]) {
        guard !sizes.isEmpty else { return }
        given?.removeAll { sizes.contains($0) }
        if given?.isEmpty == true { given = nil }
        // One that was waiting for a tape still is.
        let open = drawnSizes + sizes.filter { !missingSizes.contains($0) }
        drawn = open.isEmpty ? nil : KCornerSize.allCases.filter(open.contains)
    }

    mutating func drawSpot(_ sides: [KSpotSide]) {
        guard !sides.isEmpty else { return }
        let open = (drawnSpot ?? []) + sides
        drawnSpot = KSpotSide.allCases.filter(open.contains)
    }

    mutating func settleSpot(_ side: KSpotSide) {
        drawnSpot?.removeAll { $0 == side }
        if drawnSpot?.isEmpty == true { drawnSpot = nil }
    }

    /// The person says the sizes and the place on the screen are the ones to build.
    mutating func confirmDrawn() {
        for size in drawnSizes { settle(size) }
        drawnSpot = nil
    }
}

// MARK: units

/// What lengths are shown and typed in while a cabinet is sized.
enum KLengthUnit: String, CaseIterable, Identifiable {
    case cm, inches
    var id: String { rawValue }
    var label: String { self == .cm ? "cm" : "in" }
    /// What a finger counts in: whole centimetres, or quarters of an inch.
    var step: Double { self == .cm ? 10 : 6.35 }

    /// "60 cm", or "23 5/8 in". An inch is given to the nearest eighth, with ≈ when that is not the size itself.
    func text(_ mm: Double) -> String {
        if self == .cm { return cmText(mm) }
        let eighths = Int((abs(mm) / 25.4 * 8).rounded()), whole = eighths / 8
        var top = eighths % 8, bottom = 8
        while top > 0, top % 2 == 0 { top /= 2; bottom /= 2 }
        let part = top == 0 ? "" : "\(top)/\(bottom)"
        let number = top == 0 ? "\(whole)" : whole == 0 ? part : "\(whole) \(part)"
        let near = abs(Double(eighths) / 8 * 25.4 - abs(mm)) > 0.26
        return (near ? "≈ " : "") + (mm < -0.5 ? "−" : "") + number + " in"
    }

    /// The number alone, as somebody would type it again.
    func field(_ mm: Double) -> String {
        if self == .cm {
            let cm = (mm * 10).rounded() / 100
            return String(format: "%.2f", cm).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        }
        let inches = mm / 25.4, sixteenths = (inches * 16).rounded()
        guard abs(sixteenths / 16 * 25.4 - mm) < 0.06 else { return String(format: "%.3f", inches) }
        let whole = Int(sixteenths) / 16
        var top = Int(sixteenths) % 16, bottom = 16
        while top > 0, top % 2 == 0 { top /= 2; bottom /= 2 }
        return top == 0 ? "\(whole)" : whole == 0 ? "\(top)/\(bottom)" : "\(whole) \(top)/\(bottom)"
    }

    /// Millimetres from what was typed. A unit that was written wins over the one being shown.
    func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = t.contains { $0.isLetter || $0 == "\"" || $0 == "″" }
        return KMeasureText.parse(named || self == .cm ? t : t + " in")
    }
}

// MARK: fingers on a wall

/// A line an edge has caught on, and what it belongs to.
struct KCatch: Equatable {
    /// Upright at `at` along the wall, or level at `at` above the floor. Neither for a depth.
    enum Way { case upright, level, out }
    var way: Way
    var at: Double
    var what: String
}

/// An item as the fingers have it now, and the lines it caught on.
struct KHandled: Equatable {
    var item: KItem
    var catches: [KCatch] = []
}

/// How fingers are read: what they count in, and how near an edge has to come to a line to catch on it.
struct KFeel: Equatable {
    var step = 10.0
    /// Millimetres, so the caller gives about as many points on any screen. 0: nothing catches.
    var reach = 30.0
    /// How far a finger goes in a direction before it counts, in millimetres: one that only trembles or slips changes nothing.
    var still = 0.0

    func moved(_ v: Double) -> Double { abs(v) <= still ? 0 : v - (v > 0 ? still : -still) }
    func whole(_ v: Double) -> Double { step > 0 ? (v / step).rounded() * step : v }
}

extension KitchenPlan {
    /// The smallest a finger makes anything. Smaller, and no finger could take hold of it again.
    static let smallestDrawn = 50.0

    /// Lines along a wall that the left or right edge of an item can catch on.
    func stopsAlong(_ it: KItem) -> [KCatch] {
        guard let w = it.wall, w >= 0, w < wallCount else { return [] }
        let long = wallLength(w)
        var out = [KCatch(way: .upright, at: 0, what: "the left end of the wall"), KCatch(way: .upright, at: long, what: "the right end of the wall")]
        for other in items where other.id != it.id {
            guard let span = stretch(of: other, on: w) else { continue }
            if let air = other.air?.beside, it.mount < other.top - 1, other.mount < it.top - 1 {
                out.append(KCatch(way: .upright, at: span.a - air, what: "\(cmText(air)) of air beside \(other.title)"))
                out.append(KCatch(way: .upright, at: span.b + air, what: "\(cmText(air)) of air beside \(other.title)"))
            }
            out.append(KCatch(way: .upright, at: span.a, what: other.title))
            out.append(KCatch(way: .upright, at: span.b, what: other.title))
        }
        for o in openings where o.wall == w {
            out.append(KCatch(way: .upright, at: o.offset, what: "the \(o.kind.label.lowercased())"))
            out.append(KCatch(way: .upright, at: o.offset + o.width, what: "the \(o.kind.label.lowercased())"))
        }
        return out
    }

    /// Level lines its top or its underside can catch on.
    func stopsUp(_ it: KItem) -> [KCatch] {
        guard let w = it.wall, w >= 0, w < wallCount else { return [] }
        var out = [KCatch(way: .level, at: ceiling, what: "the ceiling")]
        for other in items where other.id != it.id {
            guard let span = stretch(of: other, on: w) else { continue }
            if let air = other.air?.above, it.offset < span.b - 1, span.a < it.offset + it.width - 1 {
                out.append(KCatch(way: .level, at: other.top + air, what: "\(cmText(air)) of air above \(other.title)"))
            }
            out.append(KCatch(way: .level, at: other.top, what: "the top of \(other.title)"))
            if !other.standsOnFloor { out.append(KCatch(way: .level, at: other.mount, what: "the underside of \(other.title)")) }
        }
        for o in openings where o.wall == w {
            if o.sill > 0 { out.append(KCatch(way: .level, at: o.sill, what: "the bottom of the \(o.kind.label.lowercased())")) }
            out.append(KCatch(way: .level, at: o.sill + o.height, what: "the top of the \(o.kind.label.lowercased())"))
        }
        return out
    }

    private func nearest(_ v: Double, _ stops: [KCatch], _ reach: Double) -> KCatch? {
        guard reach > 0 else { return nil }
        return stops.filter { abs($0.at - v) <= reach }.min { abs($0.at - v) < abs($1.at - v) }
    }

    /// The item carried by a finger that went `by` (along, up) since it took hold of `origin`.
    func carried(_ origin: KItem, by: P2, feel: KFeel = KFeel()) -> KHandled {
        guard let w = origin.wall, w >= 0, w < wallCount, origin.corner == nil else { return KHandled(item: origin) }
        let by = P2(feel.moved(by.x), feel.moved(by.y))
        var out = KHandled(item: origin)
        /// One direction: whichever edge is nearer a line catches, and with no line the near edge lands on a whole step.
        func settle(_ from: Double, _ size: Double, _ by: Double, _ stops: [KCatch]) -> (Double, KCatch?) {
            let raw = from + by
            let low = nearest(raw, stops, feel.reach), high = nearest(raw + size, stops, feel.reach)
            if let low, high.map({ abs(low.at - raw) <= abs($0.at - raw - size) }) ?? true { return (low.at, low) }
            if let high { return (high.at - size, high) }
            return (feel.whole(raw), nil)
        }
        var moved: [KSpotSide] = []
        // Up first: what stands beside it depends on how high it hangs.
        if origin.hangs, abs(by.y) > 1e-9 {
            let got = settle(origin.mount, origin.height, by.y, stopsUp(origin))
            out.item.mount = max(0, got.0)
            if let line = got.1, out.item.mount == got.0 { out.catches.append(line) }
            if abs(out.item.mount - origin.mount) > 0.01 { moved.append(.up) }
        }
        if abs(by.x) > 1e-9 {
            let got = settle(origin.offset, origin.width, by.x, stopsAlong(out.item))
            out.item.offset = got.0
            if let line = got.1 { out.catches.append(line) }
            if abs(out.item.offset - origin.offset) > 0.01 { moved.append(.along) }
        }
        out.item.drawSpot(moved)
        return out
    }

    /// Edges pulled out (+) or in (-) by so much since `origin` was taken hold of. The edges that are not pulled stay where they are.
    func stretched(_ origin: KItem, left: Double = 0, right: Double = 0, bottom: Double = 0, top: Double = 0, feel: KFeel = KFeel()) -> KHandled {
        guard origin.canStretch else { return KHandled(item: origin) }
        let left = feel.moved(left), right = feel.moved(right), bottom = feel.moved(bottom), top = feel.moved(top)
        var out = KHandled(item: origin)
        /// Both edges of one direction. A lone edge that catches on nothing makes the size a whole step; two make the near edge one too.
        func edges(_ a: Double, _ b: Double, _ outA: Double, _ outB: Double, _ stops: [KCatch]) -> (Double, Double, [KCatch]) {
            var low = a - outA, high = b + outB, caught: [KCatch] = []
            let lowAt = outA != 0 ? nearest(low, stops, feel.reach) : nil, highAt = outB != 0 ? nearest(high, stops, feel.reach) : nil
            if let lowAt { low = lowAt.at; caught.append(lowAt) }
            if let highAt { high = highAt.at; caught.append(highAt) }
            if outA != 0, lowAt == nil {
                if outB != 0, highAt == nil { low = feel.whole(low); high = low + feel.whole(high - low) } else { low = high - feel.whole(high - low) }
            } else if outB != 0, highAt == nil { high = low + feel.whole(high - low) }
            // Edges don't pass each other.
            if high - low < Self.smallestDrawn {
                caught = []
                if outA != 0, outB == 0 { low = high - Self.smallestDrawn } else { high = low + Self.smallestDrawn }
            }
            return (low, high, caught)
        }
        if bottom != 0 || top != 0 {
            // What stands on the floor grows from the floor.
            let under = origin.hangs ? bottom : 0
            if under != 0 || top != 0 {
                let got = edges(origin.mount, origin.top, under, top, stopsUp(origin))
                let low = max(0, got.0)
                out.item.mount = low
                out.item.height = max(Self.smallestDrawn, got.1 - low)
                out.catches += got.2
            }
        }
        if left != 0 || right != 0 {
            let got = edges(origin.offset, origin.offset + origin.width, left, right, stopsAlong(out.item))
            out.item.offset = got.0
            out.item.width = got.1 - got.0
            out.catches += got.2
        }
        mark(&out.item, since: origin)
        return out
    }

    /// The front pulled out into the room (+) or pushed back to the wall (-).
    func deepened(_ origin: KItem, by: Double, feel: KFeel = KFeel()) -> KHandled {
        let by = feel.moved(by)
        guard origin.canStretch, by != 0, let w = origin.wall else { return KHandled(item: origin) }
        var out = KHandled(item: origin)
        let raw = max(Self.smallestDrawn, origin.depth + by)
        // In line with the front of what is beside it, or under it, on the same wall.
        let stops = items.compactMap { other -> KCatch? in
            guard other.id != origin.id, other.wall == w, other.corner == nil else { return nil }
            return KCatch(way: .out, at: other.gap + other.depth - origin.gap, what: "the front of \(other.title)")
        }
        if let line = nearest(raw, stops, feel.reach), line.at >= Self.smallestDrawn {
            out.item.depth = line.at
            out.catches = [line]
        } else {
            out.item.depth = max(Self.smallestDrawn, feel.whole(raw))
        }
        mark(&out.item, since: origin)
        return out
    }

    /// Whatever size or place is no longer what it was has been set by eye.
    private func mark(_ it: inout KItem, since origin: KItem) {
        var sizes: [KCornerSize] = [], spot: [KSpotSide] = []
        if abs(it.width - origin.width) > 0.01 { sizes.append(.along) }
        if abs(it.depth - origin.depth) > 0.01 { sizes.append(.depth) }
        if abs(it.height - origin.height) > 0.01 { sizes.append(.height) }
        if abs(it.offset - origin.offset) > 0.01 { spot.append(.along) }
        if abs(it.mount - origin.mount) > 0.01 { spot.append(.up) }
        it.draw(sizes)
        it.drawSpot(spot)
    }

    /// One edge pulled by its handle. `by` is how far the finger went, along and up.
    func pulled(_ origin: KItem, _ grip: KHold, by: P2, feel: KFeel = KFeel()) -> KHandled {
        switch grip {
        case .move: return carried(origin, by: by, feel: feel)
        case .left: return stretched(origin, left: -by.x, feel: feel)
        case .right: return stretched(origin, right: by.x, feel: feel)
        case .top: return stretched(origin, top: by.y, feel: feel)
        case .bottom: return stretched(origin, bottom: -by.y, feel: feel)
        }
    }

    /// Which directions two fingers change, from how they were put down: side by side for the width, one over the
    /// other for the height, slanted for both.
    static func pinchWays(_ a: P2, _ b: P2) -> (across: Bool, up: Bool) {
        let dx = abs(a.x - b.x), dy = abs(a.y - b.y)
        let slant = atan2(dy, dx) * 180 / Double.pi
        return (slant < 65, slant > 25)
    }

    /// Two fingers opened or closed on the wall: each takes the edge on its own side along, so the cabinet grows where they go.
    func pinched(_ origin: KItem, from: (P2, P2), to: (P2, P2), feel: KFeel = KFeel()) -> KHandled {
        let ways = Self.pinchWays(from.0, from.1)
        let first = to.0 - from.0, second = to.1 - from.1
        let leftIsFirst = from.0.x <= from.1.x, lowIsFirst = from.0.y <= from.1.y
        let l = leftIsFirst ? first.x : second.x, r = leftIsFirst ? second.x : first.x
        let b = lowIsFirst ? first.y : second.y, t = lowIsFirst ? second.y : first.y
        return stretched(origin, left: ways.across ? -l : 0, right: ways.across ? r : 0,
                         bottom: ways.up ? -b : 0, top: ways.up ? t : 0, feel: feel)
    }

    /// Two fingers opened or closed while they set the depth.
    func pinchedDepth(_ origin: KItem, from: (P2, P2), to: (P2, P2), feel: KFeel = KFeel()) -> KHandled {
        deepened(origin, by: simd_distance(to.0, to.1) - simd_distance(from.0, from.1), feel: feel)
    }

    // MARK: typed

    /// Whether a typed width grows to the left, or a typed height downward: only where its right edge or its top stands
    /// against something and the other one does not, and where its place was set by finger. A place that was typed stays.
    func growsBack(_ it: KItem, _ side: KMeasure) -> Bool {
        guard let w = it.wall, w >= 0, w < wallCount, it.corner == nil else { return false }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1 }
        switch side {
        case .width:
            guard it.drawnSpot?.contains(.along) == true else { return false }
            var left = near(it.offset, 0), right = near(it.offset + it.width, wallLength(w))
            for other in items where other.id != it.id && other.mount < it.top - 1 && it.mount < other.top - 1 {
                guard let span = stretch(of: other, on: w) else { continue }
                let airs: [Double] = [0, other.air?.beside ?? 0]
                for air in airs {
                    if near(it.offset, span.b + air) { left = true }
                    if near(it.offset + it.width, span.a - air) { right = true }
                }
            }
            return right && !left
        case .height:
            guard it.hangs, it.drawnSpot?.contains(.up) == true else { return false }
            var low = false, high = near(it.top, ceiling)
            for other in items where other.id != it.id {
                guard let span = stretch(of: other, on: w), span.a < it.offset + it.width - 1, it.offset < span.b - 1 else { continue }
                // Its air, or a little more where it was hung on a whole centimetre.
                if it.mount >= other.top - 1, it.mount <= other.top + (other.air?.above ?? 0) + 10 { low = true }
                if near(it.top, other.mount) { high = true }
            }
            return high && !low
        case .depth: return false
        }
    }

    /// Sets a size to exactly what was typed. The left edge and the underside stay, or the other ones where `growsBack`.
    mutating func setExactly(_ side: KMeasure, _ mm: Double, on id: UUID) {
        guard mm.isFinite, mm > 0, let i = items.firstIndex(where: { $0.id == id }) else { return }
        let old = items[i]
        if growsBack(old, side) {
            if side == .width { items[i].offset = old.offset + old.width - mm }
            if side == .height, old.top - mm >= 0 { items[i].mount = old.top - mm }
        }
        items[i].measure(side, mm)
    }

    /// Hangs it exactly so high, or starts it exactly so far from the wall's left end.
    mutating func putExactly(_ side: KSpotSide, _ mm: Double, on id: UUID) {
        guard mm.isFinite, let i = items.firstIndex(where: { $0.id == id }) else { return }
        if side == .along { items[i].offset = mm } else { items[i].mount = max(0, mm) }
        items[i].settleSpot(side)
    }

    // MARK: a new one

    /// What is free along a wall between two heights, from left to right.
    func freeSpans(wall w: Int, from low: Double, to high: Double) -> [KSpan] {
        guard w >= 0, w < wallCount else { return [] }
        var taken = items.compactMap { it -> KSpan? in
            guard it.mount < high - 1, low < it.top - 1, let span = stretch(of: it, on: w) else { return nil }
            let air = it.air?.beside ?? 0
            return KSpan(a: span.a - air, b: span.b + air)
        }
        // What stands on another wall, or free, and reaches as far as a wall cabinet does from this one.
        let f = frame(w), deep = KItemKind.wallCabinet.defaults.depth
        for it in items where it.mount < high - 1 && low < it.top - 1 && stretch(of: it, on: w) == nil {
            for ring in parts(of: it) where ring.contains(where: { f.out($0) < deep - 1 }) && ring.contains(where: { f.out($0) > 1 }) {
                let along = ring.map(f.along)
                if let a = along.min(), let b = along.max(), b > 1, a < f.length - 1 { taken.append(KSpan(a: max(0, a), b: min(f.length, b))) }
            }
        }
        taken += openings.filter { $0.wall == w && $0.sill < high - 1 && low < $0.sill + $0.height - 1 }.map { KSpan(a: $0.offset, b: $0.offset + $0.width) }
        taken.sort { $0.a < $1.a }
        var out: [KSpan] = [], x = 0.0
        for t in taken {
            if t.a > x + 1 { out.append(KSpan(a: x, b: min(t.a, wallLength(w)))) }
            x = max(x, t.b)
        }
        if wallLength(w) > x + 1 { out.append(KSpan(a: x, b: wallLength(w))) }
        return out
    }

    /// Everything about a new one is a starting size: nobody has measured or chosen any of it.
    private func fresh(_ w: Int, _ offset: Double, _ width: Double, _ mount: Double, _ height: Double) -> KItem {
        var it = KItem(kind: .wallCabinet, wall: w, offset: offset)
        it.width = width
        it.mount = mount
        it.height = height
        it.draw([.along, .depth, .height])
        it.drawSpot([.along, .up])
        return it
    }

    /// A wall cabinet over this one, as wide as it is, with its air left free under it and 2 cm over it to lift it onto its
    /// rail. nil where less than 20 cm is left under the ceiling.
    func cabinetAbove(_ other: KItem) -> KItem? {
        guard let w = other.wall, w >= 0, w < wallCount, other.corner == nil else { return nil }
        let mount = ((other.top + (other.air?.above ?? 0)) / 10 - 1e-6).rounded(.up) * 10
        let room = ((ceiling - mount - 20) / 10 + 1e-6).rounded(.down) * 10
        guard room >= 200 else { return nil }
        var it = fresh(w, other.offset, other.width, mount, min(room, KItemKind.wallCabinet.defaults.height))
        it.name = "Cabinet above \(other.kind.label.lowercased())"
        return items.contains { $0.id != other.id && $0.mount < it.top - 1 && it.mount < $0.top - 1 && overlap($0, it) } ? nil : it
    }

    /// A wall cabinet beside this one, with its air left free. nil where less than 15 cm is free there.
    func cabinetBeside(_ other: KItem, atLeft: Bool) -> KItem? {
        guard let w = other.wall, w >= 0, w < wallCount, other.corner == nil else { return nil }
        let usual = KItemKind.wallCabinet.defaults
        // Its top in line with what already hangs on that wall, over this one first.
        let hung = items.filter { $0.kind == .wallCabinet && $0.wall == w }
        let over = hung.first { $0.offset < other.offset + other.width && other.offset < $0.offset + $0.width } ?? hung.first
        let top = min(over?.top ?? usual.mount + usual.height, ceiling - 20)
        let low = max(0, top - usual.height), edge = atLeft ? other.offset : other.offset + other.width
        // The nearest free stretch on that side that reaches it, or its air.
        let air = other.mount < top - 1 && low < other.top - 1 ? other.air?.beside ?? 0 : 0
        guard let free = freeSpans(wall: w, from: low, to: top).first(where: { atLeft ? abs($0.b - (edge - air)) < 1 || ($0.a < edge && $0.b > edge) : abs($0.a - (edge + air)) < 1 || ($0.a < edge && $0.b > edge) }) else { return nil }
        let from = atLeft ? free.a : max(free.a, edge + air), to = atLeft ? min(free.b, edge - air) : free.b
        let width = min(usual.width, ((to - from) / 10 + 1e-6).rounded(.down) * 10)
        guard width >= 150 else { return nil }
        var it = fresh(w, atLeft ? to - width : from, width, low, top - low)
        it.name = "Cabinet \(atLeft ? "left" : "right") of \(other.kind.label.lowercased())"
        return it
    }

    /// A wall cabinet in the first free place on a wall, or in the middle of it where there is none.
    func cabinetOn(wall w: Int) -> KItem {
        let usual = KItemKind.wallCabinet.defaults, top = min(usual.mount + usual.height, ceiling - 20), low = max(0, top - usual.height)
        let free = freeSpans(wall: w, from: low, to: top)
        if let place = free.first(where: { $0.length >= usual.width }) ?? free.filter({ $0.length >= 150 }).max(by: { $0.length < $1.length }) {
            return fresh(w, place.a, min(usual.width, (place.length / 10 + 1e-6).rounded(.down) * 10), low, top - low)
        }
        return fresh(w, max(0, ((wallLength(w) - usual.width) / 20).rounded() * 10), usual.width, low, top - low)
    }
}

// MARK: a fridge's air

/// The air a fridge's maker asks for, and where that was read.
struct KAir: Equatable {
    var behind: Double?
    var above: Double?
    var beside: Double?
    /// Whether the figure behind comes from this very model's manual.
    var ownManual = false
    var es: String
    var en: String
    var links: [(name: String, url: String)]

    static func == (a: KAir, b: KAir) -> Bool {
        a.behind == b.behind && a.above == b.above && a.beside == b.beside && a.ownManual == b.ownManual && a.en == b.en
    }

    static let lgHelp = "https://www.lg.com/ca_en/support/product-help/CT20098040-1397504443575-others"
    static let gm28Manual = "https://gscs-b2c.lge.com/open/downloadFile?fileId=QMMrJlKEfhJYWKrYyJlqyg"
}

extension KItem {
    /// nil for anything but a fridge. A maker nobody has read has no figures, and says so.
    var air: KAir? {
        guard kind == .fridge else { return nil }
        let brand = (own?.brand ?? product?.brand ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        let model = (own?.model ?? product?.model ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        guard brand == "LG" else {
            return KAir(behind: nil, above: nil, beside: nil, es: "Ver en el manual del refrigerador cuánto aire pide arriba, atrás y a los lados",
                        en: "Its maker's figures for air above, beside and behind are not in the app. Look in its manual.", links: [])
        }
        if model == "GM28LIP" || model.hasPrefix("GM28LIP.") {
            return KAir(behind: 50, above: 50, beside: 50, ownManual: true,
                        es: "El manual del GM28LIP pide más de 5 cm atrás y no da medida para arriba ni para los lados. Para todos sus refrigeradores LG recomienda 5 cm atrás, arriba y a los lados",
                        en: "The GM28LIP's manual asks for more than 5 cm behind it, and gives no figure above or beside. For all its refrigerators LG recommends 5 cm behind, above and beside.",
                        links: [("GM28LIP manual, page 14", KAir.gm28Manual), ("LG: clearance for its refrigerators", KAir.lgHelp)])
        }
        return KAir(behind: 50, above: 50, beside: 50,
                    es: "LG recomienda 5 cm atrás, arriba y a los lados para sus refrigeradores. Confirmarlo en el manual de este modelo",
                    en: "LG recommends 5 cm behind, above and beside for its refrigerators. Check this model's own manual.",
                    links: [("LG: clearance for its refrigerators", KAir.lgHelp)])
    }
}

extension KitchenPlan {
    /// What something on another wall, or standing free, takes up along this wall, between two distances from it.
    private func reach(of it: KItem, along w: Int, from near: Double, to far: Double) -> KSpan? {
        let f = frame(w)
        var all: [Double] = []
        for ring in parts(of: it) {
            let pts = ring.map { P2(f.along($0), f.out($0)) }
            for (i, a) in pts.enumerated() {
                let b = pts[(i + 1) % pts.count]
                if a.y > near + 1, a.y < far - 1 { all.append(a.x) }
                for line in [near + 1, far - 1] where (a.y - line) * (b.y - line) < 0 { all.append(a.x + (b.x - a.x) * (line - a.y) / (b.y - a.y)) }
            }
        }
        guard let lo = all.min(), let hi = all.max() else { return nil }
        return KSpan(a: lo, b: hi)
    }

    /// Cabinets and walls nearer a fridge than its maker asks, and pipes or outlets behind what hangs.
    var airProblems: [(text: String, items: [UUID])] {
        var out: [(text: String, items: [UUID])] = []
        for fridge in items {
            guard let air = fridge.air, let w = fridge.wall, w >= 0, w < wallCount else { continue }
            let span = KSpan(a: fridge.offset, b: fridge.offset + fridge.width)
            // A manual that says "more than" is not met by exactly that.
            if let need = air.behind, air.ownManual ? fridge.gap < need + 0.05 : fridge.gap < need - 0.05 {
                out.append(("\(fridge.title) is drawn \(fridge.gap < 0.5 ? "tight against the wall" : cmText(fridge.gap) + " from the wall"). \(air.ownManual ? "Its manual asks for more than" : "LG recommends") \(cmText(need)) behind it, so it will stand further out than drawn. Set its Gap behind.", [fridge.id]))
            }
            for other in items where other.id != fridge.id {
                guard let s = stretch(of: other, on: w) ?? reach(of: other, along: w, from: fridge.gap, to: fridge.gap + fridge.depth) else { continue }
                if other.mount >= fridge.top - 1 {
                    guard s.a < span.b - 5, span.a < s.b - 5 else { continue }
                    let room = other.mount - fridge.top
                    if let need = air.above {
                        if room < need - 0.05 { out.append(("\(other.title) is \(cmText(max(0, room))) above \(fridge.title). LG recommends \(cmText(need)) of air above its refrigerators.", [other.id, fridge.id])) }
                    } else if room < 100 {
                        out.append(("\(other.title) is \(cmText(max(0, room))) above \(fridge.title). Look in the fridge's manual for the air it needs there.", [other.id, fridge.id]))
                    }
                } else if other.top > fridge.mount + 1, let need = air.beside {
                    let room = s.a >= span.b - 1 ? s.a - span.b : s.b <= span.a + 1 ? span.a - s.b : nil
                    if let room, room < need - 0.05 {
                        out.append(("\(cmText(max(0, room))) between \(fridge.title) and \(other.title). LG recommends \(cmText(need)) of air beside its refrigerators.", [fridge.id, other.id]))
                    }
                }
            }
            if let need = air.beside {
                for (atLeft, room) in [(true, span.a), (false, wallLength(w) - span.b)] where neighbour(of: w, atLeft: atLeft) != nil && room >= -0.5 && room < need - 0.05 {
                    out.append(("\(cmText(max(0, room))) between \(fridge.title) and the wall beside it. LG recommends \(cmText(need)) of air beside its refrigerators.", [fridge.id]))
                }
            }
        }
        for it in items where it.hangs && it.kind != .niche {
            guard let w = it.wall else { continue }
            for s in services where s.wall == w && s.offset > it.offset && s.offset < it.offset + it.width && s.height > it.mount && s.height < it.top {
                out.append(("The \(s.kind.label.lowercased()) point on wall \(w + 1) is behind \(it.title). Move one of them, or have the back cut out there.", [it.id]))
            }
        }
        return out
    }

    /// Why no box can be built from a made-to-measure piece's sizes. nil when one can.
    func unbuildable(_ it: KItem) -> String? {
        guard it.kind.isCabinetry, it.kind != .filler, it.product == nil, it.corner == nil, modernBath != true, it.width >= 1, it.depth >= 1, it.height >= 1, cabinet(it) == nil else { return nil }
        return "\(it.title), \(cmText(it.width)) × \(cmText(it.depth)) × \(cmText(it.height)), cannot be built as a cabinet: it is too small or too large for a box of these boards. The workshop sheet has no boards for it." + (it.kind == .wallCabinet ? " A wall cabinet starts at about 15 cm wide, 20 cm deep and 20 cm high." : "")
    }
}

// MARK: hanging it

/// The hanger named as an example, from its maker's page (Hettich's shop, article 79724, read Dec 31, 2026).
enum KHanger {
    static let name = "Hettich SAH 130"
    /// Each, by EN 15939.
    static let kilos = 35.0
    /// How far the back stays from the wall, at least, so it fits behind it.
    static let recess = 16.0
    static let url = "https://shop.hettich.com/lv_EN/p/79724"
    static let drywallURL = "https://www.homedepot.com/c/ah/how-to-install-wall-cabinets/9ba683603be9fa5395fab903783e4db"
}

/// What a wall is made of, as somebody found by drilling or knocking.
enum KWallKind: String, Codable, CaseIterable, Identifiable {
    case solid, hollow, drywall
    var id: String { rawValue }
    var label: String {
        switch self {
        case .solid: return "Concrete or solid brick"
        case .hollow: return "Hollow block or hollow brick"
        case .drywall: return "Drywall on studs (tablaroca)"
        }
    }
    var nombre: String {
        switch self {
        case .solid: return "concreto o ladrillo macizo"
        case .hollow: return "block o ladrillo hueco"
        case .drywall: return "tablaroca sobre postes"
        }
    }

    /// How a hung cabinet is held by it.
    var fixing: (es: String, en: String) {
        switch self {
        case .solid:
            return ("Taquete y tornillo del tamaño que pida el colgador. Hettich, para su SAH 130: con gancho, broca de 8 mm, taquete al ras y el gancho saliendo al menos 1 cm; con riel, dos tornillos de 5.5 × 50 mm junto a cada colgador, y otro al centro desde 90 cm de ancho",
                    "Plugs and screws of the size the hanger asks for. Hettich, for its SAH 130: with a hook, an 8 mm hole, the plug flush and the hook standing out at least 1 cm; with a rail, two 5.5 × 50 mm screws by each hanger, and one more in the middle from 90 cm wide.")
        case .hollow:
            return ("El taquete común es para pared maciza. En hueco, Hettich pide fijaciones especiales: usar un anclaje cuyo fabricante dé su carga en ese block o ladrillo, y comprobar que alcance para el mueble lleno",
                    "Ordinary plugs are for solid walls. In a hollow one Hettich asks for special fixings: use an anchor whose maker gives its load in that block or brick, and check it is enough for the cabinet when full.")
        case .drywall:
            return ("Los tornillos van a los postes, nunca solo al panel: Home Depot usa tornillos de 2 1/2 pulg al poste, y anclas de mariposa solo si además hay uno en un poste. Si los postes no quedan detrás de los colgadores, o son de lámina delgada, poner antes un refuerzo dentro del muro",
                    "The screws go into the studs, never into the panel alone: Home Depot uses 2 1/2 in screws into the stud, and toggles only where the cabinet is also held by a stud. Where no stud is behind the hangers, or they are thin metal, have a backing board put inside the wall first.")
        }
    }
}

extension KitchenPlan {
    func wallKind(_ w: Int) -> KWallKind? { wallKinds?[w] }

    /// The walls a cabinet hangs on: two for one that turns a corner.
    func wallsBehind(_ it: KItem) -> [Int] {
        guard let w = it.wall, w >= 0, w < wallCount else { return [] }
        return [w] + (cornerSide(it).map { [$0.wall] } ?? [])
    }

    /// How a hung cabinet is held, for the sheet and the app.
    func hanging(_ it: KItem, _ cabinet: KCabinet) -> [(es: String, en: String)] {
        guard it.kind == .wallCabinet else { return [] }
        var out: [(es: String, en: String)] = []
        let empty = (cabinet.kilos / 5).rounded(.up) * 5, pair = 2 * KHanger.kilos
        if it.corner != nil {
            // Its back lies over the sides, so no hanger fits behind it.
            out.append(("POR DEFINIR con el taller: cómo se cuelga esta pieza en L. Su respaldo va sobrepuesto y no deja lugar para colgadores",
                        "Settle with the workshop how this L-shaped piece is hung. Its back lies flat on the wall and leaves no room for hangers."))
        } else if empty < pair {
            out.append(("Cada colgador \(KHanger.name) carga \(Int(KHanger.kilos)) kg según Hettich: el par, \(Int(pair)). Quedan unos \(Int(pair - empty)) kg para lo que se guarde, si la pared también los aguanta",
                        "Each \(KHanger.name) hanger carries \(Int(KHanger.kilos)) kg, Hettich says: \(Int(pair)) for the pair. That leaves about \(Int(pair - empty)) kg for what goes in it, if the wall holds it too."))
        }
        for w in wallsBehind(it) {
            if let kind = wallKind(w) {
                let fixing = it.corner != nil && kind == .solid
                    ? (es: "Taquete y tornillo del tamaño que pida lo que se use para colgarla", en: "Plugs and screws of the size that whatever holds it asks for.") : kind.fixing
                out.append(("Pared \(w + 1), \(kind.nombre). \(fixing.es)", "Wall \(w + 1), \(kind.label.lowercased()). \(fixing.en)"))
            } else {
                out.append(("Pared \(w + 1): FALTA REVISAR de qué es. De eso depende el anclaje: no es el mismo en concreto o ladrillo macizo, en block hueco y en tablaroca",
                            "Nobody has said what wall \(w + 1) is made of. The fixing depends on it: solid brick or concrete, hollow block and drywall each take a different one. Choose it in the cabinet's details."))
            }
        }
        return out
    }

    /// A piece by its number on the workshop sheet, since several can have one name.
    private func named(_ it: KItem) -> (es: String, en: String) {
        guard let n = workshopPieces.first(where: { $0.item.id == it.id })?.number else { return (it.title, it.title) }
        return ("Pieza \(n), \(it.name.isEmpty ? it.kind.nombre.lowercased() : it.name)", "Piece \(n), \(it.title)")
    }

    /// Sizes and a place set by eye on the screen.
    func drawnToSettle(_ it: KItem) -> [BeforeCutting] {
        var out: [BeforeCutting] = []
        let drawn = it.drawnSizes, name = named(it)
        if !drawn.isEmpty {
            func size(_ which: KCornerSize) -> (es: String, en: String) {
                switch which {
                case .along: return ("ancho \(tallerCm(it.width))", "width \(cmText(it.width))")
                case .depth: return ("fondo \(tallerCm(it.depth))", "depth \(cmText(it.depth))")
                case .height: return ("alto \(tallerCm(it.height))", "height \(cmText(it.height))")
                case .sideAlong: return ("largo del otro lado \(tallerCm(it.corner?.length ?? 0))", "length of the other side \(cmText(it.corner?.length ?? 0))")
                case .sideDepth: return ("fondo del otro lado \(tallerCm(it.corner?.depth ?? 0))", "depth of the other side \(cmText(it.corner?.depth ?? 0))")
                case .curve: return ("radio", "radius")
                }
            }
            out.append(BeforeCutting(es: "\(name.es): medidas puestas a ojo en la pantalla, sin confirmar: \(drawn.map { size($0).es }.joined(separator: ", ")) cm",
                                     en: "\(name.en), was sized by eye on the screen: \(drawn.map { size($0).en }.joined(separator: ", ")). Measure its place, then type or confirm them."))
        }
        if let spot = it.drawnSpot, !spot.isEmpty, it.corner == nil, let w = it.wall, w >= 0, w < wallCount {
            let up = it.mount > 0.5
            out.append(BeforeCutting(es: "\(name.es): lugar puesto a ojo en la pantalla: a \(tallerCm(it.offset)) cm del extremo izquierdo de la pared \(w + 1)" + (up ? " y a \(tallerCm(it.mount)) cm del piso. Marcarlo en la pared antes de barrenar" : ""),
                                     en: "\(name.en), was placed by eye: \(cmText(it.offset)) from the left end of wall \(w + 1)" + (up ? ", \(cmText(it.mount)) above the floor. Mark it on the wall before drilling." : ".")))
        } else if it.corner != nil, it.drawnSpot?.contains(.up) == true {
            // The corner says where along its walls it is. How high it hangs is still by eye.
            out.append(BeforeCutting(es: "\(name.es): altura puesta a ojo en la pantalla: a \(tallerCm(it.mount)) cm del piso. Marcarla en la pared antes de barrenar",
                                     en: "\(name.en), was hung by eye: \(cmText(it.mount)) above the floor. Mark it on the wall before drilling."))
        }
        return out
    }

    /// What somebody has to look at on each wall before it is drilled for a hung cabinet.
    var hangingToSettle: [BeforeCutting] {
        var out: [BeforeCutting] = []
        let hung = items.filter { $0.kind == .wallCabinet && $0.product == nil }
        for w in 0..<wallCount where hung.contains(where: { wallsBehind($0).contains(w) }) {
            if wallKind(w) == nil {
                out.append(BeforeCutting(es: "Pared \(w + 1): de qué es (concreto, ladrillo macizo, block hueco o tablaroca), para elegir con qué se cuelgan los gabinetes", en: "What wall \(w + 1) is made of: concrete, solid brick, hollow block or drywall. The fixings depend on it."))
            }
            let marked = services.filter { $0.wall == w }
            out.append(BeforeCutting(es: "Pared \(w + 1): buscar con detector los tubos y cables detrás de los gabinetes colgados antes de barrenar" + (marked.isEmpty ? ". El plano no tiene ninguno marcado, y puede haberlos" : ". En el plano: " + marked.map { "\($0.kind.nombre.lowercased()) a \(tallerCm($0.offset)) cm" }.joined(separator: ", ")),
                                     en: "Wall \(w + 1): look for pipes and wires behind the hung cabinets with a detector before drilling." + (marked.isEmpty ? " None are marked on the plan, which does not mean there are none." : " On the plan: " + marked.map { "\($0.kind.label.lowercased()) at \(cmText($0.offset))" }.joined(separator: ", ") + ".")))
            for fridge in items where fridge.wall == w {
                guard let air = fridge.air, hung.contains(where: { it in stretch(of: it, on: w).map { $0.a < fridge.offset + fridge.width + 60 && fridge.offset - 60 < $0.b } ?? false }) else { continue }
                out.append(BeforeCutting(es: "\(fridge.title): \(air.es)", en: "\(fridge.title): \(air.en)"))
            }
        }
        return out
    }
}
