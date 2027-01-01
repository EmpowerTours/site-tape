import Foundation
import simd

// Kitchen and bathroom planning: the room, what stands in it, and the checks.
// Pure maths and data (no UIKit/ARKit/RoomPlan) so Tests/main.swift can
// compile this file on its own and check it.
//
// Every length in this file is in MILLIMETRES. The plan is seen from above
// with x to the right and y down the screen, which is ARKit's x and z.

typealias P2 = SIMD2<Double>

// MARK: catalogue

enum KRoomType: String, Codable, CaseIterable, Identifiable {
    case kitchen, bathroom
    /// A bedroom, a living room, a study: for furniture made to measure.
    case other
    var id: String { rawValue }
    var label: String { self == .kitchen ? "Kitchen" : self == .bathroom ? "Bathroom" : "Bedroom, living or other" }
    /// For the workshop.
    var nombre: String { self == .kitchen ? "Cocina" : self == .bathroom ? "Baño" : "Cuarto" }
}

enum KItemKind: String, Codable, CaseIterable, Identifiable {
    case base, sink, cooktop, dishwasher, filler, stove, fridge, tall, wallCabinet, hood, microwave, island
    case toilet, vanity, shower, tub, washer, other
    /// A recess built into a bathroom wall, with shelves (nicho).
    case niche
    /// Furniture made to measure.
    case closet, shelving, media, desk
    var id: String { rawValue }

    /// Whether the Add menu offers it in this kind of room.
    func offered(in room: KRoomType) -> Bool {
        switch self {
        case .toilet, .vanity, .shower, .tub, .niche: return room == .bathroom
        case .tall, .wallCabinet, .washer, .other, .closet, .shelving, .media, .desk: return true
        default: return room == .kitchen
        }
    }

    /// Toilet, basin, shower or bath: needs clear floor in front to use it.
    var isBathFixture: Bool {
        switch self {
        case .toilet, .vanity, .shower, .tub: return true
        default: return false
        }
    }

    var label: String {
        switch self {
        case .base: return "Base cabinet"
        case .sink: return "Sink + cabinet"
        case .cooktop: return "Cooktop in counter"
        case .dishwasher: return "Dishwasher"
        case .filler: return "Corner / filler"
        case .stove: return "Stove (free-standing)"
        case .fridge: return "Fridge"
        case .tall: return "Tall cabinet"
        case .wallCabinet: return "Wall cabinet"
        case .hood: return "Hood"
        case .microwave: return "Microwave (on wall)"
        case .island: return "Island"
        case .toilet: return "Toilet"
        case .vanity: return "Basin + vanity"
        case .shower: return "Shower"
        case .tub: return "Bathtub"
        case .niche: return "Lit niche (built into the wall)"
        case .washer: return "Washing machine"
        case .closet: return "Closet"
        case .shelving: return "Bookcase"
        case .media: return "TV unit"
        case .desk: return "Desk or table"
        case .other: return "Other"
        }
    }

    /// Starting sizes only: width, depth, height, bottom above the floor.
    /// They are common sizes, not any one product's. Change them to the real
    /// cabinet or appliance before trusting a layout.
    var defaults: (width: Double, depth: Double, height: Double, mount: Double) {
        switch self {
        case .base: return (600, 600, 900, 0)
        case .sink: return (800, 600, 900, 0)
        case .cooktop: return (600, 600, 900, 0)
        case .dishwasher: return (600, 600, 900, 0)
        case .filler: return (600, 600, 900, 0)
        case .stove: return (760, 650, 900, 0)
        case .fridge: return (750, 750, 1750, 0)
        case .tall: return (600, 600, 2100, 0)
        case .wallCabinet: return (600, 350, 700, 1450)
        case .hood: return (760, 500, 150, 1600)
        case .microwave: return (600, 400, 400, 1450)
        case .island: return (1200, 900, 900, 0)
        case .toilet: return (400, 700, 750, 0)
        case .vanity: return (600, 450, 850, 0)
        case .shower: return (900, 900, 2000, 0)
        case .tub: return (1500, 700, 550, 0)
        case .washer: return (600, 600, 850, 0)
        case .other: return (600, 600, 900, 0)
        // 36 cm wide, 10 cm deep into the wall, from 90 cm to 220 cm above the floor.
        case .niche: return (360, 100, 1300, 900)
        case .closet: return (1800, 600, 2300, 0)
        case .shelving: return (900, 300, 1900, 0)
        case .media: return (1800, 400, 550, 0)
        case .desk: return (1200, 600, 750, 0)
        }
    }

    /// A worktop runs over it.
    var hasCounter: Bool {
        switch self {
        case .base, .sink, .cooktop, .dishwasher, .filler, .island: return true
        default: return false
        }
    }

    /// Worktop you can put things down on (not a sink bowl or a burner).
    var isLanding: Bool {
        switch self {
        case .base, .dishwasher, .filler: return true
        default: return false
        }
    }

    /// Somebody stands and works in front of it.
    var isWorkPlace: Bool {
        switch self {
        case .sink, .cooktop, .stove, .fridge, .dishwasher: return true
        default: return false
        }
    }
}

enum KOpeningKind: String, Codable, CaseIterable, Identifiable {
    case door, window, passage
    var id: String { rawValue }
    var label: String {
        switch self {
        case .door: return "Door"
        case .window: return "Window"
        case .passage: return "Open passage"
        }
    }
}

enum KServiceKind: String, Codable, CaseIterable, Identifiable {
    case water, drain, gas, outlet
    var id: String { rawValue }
    var label: String {
        switch self {
        case .water: return "Water"
        case .drain: return "Drain"
        case .gas: return "Gas"
        case .outlet: return "Outlet"
        }
    }
}

// MARK: model

/// The real product an item stands for: enough to find it again and buy it.
/// Something sold separately that a product needs to be whole: a toilet bowl's tank.
struct KProductPart: Codable, Equatable {
    var sku: String
    var name: String
    var url: String
    var priceMXN: Double?
}

struct KProductRef: Codable, Equatable {
    var sku: String
    var name: String
    var brand: String
    var model: String
    var url: String
    /// Lowest price seen at the nearby stores when the catalogue was read.
    var priceMXN: Double?
    var readAt: String
    /// Bought with it, each on its own product page.
    var parts: [KProductPart]? = nil
    /// The product's catalogue photo, for renders.
    var image: String? = nil
}

/// A rendered picture kept with a room: a file in the app's pictures folder.
struct KPicture: Codable, Equatable, Identifiable {
    var file: String
    /// The image service that made it.
    var by: String
    var madeAt = Date()
    /// Where the eye stood for it and which way it looked, in plan mm and degrees; nil on older pictures.
    var at: P2?
    var heading: Double?
    var id: String { file }
}

/// A real floor or wall tile, as its maker sells it.
struct KTile: Codable, Equatable {
    var sku: String
    var name: String
    var url: String
    var image: String
    /// One tile, short side then long side.
    var widthMM: Double
    var lengthMM: Double
    /// Square metres one box covers.
    var boxM2: Double
    /// The maker's allowance for cuts, as a fraction; nil when not published.
    var waste: Double?
    /// Per box, when the catalogue was read.
    var priceMXN: Double?
    var readAt: String

    var sizeText: String {
        func cm(_ mm: Double) -> String { mm.truncatingRemainder(dividingBy: 10) == 0 ? String(Int(mm / 10)) : String(format: "%.1f", mm / 10) }
        return "\(cm(widthMM)) × \(cm(lengthMM)) cm"
    }
}

/// How much of one tile a surface needs.
struct KTileNeed: Equatable {
    /// The surface itself, in square metres.
    var area: Double
    /// With the allowance for cuts.
    var areaToBuy: Double
    /// The allowance used, as a fraction.
    var waste: Double
    /// Whole boxes: tile is sold by the box.
    var boxes: Int
    /// What those boxes cover.
    var boxesArea: Double
    var cost: Double?
}

/// A piece the person already owns, read from its box: a sink, a cooktop, an appliance.
struct KOwnPiece: Codable, Equatable {
    var brand = ""
    var model = ""
    /// The piece's own size, which may be smaller than the cabinet that carries it.
    var widthMM: Double = 0
    var depthMM: Double = 0
    var heightMM: Double = 0
    /// The narrowest cabinet it can be fitted in, when its maker says. 0 when not known.
    var minBaseMM: Double = 0
    var mounting = ""
    var notes: [String] = []
    // Optional, so rooms saved before these existed still load.
    /// What it looks like, for the 3D view.
    var look: KLook? = nil
    var widthFrom: KSizeFrom? = nil
    var depthFrom: KSizeFrom? = nil
    var heightFrom: KSizeFrom? = nil
    /// Front to back with its handles, when that is known.
    var depthWithHandlesMM: Double? = nil
    /// A fridge's cabinet without its doors, and without the hinges on top.
    var bodyDepthMM: Double? = nil
    var bodyHeightMM: Double? = nil
    /// The store's number for the same model and its photo, so a picture of the room can copy it.
    var sku: String? = nil
    var image: String? = nil
    /// Where its sizes were read.
    var url: String? = nil
    var source: String? = nil
}

/// What the server read from a photo of a product's box, in millimetres. 0 means not printed.
struct BoxReading: Codable, Equatable {
    var kind: String
    var name: String
    var brand: String
    var model: String
    var width: Double
    var depth: Double
    var height: Double
    var minBase: Double
    var mounting: String
    var notes: [String]
}

struct KItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: KItemKind
    var name = ""
    /// Wall it stands against, or nil when it stands free (an island).
    var wall: Int?
    /// Left edge, measured from the wall's left end as you face it from inside.
    var offset: Double = 0
    var width: Double
    var depth: Double
    var height: Double
    /// Bottom above the floor.
    var mount: Double = 0
    /// Space left between the wall and the back.
    var gap: Double = 0
    /// Centre and turn, used only when it stands free.
    var centre = P2(0, 0)
    var angle: Double = 0
    /// Came from the room scan, so its size is only good to a few cm.
    var scanned = false
    /// Set when it was picked from a store catalogue.
    var product: KProductRef?
    /// Set when it carries a piece the person already owns, read from its box.
    var own: KOwnPiece? = nil
    /// Set on a cabinet that turns a corner and carries on along the next wall, made as one piece.
    /// Optional so rooms saved before this still load.
    var corner: KCorner? = nil
    /// Sizes of a plain cabinet that are only starting values: its width (`along`), depth or height.
    /// A corner cabinet made two again leaves them here. nil when nobody ever asked.
    var unmeasured: [KCornerSize]? = nil
    /// Sizes of a made-to-measure cabinet that somebody typed or confirmed, so they are no longer just the usual ones.
    var given: [KCornerSize]? = nil
    /// Sizes, and where along and how high, set with the fingers on the screen: chosen by eye, not yet typed or confirmed.
    /// Optional so rooms saved before this still load.
    var drawn: [KCornerSize]? = nil
    var drawnSpot: [KSpotSide]? = nil
    /// How a made-to-measure cabinet is fitted out, where the person chose something else than the usual.
    var build: KCabinetBuild? = nil
    /// Materials and hardware the person chose for this piece alone. Optional so rooms saved before this still load.
    var picks: KChoices? = nil

    init(kind: KItemKind, wall: Int?, offset: Double = 0) {
        let d = kind.defaults
        self.kind = kind
        self.wall = wall
        self.offset = offset
        self.width = d.width
        self.depth = d.depth
        self.height = d.height
        self.mount = d.mount
    }

    var title: String { name.isEmpty ? kind.label : name }
    var top: Double { mount + height }
    var standsOnFloor: Bool { mount < 300 }
}

extension KItem {
    /// The item a box reading becomes. A sink or a cooktop is set into a
    /// cabinet, so the item is that cabinet, wide enough to carry it; anything
    /// else takes the sizes printed on the box.
    init(box: BoxReading, wall: Int?) {
        let kind = KItemKind(rawValue: box.kind) ?? .other
        self.init(kind: kind, wall: wall)
        name = [box.name, box.brand, box.model].filter { !$0.isEmpty }.joined(separator: " ")
        own = KOwnPiece(brand: box.brand, model: box.model, widthMM: box.width, depthMM: box.depth,
                        heightMM: box.height, minBaseMM: box.minBase, mounting: box.mounting, notes: box.notes)
        func upToCm(_ mm: Double) -> Double { (mm / 10).rounded(.up) * 10 }
        if kind == .sink || kind == .cooktop {
            let need = max(box.minBase, box.width > 0 ? box.width + 60 : 0)
            if need > 0 { width = upToCm(need) }
            if box.depth + 40 > depth { depth = upToCm(box.depth + 40) }
        } else {
            if box.width > 0 { width = box.width }
            if box.depth > 0 { depth = box.depth }
            if box.height > 0 { height = box.height }
        }
    }
}

extension KItemKind {
    /// Built by a cabinet maker, not bought as it is.
    var isCabinetry: Bool {
        switch self {
        case .base, .sink, .cooktop, .filler, .tall, .wallCabinet, .island, .vanity, .closet, .shelving, .media, .desk: return true
        default: return false
        }
    }

    /// The name a workshop in Mexico would use.
    var nombre: String {
        switch self {
        case .base: return "Gabinete base"
        case .sink: return "Gabinete bajo tarja"
        case .cooktop: return "Gabinete para parrilla"
        case .dishwasher: return "Lavavajillas"
        case .filler: return "Esquinero / ajuste"
        case .stove: return "Estufa"
        case .fridge: return "Refrigerador"
        case .tall: return "Gabinete alto (torre)"
        case .wallCabinet: return "Gabinete de pared"
        case .hood: return "Campana"
        case .microwave: return "Microondas"
        case .island: return "Isla"
        case .toilet: return "Taza"
        case .vanity: return "Mueble de lavabo"
        case .shower: return "Regadera"
        case .tub: return "Tina"
        case .washer: return "Lavadora"
        case .other: return "Otro"
        case .niche: return "Nicho iluminado"
        case .closet: return "Clóset"
        case .shelving: return "Librero"
        case .media: return "Mueble para televisión"
        case .desk: return "Escritorio o mesa"
        }
    }
}

extension KItem {
    /// The shelves of a niche, as the 3D view draws them: one every 32 cm from 30 cm
    /// above the niche's bottom, while at least 20 cm is left under its top.
    var nicheShelfCount: Int {
        var count = 0
        var y = mount + 300
        while y < top - 200 {
            count += 1
            y += 320
        }
        return count
    }
    /// A niche shelf: between the niche's sides, a little less deep than the recess, 16 mm thick.
    static let nicheShelfThickness = 16.0
    var nicheShelfSize: (width: Double, depth: Double, thickness: Double) {
        (max(0, width - 50), max(0, depth - 10), KItem.nicheShelfThickness)
    }
}

extension KitchenPlan {
    /// Where a niche is and what the workshop cuts for it, for the workshop sheet.
    func nicheWorkshopNotes(_ it: KItem) -> [String] {
        func cm(_ mm: Double) -> String {
            let v = (mm / 10 * 10).rounded() / 10
            return abs(v - v.rounded()) < 0.05 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
        }
        var notes: [String] = []
        if let w = it.wall, w >= 0, w < wallCount {
            let len = wallLength(w)
            notes.append("Pared \(w + 1): empieza a \(cm(it.offset)) cm de la esquina izquierda y termina a \(cm(len - it.offset - it.width)) cm de la esquina derecha (viendo la pared desde dentro)")
        }
        notes.append("De \(cm(it.mount)) a \(cm(it.top)) cm del piso · hueco de \(cm(it.width)) × \(cm(it.depth)) cm de fondo × \(cm(it.height)) cm de alto")
        if it.product == nil {
            notes.append("Hecho en obra: el albañil o tablarroquero construye el hueco del nicho; el taller hace las repisas de madera")
        }
        let shelf = it.nicheShelfSize
        let count = it.nicheShelfCount
        if count > 0 {
            notes.append("Repisas de madera: \(count) piezas de \(cm(shelf.width)) × \(cm(shelf.depth)) × \(cm(shelf.thickness)) cm (ancho × fondo × espesor)")
        }
        return notes
    }
}

/// One piece a workshop is asked to build, as its sheet lists it.
struct WorkshopPiece: Equatable {
    var number: Int
    var item: KItem
    /// What it is, in Spanish.
    var what: String
    /// "90 × 60 × 90 cm": width, depth, height.
    var size: String
    var notes: [String]
}

extension KitchenPlan {
    /// The cabinets to be made, numbered wall by wall from each wall's left
    /// end, floor units before the ones hung above them, free-standing last.
    /// Store products are left out: they are bought, not built.
    var workshopPieces: [WorkshopPiece] {
        func cm(_ mm: Double) -> String {
            let v = (mm / 10 * 10).rounded() / 10
            return abs(v - v.rounded()) < 0.05 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
        }
        let made = items.filter { ($0.kind.isCabinetry && $0.product == nil) || $0.kind == .niche }.sorted { a, b in
            let wa = a.wall ?? Int.max, wb = b.wall ?? Int.max
            if wa != wb { return wa < wb }
            if a.standsOnFloor != b.standsOnFloor { return a.standsOnFloor }
            return offset(of: a) < offset(of: b)
        }
        var pieces: [WorkshopPiece] = []
        for it in made {
            var notes: [String] = []
            if !it.standsOnFloor { notes.append("Colgado a \(cm(it.mount)) cm del piso") }
            if let own = it.own {
                let named = [own.brand, own.model].filter { !$0.isEmpty }.joined(separator: " ")
                var carries = "Lleva pieza ya comprada" + (named.isEmpty ? "" : ": \(named)")
                if own.widthMM > 0, own.depthMM > 0 {
                    // A usual size filled in for one nobody has read is not a number to cut to.
                    func read(_ mm: Double, _ from: KSizeFrom?) -> String { from == .estimated ? "POR MEDIR" : cm(mm) }
                    let across = read(own.widthMM, own.widthFrom), deep = read(own.depthMM, own.depthFrom)
                    carries += ", \(across) × \(deep) cm"
                    if own.widthFrom == .estimated || own.depthFrom == .estimated { carries += ". No cortar hasta medir la pieza" }
                }
                notes.append(carries)
                if own.minBaseMM > 0 { notes.append("Base mínima según el fabricante: \(cm(own.minBaseMM)) cm") }
                if !own.mounting.isEmpty { notes.append("Instalación: \(own.mounting)") }
                notes.append(contentsOf: own.notes)
            }
            if it.kind == .niche { notes.append(contentsOf: nicheWorkshopNotes(it)) }
            var what = it.name.isEmpty ? it.kind.nombre : "\(it.kind.nombre): \(it.name)"
            let missing = it.missingSizes
            func given(_ mm: Double, _ which: KCornerSize) -> String { missing.contains(which) ? "POR MEDIR" : cm(mm) }
            var size = "\(given(it.width, .along)) × \(given(it.depth, .depth)) × \(given(it.height, .height)) cm"
            if it.corner == nil, !missing.isEmpty { notes.append("No cortar hasta tener lo que dice POR MEDIR") }
            if it.corner != nil, cornerSide(it) != nil {
                what = "Gabinete de esquina, una sola pieza" + (it.name.isEmpty ? "" : ": \(it.name)")
                size = "ver medidas y su hoja"
                notes.append(contentsOf: cornerWorkshopNotes(it))
            }
            pieces.append(WorkshopPiece(number: pieces.count + 1, item: it, what: what, size: size, notes: notes))
        }
        return pieces
    }
}

struct KOpening: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: KOpeningKind
    var wall: Int
    var offset: Double
    var width: Double
    /// Bottom above the floor (0 for doors).
    var sill: Double
    var height: Double
    var scanned = false
    /// For an arched door or window: how far below the top the curve starts.
    /// nil or 0 is a square top. A room scan cannot see arches, so this is set by hand.
    var arch: Double? = nil

    /// The rise that is drawn: never more than half the width (a half circle) nor the height.
    var archRise: Double { max(0, min(arch ?? 0, width / 2, height)) }

    /// How high the opening is clear, above its own bottom, at `x` from its left edge.
    func clearHeight(at x: Double) -> Double {
        let rise = archRise, half = width / 2
        guard rise > 0, half > 0 else { return height }
        let t = min(1, abs(x - half) / half)
        return height - rise + rise * (1 - t * t).squareRoot()
    }
}

struct KService: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: KServiceKind
    var wall: Int
    var offset: Double
    var height: Double
    /// The item it was measured for.
    var serves: UUID? = nil
}

/// One wall as you face it from inside the room.
struct WallFrame {
    let origin: P2      // its left end
    let axis: P2        // unit, left to right
    let normal: P2      // unit, into the room
    let length: Double

    func point(_ along: Double, _ out: Double) -> P2 { origin + axis * along + normal * out }
    func along(_ p: P2) -> Double { simd_dot(p - origin, axis) }
    func out(_ p: P2) -> Double { simd_dot(p - origin, normal) }
}

struct KitchenPlan: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var createdAt = Date()
    /// Room corners in order. Wall i runs from corner i to corner i + 1.
    var corners: [P2]
    /// The last corner joins back to the first.
    var closed: Bool
    /// Swap which side of the walls is the room (only matters for one wall
    /// or a row of walls that does not close).
    var flip = false
    var ceiling: Double = 2400
    /// Length typed in from a tape or laser, per wall. nil = still the scan's.
    var typed: [Double?] = []
    /// How far the typed lengths miss closing the room, 0 when they close.
    var closureGap: Double = 0
    var openings: [KOpening] = []
    var services: [KService] = []
    var items: [KItem] = []
    /// People cooking at once: 1 or 2. Sets the work aisle width.
    var cooks = 1
    /// "scan", "typed".
    var source = "typed"
    var roomType = KRoomType.kitchen
    /// Tile chosen for the floor and for the walls. Optional so rooms saved before tiles still load.
    var floorTile: KTile?
    var wallTile: KTile?
    /// How high the wall tile goes, from the floor. nil = to the ceiling.
    var wallTileHeight: Double?
    /// Rendered pictures kept with this room. Optional so rooms saved before this still load.
    var pictures: [KPicture]?
    /// Set on a room laid out as the modern narrow bathroom, so the 3D view draws that design's look.
    var modernBath: Bool? = nil
    /// How thick the walls are, when known, to check a niche is not deeper than its wall.
    /// Optional so rooms saved before this still load.
    var wallThickness: Double? = nil
    /// Boards, toe kick, worktop and handles of the made-to-measure cabinets, when changed from the usual.
    /// Optional so rooms saved before this still load.
    var cabinets: KCabinetStyle? = nil
    /// Materials and hardware the person chose for the whole room, and the look the app proposed and nobody has confirmed.
    /// Optional so rooms saved before this still load.
    var picks: KChoices? = nil
    var look: KRoomLook? = nil
    /// What each wall is made of, once somebody has looked. Optional so rooms saved before this still load.
    var wallKinds: [Int: KWallKind]? = nil
    /// Numbers taken with a tape, a laser or the camera, and which. Optional so rooms saved before this still load.
    var measures: [KTaken]? = nil

    /// How far a niche is drawn out from its wall on the plan: it is recessed, so only a thin strip.
    static let nichePlanDepth = 30.0

    init(name: String, corners: [P2], closed: Bool) {
        self.name = name
        self.corners = corners
        self.closed = closed
        self.typed = Array(repeating: nil, count: closed ? corners.count : max(0, corners.count - 1))
    }

    // MARK: walls

    var wallCount: Int {
        if corners.count < 2 { return 0 }
        return closed && corners.count >= 3 ? corners.count : corners.count - 1
    }

    func wallEnds(_ i: Int) -> (a: P2, b: P2) {
        (corners[i], corners[(i + 1) % corners.count])
    }

    func wallLength(_ i: Int) -> Double {
        let e = wallEnds(i)
        return simd_distance(e.a, e.b)
    }

    /// Allowance for cuts when a tile's maker publishes none: the usual trade figure.
    static let usualTileWaste = 0.10

    /// How high the wall tile goes, never above the ceiling.
    var tiledHeight: Double { min(max(wallTileHeight ?? ceiling, 0), ceiling) }

    /// The walls up to the tiled height, less the part of each door and window inside it, in square metres.
    var wallSquareMetres: Double {
        let top = tiledHeight
        var total = 0.0
        for w in 0..<wallCount {
            total += wallLength(w) * top
            for o in openings where o.wall == w {
                let covered = min(top, o.sill + o.height) - min(top, max(0, o.sill))
                total -= min(o.width, wallLength(w)) * max(0, covered)
            }
        }
        return max(0, total) / 1_000_000
    }

    /// Boxes of `tile` to buy for `area` square metres: the area plus the
    /// allowance for cuts, rounded up to whole boxes.
    static func need(of tile: KTile, for area: Double) -> KTileNeed {
        let waste = tile.waste ?? usualTileWaste
        let toBuy = area * (1 + waste)
        let boxes = tile.boxM2 > 0 && area > 0 ? Int((toBuy / tile.boxM2 - 1e-9).rounded(.up)) : 0
        return KTileNeed(area: area, areaToBuy: toBuy, waste: waste, boxes: boxes,
                         boxesArea: Double(boxes) * tile.boxM2, cost: tile.priceMXN.map { $0 * Double(boxes) })
    }

    var floorTileNeed: KTileNeed? { floorTile.map { Self.need(of: $0, for: floorSquareMetres) } }
    var wallTileNeed: KTileNeed? { wallTile.map { Self.need(of: $0, for: wallSquareMetres) } }

    var signedArea: Double {
        if corners.count < 3 { return 0 }
        var sum = 0.0
        for i in 0..<corners.count {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    /// Floor area in m², 0 for a room that is not closed. Tile is counted over
    /// the whole of it: it runs under furniture and fixtures.
    var floorSquareMetres: Double { closed ? abs(signedArea) / 1_000_000 : 0 }

    func frame(_ i: Int) -> WallFrame {
        let e = wallEnds(i)
        let len = simd_distance(e.a, e.b)
        let d: P2 = len > 1e-9 ? (e.b - e.a) / len : P2(1, 0)
        var n: P2 = signedArea >= 0 ? P2(-d.y, d.x) : P2(d.y, -d.x)
        if flip { n = -n }
        let r = P2(n.y, -n.x)
        let origin: P2 = simd_dot(e.a, r) <= simd_dot(e.b, r) ? e.a : e.b
        return WallFrame(origin: origin, axis: r, normal: n, length: len)
    }

    /// Index of the corner at the wall's left end (seen from inside).
    func leftCorner(_ i: Int) -> Int {
        let e = wallEnds(i)
        let f = frame(i)
        return simd_dot(e.a, f.axis) <= simd_dot(e.b, f.axis) ? i : (i + 1) % corners.count
    }

    /// The wall that meets wall `i` at its left or right end, and whether
    /// they meet at that wall's own left end.
    func neighbour(of i: Int, atLeft: Bool) -> (wall: Int, atItsLeft: Bool)? {
        let n = corners.count
        let left = leftCorner(i)
        let c = atLeft ? left : (left == i ? (i + 1) % n : i)
        var j: Int
        if c == i {
            j = i - 1
            if j < 0 { if closed && n >= 3 { j = n - 1 } else { return nil } }
        } else {
            j = i + 1
            if j >= wallCount { if closed && n >= 3 { j = 0 } else { return nil } }
        }
        if j == i { return nil }
        return (j, leftCorner(j) == c)
    }

    // MARK: footprints

    /// Corners of the item seen from above: back-left, back-right,
    /// front-right, front-left. For a corner cabinet, of the part along its
    /// own wall: `outline(of:)` is the whole of it.
    func footprint(_ it: KItem) -> [P2] {
        if let w = it.wall, w >= 0, w < wallCount {
            let f = frame(w)
            let depth = it.kind == .niche ? min(it.depth, KitchenPlan.nichePlanDepth) : it.depth
            let left = offset(of: it)
            return [f.point(left, it.gap),
                    f.point(left + it.width, it.gap),
                    f.point(left + it.width, it.gap + depth),
                    f.point(left, it.gap + depth)]
        }
        let a = it.angle * Double.pi / 180
        let u = P2(cos(a), sin(a)), v = P2(-sin(a), cos(a))
        let hw = it.width / 2, hd = it.depth / 2
        return [it.centre - u * hw - v * hd,
                it.centre + u * hw - v * hd,
                it.centre + u * hw + v * hd,
                it.centre - u * hw + v * hd]
    }

    /// The item turned by `degrees`, clockwise as the plan is drawn. One that
    /// stands against a wall comes off it and stands free where it was.
    /// A corner cabinet stays as it is: its corner holds it.
    func turned(_ it: KItem, by degrees: Double) -> KItem {
        if it.corner != nil { return it }
        var item = it
        if let w = it.wall, w >= 0, w < wallCount {
            let fp = footprint(it)
            let n = frame(w).normal
            item.centre = (fp[0] + fp[2]) / 2
            // A free item's front faces (-sin a, cos a): pick the angle that keeps the front where it was.
            item.angle = atan2(-n.x, n.y) * 180 / Double.pi
            item.wall = nil
            item.gap = 0
        }
        var a = (item.angle + degrees).truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        a = (a * 10).rounded() / 10
        item.angle = a >= 360 ? 0 : a
        return item
    }

    /// Middle of the item's front edge and the way the front faces.
    func front(_ it: KItem) -> (mid: P2, normal: P2) {
        let fp = footprint(it)
        let mid = (fp[2] + fp[3]) / 2
        let e = fp[3] - fp[0]
        let len = simd_length(e)
        return (mid, len > 1e-9 ? e / len : P2(0, 1))
    }

    func footprintOf(_ o: KOpening) -> (a: P2, b: P2)? {
        guard o.wall >= 0, o.wall < wallCount else { return nil }
        let f = frame(o.wall)
        return (f.point(o.offset, 0), f.point(o.offset + o.width, 0))
    }

    func position(_ s: KService) -> P2? {
        guard s.wall >= 0, s.wall < wallCount else { return nil }
        return frame(s.wall).point(s.offset, 0)
    }

    /// First free spot on a wall for something `width` wide in the height
    /// band [mount, mount + height]: just right of what is already there.
    func nextFreeOffset(wall: Int, width: Double, mount: Double, height: Double) -> Double {
        var x = 0.0, cornerStart = Double.infinity, cornerEnd = 0.0
        for it in items {
            guard let span = stretch(of: it, on: wall), it.mount < mount + height - 1, mount < it.top - 1 else { continue }
            if it.corner != nil, span.a > 0 {
                // A corner cabinet at the wall's right end: there may be room before it.
                cornerStart = min(cornerStart, span.a)
                cornerEnd = max(cornerEnd, span.b)
            } else {
                x = max(x, span.b)
            }
        }
        return x + width <= cornerStart + 0.5 ? x : max(x, cornerEnd)
    }

    // MARK: typed lengths

    private var directions: [P2] {
        (0..<wallCount).map { i in
            let e = wallEnds(i)
            let len = simd_distance(e.a, e.b)
            return len > 1e-9 ? (e.b - e.a) / len : P2(1, 0)
        }
    }

    private mutating func rebuild(directions dirs: [P2], lengths: [Double]) {
        guard !corners.isEmpty, dirs.count == wallCount else { return }
        let locked = (0..<wallCount).map { $0 < typed.count && typed[$0] != nil }
        let fit = fitWalls(start: corners[0], directions: dirs, lengths: lengths, locked: locked, closed: closed && corners.count >= 3)
        corners = fit.corners
        closureGap = fit.gap
    }

    /// Sets one wall to a measured length. Walls with typed lengths keep
    /// them; the others stretch as little as possible so the room closes.
    mutating func setLength(wall i: Int, to length: Double) {
        guard i >= 0, i < wallCount, length >= 10 else { return }
        if typed.count != wallCount { typed = Array(repeating: nil, count: wallCount) }
        typed[i] = length
        var lengths = (0..<wallCount).map { wallLength($0) }
        for j in 0..<wallCount { if let t = typed[j] { lengths[j] = t } }
        rebuild(directions: directions, lengths: lengths)
    }

    /// Forgets a typed length; the wall goes back to being adjustable.
    mutating func clearLength(wall i: Int) {
        guard i >= 0, i < typed.count else { return }
        typed[i] = nil
        var lengths = (0..<wallCount).map { wallLength($0) }
        for j in 0..<wallCount { if let t = typed[j] { lengths[j] = t } }
        rebuild(directions: directions, lengths: lengths)
    }

    /// Turns every wall that is within `within` degrees of square to the
    /// longest wall exactly square to it. Lengths are kept.
    mutating func squareUp(within: Double = 10) {
        guard wallCount >= 2 else { return }
        var lengths = (0..<wallCount).map { wallLength($0) }
        for j in 0..<wallCount where j < typed.count { if let t = typed[j] { lengths[j] = t } }
        let dirs = directions
        var longest = 0
        for i in 0..<wallCount where lengths[i] > lengths[longest] { longest = i }
        let ref = atan2(dirs[longest].y, dirs[longest].x)
        let quarter = Double.pi / 2
        let squared: [P2] = dirs.map { d in
            let rel = atan2(d.y, d.x) - ref
            let snapped = (rel / quarter).rounded() * quarter
            if abs(rel - snapped) * 180 / Double.pi > within { return d }
            return P2(cos(ref + snapped), sin(ref + snapped))
        }
        rebuild(directions: squared, lengths: lengths)
    }

    /// How far from square the corner at the start of wall `i` is, in degrees.
    func cornerAngle(_ i: Int) -> Double? {
        guard let nb = neighbourBefore(i) else { return nil }
        let d1 = directions[nb], d2 = directions[i]
        let cross = d1.x * d2.y - d1.y * d2.x
        let dot = simd_dot(d1, d2)
        return abs(atan2(cross, dot)) * 180 / Double.pi
    }

    private func neighbourBefore(_ i: Int) -> Int? {
        if i > 0 { return i - 1 }
        return closed && corners.count >= 3 ? wallCount - 1 : nil
    }
}

/// Lays walls end to end from `start`. In a closed room the walls that are
/// not `locked` change length by the least total amount that makes the last
/// wall arrive back at the start. `gap` is what is still left open, which is
/// only non-zero when the locked lengths cannot close with these directions:
/// a mistyped measurement, or corners that are not the angles drawn.
func fitWalls(start: P2, directions: [P2], lengths: [Double], locked: [Bool], closed: Bool) -> (corners: [P2], gap: Double) {
    let n = directions.count
    var len = lengths
    if closed && n >= 3 {
        var r = P2(0, 0)
        for i in 0..<n { r += directions[i] * len[i] }
        // Least squares: minimise the sum of squared changes of the free
        // walls subject to the changes cancelling r. Normal matrix is 2x2.
        var mxx = 0.0, mxy = 0.0, myy = 0.0
        var free: [Int] = []
        for i in 0..<n where !locked[i] {
            free.append(i)
            mxx += directions[i].x * directions[i].x
            mxy += directions[i].x * directions[i].y
            myy += directions[i].y * directions[i].y
        }
        let det = mxx * myy - mxy * mxy
        if det > 1e-6 {
            let sx = (myy * r.x - mxy * r.y) / det
            let sy = (mxx * r.y - mxy * r.x) / det
            for i in free { len[i] -= directions[i].x * sx + directions[i].y * sy }
        } else if let first = free.first {
            // The free walls are all parallel: they can only fix that direction.
            let u = directions[first]
            var s = 0.0
            for i in free { let c = simd_dot(directions[i], u); s += c * c }
            if s > 1e-9 {
                let k = simd_dot(r, u) / s
                for i in free { len[i] -= k * simd_dot(directions[i], u) }
            }
        }
        // A wall cannot shrink to nothing; leave it and report the gap.
        for i in free where len[i] < 10 { len[i] = lengths[i] }
    }
    var corners: [P2] = [start]
    var p = start
    for i in 0..<n {
        p += directions[i] * len[i]
        corners.append(p)
    }
    if closed && n >= 3 {
        let gap = simd_distance(p, start)
        corners.removeLast()
        return (corners, gap < 0.05 ? 0 : gap)
    }
    return (corners, 0)
}

// MARK: plane geometry

/// True when two convex outlines overlap by more than `slack` mm.
func outlinesOverlap(_ a: [P2], _ b: [P2], slack: Double = 1) -> Bool {
    for poly in [a, b] {
        for i in 0..<poly.count {
            let e = poly[(i + 1) % poly.count] - poly[i]
            let len = simd_length(e)
            if len < 1e-9 { continue }
            let axis = P2(-e.y, e.x) / len
            var aMin = Double.infinity, aMax = -Double.infinity
            var bMin = Double.infinity, bMax = -Double.infinity
            for q in a { let v = simd_dot(q, axis); aMin = min(aMin, v); aMax = max(aMax, v) }
            for q in b { let v = simd_dot(q, axis); bMin = min(bMin, v); bMax = max(bMax, v) }
            if aMax <= bMin + slack || bMax <= aMin + slack { return false }
        }
    }
    return true
}

/// Distance along the ray from `o` in unit direction `d` to segment a-b.
func rayHit(_ o: P2, _ d: P2, _ a: P2, _ b: P2) -> Double? {
    let e = b - a
    let den = d.x * e.y - d.y * e.x
    if abs(den) < 1e-9 { return nil }
    let ao = a - o
    let t = (ao.x * e.y - ao.y * e.x) / den
    let s = (ao.x * d.y - ao.y * d.x) / den
    if t > -1 && s >= -1e-6 && s <= 1 + 1e-6 { return max(0, t) }
    return nil
}

/// Length of segment a-b that lies inside a convex outline.
func lengthInside(_ a: P2, _ b: P2, _ poly: [P2]) -> Double {
    guard poly.count >= 3 else { return 0 }
    var c = P2(0, 0)
    for q in poly { c += q }
    c /= Double(poly.count)
    let d = b - a
    var t0 = 0.0, t1 = 1.0
    for i in 0..<poly.count {
        let p = poly[i], q = poly[(i + 1) % poly.count]
        let e = q - p
        var n = P2(-e.y, e.x)
        if simd_dot(n, c - p) < 0 { n = -n }
        let num = simd_dot(n, a - p), den = simd_dot(n, d)
        if abs(den) < 1e-12 {
            if num < 0 { return 0 }
            continue
        }
        let t = -num / den
        if den > 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
    }
    return t1 > t0 ? (t1 - t0) * simd_length(d) : 0
}

func pointInside(_ p: P2, _ poly: [P2]) -> Bool {
    guard poly.count >= 3 else { return false }
    var inside = false
    var j = poly.count - 1
    for i in 0..<poly.count {
        let a = poly[i], b = poly[j]
        if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        j = i
    }
    return inside
}

// MARK: formatting

/// "60 cm", "60.5 cm".
func cmText(_ mm: Double) -> String {
    let cm = (mm / 10 * 10).rounded() / 10
    if abs(cm - cm.rounded()) < 0.05 { return "\(Int(cm.rounded())) cm" }
    return String(format: "%.1f cm", cm)
}

/// "3.42 m".
func metresText(_ mm: Double) -> String { String(format: "%.2f m", mm / 1000) }

// MARK: a cabinet that turns a corner

/// A size of a corner cabinet that somebody has to give.
enum KCornerSize: String, Codable, CaseIterable, Identifiable {
    case along, depth, sideAlong, sideDepth, curve, height
    var id: String { rawValue }
}

/// Makes an item one piece that turns the corner at an end of its wall and
/// carries on along the next wall. The item's own width and depth are the
/// part along its own wall; both parts are measured from the corner.
struct KCorner: Codable, Equatable {
    /// It turns at its wall's left end, as you face the wall. Otherwise at the right end.
    var atLeft: Bool
    /// The part along the next wall: how far it reaches from the corner, and how deep it is.
    var length: Double
    var depth: Double
    /// The two fronts meet in a curve instead of a square inside corner.
    var curved = true
    /// The curve's radius, or nil while nobody has given it.
    var radius: Double?
    /// Sizes that are only starting values, or missing: nobody has measured or written them.
    var toMeasure: [KCornerSize] = []

    /// The sizes still to be measured. A square inside corner has no radius to
    /// measure; a curve without a radius always has.
    var missing: [KCornerSize] {
        KCornerSize.allCases.filter { $0 == .curve ? curved && (radius == nil || toMeasure.contains(.curve)) : toMeasure.contains($0) }
    }
}

extension KItem {
    /// The sizes nobody has measured or written, which no sheet may give as a number to cut from.
    var missingSizes: [KCornerSize] { corner?.missing ?? unmeasured ?? [] }
}

/// One step of a wall's chain of lengths, and whether its length is known.
struct KChainStep: Equatable {
    var span: KSpan
    var known: Bool
}

/// A corner cabinet from above.
struct KCornerShape {
    /// All round it, the curve as short straight steps.
    var outline: [P2]
    /// The room's corner, then the end of each part at the wall and at its front.
    var corner: P2
    var end: P2
    var endFront: P2
    var sideEnd: P2
    var sideEndFront: P2
    /// The front edges on each side of the curve, from the curve to the cabinet's end.
    /// One that lies inside the other part has no length.
    var front: (a: P2, b: P2)
    var sideFront: (a: P2, b: P2)
    /// The curve from one front to the other; empty when the inside corner is square.
    var curve: [P2]
    /// Where the fronts would meet without a curve.
    var inside: P2
    /// The largest radius these lengths and depths leave room for, and the one drawn.
    var largestRadius: Double
    var radius: Double
}

extension KitchenPlan {
    /// The wall a corner cabinet turns onto, and whether they meet at that wall's left end.
    func cornerSide(_ it: KItem) -> (wall: Int, atItsLeft: Bool)? {
        guard let corner = it.corner, let w = it.wall, w >= 0, w < wallCount else { return nil }
        return neighbour(of: w, atLeft: corner.atLeft)
    }

    /// Left edge along the item's own wall. A corner cabinet always sits tight in its corner.
    func offset(of it: KItem) -> Double {
        guard let corner = it.corner, let w = it.wall, w >= 0, w < wallCount else { return it.offset }
        return corner.atLeft ? 0 : wallLength(w) - it.width
    }

    /// What an item takes up along a wall: its own, or the one a corner cabinet turns onto.
    func stretch(of it: KItem, on wall: Int) -> KSpan? {
        if it.wall == wall {
            let a = offset(of: it)
            return KSpan(a: a, b: a + it.width)
        }
        guard let corner = it.corner, let side = cornerSide(it), side.wall == wall else { return nil }
        let length = wallLength(wall)
        return side.atItsLeft ? KSpan(a: 0, b: corner.length) : KSpan(a: length - corner.length, b: length)
    }

    /// The shape of a corner cabinet. With `overhang`, both fronts stand that much further out, as a worktop does.
    func cornerShape(_ it: KItem, overhang: Double = 0) -> KCornerShape? {
        guard let corner = it.corner, let w = it.wall, let side = cornerSide(it) else { return nil }
        func cross(_ a: P2, _ b: P2) -> Double { a.x * b.y - a.y * b.x }
        let own = frame(w), next = frame(side.wall)
        let c = own.point(corner.atLeft ? 0 : own.length, 0)
        // From the corner along each wall, and out from each wall.
        let u = corner.atLeft ? own.axis : -own.axis, v = side.atItsLeft ? next.axis : -next.axis
        let out = own.normal * (it.depth + overhang), sideOut = next.normal * (corner.depth + overhang)
        let end = c + u * it.width, sideEnd = c + v * corner.length
        let turn = cross(u, v)
        guard abs(turn) > 0.1 else { return nil }
        // How far from the corner each front starts to be free of the other part.
        let s = cross(sideOut - out, v) / turn, t = cross(out - sideOut, u) / -turn
        let free = it.width - s, sideFree = corner.length - t
        let inside = c + out + u * s
        guard free > 0, sideFree > 0 else {
            var all: [P2]
            if free > 0 || (free == 0 && sideFree <= 0) {
                // One part is no longer than the other is deep: together they are a plain box.
                all = [c, end, end + out, c + out]
            } else if sideFree >= 0 {
                all = [c, sideEnd, sideEnd + sideOut, c + sideOut]
            } else {
                // Each is deeper than the other is long: the inside corner is where their ends cross.
                let along = cross(end - sideEnd, out) / cross(sideOut, out)
                all = [c, c + sideOut, sideEnd + sideOut, sideEnd + sideOut * along, end + out, c + out]
            }
            return KCornerShape(outline: all, corner: c, end: end, endFront: end + out, sideEnd: sideEnd, sideEndFront: sideEnd + sideOut,
                                front: (sideFree <= 0 ? c + out : end + out, end + out),
                                sideFront: (free <= 0 ? c + sideOut : sideEnd + sideOut, sideEnd + sideOut),
                                curve: [], inside: inside, largestRadius: 0, radius: 0)
        }
        let half = acos(max(-1, min(1, simd_dot(u, v)))) / 2
        let largest = min(free, sideFree) * tan(half)
        let radius = corner.curved ? max(0, min(corner.radius ?? largest, largest)) : 0
        let from = inside + u * (radius / tan(half)), to = inside + v * (radius / tan(half))
        var curve: [P2] = []
        if radius > 0.5 {
            let centre = inside + simd_normalize(u + v) * (radius / sin(half))
            let start = atan2(from.y - centre.y, from.x - centre.x)
            var sweep = atan2(to.y - centre.y, to.x - centre.x) - start
            if sweep > Double.pi { sweep -= 2 * Double.pi }
            if sweep < -Double.pi { sweep += 2 * Double.pi }
            for k in 0...16 {
                let a = start + sweep * Double(k) / 16
                curve.append(centre + P2(cos(a), sin(a)) * radius)
            }
        }
        let outline = [c, end, end + out] + (curve.isEmpty ? [inside] : curve) + [sideEnd + sideOut, sideEnd]
        return KCornerShape(outline: outline, corner: c, end: end, endFront: end + out, sideEnd: sideEnd, sideEndFront: sideEnd + sideOut,
                            front: (from, end + out), sideFront: (to, sideEnd + sideOut),
                            curve: curve, inside: inside, largestRadius: largest, radius: radius)
    }

    /// The item from above, all round. The same as its footprint for everything but a corner cabinet.
    func outline(of it: KItem) -> [P2] { cornerShape(it)?.outline ?? footprint(it) }

    /// Convex pieces that together cover the item: one, or for a corner cabinet each part and what the curve fills.
    func parts(of it: KItem) -> [[P2]] {
        guard let corner = it.corner, let side = cornerSide(it), let span = stretch(of: it, on: side.wall),
              let shape = cornerShape(it) else { return [footprint(it)] }
        let f = frame(side.wall)
        var parts = [footprint(it), [f.point(span.a, 0), f.point(span.b, 0), f.point(span.b, corner.depth), f.point(span.a, corner.depth)]]
        // Between the inside corner and the curve, step by step: the floor on the curve's other side is free.
        for k in shape.curve.indices.dropFirst() { parts.append([shape.inside, shape.curve[k - 1], shape.curve[k]]) }
        return parts
    }

    /// Whether two items stand in the same place, seen from above.
    func overlap(_ a: KItem, _ b: KItem) -> Bool {
        let mine = parts(of: a), theirs = parts(of: b)
        return mine.contains { p in theirs.contains { outlinesOverlap(p, $0) } }
    }

    // MARK: two cabinets made into one

    /// The cabinet that meets this one in a corner of the room and takes up the
    /// same place there, so that the two can only be built as one piece.
    func cornerPartner(of a: KItem) -> (item: KItem, atLeft: Bool)? {
        let reach = 60.0
        func joins(_ it: KItem) -> Bool {
            [.base, .filler, .tall, .other, .wallCabinet].contains(it.kind) && it.corner == nil && it.product == nil && it.own == nil
        }
        guard joins(a), let w = a.wall, w >= 0, w < wallCount else { return nil }
        for atLeft in [true, false] {
            let gap = atLeft ? a.offset : wallLength(w) - a.offset - a.width
            guard abs(gap) <= reach, let nb = neighbour(of: w, atLeft: atLeft) else { continue }
            for b in items where b.id != a.id && b.wall == nb.wall && joins(b) {
                let other = nb.atItsLeft ? b.offset : wallLength(nb.wall) - b.offset - b.width
                let sameHeight = a.mount < b.top - 1 && b.mount < a.top - 1
                if abs(other) <= reach, sameHeight, overlap(a, b) { return (b, atLeft) }
            }
        }
        return nil
    }

    /// Makes an item and its partner in the corner one cabinet. Both keep their
    /// lengths, now measured from the corner. False when it has no partner.
    @discardableResult
    mutating func joinCorner(_ id: UUID, toMeasure: [KCornerSize] = [.curve]) -> Bool {
        guard var a = items.first(where: { $0.id == id }), let found = cornerPartner(of: a), let w = a.wall else { return false }
        var b = found.item, atLeft = found.atLeft, missing = Set(toMeasure)
        // The longer one carries on as the whole cabinet. It keeps this partner, whatever meets it at its other end.
        if a.width < b.width {
            guard let side = neighbour(of: w, atLeft: atLeft) else { return false }
            let turned: [KCornerSize: KCornerSize] = [.along: .sideAlong, .sideAlong: .along, .depth: .sideDepth, .sideDepth: .depth]
            swap(&a, &b)
            atLeft = side.atItsLeft
            missing = Set(missing.map { turned[$0] ?? $0 })
        }
        var whole = a
        // A corner filler becomes part of the cabinet it meets, and a base cabinet says how high it is.
        let lead = b.kind == .base || a.kind == .filler ? b : a
        whole.kind = lead.kind
        whole.height = lead.height
        whole.mount = lead.mount
        whole.gap = 0
        whole.scanned = false
        let named = [a.name, b.name].first { name in
            ["corner", "esquin"].contains { name.lowercased().contains($0) }
        }
        whole.name = named ?? "Corner cabinet"
        // What was still to be measured on either of them still is.
        for size in a.missingSizes where size != .height { missing.insert(size) }
        for size in b.missingSizes where size != .height { missing.insert(size == .along ? .sideAlong : .sideDepth) }
        if lead.missingSizes.contains(.height) { missing.insert(.height) }
        whole.unmeasured = nil
        // And what was given on either stays given, on its own part.
        var given = Set((a.given ?? []).filter { $0 == .along || $0 == .depth })
        for size in b.given ?? [] where size == .along || size == .depth { given.insert(size == .along ? .sideAlong : .sideDepth) }
        if lead.given?.contains(.height) == true { given.insert(.height) }
        whole.given = given.isEmpty ? nil : KCornerSize.allCases.filter { given.contains($0) && !missing.contains($0) }
        // What was set by finger is still nobody's measurement.
        var drawn = Set(a.drawnSizes.filter { $0 == .along || $0 == .depth })
        for size in b.drawnSizes where size == .along || size == .depth { drawn.insert(size == .along ? .sideAlong : .sideDepth) }
        if lead.drawnSizes.contains(.height) { drawn.insert(.height) }
        whole.drawn = drawn.isEmpty ? nil : KCornerSize.allCases.filter { drawn.contains($0) && !missing.contains($0) }
        whole.drawnSpot = lead.drawnSpot?.filter { $0 == .up }
        whole.corner = KCorner(atLeft: atLeft, length: b.width, depth: b.depth, toMeasure: KCornerSize.allCases.filter(missing.contains))
        whole.offset = offset(of: whole)
        items.removeAll { $0.id == b.id }
        if let i = items.firstIndex(where: { $0.id == a.id }) { items[i] = whole }
        return true
    }

    /// The two plain cabinets a corner cabinet would be without the corner. Each keeps what was still to be measured on its part.
    func splitCorner(_ it: KItem) -> [KItem] {
        guard let corner = it.corner else { return [it] }
        var own = it
        own.offset = offset(of: it)
        own.corner = nil
        own.unmeasured = corner.missing.filter { [.along, .depth, .height].contains($0) }
        own.given = it.given?.filter { [.along, .depth, .height].contains($0) }
        own.drawn = it.drawn?.filter { [.along, .depth, .height].contains($0) }
        guard let side = cornerSide(it), let span = stretch(of: it, on: side.wall) else { return [own] }
        var other = own
        other.id = UUID()
        other.wall = side.wall
        other.offset = span.a
        other.width = corner.length
        other.depth = corner.depth
        // What was measured, and what was not, goes with the part it was measured on.
        func onSide(_ size: KCornerSize) -> KCornerSize? {
            switch size {
            case .sideAlong: return .along
            case .sideDepth: return .depth
            case .height: return .height
            default: return nil
            }
        }
        other.unmeasured = corner.missing.compactMap(onSide)
        other.given = it.given?.compactMap(onSide)
        other.drawn = it.drawn?.compactMap(onSide)
        return [own, other]
    }

    // MARK: a wall's chain of lengths

    /// The lengths along a wall from one edge to the next, for the pieces in
    /// `row`. A length nobody has measured is not known, and neither is a gap
    /// that ends where such a length does.
    func chain(of row: [KItem], on wall: Int) -> [KChainStep] {
        let length = wallLength(wall)
        var edges: Set<Double> = [0, length], loose: Set<Double> = []
        var spans: [KChainStep] = []
        for it in row {
            guard let span = stretch(of: it, on: wall) else { continue }
            let a = max(0, min(length, span.a)), b = max(0, min(length, span.b))
            let own = it.wall == wall
            let known = !it.missingSizes.contains(own ? .along : .sideAlong)
            edges.formUnion([a, b])
            spans.append(KChainStep(span: KSpan(a: a, b: b), known: known))
            // The end in the corner is sure; the other one moves with the length.
            let fromLeft = own ? it.corner?.atLeft ?? true : cornerSide(it)?.atItsLeft ?? true
            if !known { loose.insert(fromLeft ? b : a) }
        }
        loose.subtract([0, length])
        let marks = edges.sorted()
        return zip(marks, marks.dropFirst()).map { a, b in
            let pieces = spans.filter { $0.span.a == a && $0.span.b == b }
            let known = pieces.isEmpty ? !loose.contains(a) && !loose.contains(b) : pieces.allSatisfy(\.known)
            return KChainStep(span: KSpan(a: a, b: b), known: known)
        }
    }

    // MARK: a corner cabinet in words

    /// For the cabinet list and the shared spreadsheet: every size, and which are missing.
    func listName(_ it: KItem) -> String {
        let missing = it.missingSizes
        guard let corner = it.corner, let w = it.wall, let side = cornerSide(it) else {
            let words = missing.map { $0 == .along ? "width" : $0.rawValue }
            return words.isEmpty ? it.title : "\(it.title), still to be measured: \(words.joined(separator: ", "))"
        }
        func size(_ mm: Double, _ which: KCornerSize) -> String { missing.contains(which) ? "to be measured" : cmText(mm) }
        var text = "\(it.title), one piece round the corner: \(size(it.width, .along)) along wall \(w + 1), depth \(size(it.depth, .depth)); "
            + "\(size(corner.length, .sideAlong)) along wall \(side.wall + 1), depth \(size(corner.depth, .sideDepth)); height \(size(it.height, .height)); "
        if corner.curved {
            text += "curved front, radius " + (missing.contains(.curve) ? "to be measured" : corner.radius.map(cmText) ?? "to be measured")
        } else {
            text += "square inside corner"
        }
        return text
    }

    /// For the workshop sheet, in Spanish. A size nobody gave reads "POR MEDIR", never a number to cut from.
    func cornerWorkshopNotes(_ it: KItem) -> [String] {
        guard let corner = it.corner, let w = it.wall, let side = cornerSide(it) else { return [] }
        let missing = corner.missing
        func size(_ mm: Double, _ which: KCornerSize) -> String { missing.contains(which) ? "POR MEDIR" : tallerText(mm) }
        var notes = ["Una sola pieza que da vuelta en la esquina de las paredes \(w + 1) y \(side.wall + 1)"
                        + (corner.curved ? ", con frente curvo" : ", con esquina interior recta"),
                     "Sobre la pared \(w + 1): \(size(it.width, .along)) desde la esquina · fondo \(size(it.depth, .depth))",
                     "Sobre la pared \(side.wall + 1): \(size(corner.length, .sideAlong)) desde la esquina · fondo \(size(corner.depth, .sideDepth))"]
        if corner.curved {
            let given = missing.contains(.curve) ? nil : corner.radius
            let largest = cornerShape(it)?.largestRadius ?? 0
            let depthsKnown = !missing.contains(.depth) && !missing.contains(.sideDepth)
            notes.append("Radio de la curva: " + (given.map(tallerText) ?? "POR MEDIR" + (depthsKnown ? ", caben \(tallerText(largest)) como máximo" : "")))
        }
        notes.append("Alto: \(size(it.height, .height))")
        notes.append((missing.isEmpty ? "" : "No cortar hasta tener lo que dice POR MEDIR. ") + "Medir las paredes ya terminadas antes de cortar")
        return notes
    }
}

/// Centimetres with the inches a tape or a drawing would show: "69.8 cm (27 1/2 pulg)".
func tallerText(_ mm: Double) -> String {
    let eighths = Int((mm / 25.4 * 8).rounded())
    var top = eighths % 8, bottom = 8
    while top > 0, top % 2 == 0 { top /= 2; bottom /= 2 }
    let inches = top == 0 ? "\(eighths / 8)" : (eighths < 8 ? "\(top)/\(bottom)" : "\(eighths / 8) \(top)/\(bottom)")
    return "\(cmText(mm)) (\(inches) pulg)"
}

// MARK: worktop

struct KSpan: Equatable {
    var a: Double
    var b: Double
    var length: Double { b - a }
}

extension KitchenPlan {
    /// Stretches of worktop along a wall, joined where units touch.
    /// `landingOnly` leaves out sinks and cooktops.
    func counterSpans(wall: Int, landingOnly: Bool) -> [KSpan] {
        var spans: [KSpan] = []
        for it in items where it.standsOnFloor {
            if landingOnly ? it.kind.isLanding : it.kind.hasCounter, let span = stretch(of: it, on: wall) {
                spans.append(span)
            }
        }
        spans.sort { $0.a < $1.a }
        var merged: [KSpan] = []
        for s in spans {
            // A worktop runs over a gap that only a filler strip fits.
            if var last = merged.last, s.a <= last.b + KitchenPlan.widestFiller {
                last.b = max(last.b, s.b)
                merged[merged.count - 1] = last
            } else {
                merged.append(s)
            }
        }
        return merged
    }

    /// Put-down worktop directly left and right of an item, following the
    /// worktop round an inside corner onto the next wall.
    func landing(for it: KItem) -> (left: Double, right: Double) {
        guard let w = it.wall, w >= 0, w < wallCount else { return (0, 0) }
        let spans = counterSpans(wall: w, landingOnly: true)
        let len = wallLength(w)
        var left = 0.0, right = 0.0
        // Across a narrow gap too, when the item is part of the worktop itself.
        let reach = it.kind.hasCounter ? KitchenPlan.widestFiller : 5
        if let s = spans.first(where: { abs($0.b - it.offset) <= reach }) {
            left = s.length + max(0, it.offset - s.b)
            if s.a <= 650, let nb = neighbour(of: w, atLeft: true) { left += cornerRun(nb.wall, atItsLeft: nb.atItsLeft) }
        }
        if let s = spans.first(where: { abs($0.a - (it.offset + it.width)) <= reach }) {
            right = s.length + max(0, s.a - it.offset - it.width)
            if s.b >= len - 650, let nb = neighbour(of: w, atLeft: false) { right += cornerRun(nb.wall, atItsLeft: nb.atItsLeft) }
        }
        return (left, right)
    }

    private func cornerRun(_ wall: Int, atItsLeft: Bool) -> Double {
        let spans = counterSpans(wall: wall, landingOnly: true)
        let len = wallLength(wall)
        if atItsLeft {
            return spans.first(where: { $0.a <= 650 })?.length ?? 0
        }
        return spans.last(where: { $0.b >= len - 650 })?.length ?? 0
    }

    /// Worktop length in mm: along each wall, plus each island's long side.
    var counterLength: Double {
        var total = 0.0
        for w in 0..<wallCount {
            for s in counterSpans(wall: w, landingOnly: false) { total += s.length }
        }
        for it in items where it.wall == nil && it.kind.hasCounter { total += max(it.width, it.depth) }
        return total
    }

    /// Worktop area in m²: the footprints of everything a worktop covers.
    /// Right when nothing overlaps, which the checks report separately.
    var counterSquareMetres: Double {
        var total = 0.0
        for it in items where it.kind.hasCounter && it.standsOnFloor {
            let edge = outline(of: it)
            var twice = 0.0
            for i in edge.indices {
                let a = edge[i], b = edge[(i + 1) % edge.count]
                twice += a.x * b.y - b.x * a.y
            }
            total += abs(twice) / 2
        }
        return total / 1_000_000
    }
}

// MARK: checks

enum KIssueLevel: Int, Codable, Comparable {
    case error = 0, warning = 1, note = 2
    static func < (a: KIssueLevel, b: KIssueLevel) -> Bool { a.rawValue < b.rawValue }
}

struct KIssue: Identifiable, Equatable {
    let id = UUID()
    let level: KIssueLevel
    let text: String
    var items: [UUID] = []

    static func == (a: KIssue, b: KIssue) -> Bool { a.level == b.level && a.text == b.text && a.items == b.items }
}

/// Planning distances, in mm. The aisle, walkway, work triangle and landing
/// figures are the NKBA Kitchen Planning Guidelines (42/48 in work aisle,
/// 36 in walkway, triangle legs 4-9 ft and 26 ft in total, landing 24+18 in
/// at a sink, 12+15 in at a cooking surface, 15 in at a fridge). They are
/// guidelines for a comfortable kitchen, not a building code.
enum KRule {
    static let workAisleOneCook = 1067.0
    static let workAisleTwoCooks = 1219.0
    static let walkway = 914.0
    static let triangleLegMin = 1219.0
    static let triangleLegMax = 2743.0
    static let triangleTotalMax = 7925.0
    static let triangleCrossMax = 305.0
    static let sinkLandingBig = 610.0
    static let sinkLandingSmall = 457.0
    static let cookLandingBig = 381.0
    static let cookLandingSmall = 305.0
    static let fridgeLanding = 381.0
    /// Not NKBA: a round figure below which hood and stove manuals commonly
    /// ask for more room. The two manuals decide, not this number.
    static let hoodAboveCooking = 600.0
    /// Not NKBA: beyond this a service point is a real pipe or cable run.
    static let serviceReach = 1500.0

    // Bathrooms: the NKBA Bathroom Planning Guidelines' recommended figure
    // and the smaller minimum they quote from the US model code (IRC).
    // 30 in / 21 in clear in front of a fixture, 18 in / 15 in from the
    // centre of a toilet to a wall or the next fixture, 36 in / 30 in shower.
    static let fixtureFrontGood = 762.0
    static let fixtureFrontMin = 533.0
    static let toiletSideGood = 457.0
    static let toiletSideMin = 381.0
    static let showerGood = 914.0
    static let showerMin = 762.0
}

extension KitchenPlan {
    /// Clear distance straight out from `o` to the nearest wall or
    /// floor-standing item. nil when nothing is in the way.
    func clearDistance(from o: P2, toward d: P2, ignoring: UUID, ownWall: Int?) -> Double? {
        var best: Double?
        func take(_ t: Double?) {
            if let t, best == nil || t < best! { best = t }
        }
        for w in 0..<wallCount where w != ownWall {
            let e = wallEnds(w)
            take(rayHit(o, d, e.a, e.b))
        }
        for other in items where other.id != ignoring && other.standsOnFloor {
            let edge = outline(of: other)
            for i in edge.indices { take(rayHit(o, d, edge[i], edge[(i + 1) % edge.count])) }
        }
        return best
    }

    /// Clear floor in front of an item: the least of three rays, one in the
    /// middle and one 20 mm in from each end.
    func frontClearance(_ it: KItem) -> Double? {
        if let shape = cornerShape(it), let w = it.wall, let side = cornerSide(it) {
            // Both fronts, from the curve to the cabinet's end. A curve that takes a front up
            // whole is looked at near the cabinet's end, away from what stands on the other wall.
            var best: Double?
            for (edge, wall) in [(shape.front, w), (shape.sideFront, side.wall)] {
                let taken = simd_distance(edge.a, edge.b) < 1 && !shape.curve.isEmpty
                let start = taken ? shape.inside : edge.a
                let run = edge.b - start
                let len = simd_length(run)
                if len < 1 { continue }
                let inset = min(20, len / 4)
                for along in [inset, len / 2, len - inset] where !taken || along > 100 || along == len - inset {
                    if let t = clearDistance(from: start + run / len * along, toward: frame(wall).normal, ignoring: it.id, ownWall: wall),
                       best == nil || t < best! { best = t }
                }
            }
            return best
        }
        let fp = footprint(it)
        let f = front(it)
        let edge = fp[2] - fp[3]
        let len = simd_length(edge)
        guard len > 1e-9 else { return nil }
        let u = edge / len
        let inset = min(20, len / 4)
        var best: Double?
        for along in [inset, len / 2, len - inset] {
            if let t = clearDistance(from: fp[3] + u * along, toward: f.normal, ignoring: it.id, ownWall: it.wall) {
                if best == nil || t < best! { best = t }
            }
        }
        return best
    }

    var workAisle: Double { cooks >= 2 ? KRule.workAisleTwoCooks : KRule.workAisleOneCook }

    /// From the centre line of an item sideways to the nearest wall or
    /// floor-standing item, the smaller of its two sides.
    func sideClearance(_ it: KItem) -> Double? {
        let fp = footprint(it)
        let across = fp[1] - fp[0]
        let len = simd_length(across)
        guard len > 1e-9 else { return nil }
        let u = across / len
        let centre = (fp[0] + fp[2]) / 2
        var best: Double?
        for dir in [u, -u] {
            if let t = clearDistance(from: centre, toward: dir, ignoring: it.id, ownWall: nil) {
                if best == nil || t < best! { best = t }
            }
        }
        return best
    }

    /// Sink, cooking surface and fridge front centres, when all three exist.
    var workTriangle: (sink: P2, cook: P2, fridge: P2)? {
        guard let s = items.first(where: { $0.kind == .sink }),
              let c = items.first(where: { $0.kind == .cooktop || $0.kind == .stove }),
              let f = items.first(where: { $0.kind == .fridge }) else { return nil }
        return (front(s).mid, front(c).mid, front(f).mid)
    }

    private func cornerIssues(_ it: KItem, _ corner: KCorner, _ add: (KIssueLevel, String, [UUID]) -> Void) {
        guard let w = it.wall, let side = cornerSide(it), let shape = cornerShape(it) else {
            add(.error, "\(it.title) turns a corner, but there is no wall for it to turn onto.", [it.id])
            return
        }
        for (wall, length) in [(w, it.width), (side.wall, corner.length)] where length > wallLength(wall) + 0.5 {
            add(.error, "\(it.title) is \(cmText(length - wallLength(wall))) longer than wall \(wall + 1).", [it.id])
        }
        if it.top > ceiling + 0.5 {
            add(.error, "\(it.title) is \(cmText(it.top - ceiling)) taller than the ceiling.", [it.id])
        }
        if min(it.width, it.depth, it.height, corner.length, corner.depth) < 1 {
            add(.error, "\(it.title) has a size of zero.", [it.id])
        }
        if corner.curved, let radius = corner.radius, radius > shape.largestRadius + 0.5 {
            add(.error, "A curve of \(cmText(radius)) does not fit \(it.title): with these lengths and depths it can be \(cmText(shape.largestRadius)) at most.", [it.id])
        }
    }

    func issues() -> [KIssue] {
        var out: [KIssue] = []
        func add(_ level: KIssueLevel, _ text: String, _ ids: [UUID] = []) {
            out.append(KIssue(level: level, text: text, items: ids))
        }

        // The room itself.
        if closureGap > 2 {
            add(.warning, "The typed wall lengths miss closing the room by \(cmText(closureGap)). Re-measure, or the corners are not the angles drawn.")
        }
        if source == "scan" {
            let loose = (0..<wallCount).filter { !($0 < typed.count && typed[$0] != nil) }.count
            if loose > 0 {
                add(.warning, "\(loose) wall\(loose == 1 ? "" : "s") still \(loose == 1 ? "has its" : "have their") scanned length, good to a few cm. Type tape or laser measurements before ordering anything.")
            }
        }

        // Each item against its wall, the ceiling and the room.
        for it in items {
            let many = it.missingSizes.count
            if many > 0 {
                add(.warning, "\(it.title) has \(many) size\(many == 1 ? "" : "s") still to be measured. The workshop sheet says so instead of giving a number.", [it.id])
            }
            if let need = neededWidth(it) {
                add(.error, "\(it.title) needs a cabinet at least \(cmText(need)) wide, and this one is \(cmText(it.width)).", [it.id])
            }
            if let w = it.wall {
                if w < 0 || w >= wallCount {
                    add(.error, "\(it.title) is on a wall that no longer exists.", [it.id])
                    continue
                }
                let len = wallLength(w)
                if let corner = it.corner {
                    cornerIssues(it, corner, add)
                    continue
                }
                if it.offset < -0.5 {
                    add(.error, "\(it.title) starts \(cmText(-it.offset)) before the left end of wall \(w + 1).", [it.id])
                }
                if it.offset + it.width > len + 0.5 {
                    add(.error, "\(it.title) runs \(cmText(it.offset + it.width - len)) past the right end of wall \(w + 1).", [it.id])
                }
            } else if closed && corners.count >= 3 {
                if footprint(it).contains(where: { !pointInside($0, corners) }) {
                    add(.error, "\(it.title) is partly outside the room.", [it.id])
                }
            }
            if it.top > ceiling + 0.5 {
                add(.error, "\(it.title) is \(cmText(it.top - ceiling)) taller than the ceiling.", [it.id])
            }
            if it.width < 1 || it.depth < 1 || it.height < 1 {
                add(.error, "\(it.title) has a size of zero.", [it.id])
            }
        }

        // Things in the same place.
        for i in 0..<items.count {
            for j in (i + 1)..<max(i + 1, items.count) {
                let a = items[i], b = items[j]
                let vertical = a.mount < b.top - 1 && b.mount < a.top - 1
                // A niche inside the shower shares its space; only crossing the glass is a problem (checked below).
                if (a.kind == .niche && b.kind == .shower) || (b.kind == .niche && a.kind == .shower) { continue }
                if vertical && overlap(a, b) {
                    add(.error, "\(a.title) and \(b.title) overlap.", [a.id, b.id])
                }
            }
        }

        // Doors, passages and windows.
        for o in openings where o.wall >= 0 && o.wall < wallCount {
            let f = frame(o.wall)
            let swing = [f.point(o.offset, 0), f.point(o.offset + o.width, 0),
                         f.point(o.offset + o.width, o.width), f.point(o.offset, o.width)]
            for it in items {
                let span = stretch(of: it, on: o.wall)
                let sameWall = span != nil
                let sideways = span.map { $0.a < o.offset + o.width - 5 && o.offset < $0.b - 5 } ?? false
                let vertical = it.mount < o.sill + o.height - 5 && o.sill < it.top - 5
                if sameWall && sideways && vertical {
                    switch o.kind {
                    case .window: add(.error, "\(it.title) covers part of the window on wall \(o.wall + 1).", [it.id])
                    case .door: add(.error, "\(it.title) blocks the door on wall \(o.wall + 1).", [it.id])
                    case .passage: add(.error, "\(it.title) blocks the passage on wall \(o.wall + 1).", [it.id])
                    }
                } else if o.kind == .door && it.standsOnFloor && parts(of: it).contains(where: { outlinesOverlap(swing, $0) }) {
                    add(.warning, "\(it.title) is where the door on wall \(o.wall + 1) swings if it opens into the room.", [it.id])
                }
            }
        }

        // The mirror drawn above a vanity in the modern bathroom look, and the glass screen of a shower.
        if modernBath == true {
            for it in items where it.kind == .vanity {
                guard let wall = it.wall, wall >= 0, wall < wallCount, let mirror = vanityMirrorHeights(it) else { continue }
                for o in openings where o.kind == .window && o.wall == wall {
                    let sideways = it.offset < o.offset + o.width - 5 && o.offset < it.offset + it.width - 5
                    let vertical = mirror.bottom < o.sill + o.height - 5 && o.sill < mirror.top - 5
                    if sideways && vertical {
                        add(.error, "The mirror above \(it.title) covers part of the window on wall \(o.wall + 1).", [it.id])
                    }
                }
            }
        }
        for shower in items where shower.kind == .shower {
            for it in items where it.id != shower.id {
                let vertical = it.mount < shower.top - 5 && shower.mount < it.top - 5
                if vertical && crossesShowerGlass(footprint(it), of: shower) {
                    add(.error, "\(it.title) is partly inside and partly outside \(shower.title), across its glass screen.", [it.id, shower.id])
                }
            }
        }

        // Niches: recessed into the wall, so not deeper than the wall, and on a wall.
        for it in items where it.kind == .niche {
            if it.wall == nil {
                add(.warning, "\(it.title) is not on a wall. A niche is built into a wall.", [it.id])
            }
            if let thick = wallThickness, thick > 0, it.depth > thick + 0.5 {
                add(.error, "\(it.title) is \(cmText(it.depth)) deep, more than the \(cmText(thick)) wall it is built into.", [it.id])
            }
        }

        // Room to stand and walk.
        for it in items where it.standsOnFloor && it.kind != .filler {
            guard let clear = frontClearance(it) else { continue }
            if it.kind.isBathFixture {
                if clear < KRule.fixtureFrontMin - 0.5 {
                    add(.warning, "\(cmText(clear)) clear in front of \(it.title). That is under the \(cmText(KRule.fixtureFrontMin)) usual code minimum; \(cmText(KRule.fixtureFrontGood)) is recommended.", [it.id])
                } else if clear < KRule.fixtureFrontGood - 0.5 {
                    add(.note, "\(cmText(clear)) clear in front of \(it.title); \(cmText(KRule.fixtureFrontGood)) is recommended.", [it.id])
                }
                continue
            }
            let need = it.kind.isWorkPlace ? workAisle : KRule.walkway
            if clear < 50 {
                if it.kind.isWorkPlace || it.kind == .tall {
                    add(.error, "The front of \(it.title) is blocked.", [it.id])
                } else {
                    add(.note, "The front of \(it.title) is blocked (a blind corner). Use a corner unit or a filler there.", [it.id])
                }
            } else if clear < need - 0.5 {
                add(.warning, "\(cmText(clear)) clear in front of \(it.title); the guideline is \(cmText(need)) for a \(it.kind.isWorkPlace ? "work aisle" : "walkway").", [it.id])
            }
        }
        // An island is walked round, so its other three sides count too.
        for it in items where it.wall == nil && it.standsOnFloor {
            let fp = footprint(it)
            var c = P2(0, 0)
            for q in fp { c += q }
            c /= 4
            var tight: Double?
            for i in 0..<2 {
                let a = fp[i], b = fp[i + 1]
                let mid = (a + b) / 2
                let outward = mid - c
                let len = simd_length(outward)
                if len < 1e-9 { continue }
                if let t = clearDistance(from: mid, toward: outward / len, ignoring: it.id, ownWall: nil), t < KRule.walkway - 0.5 {
                    if tight == nil || t < tight! { tight = t }
                }
            }
            let left = (fp[3] + fp[0]) / 2
            let outward = left - c
            let len = simd_length(outward)
            if len > 1e-9, let t = clearDistance(from: left, toward: outward / len, ignoring: it.id, ownWall: nil), t < KRule.walkway - 0.5 {
                if tight == nil || t < tight! { tight = t }
            }
            if let tight {
                add(.warning, "\(cmText(tight)) clear beside \(it.title); the guideline is \(cmText(KRule.walkway)) to walk past.", [it.id])
            }
        }

        // Elbow room at the toilet, and a shower you can turn round in.
        for it in items where it.kind == .toilet {
            guard let side = sideClearance(it) else { continue }
            if side < KRule.toiletSideMin - 0.5 {
                add(.warning, "\(cmText(side)) from the centre of \(it.title) to what is beside it. That is under the \(cmText(KRule.toiletSideMin)) usual code minimum; \(cmText(KRule.toiletSideGood)) is recommended.", [it.id])
            } else if side < KRule.toiletSideGood - 0.5 {
                add(.note, "\(cmText(side)) from the centre of \(it.title) to what is beside it; \(cmText(KRule.toiletSideGood)) is recommended.", [it.id])
            }
        }
        for it in items where it.kind == .shower {
            let small = min(it.width, it.depth)
            if small < KRule.showerMin - 0.5 {
                add(.warning, "\(it.title) is \(cmText(small)) on its short side. That is under the \(cmText(KRule.showerMin)) usual code minimum; \(cmText(KRule.showerGood)) is recommended.", [it.id])
            } else if small < KRule.showerGood - 0.5 {
                add(.note, "\(it.title) is \(cmText(small)) on its short side; \(cmText(KRule.showerGood)) is recommended.", [it.id])
            }
        }

        // Work triangle.
        if let tri = workTriangle {
            let legs = [("sink to cooking", tri.sink, tri.cook),
                        ("cooking to fridge", tri.cook, tri.fridge),
                        ("fridge to sink", tri.fridge, tri.sink)]
            var total = 0.0
            let corner3 = Set(items.filter { [.sink, .cooktop, .stove, .fridge].contains($0.kind) }.map(\.id))
            for (name, a, b) in legs {
                let d = simd_distance(a, b)
                total += d
                if d < KRule.triangleLegMin - 0.5 {
                    add(.warning, "Work triangle: \(name) is \(metresText(d)); the guideline is at least \(metresText(KRule.triangleLegMin)).")
                } else if d > KRule.triangleLegMax + 0.5 {
                    add(.warning, "Work triangle: \(name) is \(metresText(d)); the guideline is at most \(metresText(KRule.triangleLegMax)).")
                }
                for it in items where it.standsOnFloor && !corner3.contains(it.id) && (it.wall == nil || it.kind == .tall) {
                    let cut = parts(of: it).map { lengthInside(a, b, $0) }.max() ?? 0
                    if cut > KRule.triangleCrossMax {
                        add(.warning, "Work triangle: the walk from \(name) passes \(cmText(cut)) through \(it.title).", [it.id])
                    }
                }
            }
            if total > KRule.triangleTotalMax + 0.5 {
                add(.warning, "Work triangle: the three legs add up to \(metresText(total)); the guideline is at most \(metresText(KRule.triangleTotalMax)).")
            }
        } else if !items.isEmpty && roomType == .kitchen {
            var missing: [String] = []
            if !items.contains(where: { $0.kind == .sink }) { missing.append("sink") }
            if !items.contains(where: { $0.kind == .cooktop || $0.kind == .stove }) { missing.append("stove or cooktop") }
            if !items.contains(where: { $0.kind == .fridge }) { missing.append("fridge") }
            add(.note, "No work triangle yet: add a \(missing.joined(separator: ", ")).")
        }

        // What a tape found: a corner out of square, a leaning wall, a pipe behind a board.
        for p in measuredProblems { add(.warning, p.text, p.items) }

        // Made-to-measure cabinets: doors that cannot open, fronts that do not line up, and gaps.
        for it in items {
            guard let cabinet = cabinet(it) else { continue }
            for fault in cabinet.buildFaults { add(.warning, "\(it.title): \(fault.en).", [it.id]) }
            for p in cabinet.professional { add(.note, "\(it.title): \(p.en)", [it.id]) }
            var least = 90.0, what: String?, curved = false
            for door in cabinet.doors {
                let got = swing(door, of: cabinet, it)
                if got.degrees < least { least = got.degrees; what = got.hits ?? "the wall"; curved = !door.outline.isEmpty }
            }
            if least < 80, let what {
                add(.warning, "A door of \(it.title) opens only \(Int(least))° before it meets \(what). \(curved ? "Leave more room there, or make the curve smaller." : "Hang it on the other side, or put drawers there.")", [it.id])
            }
            if cabinet.isFurniture, cabinet.notes.contains(where: { $0.hasPrefix("Sin cajones") }) {
                add(.note, "There is no room for drawers in \(it.title), so it is drawn without them.", [it.id])
            } else if let front = it.build?.front, front == .drawers || front == .drawerDoor, !cabinet.panels.contains(where: { $0.role == .drawerFront }) {
                add(it.kind == .wallCabinet ? .warning : .note, "There is no room for drawers in \(it.title), so it is drawn with doors.", [it.id])
            }
            if let own = it.own, it.kind == .sink, let clash = it.sinkClash(cabinetStyle.safe) {
                add(.warning, "\([own.brand, own.model].filter { !$0.isEmpty }.joined(separator: " ")): \(clash.en)", [it.id])
            }
        }
        for gap in gaps {
            guard let a = items.first(where: { $0.id == gap.left }), let b = items.first(where: { $0.id == gap.right }) else { continue }
            add(.note, "\(cmText(gap.span.length)) between \(a.title) and \(b.title). \(gap.worktop ? "The worktop runs over it and a" : "A") filler strip closes it, cut once wall \(gap.wall + 1) is measured.", [a.id, b.id])
        }
        for w in 0..<wallCount {
            let row = items.compactMap { it -> (it: KItem, span: KSpan, depth: Double)? in
                guard it.kind.hasCounter, it.product == nil, it.standsOnFloor, let span = stretch(of: it, on: w) else { return nil }
                return (it, span, it.wall == w ? it.depth + it.gap : it.corner?.depth ?? it.depth)
            }.sorted { $0.span.a < $1.span.a }
            for (a, b) in zip(row, row.dropFirst()) where abs(b.span.a - a.span.b) <= KitchenPlan.widestFiller {
                if abs(a.depth - b.depth) > 1 {
                    add(.note, "The fronts of \(a.it.title) (\(cmText(a.depth)) deep) and \(b.it.title) (\(cmText(b.depth))) do not line up.", [a.it.id, b.it.id])
                }
                if abs(a.it.top - b.it.top) > 1 {
                    add(.note, "The worktops of \(a.it.title) (\(cmText(a.it.top)) high) and \(b.it.title) (\(cmText(b.it.top))) are not level.", [a.it.id, b.it.id])
                }
            }
        }

        // Put-down space.
        for it in items where it.wall != nil && it.standsOnFloor {
            let l = landing(for: it)
            let big = max(l.left, l.right), small = min(l.left, l.right)
            switch it.kind {
            case .sink:
                if big < KRule.sinkLandingBig - 0.5 || small < KRule.sinkLandingSmall - 0.5 {
                    add(.warning, "\(it.title) has \(cmText(l.left)) of worktop on its left and \(cmText(l.right)) on its right; the guideline is \(cmText(KRule.sinkLandingBig)) one side and \(cmText(KRule.sinkLandingSmall)) the other.", [it.id])
                }
            case .cooktop, .stove:
                if big < KRule.cookLandingBig - 0.5 || small < KRule.cookLandingSmall - 0.5 {
                    add(.warning, "\(it.title) has \(cmText(l.left)) of worktop on its left and \(cmText(l.right)) on its right; the guideline is \(cmText(KRule.cookLandingBig)) one side and \(cmText(KRule.cookLandingSmall)) the other.", [it.id])
                }
            case .fridge:
                if big < KRule.fridgeLanding - 0.5 {
                    add(.warning, "\(it.title) has no \(cmText(KRule.fridgeLanding)) of worktop beside it (the guideline, on the handle side).", [it.id])
                }
            default: break
            }
        }

        // What a fridge needs round it, and boxes too small or too large to be built.
        for p in airProblems { add(.warning, p.text, p.items) }
        for it in items {
            if let why = unbuildable(it) { add(.warning, why, [it.id]) }
        }

        // What hangs over the cooking.
        for cook in items where (cook.kind == .cooktop || cook.kind == .stove) && cook.wall != nil {
            for over in items where over.id != cook.id && over.mount >= cook.top - 1 {
                // A corner cabinet hangs along both of its walls.
                guard let wall = cook.wall, let span = stretch(of: over, on: wall) else { continue }
                let sideways = span.a < cook.offset + cook.width - 5 && cook.offset < span.b - 5
                let room = over.mount - cook.top
                if sideways && room < KRule.hoodAboveCooking - 0.5 {
                    add(.warning, "\(over.title) is \(cmText(room)) above \(cook.title). Under \(cmText(KRule.hoodAboveCooking)) is less than most manuals allow; check both manuals.", [over.id, cook.id])
                }
            }
        }

        // Water, drain and gas.
        func nearest(_ kind: KServiceKind, to p: P2) -> Double? {
            var best: Double?
            for s in services where s.kind == kind {
                if let q = position(s) {
                    let d = simd_distance(p, q)
                    if best == nil || d < best! { best = d }
                }
            }
            return best
        }
        for it in items {
            var wanted: [KServiceKind] = []
            switch it.kind {
            case .sink, .dishwasher, .toilet, .vanity, .shower, .tub, .washer: wanted = [.water, .drain]
            case .cooktop, .stove: wanted = [.gas]
            default: break
            }
            let fp = footprint(it)
            let back = (fp[0] + fp[1]) / 2
            for kind in wanted {
                if let d = nearest(kind, to: back) {
                    if d > KRule.serviceReach {
                        add(.note, "\(it.title) is \(metresText(d)) from the nearest \(kind.label.lowercased()) point.", [it.id])
                    }
                } else if kind != .gas {
                    add(.note, "No \(kind.label.lowercased()) point is marked, so the place for \(it.title) is not checked against the plumbing.", [it.id])
                }
            }
        }

        return out.sorted { $0.level < $1.level }
    }
}

// MARK: cabinet list

struct KScheduleRow: Equatable {
    let label: String
    let width: Double
    let depth: Double
    let height: Double
    let count: Int
}

extension KitchenPlan {
    /// One row per kind and size, in catalogue order.
    func schedule() -> [KScheduleRow] {
        var rows: [KScheduleRow] = []
        for kind in KItemKind.allCases {
            let group = items.filter { $0.kind == kind }
            var seen: [String] = []
            for it in group {
                let label = listName(it)
                let key = "\(label)|\(Int(it.width.rounded()))|\(Int(it.depth.rounded()))|\(Int(it.height.rounded()))"
                if seen.contains(key) { continue }
                seen.append(key)
                let same = group.filter {
                    listName($0) == label && Int($0.width.rounded()) == Int(it.width.rounded())
                        && Int($0.depth.rounded()) == Int(it.depth.rounded())
                        && Int($0.height.rounded()) == Int(it.height.rounded())
                }
                rows.append(KScheduleRow(label: label, width: it.width, depth: it.depth, height: it.height, count: same.count))
            }
        }
        if modernBath == true {
            for v in items where v.kind == .vanity {
                guard let m = vanityMirror(v), let wall = v.wall else { continue }
                rows.append(KScheduleRow(label: "Mirror with light above \(v.title), wall \(wall + 1), \(cmText(m.bottom)) to \(cmText(m.top)) above the floor",
                                         width: v.width, depth: 14, height: m.top - m.bottom, count: 1))
            }
            for sh in items where sh.kind == .shower {
                rows.append(KScheduleRow(label: "Shower glass screen, fixed panel (made to measure)",
                                         width: sh.width, depth: 12, height: max(0, sh.height - 30), count: 1))
            }
        }
        return rows
    }

    /// The list as a spreadsheet file: sizes in cm.
    func csv() -> String {
        func cell(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func cm(_ mm: Double) -> String { String(format: "%.1f", mm / 10) }
        var lines = ["item,count,width_cm,depth_cm,height_cm"]
        for r in schedule() {
            lines.append("\(cell(r.label)),\(r.count),\(cm(r.width)),\(cm(r.depth)),\(cm(r.height))")
        }
        lines.append("")
        lines.append("position,wall,from_left_cm,width_cm,bottom_above_floor_cm,sku,price_mxn,link")
        for it in items {
            let wall = it.wall.map { String($0 + 1) } ?? "free"
            let price = it.product?.priceMXN.map { String(format: "%.0f", $0) } ?? ""
            lines.append("\(cell(it.title)),\(wall),\(cm(offset(of: it))),\(cm(it.width)),\(cm(it.mount)),\(it.product?.sku ?? ""),\(price),\(it.product?.url ?? "")")
            if let side = cornerSide(it), let span = stretch(of: it, on: side.wall) {
                lines.append("\(cell("+ the same piece round the corner")),\(side.wall + 1),\(cm(span.a)),\(cm(span.length)),\(cm(it.mount)),,,")
            }
            // What is bought with it gets a line of its own, so the shopping list is complete.
            for part in it.product?.parts ?? [] {
                let partPrice = part.priceMXN.map { String(format: "%.0f", $0) } ?? ""
                lines.append("\(cell("+ " + part.name)),,,,,\(part.sku),\(partPrice),\(part.url)")
            }
        }
        let tiled: [(String, KTile?, KTileNeed?)] = [("floor", floorTile, floorTileNeed), ("walls", wallTile, wallTileNeed)]
        if tiled.contains(where: { $0.1 != nil }) {
            lines.append("")
            lines.append("tile,surface,tile_cm,area_m2,allowance_percent,boxes,box_m2,sku,price_per_box_mxn,total_mxn,link")
            for (surface, tile, need) in tiled {
                guard let tile, let need else { continue }
                let price = tile.priceMXN.map { String(format: "%.2f", $0) } ?? ""
                let total = need.cost.map { String(format: "%.2f", $0) } ?? ""
                lines.append("\(cell(tile.name)),\(surface),\(cell(tile.sizeText)),\(String(format: "%.2f", need.area)),\(Int((need.waste * 100).rounded())),\(need.boxes),\(String(format: "%.2f", tile.boxM2)),\(tile.sku),\(price),\(total),\(tile.url)")
            }
        }
        lines.append("")
        lines.append("worktop_length_m,\(String(format: "%.2f", counterLength / 1000))")
        lines.append("worktop_area_m2,\(String(format: "%.2f", counterSquareMetres))")
        for w in 0..<wallCount {
            let measured = w < typed.count && typed[w] != nil ? "typed" : (source == "scan" ? "scanned" : "drawn")
            lines.append("wall_\(w + 1)_length_cm,\(cm(wallLength(w))),\(measured)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: from a room scan

struct RawWall: Equatable {
    var a: P2
    var b: P2
}

/// Joins scanned wall segments end to end into one run of corners.
/// Starts from the longest wall and keeps adding the wall whose end is
/// nearest, within `join` mm. `used` says how many walls made it in.
func chainWalls(_ walls: [RawWall], join: Double = 400) -> (corners: [P2], closed: Bool, used: Int) {
    guard !walls.isEmpty else { return ([], false, 0) }
    var unused = walls
    var longest = 0
    for i in 0..<unused.count where simd_distance(unused[i].a, unused[i].b) > simd_distance(unused[longest].a, unused[longest].b) {
        longest = i
    }
    var chain: [RawWall] = [unused.remove(at: longest)]

    func nearest(to p: P2) -> (index: Int, flipped: Bool)? {
        var best: (index: Int, flipped: Bool)?
        var bestD = join
        for i in 0..<unused.count {
            let da = simd_distance(p, unused[i].a), db = simd_distance(p, unused[i].b)
            if da <= bestD { bestD = da; best = (i, false) }
            if db <= bestD { bestD = db; best = (i, true) }
        }
        return best
    }

    var closed = false
    while let next = nearest(to: chain[chain.count - 1].b) {
        let w = unused.remove(at: next.index)
        chain.append(next.flipped ? RawWall(a: w.b, b: w.a) : w)
    }
    if chain.count >= 3 && simd_distance(chain[chain.count - 1].b, chain[0].a) <= join {
        closed = true
    } else {
        while let next = nearest(to: chain[0].a) {
            let w = unused.remove(at: next.index)
            // Its far end becomes the new start of the chain.
            chain.insert(next.flipped ? w : RawWall(a: w.b, b: w.a), at: 0)
        }
        if chain.count >= 3 && simd_distance(chain[chain.count - 1].b, chain[0].a) <= join { closed = true }
    }

    func corner(_ s: RawWall, _ t: RawWall) -> P2 {
        let d1 = s.b - s.a, d2 = t.b - t.a
        let l1 = simd_length(d1), l2 = simd_length(d2)
        let mid = (s.b + t.a) / 2
        if l1 < 1e-9 || l2 < 1e-9 { return mid }
        let cross = (d1.x * d2.y - d1.y * d2.x) / (l1 * l2)
        if abs(cross) < 0.17 { return mid }       // within about 10 degrees of parallel
        let ao = t.a - s.a
        let k = (ao.x * d2.y - ao.y * d2.x) / (d1.x * d2.y - d1.y * d2.x)
        return s.a + d1 * k
    }

    var corners: [P2] = []
    if closed {
        corners.append(corner(chain[chain.count - 1], chain[0]))
        for i in 1..<chain.count { corners.append(corner(chain[i - 1], chain[i])) }
    } else {
        corners.append(chain[0].a)
        if chain.count >= 2 {
            for i in 1..<chain.count { corners.append(corner(chain[i - 1], chain[i])) }
        }
        corners.append(chain[chain.count - 1].b)
    }

    // A wall the scan split in two leaves a corner with no turn in it.
    var changed = true
    while changed {
        changed = false
        let n = corners.count
        if n <= (closed ? 3 : 2) { break }
        let range = closed ? Array(0..<n) : Array(1..<(n - 1))
        for i in range {
            let before = corners[(i - 1 + n) % n], here = corners[i], after = corners[(i + 1) % n]
            let d1 = here - before, d2 = after - here
            let l1 = simd_length(d1), l2 = simd_length(d2)
            if l1 < 1 || l2 < 1 {
                corners.remove(at: i); changed = true; break
            }
            let cross = (d1.x * d2.y - d1.y * d2.x) / (l1 * l2)
            if abs(cross) < 0.14 && simd_dot(d1, d2) > 0 {  // under about 8 degrees
                corners.remove(at: i); changed = true; break
            }
        }
    }
    return (corners, closed, walls.count - unused.count)
}

struct RawOpening {
    var kind: KOpeningKind
    var centre: P2
    var width: Double
    var sill: Double
    var height: Double
}

struct RawObject {
    var kind: KItemKind
    var centre: P2
    /// Unit vector along the object's own width.
    var widthAxis: P2
    var width: Double
    var depth: Double
    var height: Double
    var mount: Double
}

extension KitchenPlan {
    /// The wall nearest to a point and how far away it is.
    func nearestWall(to p: P2) -> (wall: Int, distance: Double)? {
        var best: (wall: Int, distance: Double)?
        for w in 0..<wallCount {
            let e = wallEnds(w)
            let ab = e.b - e.a
            let len2 = simd_length_squared(ab)
            let t = len2 > 0 ? max(0, min(1, simd_dot(p - e.a, ab) / len2)) : 0
            let d = simd_distance(p, e.a + ab * t)
            if best == nil || d < best!.distance { best = (w, d) }
        }
        return best
    }

    /// Builds a plan from a room scan. Openings and objects go on the wall
    /// they are nearest to; anything further than `reach` mm from every wall
    /// is left out and counted in the result.
    static func fromScan(name: String, walls: [RawWall], ceiling: Double, openings: [RawOpening], objects: [RawObject], reach: Double = 500) -> (plan: KitchenPlan, wallsUsed: Int, dropped: Int) {
        let chain = chainWalls(walls)
        var plan = KitchenPlan(name: name, corners: chain.corners, closed: chain.closed)
        plan.source = "scan"
        if ceiling > 1500 { plan.ceiling = ceiling }
        var dropped = 0
        for o in openings {
            guard let near = plan.nearestWall(to: o.centre), near.distance <= reach else { dropped += 1; continue }
            let f = plan.frame(near.wall)
            var op = KOpening(kind: o.kind, wall: near.wall, offset: f.along(o.centre) - o.width / 2,
                              width: o.width, sill: max(0, o.sill), height: o.height)
            op.scanned = true
            plan.openings.append(op)
        }
        for o in objects {
            guard let near = plan.nearestWall(to: o.centre), near.distance <= reach + max(o.width, o.depth) / 2 else { dropped += 1; continue }
            let f = plan.frame(near.wall)
            // The scan does not say which side is the front; the side along the wall is the width.
            let alongWall = abs(simd_dot(o.widthAxis, f.axis)) >= abs(simd_dot(o.widthAxis, f.normal))
            var it = KItem(kind: o.kind, wall: near.wall)
            it.width = alongWall ? o.width : o.depth
            it.depth = alongWall ? o.depth : o.width
            it.height = o.height
            it.mount = max(0, o.mount)
            it.offset = f.along(o.centre) - it.width / 2
            it.gap = max(0, f.out(o.centre) - it.depth / 2)
            it.scanned = true
            plan.items.append(it)
        }
        // A toilet or a bath makes it a bathroom, and its sink a basin.
        if plan.items.contains(where: { $0.kind == .toilet || $0.kind == .tub }) {
            plan.roomType = .bathroom
            for i in 0..<plan.items.count where plan.items[i].kind == .sink { plan.items[i].kind = .vanity }
        }
        for i in 0..<plan.items.count { plan.items[i].name = "\(plan.items[i].kind.label) (scanned)" }
        return (plan, chain.used, dropped)
    }
}

// MARK: a hand-drawn plan, read from a photo

/// One wall as read from a drawing: which way it runs on the page and how long.
struct SketchWall: Codable, Equatable {
    /// "right", "down", "left" or "up" on the page.
    var direction: String
    var length: Double
    /// Written on the drawing (true) or estimated from its proportions.
    var measured: Bool
}

/// A door, window or passage as read. `offset` runs from the corner where its
/// wall starts, in the order the walls were listed.
struct SketchOpening: Codable, Equatable {
    var kind: String
    var wall: Int
    var offset: Double
    var width: Double
    var measured: Bool
}

/// A fixture, appliance or cabinet as read. `wall` is -1 when it stands free.
struct SketchItem: Codable, Equatable {
    var kind: String
    var label: String
    var wall: Int
    var offset: Double
    var width: Double
    var measured: Bool
}

/// Everything read from one drawing, in millimetres. Nothing here is trusted
/// until the person has looked at it: `questions` lists what was unclear.
struct SketchReading: Codable, Equatable {
    var roomType: String
    var walls: [SketchWall]
    var openings: [SketchOpening]
    var items: [SketchItem]
    var questions: [String]
    /// The person said that two cabinets meeting in a corner are not one piece. Never sent by the server.
    var cornersApart: Bool? = nil

    static let empty = SketchReading(roomType: "kitchen", walls: [], openings: [], items: [], questions: [])

    /// One millimetre along the page in the given direction (y runs down).
    static func step(_ direction: String) -> P2? {
        switch direction {
        case "right": return P2(1, 0)
        case "down": return P2(0, 1)
        case "left": return P2(-1, 0)
        case "up": return P2(0, -1)
        default: return nil
        }
    }

    /// The corner each wall starts at, plus where the last wall ends.
    var walk: [P2]? {
        var pts = [P2(0, 0)]
        for w in walls {
            guard let s = SketchReading.step(w.direction), w.length > 0 else { return nil }
            pts.append(pts[pts.count - 1] + s * w.length)
        }
        return pts
    }

    /// How far walking the walls ends from where it began.
    var closureGap: Double {
        guard let pts = walk, let last = pts.last else { return 0 }
        return simd_length(last)
    }

    /// Four or more walls that end within one wall's length of the start are
    /// a room. Fewer, or a wider miss, is a run of walls left open.
    var closes: Bool {
        guard walls.count >= 4, let shortest = walls.map(\.length).min() else { return false }
        return closureGap < shortest
    }
}

extension KitchenPlan {
    /// Builds a plan from a drawing's reading, or nil when a wall is unusable.
    /// Lengths written on the drawing become typed lengths. When the walls
    /// miss closing, the last wall takes up the difference and `closureGap`
    /// says by how much.
    static func fromSketch(_ r: SketchReading, name: String) -> KitchenPlan? {
        guard !r.walls.isEmpty, let pts = r.walk else { return nil }
        let closed = r.closes
        let gap = r.closureGap
        var plan = KitchenPlan(name: name, corners: closed ? Array(pts.dropLast()) : pts, closed: closed)
        plan.source = "sketch"
        plan.roomType = KRoomType(rawValue: r.roomType) ?? .kitchen
        plan.closureGap = closed ? gap : 0
        for (i, w) in r.walls.enumerated() where w.measured && i < plan.typed.count {
            // The closing wall is only as long as written when the others agree with it.
            if closed && i == r.walls.count - 1 && gap >= 1 { continue }
            plan.typed[i] = w.length
        }

        /// Distance from the wall's left end (seen from inside) to the near
        /// edge of something `width` wide that starts `offset` from the corner
        /// where the wall was drawn from.
        func fromLeft(_ wall: Int, _ offset: Double, _ width: Double) -> Double {
            let f = plan.frame(wall)
            guard let s = SketchReading.step(r.walls[wall].direction) else { return 0 }
            let a = pts[wall] + s * offset, b = pts[wall] + s * (offset + width)
            let left = min(simd_dot(a - f.origin, f.axis), simd_dot(b - f.origin, f.axis))
            return max(0, min(left, f.length - width))
        }

        for o in r.openings where r.walls.indices.contains(o.wall) {
            guard let kind = KOpeningKind(rawValue: o.kind) else { continue }
            let usual: (width: Double, sill: Double, height: Double)
            switch kind {
            case .door: usual = (800, 0, 2000)
            case .window: usual = (1000, 1000, 1000)
            case .passage: usual = (900, 0, 2100)
            }
            let width = o.width > 0 ? o.width : usual.width
            plan.openings.append(KOpening(kind: kind, wall: o.wall, offset: fromLeft(o.wall, o.offset, width),
                                          width: width, sill: usual.sill, height: usual.height))
        }

        var lo = pts[0], hi = pts[0]
        for p in pts {
            lo = P2(min(lo.x, p.x), min(lo.y, p.y))
            hi = P2(max(hi.x, p.x), max(hi.y, p.y))
        }
        var guessed = Set<UUID>()
        for s in r.items {
            let onWall = r.walls.indices.contains(s.wall)
            var item = KItem(kind: KItemKind(rawValue: s.kind) ?? .other, wall: onWall ? s.wall : nil)
            if s.width > 0 { item.width = s.width }
            item.name = s.label
            if onWall {
                item.offset = fromLeft(s.wall, s.offset, item.width)
            } else {
                item.centre = (lo + hi) / 2
            }
            plan.items.append(item)
            if !s.measured { guessed.insert(item.id) }
        }
        if r.cornersApart != true {
            for it in plan.items {
                guard let partner = plan.cornerPartner(of: it)?.item else { continue }
                // A drawing gives lengths along the walls, never depths or heights.
                var unknown: [KCornerSize] = [.depth, .sideDepth, .curve, .height]
                if guessed.contains(it.id) { unknown.append(.along) }
                if guessed.contains(partner.id) { unknown.append(.sideAlong) }
                plan.joinCorner(it.id, toMeasure: unknown)
            }
        }
        return plan
    }
}

// MARK: a drawing laid onto a measured room

extension KitchenPlan {
    /// The lowest and highest corner.
    var extent: (lo: P2, hi: P2) { extent(turnedBy: 0) }

    /// The lowest and highest corner once the room is turned by `radians`,
    /// clockwise as the plan is drawn.
    func extent(turnedBy radians: Double) -> (lo: P2, hi: P2) {
        guard let first = corners.first else { return (P2(0, 0), P2(0, 0)) }
        var lo = KitchenPlan.spin(first, radians), hi = lo
        for corner in corners {
            let c = KitchenPlan.spin(corner, radians)
            lo = P2(min(lo.x, c.x), min(lo.y, c.y))
            hi = P2(max(hi.x, c.x), max(hi.y, c.y))
        }
        return (lo, hi)
    }

    private static func spin(_ p: P2, _ radians: Double) -> P2 {
        let c = cos(radians), s = sin(radians)
        return P2(p.x * c - p.y * s, p.x * s + p.y * c)
    }

    /// How far the walls are turned from square to the page, in radians, at
    /// most an eighth of a turn either way. A scan's axes come from the way
    /// the phone pointed when it started, so a scanned room sits at any angle.
    var skew: Double {
        var sum = P2(0, 0)
        for i in 0..<wallCount {
            let f = frame(i)
            // Times four, the directions of all the walls of a square-cornered room agree.
            let a = 4 * atan2(f.axis.y, f.axis.x)
            sum += P2(cos(a), sin(a)) * f.length
        }
        guard simd_length(sum) > 1e-6 else { return 0 }
        let a = atan2(sum.y, sum.x) / 4
        return abs(a) < 1e-6 ? 0 : a
    }

    /// A point of `drawing` on this room's plan: the drawing is turned by
    /// quarter turns clockwise, stretched so its outline covers this room's,
    /// and turned to this room's own angle. A drawing is rarely to scale, so
    /// each direction is stretched on its own, along the room's walls.
    func placed(_ p: P2, from drawing: KitchenPlan, turns: Int) -> P2 {
        let angle = skew
        let d = drawing.extent, r = extent(turnedBy: -angle)
        var v = p - (d.lo + d.hi) / 2
        var size = d.hi - d.lo
        for _ in 0..<(((turns % 4) + 4) % 4) {
            v = P2(-v.y, v.x)
            size = P2(size.y, size.x)
        }
        let mine = r.hi - r.lo
        let scale = P2(size.x > 1e-6 ? mine.x / size.x : 1, size.y > 1e-6 ? mine.y / size.y : 1)
        return KitchenPlan.spin((r.lo + r.hi) / 2 + v * scale, angle)
    }

    /// The way a wall of the drawing faces once the drawing lies on this room.
    private func facing(_ wall: Int, of drawing: KitchenPlan, turns: Int) -> P2 {
        KitchenPlan.spin(drawing.frame(wall).normal, skew + Double(turns) * Double.pi / 2)
    }

    /// The wall of this room nearest to a point, and how far along it. With
    /// `way`, only walls that face that way, give or take an eighth of a turn.
    func wallPoint(nearest p: P2, facing way: P2? = nil) -> (wall: Int, along: Double)? {
        var best: (wall: Int, along: Double, distance: Double)?
        for i in 0..<wallCount {
            let f = frame(i)
            if let way, simd_dot(f.normal, way) < 0.7 { continue }
            let t = max(0, min(f.along(p), f.length))
            let distance = simd_length(p - f.point(t, 0))
            if best == nil || distance < best!.distance { best = (i, t, distance) }
        }
        return best.map { ($0.wall, $0.along) }
    }

    /// For each wall of the drawing, the walls of this room it stands for:
    /// those that face the same way and are nearest to it. More than one when
    /// this room has a step the drawing leaves out, none when no wall here
    /// faces that way.
    func wallMatches(for drawing: KitchenPlan, turns: Int) -> [Set<Int>] {
        (0..<drawing.wallCount).map { w in
            let f = drawing.frame(w)
            let way = facing(w, of: drawing, turns: turns)
            var found = Set<Int>()
            for share in [0.1, 0.3, 0.5, 0.7, 0.9] {
                let at = placed(f.point(f.length * share, 0), from: drawing, turns: turns)
                if let hit = wallPoint(nearest: at, facing: way) { found.insert(hit.wall) }
            }
            return found
        }
    }

    /// Where the things drawn along wall `w` of the drawing go on this room's
    /// wall `wall`: each at the same share of the way along, then moved no more
    /// than it takes for things drawn side by side to stay so. On a wall
    /// shorter than drawn they close up instead of overlapping, and only
    /// overlap when together they are longer than the wall.
    private func offsets(for w: Int, of drawing: KitchenPlan, on wall: Int) -> [UUID: Double] {
        let drawn = drawing.wallLength(w), length = wallLength(wall)
        // A corner cabinet, or its part on this wall, stays tight in its corner.
        var row: [(id: UUID, span: KSpan, pinned: Bool)] = []
        for it in drawing.items {
            if let span = drawing.stretch(of: it, on: w) { row.append((id: it.id, span: span, pinned: it.corner != nil)) }
        }
        row.sort { $0.span.a < $1.span.a }
        func sideBySide(_ i: Int, _ j: Int) -> Bool { row[i].span.b <= row[j].span.a + 1 }
        var at: [Double] = row.map { it in
            if it.pinned { return it.span.a < 1 ? 0 : length - it.span.length }
            let middle = (it.span.a + it.span.b) / 2 / drawn * length
            return max(0, middle - it.span.length / 2)
        }
        for j in row.indices where !row[j].pinned {
            for i in 0..<j where sideBySide(i, j) { at[j] = max(at[j], at[i] + row[i].span.length) }
        }
        for i in row.indices.reversed() where !row[i].pinned {
            at[i] = min(at[i], length - row[i].span.length)
            for j in (i + 1)..<row.count where sideBySide(i, j) { at[i] = min(at[i], at[j] - row[i].span.length) }
            at[i] = max(at[i], 0)
        }
        var out: [UUID: Double] = [:]
        for i in row.indices { out[row[i].id] = at[i] }
        return out
    }

    /// This room with the drawing's fixtures and furniture added. The walls,
    /// doors and windows stay this room's: they were measured. Each item
    /// keeps its size and goes to the measured wall that stands for the one
    /// it was drawn on, at the same share of the way along.
    func taking(itemsOf original: KitchenPlan, turns: Int) -> KitchenPlan {
        var out = self
        var drawing = original
        let matches = wallMatches(for: drawing, turns: turns)
        func standsFor(_ w: Int) -> Int? {
            guard let only = matches[w].first, matches[w].count == 1, matches.filter({ $0.contains(only) }).count == 1 else { return nil }
            return only
        }
        // A corner cabinet stays one piece where this room has the same corner. Elsewhere it is two cabinets again.
        drawing.items = original.items.flatMap { it -> [KItem] in
            guard let corner = it.corner, let w = it.wall, w >= 0, w < original.wallCount else { return [it] }
            if let side = original.cornerSide(it), let here = standsFor(w), let next = standsFor(side.wall),
               neighbour(of: here, atLeft: corner.atLeft)?.wall == next { return [it] }
            return original.splitCorner(it)
        }
        // Drawn walls that one measured wall stands for, and nothing else: their things go along it as drawn.
        var along: [Int: (wall: Int, offsets: [UUID: Double])] = [:]
        for (w, walls) in matches.enumerated() {
            guard !walls.isEmpty, let only = standsFor(w), drawing.wallLength(w) > 1e-6 else { continue }
            along[w] = (only, offsets(for: w, of: drawing, on: only))
        }
        for source in drawing.items {
            var item = source
            item.id = UUID()
            item.scanned = false
            if let w = source.wall, w >= 0, w < drawing.wallCount {
                if let row = along[w], let offset = row.offsets[source.id] {
                    item.wall = row.wall
                    item.offset = offset
                } else {
                    // The two outlines step differently, or no wall faces that way: go by where it was drawn.
                    let at = placed(drawing.frame(w).point(source.offset + source.width / 2, 0), from: drawing, turns: turns)
                    guard let hit = wallPoint(nearest: at, facing: facing(w, of: drawing, turns: turns)) ?? wallPoint(nearest: at) else { continue }
                    item.wall = hit.wall
                    item.offset = max(0, min(hit.along - item.width / 2, frame(hit.wall).length - item.width))
                }
            } else {
                item.wall = nil
                item.centre = placed(source.centre, from: drawing, turns: turns)
                item = turned(item, by: skew * 180 / Double.pi + Double(turns) * 90)
            }
            out.items.append(item)
        }
        return out
    }

    /// How badly the drawing, turned that way, disagrees with this room: its
    /// proportions, its walls, and how far its doors and windows land from
    /// this room's. Lower is better.
    func mismatch(of drawing: KitchenPlan, turns: Int) -> Double {
        let d = drawing.extent, r = extent(turnedBy: -skew)
        var size = d.hi - d.lo
        if turns % 2 != 0 { size = P2(size.y, size.x) }
        let mine = r.hi - r.lo
        var total = 0.0
        if size.x > 1, size.y > 1, mine.x > 1, mine.y > 1 {
            total += abs(log((size.x / size.y) / (mine.x / mine.y))) * 1000
        }
        // Walls: 2 m for a drawn wall with nothing here to stand for it, and 1 m
        // more for each thing on it. The rest are compared by length, at one
        // scale for the whole drawing.
        var pairs: [(drawn: Double, real: Double)] = []
        for (w, walls) in wallMatches(for: drawing, turns: turns).enumerated() {
            if walls.isEmpty {
                total += 2000 + 1000 * Double(drawing.items.filter { $0.wall == w }.count)
            } else {
                pairs.append((drawing.wallLength(w), walls.map { wallLength($0) }.reduce(0, +)))
            }
        }
        let drawnTotal = pairs.map({ $0.drawn }).reduce(0, +)
        if drawnTotal > 1e-6 {
            let scale = pairs.map({ $0.real }).reduce(0, +) / drawnTotal
            total += pairs.map { abs($0.drawn * scale - $0.real) }.reduce(0, +) / Double(pairs.count)
        }
        for o in drawing.openings {
            guard let ends = drawing.footprintOf(o) else { continue }
            let at = placed((ends.a + ends.b) / 2, from: drawing, turns: turns)
            let same = openings.filter { $0.kind == o.kind }.compactMap { footprintOf($0) }
            total += same.map { simd_length(($0.a + $0.b) / 2 - at) }.min() ?? 1000
        }
        return total
    }

    /// The four ways to turn the drawing, the best fit first. Ways that fit
    /// equally well to the millimetre keep their order.
    func turnsByFit(for drawing: KitchenPlan) -> [Int] {
        [0, 1, 2, 3].map { ($0, mismatch(of: drawing, turns: $0).rounded()) }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }

    /// One line for the drawing reader: what the scan measured.
    var measuredHint: String {
        let lengths = (0..<wallCount).map { String(Int(frame($0).length.rounded())) }.joined(separator: ", ")
        return "This room has also been measured by a scan. Its walls in order are, in millimetres: \(lengths). "
            + "Where a number on the drawing is unclear, prefer a length from this list."
    }
}

// MARK: the room as sent to the design server, and layouts that come back

struct BriefWall: Codable, Equatable {
    var length: Double
    /// The walls that meet this one at its left and right ends, seen from inside.
    var leftNeighbour: Int?
    var rightNeighbour: Int?
}

struct BriefOpening: Codable, Equatable {
    var kind: String
    var wall: Int
    var offset: Double
    var width: Double
    var sill: Double
    var height: Double
    /// Its top is an arch, not square.
    var arched = false
}

struct BriefService: Codable, Equatable {
    var kind: String
    var wall: Int
    var offset: Double
}

/// An item with its real size. `wall` is -1 when it stands free.
struct BriefItem: Codable, Equatable {
    var id: String
    var kind: String
    var name: String
    var sku: String
    var wall: Int
    var offset: Double
    var width: Double
    var depth: Double
    var height: Double
    var mount: Double
    /// Sold separately and fitted to it (a bowl's tank).
    var parts: [BriefPart] = []
    /// The product's catalogue photo.
    var image: String = ""
    /// Carries a piece the person already owns, so it stays in every layout.
    var own: Bool = false
    /// The narrowest that cabinet may be, or 0.
    var minBase: Double = 0
}

/// A chosen tile, for the picture of the room.
struct BriefTile: Codable, Equatable {
    var sku: String
    var name: String
    var widthMM: Double
    var lengthMM: Double
    var image: String
    /// Walls only: how high it goes, in millimetres.
    var height: Double = 0
}

struct BriefPart: Codable, Equatable {
    var sku: String
    var name: String
}

/// Everything about a room that a layout depends on, in millimetres.
struct RoomBrief: Codable, Equatable {
    var roomType: String
    var ceiling: Double
    var cooks: Int
    var walls: [BriefWall]
    var openings: [BriefOpening]
    var services: [BriefService]
    var items: [BriefItem]
    var floorTile: BriefTile? = nil
    var wallTile: BriefTile? = nil
}

/// One item of a proposed layout. `id` names an existing item, or is empty
/// for a new one; `width` 0 means the kind's usual width.
struct ArrangedItem: Codable, Equatable {
    var id: String
    var kind: String
    var wall: Int
    var offset: Double
    var width: Double
    var label: String
    /// A store product chosen for a new item, or empty.
    var sku: String = ""
}

struct ArrangedLayout: Codable, Equatable {
    var title: String
    var why: String
    var items: [ArrangedItem]
    /// Ids of existing items the layout leaves out.
    var remove: [String]
    /// Lighting recommended for this layout, one line each.
    var lighting: [String] = []
}

extension KitchenPlan {
    var brief: RoomBrief {
        var walls: [BriefWall] = []
        for w in 0..<wallCount {
            walls.append(BriefWall(length: wallLength(w).rounded(),
                                   leftNeighbour: neighbour(of: w, atLeft: true)?.wall,
                                   rightNeighbour: neighbour(of: w, atLeft: false)?.wall))
        }
        return RoomBrief(
            roomType: roomType.rawValue, ceiling: ceiling, cooks: cooks, walls: walls,
            openings: openings.map { BriefOpening(kind: $0.kind.rawValue, wall: $0.wall, offset: $0.offset.rounded(),
                                                  width: $0.width.rounded(), sill: $0.sill, height: $0.height,
                                                  arched: $0.archRise > 0) },
            services: services.map { BriefService(kind: $0.kind.rawValue, wall: $0.wall, offset: $0.offset.rounded()) },
            // The server knows the kinds of a kitchen and a bathroom; furniture goes by its name.
            items: items.map { BriefItem(id: $0.id.uuidString, kind: $0.kind.isFurniture ? KItemKind.other.rawValue : $0.kind.rawValue,
                                         name: $0.corner == nil ? $0.title : listName($0) + ". Fixed: it stays in its corner",
                                         sku: $0.product?.sku ?? $0.own?.sku ?? "", wall: $0.wall ?? -1, offset: offset(of: $0).rounded(),
                                         width: $0.width, depth: $0.depth, height: $0.height, mount: $0.mount,
                                         parts: ($0.product?.parts ?? []).map { BriefPart(sku: $0.sku, name: $0.name) },
                                         image: $0.product?.image ?? $0.own?.image ?? "", own: $0.own != nil,
                                         minBase: $0.own?.minBaseMM ?? 0) },
            floorTile: floorTile.map { BriefTile(sku: $0.sku, name: $0.name, widthMM: $0.widthMM, lengthMM: $0.lengthMM, image: $0.image) },
            wallTile: wallTile.map { BriefTile(sku: $0.sku, name: $0.name, widthMM: $0.widthMM, lengthMM: $0.lengthMM,
                                               image: $0.image, height: tiledHeight) })
    }

    /// A copy of this room laid out as proposed. Existing items keep their
    /// sizes and products and only move; an offset that would run past the
    /// wall's end is pulled back to fit. The copy is a new room: this one is
    /// left as it was. `products` gives, by SKU, an item of the right size
    /// and name for each store product a new item may be.
    func applying(_ layout: ArrangedLayout, name: String, products: [String: KItem] = [:]) -> KitchenPlan {
        var p = self
        p.id = UUID()
        p.name = name
        p.createdAt = Date()
        p.pictures = nil
        let gone = Set(layout.remove)
        p.items.removeAll { gone.contains($0.id.uuidString) }
        var middle = P2(0, 0)
        for c in corners { middle += c }
        if !corners.isEmpty { middle /= Double(corners.count) }

        func fitted(_ wall: Int, _ offset: Double, _ width: Double) -> Double {
            max(0, min(offset, wallLength(wall) - width))
        }
        for a in layout.items {
            let onWall = a.wall >= 0 && a.wall < wallCount
            if let i = p.items.firstIndex(where: { $0.id.uuidString == a.id }) {
                // A corner cabinet is made for its corner.
                if p.items[i].corner != nil { continue }
                if onWall {
                    p.items[i].wall = a.wall
                    p.items[i].offset = fitted(a.wall, a.offset, p.items[i].width)
                } else if p.items[i].wall != nil {
                    p.items[i].wall = nil
                    p.items[i].centre = middle
                }
            } else if a.id.isEmpty {
                var it = KItem(kind: KItemKind(rawValue: a.kind) ?? .other, wall: onWall ? a.wall : nil)
                if let real = products[a.sku] {
                    // A real product: its own size, name and store reference.
                    it = real
                    it.id = UUID()
                    it.wall = onWall ? a.wall : nil
                } else {
                    if a.width > 0 { it.width = a.width }
                    it.name = a.label
                }
                if onWall { it.offset = fitted(a.wall, a.offset, it.width) } else { it.centre = middle }
                p.items.append(it)
            }
        }
        return p
    }
}


// MARK: modern narrow bathroom (the reference design)

/// The result of fitting the modern narrow bathroom into a measured room.
struct ModernBathDesign {
    /// The room laid out in the design, as a new room. nil when it cannot be done sensibly.
    var plan: KitchenPlan?
    /// Why it cannot be done, in plain words. Empty when a plan is returned.
    var problem: String = ""
    /// What was done to make it fit, and anything tighter than recommended.
    var notes: [String] = []
}

extension KitchenPlan {
    /// Sizes used by the modern narrow bathroom, in mm.
    enum ModernBath {
        static let vanityDepth = 480.0
        static let vanityDepthMin = 400.0
        static let vanityWidth = 1000.0
        static let vanityWidthMin = 600.0
        /// In a short room that would otherwise be refused, the vanity may be this narrow.
        static let vanityWidthTight = 500.0
        static let vanityWidthMax = 1600.0
        /// Top of the floating vanity above the floor, and how far its underside floats.
        static let vanityTop = 850.0
        static let vanityFloat = 250.0
        static let toiletWidth = 380.0
        static let toiletDepth = 540.0
        static let toiletDepthMin = 500.0
        /// Wall-hung bowl: seat about 400 above the floor.
        static let toiletHeight = 400.0
        static let showerDepth = 1000.0
        static let showerHeight = 2000.0
        static let cabinetWidth = 400.0
        static let cabinetDepth = 350.0
        static let cabinetHeight = 2000.0
    }

    /// Lays out the modern narrow bathroom of the reference video in this
    /// room's measured size: a walk-in shower with a glass screen across the
    /// far end, and along one long wall a floating vanity near the door with
    /// a wall-hung toilet (concealed cistern) between it and the shower. A
    /// tall cabinet goes on the opposite wall when there is room for it.
    ///
    /// Walls, doors and windows stay as measured. Fixtures keep realistic
    /// sizes; only the vanity's width (and, in a narrow room, its depth and
    /// the toilet's depth) and the gaps change with the room. Doors, windows
    /// and the door swing are kept clear. When the room is too small for the
    /// design with the usual minimum clearances, no plan is returned and
    /// the problem says why.
    func modernNarrowBathroom(name: String? = nil) -> ModernBathDesign {
        typealias M = ModernBath
        var notes: [String] = []
        func fail(_ why: String) -> ModernBathDesign { ModernBathDesign(plan: nil, problem: why, notes: notes) }

        guard roomType == .bathroom else { return fail("This design is for a bathroom.") }
        guard closed, corners.count == 4, wallCount == 4 else {
            return fail("This design needs a closed room with four walls.")
        }
        for i in 0..<4 {
            guard let a = cornerAngle(i), abs(a - 90) <= 8 else {
                return fail("This design is laid out for a room with square corners.")
            }
        }

        // The door (or open passage) marks the entrance end. Without one, the
        // end opposite a window on a short wall is the entrance.
        let doors = openings.filter { ($0.kind == .door || $0.kind == .passage) && $0.wall >= 0 && $0.wall < 4 }
        let shortIs01 = wallLength(0) + wallLength(2) <= wallLength(1) + wallLength(3)
        let shortWalls = shortIs01 ? [0, 2] : [1, 3]
        // A door in a long wall: the entrance end is the short wall nearest to it.
        func nearestShortWall(to o: KOpening) -> Int {
            guard let fp = footprintOf(o) else { return shortWalls[0] }
            let mid = (fp.a + fp.b) / 2
            return shortWalls.min { distanceFromWall(mid, $0) < distanceFromWall(mid, $1) } ?? shortWalls[0]
        }
        var entrance: Int
        if let d = doors.first(where: { shortWalls.contains($0.wall) }) {
            entrance = d.wall
        } else if let d = doors.first {
            entrance = nearestShortWall(to: d)
        } else if let w = openings.first(where: { $0.kind == .window && shortWalls.contains($0.wall) }) {
            entrance = (w.wall + 2) % 4
        } else {
            entrance = shortWalls[0]
        }
        let showerWall = (entrance + 2) % 4
        if doors.contains(where: { $0.wall == showerWall }) {
            return fail("There is a door on the wall opposite the entrance, where this design puts the shower.")
        }
        let length = (wallLength((entrance + 1) % 4) + wallLength((entrance + 3) % 4)) / 2
        let width = (wallLength(entrance) + wallLength(showerWall)) / 2

        // Shower across the far end.
        var showerDepth = length < 3300 ? 900.0 : M.showerDepth
        var showerHeight = min(M.showerHeight, ceiling)
        // The window in the video is on the shower's end wall, above the screen.
        for o in openings where o.wall == showerWall && o.kind == .window && o.sill < showerHeight {
            if o.sill >= 1000 {
                showerHeight = o.sill
                notes.append("The shower screen stops at the window sill, \(cmText(o.sill)) above the floor, so it does not cover the window.")
            }
        }

        // Depth of fixtures on a side wall, kept so the clear floor in front
        // of them is at least the usual minimum.
        var vanityDepth = M.vanityDepth
        if width - vanityDepth < KRule.fixtureFrontMin { vanityDepth = max(M.vanityDepthMin, width - KRule.fixtureFrontMin) }
        var toiletDepth = M.toiletDepth
        if width - toiletDepth < KRule.fixtureFrontMin { toiletDepth = max(M.toiletDepthMin, width - KRule.fixtureFrontMin) }
        if width - toiletDepth < KRule.fixtureFrontMin - 0.5 || width - vanityDepth < KRule.fixtureFrontMin - 0.5 {
            return fail("The room is \(cmText(width)) wide. With the toilet and vanity, less than \(cmText(KRule.fixtureFrontMin)) would be left in front of them, so it is too narrow for this design.")
        }
        if width < KRule.showerMin {
            return fail("The room is \(cmText(width)) wide, narrower than the \(cmText(KRule.showerMin)) minimum for a shower.")
        }
        if vanityDepth < M.vanityDepth { notes.append("The vanity is \(cmText(vanityDepth)) deep instead of \(cmText(M.vanityDepth)) because the room is narrow.") }
        if toiletDepth < M.toiletDepth { notes.append("The toilet reaches \(cmText(toiletDepth)) from the wall instead of \(cmText(M.toiletDepth)) because the room is narrow.") }

        // Try each long wall for the vanity and toilet; keep the one with fewer problems.
        var best: (plan: KitchenPlan, notes: [String], score: Int)?
        var lastProblem = ""
        for side in [(entrance + 1) % 4, (entrance + 3) % 4] {
            let len = wallLength(side)
            let f = frame(side)
            let leftIsEntrance = neighbour(of: side, atLeft: true)?.wall == entrance
            func offset(fromEntrance a: Double, width w: Double) -> Double { leftIsEntrance ? a : len - a - w }
            func fromEntrance(_ o: KOpening) -> (Double, Double) {
                let a = leftIsEntrance ? o.offset : len - o.offset - o.width
                return (a, a + o.width)
            }

            // Spans along the wall, from the entrance end, that a fixture must keep off.
            var blocked: [(Double, Double)] = []
            var windowSpans: [(Double, Double, Double)] = []
            for o in openings where o.wall == side {
                let (a, b) = fromEntrance(o)
                if o.kind == .window { windowSpans.append((a, b, o.sill)) } else { blocked.append((a - 20, b + 20)) }
            }
            // A door on the entrance wall sweeps a square into the room; keep it clear on this side.
            for d in doors where d.wall == entrance && d.kind == .door {
                let swing = doorSwing(d)
                if swing.contains(where: { abs(f.out($0)) < 1 && f.along($0) > -1 && f.along($0) < len + 1 }) {
                    let reach = swing.map { distanceFromWall($0, entrance) }.max() ?? 0
                    blocked.append((-1, reach))
                }
            }
            let start = max(0, blocked.filter { $0.0 <= 0 }.map { $0.1 }.max() ?? 0)
            var vanityMin = M.vanityWidthMin

            let sideGapMin = KRule.toiletSideMin - M.toiletWidth / 2
            let sideGapGood = KRule.toiletSideGood - M.toiletWidth / 2
            let comfort = sideGapGood + 150
            // The toilet stands in front of the glass screen, so the gap between
            // them is also the clear floor in front of the shower.
            let showerGapMin = max(sideGapMin, KRule.fixtureFrontMin)
            // Not enough length: make the shower shallower, down to its minimum.
            var usable = len - showerDepth
            if usable - start - M.toiletWidth - sideGapMin - showerGapMin < M.vanityWidthMin - 0.5 {
                let missing = M.vanityWidthMin - (usable - start - M.toiletWidth - sideGapMin - showerGapMin)
                let reduced = max(KRule.showerMin, showerDepth - missing)
                if reduced < showerDepth - 0.5 {
                    notes.append("The shower is \(cmText(reduced)) deep instead of \(cmText(showerDepth)) because the room is short.")
                    showerDepth = reduced
                }
            }
            usable = len - showerDepth
            // Still short: a vanity down to 50 cm, rather than refusing the room.
            let roomForVanity = usable - start - M.toiletWidth - sideGapMin - showerGapMin
            if roomForVanity < M.vanityWidthMin - 0.5 && roomForVanity >= M.vanityWidthTight - 0.5 { vanityMin = M.vanityWidthTight }
            if usable - start - M.toiletWidth - sideGapMin - showerGapMin < vanityMin - 0.5 {
                lastProblem = "The room is \(cmText(length)) long. After the shower, there is not enough length for the vanity, the toilet and the space beside the toilet, so it is too short for this design."
                continue
            }
            var vanityWidth = min(M.vanityWidth, max(vanityMin, usable - start - M.toiletWidth - 2 * comfort))
            let spare = usable - start - vanityWidth - M.toiletWidth
            var gap2 = max(showerGapMin, min(comfort, spare / 2))
            var gap1 = spare - gap2
            if gap1 < sideGapMin { gap1 = sideGapMin; gap2 = spare - gap1 }
            if gap2 < showerGapMin - 0.5 {
                // Give the shower its clear floor by narrowing the vanity.
                let lack = showerGapMin - gap2
                if (vanityWidth - lack) >= vanityMin { vanityWidth -= lack; gap2 += lack } 
            }
            if gap1 > comfort && gap2 > comfort {
                // Never take the gap in front of the shower below its minimum.
                let grow = min(min(gap1 - comfort, gap2 - max(comfort, showerGapMin)), (M.vanityWidthMax - vanityWidth) / 2)
                if grow > 0 { vanityWidth += 2 * grow; gap1 -= grow; gap2 -= grow }
            }

            // In the reference video the toilet stands right beside the vanity, and the
            // spare length stays open between the toilet and the shower screen.
            let spareNow = usable - start - vanityWidth - M.toiletWidth
            if gap1 > sideGapGood, spareNow - sideGapGood >= showerGapMin - 0.5 {
                gap1 = sideGapGood
                gap2 = spareNow - gap1
            }

            var vanityStart = start
            var toiletStart = vanityStart + vanityWidth + gap1
            // The mirror drawn above the vanity reaches well above its top, so the
            // vanity keeps its mirror clear of a window, not only the vanity itself.
            var probe = KItem(kind: .vanity, wall: side)
            probe.mount = M.vanityFloat
            probe.height = M.vanityTop - M.vanityFloat
            let vanityClearTop = max(M.vanityTop, vanityMirrorHeights(probe)?.top ?? M.vanityTop)
            func hits(_ a: Double, _ b: Double, top: Double) -> Bool {
                if blocked.contains(where: { a < $0.1 - 0.5 && $0.0 < b - 0.5 }) { return true }
                return windowSpans.contains { a < $0.1 - 0.5 && $0.0 < b - 0.5 && $0.2 < top - 5 }
            }
            var moved = false
            for _ in 0..<40 {
                let vHit = hits(vanityStart, vanityStart + vanityWidth, top: vanityClearTop)
                let tHit = hits(toiletStart, toiletStart + M.toiletWidth, top: M.toiletHeight)
                if !vHit && !tHit { break }
                if gap2 - 25 >= showerGapMin - 0.5 {
                    vanityStart += 25; toiletStart += 25; gap2 -= 25
                } else if vanityWidth - 25 >= vanityMin {
                    vanityWidth -= 25; vanityStart += 25
                } else { break }
                moved = true
            }
            if hits(vanityStart, vanityStart + vanityWidth, top: vanityClearTop) || hits(toiletStart, toiletStart + M.toiletWidth, top: M.toiletHeight) {
                lastProblem = "A door or window on wall \(side + 1) leaves no clear place for the vanity, its mirror and the toilet."
                continue
            }

            var p = self
            p.id = UUID()
            p.name = name ?? "\(self.name) · Modern narrow bathroom"
            p.createdAt = Date()
            p.pictures = nil
            p.items.removeAll { [.toilet, .vanity, .shower, .tub, .niche].contains($0.kind) }
            p.items.removeAll { $0.kind == .wallCabinet && $0.name == KitchenPlan.litCabinetName }
            p.modernBath = true

            var shower = KItem(kind: .shower, wall: showerWall)
            shower.name = "Walk-in shower with glass screen"
            shower.width = wallLength(showerWall)
            shower.depth = showerDepth
            shower.height = showerHeight
            p.items.append(shower)

            var vanity = KItem(kind: .vanity, wall: side)
            vanity.name = "Floating vanity"
            vanity.offset = offset(fromEntrance: vanityStart, width: vanityWidth)
            vanity.width = vanityWidth
            vanity.depth = vanityDepth
            vanity.mount = M.vanityFloat
            vanity.height = M.vanityTop - M.vanityFloat
            p.items.append(vanity)

            var toilet = KItem(kind: .toilet, wall: side)
            toilet.name = "Wall-hung toilet, concealed cistern"
            toilet.offset = offset(fromEntrance: toiletStart, width: M.toiletWidth)
            toilet.width = M.toiletWidth
            toilet.depth = toiletDepth
            toilet.height = M.toiletHeight
            p.items.append(toilet)

            var sideNotes = notes
            if vanityWidth < M.vanityWidthMin - 0.5 { sideNotes.append("The vanity is \(cmText(vanityWidth)) wide instead of at least \(cmText(M.vanityWidthMin)) because the room is short.") }
            if moved { sideNotes.append("The vanity and toilet were moved along wall \(side + 1) to keep a door or window clear.") }
            if start > 0 { sideNotes.append("The vanity starts \(cmText(start)) from the entrance end, clear of the door swing.") }

            // Tall cabinet on the opposite long wall, at the entrance end, if it
            // leaves the recommended clear floor in front of the vanity.
            let other = side == (entrance + 1) % 4 ? (entrance + 3) % 4 : (entrance + 1) % 4
            if width - vanityDepth - M.cabinetDepth >= KRule.walkway - 0.5,
               !p.items.contains(where: { $0.wall == other && $0.standsOnFloor }) {
                let otherLeftIsEntrance = neighbour(of: other, atLeft: true)?.wall == entrance
                let olen = wallLength(other)
                var cab = KItem(kind: .tall, wall: other)
                cab.name = "Tall cabinet"
                cab.width = M.cabinetWidth
                cab.depth = M.cabinetDepth
                cab.height = min(M.cabinetHeight, ceiling)
                cab.offset = otherLeftIsEntrance ? 0 : olen - cab.width
                let swingHit = doors.contains { d in d.kind == .door && d.wall == entrance && outlinesOverlap(doorSwing(d), p.footprint(cab)) }
                let openingHit = openings.contains { o in
                    o.wall == other && cab.offset < o.offset + o.width + 20 && o.offset - 20 < cab.offset + cab.width
                        && (o.kind != .window || o.sill < cab.top)
                }
                if !swingHit && !openingHit { p.items.append(cab) }
            }

            p.addModernBathDetails(vanityWall: side, otherWall: other, entrance: entrance)

            let found = p.issues()
            let score = found.filter { $0.level == .error }.count * 10 + found.filter { $0.level == .warning }.count
            if best == nil || score < best!.score { best = (p, sideNotes, score) }
        }
        guard let best else { return fail(lastProblem.isEmpty ? "This room is too small for this design." : lastProblem) }
        var result = ModernBathDesign(plan: best.plan, problem: "", notes: best.notes)
        if width < KRule.showerGood { result.notes.append("The shower is \(cmText(width)) wide; \(cmText(KRule.showerGood)) is recommended.") }
        if width - toiletDepth < KRule.fixtureFrontGood - 0.5 {
            result.notes.append("\(cmText(width - toiletDepth)) clear in front of the toilet; \(cmText(KRule.fixtureFrontGood)) is recommended.")
        }
        return result
    }

    /// The square a door sweeps if it opens into the room.
    func doorSwing(_ o: KOpening) -> [P2] {
        guard o.wall >= 0, o.wall < wallCount else { return [] }
        let f = frame(o.wall)
        return [f.point(o.offset, 0), f.point(o.offset + o.width, 0),
                f.point(o.offset + o.width, o.width), f.point(o.offset, o.width)]
    }

    /// Distance from a point to the line of a wall.
    func distanceFromWall(_ p: P2, _ wall: Int) -> Double {
        abs(frame(wall).out(p))
    }
}

extension KitchenPlan {
    static let litCabinetName = "Lit glass cabinet"
    /// Depth of the lit glass cabinet above the toilet, out from the wall.
    static let litCabinetDepth = 180.0

    /// Adds the modern bathroom's lit niches, and the lit glass cabinet above the
    /// toilet, as real items, where the 3D view used to draw them as decoration.
    /// A niche or cabinet is left out when a door or window is there or the shower
    /// glass would cut it.
    mutating func addModernBathDetails(vanityWall vw: Int, otherWall other: Int, entrance: Int) {
        guard let vanity = items.first(where: { $0.kind == .vanity && $0.wall == vw }),
              let toilet = items.first(where: { $0.kind == .toilet }),
              let shower = items.first(where: { $0.kind == .shower }), vw >= 0, vw < wallCount else { return }
        func span(_ it: KItem, on wall: Int) -> (Double, Double) {
            let xs = footprint(it).map { frame(wall).along($0) }
            return (xs.min() ?? 0, xs.max() ?? 0)
        }
        /// True when a door, passage or window takes up this part of the wall.
        func busy(_ wall: Int, _ a: Double, _ b: Double, bottom: Double, top: Double) -> Bool {
            openings.contains { o in
                o.wall == wall && a < o.offset + o.width + 30 && o.offset - 30 < b
                    && bottom < o.sill + o.height + 30 && o.sill - 30 < top
            }
        }
        func niche(wall: Int, offset: Double, top: Double, name: String) -> KItem {
            var n = KItem(kind: .niche, wall: wall, offset: offset)
            n.name = name
            n.height = top - n.mount
            return n
        }
        let len = wallLength(vw)
        let v = span(vanity, on: vw), t = span(toilet, on: vw)
        let entranceAtLeft = neighbour(of: vw, atLeft: true)?.wall == entrance
        let screen = span(shower, on: vw)
        let screenAt = showerGlassMeets(wall: vw) ?? (entranceAtLeft ? screen.0 : screen.1)
        let toiletFar = entranceAtLeft ? t.1 : t.0
        let vanityFar = entranceAtLeft ? v.1 : v.0
        let nicheTop = min(2200, ceiling - 150)

        // Lit glass cabinet above the toilet, beside the mirror.
        let cabW = 500.0, cabBottom = 1250.0, cabTop = min(2250, ceiling - 100)
        let cabA = entranceAtLeft ? vanityFar + 20 : vanityFar - 20 - cabW
        let cabB = cabA + cabW
        if cabTop > cabBottom + 300, cabA > 0, cabB < len, !busy(vw, cabA, cabB, bottom: cabBottom, top: cabTop),
           !wallSpanCrossesShowerGlass(wall: vw, a: cabA, b: cabB, depth: KitchenPlan.litCabinetDepth) {
            var cab = KItem(kind: .wallCabinet, wall: vw, offset: cabA)
            cab.name = KitchenPlan.litCabinetName
            cab.width = cabW
            cab.depth = KitchenPlan.litCabinetDepth
            cab.mount = cabBottom
            cab.height = cabTop - cabBottom
            items.append(cab)
        }

        // Lit niche on the vanity wall between the toilet and the shower screen.
        let gapA = min(toiletFar, screenAt), gapB = max(toiletFar, screenAt)
        if gapB - gapA >= 420, nicheTop > 900 + 300 {
            let mid = (gapA + gapB) / 2
            if !busy(vw, mid - 180, mid + 180, bottom: 900, top: nicheTop),
               !wallSpanCrossesShowerGlass(wall: vw, a: mid - 180, b: mid + 180, depth: KitchenPlan.nichePlanDepth) {
                items.append(niche(wall: vw, offset: mid - 180, top: nicheTop, name: "Lit niche"))
            }
        }

        // Lit niche in the shower, on the other long wall.
        guard other >= 0, other < wallCount else { return }
        let olen = wallLength(other)
        let oLeftIsEntrance = neighbour(of: other, atLeft: true)?.wall == entrance
        let nicheFrom = max(200, shower.depth / 2 - 180)
        let fromEnd = olen - nicheFrom - 360
        let nicheA = oLeftIsEntrance ? fromEnd : olen - fromEnd - 360
        if olen - shower.depth > 0, nicheTop > 900 + 300, !busy(other, nicheA, nicheA + 360, bottom: 900, top: nicheTop),
           !wallSpanCrossesShowerGlass(wall: other, a: nicheA, b: nicheA + 360, depth: KitchenPlan.nichePlanDepth) {
            items.append(niche(wall: other, offset: nicheA, top: nicheTop, name: "Lit niche in the shower"))
        }
    }

    /// The mirror above a vanity, unless a window is there (then it is not drawn).
    func vanityMirror(_ it: KItem) -> (bottom: Double, top: Double)? {
        guard let m = vanityMirrorHeights(it), let wall = it.wall else { return nil }
        let overWindow = openings.contains { o in
            o.kind == .window && o.wall == wall
                && it.offset < o.offset + o.width - 5 && o.offset < it.offset + it.width - 5
                && m.bottom < o.sill + o.height - 5 && o.sill < m.top - 5
        }
        return overWindow ? nil : m
    }
}

/// Heights above the floor of the mirror drawn above a vanity in the modern
/// bathroom look (see modernShape in Kitchen3D). nil when no mirror is drawn.
func vanityMirrorHeights(_ it: KItem) -> (bottom: Double, top: Double)? {
    guard it.kind == .vanity else { return nil }
    let mirrorBottom = it.height + 200
    let mirrorTop = min(it.height + 1150, 2050 - it.mount)
    guard mirrorTop > mirrorBottom + 200 else { return nil }
    return (it.mount + mirrorBottom, it.mount + mirrorTop)
}

extension KitchenPlan {
    /// The glass screen of a shower: the front edge of its footprint, from one end to the other.
    func showerGlass(_ shower: KItem) -> (a: P2, b: P2)? {
        guard shower.kind == .shower else { return nil }
        let fp = footprint(shower)
        guard fp.count == 4 else { return nil }
        return (fp[3], fp[2])
    }

    /// True when an outline is partly on the shower side of its glass screen and
    /// partly outside it, across the screen itself (not past one of its ends).
    func crossesShowerGlass(_ poly: [P2], of shower: KItem, slack: Double = 2) -> Bool {
        guard let g = showerGlass(shower), poly.count >= 3 else { return false }
        let d = g.b - g.a
        let len = simd_length(d)
        guard len > 1 else { return false }
        let u = d / len
        let n = P2(-u.y, u.x)
        var minS = Double.infinity, maxS = -Double.infinity
        var minT = Double.infinity, maxT = -Double.infinity
        for p in poly {
            let s = simd_dot(p - g.a, n), t = simd_dot(p - g.a, u)
            minS = min(minS, s); maxS = max(maxS, s)
            minT = min(minT, t); maxT = max(maxT, t)
        }
        return minS < -slack && maxS > slack && minT < len - slack && maxT > slack
    }

    /// True when something standing on a wall, from `a` to `b` along it and `depth`
    /// out from it, is cut by a shower's glass screen.
    func wallSpanCrossesShowerGlass(wall: Int, a: Double, b: Double, depth: Double) -> Bool {
        guard wall >= 0, wall < wallCount else { return false }
        let f = frame(wall)
        let rect = [f.point(a, -5), f.point(b, -5), f.point(b, depth), f.point(a, depth)]
        return items.contains { $0.kind == .shower && crossesShowerGlass(rect, of: $0) }
    }

    /// Where the glass screen of the shower meets a wall, as a distance along that
    /// wall. nil when the screen does not run into the wall (for example when it
    /// is parallel to it).
    func showerGlassMeets(wall: Int) -> Double? {
        guard wall >= 0, wall < wallCount, let shower = items.first(where: { $0.kind == .shower }),
              let g = showerGlass(shower) else { return nil }
        let f = frame(wall)
        let ta = f.along(g.a), tb = f.along(g.b)
        // The screen runs across the wall's direction: both ends land at the same place along it.
        guard abs(ta - tb) < 50 else { return nil }
        let oa = f.out(g.a), ob = f.out(g.b)
        // One end of the screen is on this wall (or the screen reaches it).
        guard min(abs(oa), abs(ob)) < 60 || (oa < 0) != (ob < 0) else { return nil }
        return (ta + tb) / 2
    }
}
