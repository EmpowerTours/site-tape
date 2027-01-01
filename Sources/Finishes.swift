import Foundation
import simd

// What a made-to-measure piece is made of and fitted with: boards, colours, the
// kind of door, handles, hinges, slides, worktop and feet. Every choice says who
// made it, so the workshop never takes the app's suggestion for the customer's
// word. No UIKit, so Tests/main.swift checks it.
//
// Nothing here is a store product or a price. The hinges are the only makers'
// models named, because their sheets give where to drill (read on Blum's own
// pages and data sheets, 31 December 2026).

/// Who decided something.
enum KBy: String, Codable {
    /// Nobody: what the app draws until somebody does.
    case usual
    /// Part of a look the app proposed and nobody has confirmed.
    case suggested
    /// The person picked it.
    case chosen
    /// Changed so that it can be built, because of another choice.
    case fitted

    var label: String {
        switch self {
        case .usual: return "Usual"
        case .suggested: return "Suggested"
        case .chosen: return "Your choice"
        case .fitted: return "Adjusted to fit"
        }
    }

    /// For the sheet.
    var nombre: String {
        switch self {
        case .usual: return "Valor usual, sin confirmar"
        case .suggested: return "Sugerido por la app, sin confirmar"
        case .chosen: return "Elegido por el cliente"
        case .fitted: return "Ajustado por la app para poder hacerlo"
        }
    }
}

// MARK: colours

enum KTone: String, Codable, CaseIterable, Identifiable {
    case white, ivory, sand, lightGrey, graphite, black, sage, forest, navy, terracotta
    case lightOak, greyAsh, walnut, pine, parota
    var id: String { rawValue }

    enum Family: String { case light, wood, colour }

    private var facts: (en: String, es: String, r: Double, g: Double, b: Double, family: Family) {
        switch self {
        case .white: return ("White", "blanco", 0.95, 0.95, 0.94, .light)
        case .ivory: return ("Ivory", "marfil", 0.92, 0.88, 0.79, .light)
        case .sand: return ("Sand", "arena", 0.80, 0.73, 0.63, .light)
        case .lightGrey: return ("Light grey", "gris claro", 0.76, 0.77, 0.77, .light)
        case .graphite: return ("Graphite", "grafito", 0.24, 0.25, 0.27, .colour)
        case .black: return ("Black", "negro", 0.09, 0.09, 0.09, .colour)
        case .sage: return ("Sage green", "verde salvia", 0.57, 0.64, 0.53, .colour)
        case .forest: return ("Forest green", "verde bosque", 0.18, 0.30, 0.24, .colour)
        case .navy: return ("Navy blue", "azul marino", 0.14, 0.21, 0.33, .colour)
        case .terracotta: return ("Terracotta", "terracota", 0.70, 0.40, 0.29, .colour)
        case .lightOak: return ("Light oak", "encino claro", 0.79, 0.65, 0.46, .wood)
        case .greyAsh: return ("Grey ash", "fresno gris", 0.60, 0.55, 0.48, .wood)
        case .walnut: return ("Walnut", "nogal", 0.42, 0.28, 0.19, .wood)
        case .pine: return ("Natural pine", "pino natural", 0.86, 0.70, 0.46, .wood)
        case .parota: return ("Parota", "parota", 0.52, 0.34, 0.20, .wood)
        }
    }

    var label: String { facts.en }
    var nombre: String { facts.es }
    var rgb: SIMD3<Double> { SIMD3(facts.r, facts.g, facts.b) }
    var family: Family { facts.family }
    var isWood: Bool { facts.family == .wood }
}

/// What a surface looks like in the 3D view.
struct KTint: Equatable, Hashable {
    enum Kind: String { case plain, wood, stone, veined, metal, glass }
    var r: Double
    var g: Double
    var b: Double
    var kind = Kind.plain
    /// Wood grain that runs up the piece, and not along it.
    var upright = true

    init(_ c: SIMD3<Double>, _ kind: Kind = .plain, upright: Bool = true) {
        r = c.x; g = c.y; b = c.z
        self.kind = kind
        self.upright = upright
    }

    init(_ tone: KTone, upright: Bool = true) { self.init(tone.rgb, tone.isWood ? .wood : .plain, upright: upright) }
}

// MARK: boards

enum KMaterial: String, Codable, CaseIterable, Identifiable {
    case melamine, lacquer, plywood, parota
    var id: String { rawValue }

    var label: String {
        switch self {
        case .melamine: return "Melamine board"
        case .lacquer: return "MDF, painted"
        case .plywood: return "Pine plywood, varnished"
        case .parota: return "Solid parota"
        }
    }

    /// As the cut list names it, before its thickness.
    var nombre: String {
        switch self {
        case .melamine: return "Melamina"
        case .lacquer: return "MDF"
        case .plywood: return "Triplay de pino"
        case .parota: return "Parota maciza"
        }
    }

    /// The thickness it is usually bought in for doors, in millimetres.
    var front: Double {
        switch self {
        case .melamine: return 16
        case .lacquer, .plywood: return 18
        case .parota: return 20
        }
    }

    /// For the box. Only these two make one.
    var box: Double { self == .plywood ? 18 : 16 }
    static let forBoxes: [KMaterial] = [.melamine, .plywood]

    /// kg per cubic metre, on the heavy side of what board makers and the literature give, for counting hinges:
    /// Arauco's MDF 18 mm 680 to 740, its pine plywood 18 mm 29 kg a sheet, parota 448 (dry, 20 samples).
    var density: Double {
        switch self {
        case .melamine, .lacquer: return 750
        case .plywood: return 580
        case .parota: return 520
        }
    }

    var tones: [KTone] {
        switch self {
        case .melamine: return [.white, .ivory, .sand, .lightGrey, .graphite, .black, .sage, .navy, .lightOak, .greyAsh, .walnut]
        case .lacquer: return [.white, .ivory, .sand, .lightGrey, .graphite, .black, .sage, .forest, .navy, .terracotta]
        case .plywood: return [.pine]
        case .parota: return [.parota]
        }
    }

    /// The doors it is made into. Painted MDF can be cut to any profile; melamine only comes flat; a solid wood
    /// panel moves with the weather, so parota is always held loose in a frame.
    var doors: [KDoorStyle] {
        switch self {
        case .melamine, .plywood: return [.flat]
        case .lacquer: return [.flat, .framed, .grooved, .glass]
        case .parota: return [.framed, .glass]
        }
    }
}

enum KDoorStyle: String, Codable, CaseIterable, Identifiable {
    case flat, framed, grooved, glass
    var id: String { rawValue }

    var label: String {
        switch self {
        case .flat: return "Flat"
        case .framed: return "Framed (shaker)"
        case .grooved: return "Upright grooves"
        case .glass: return "Glass in a frame"
        }
    }

    var nombre: String {
        switch self {
        case .flat: return "lisas"
        case .framed: return "con marco (shaker)"
        case .grooved: return "ranuradas"
        case .glass: return "con marco y vidrio"
        }
    }

    var hasFrame: Bool { self == .framed || self == .glass }

    /// How wide a frame's rails are. The hinge's 35 mm cup ends about 39 mm from the edge, so it stays inside one.
    static let rail = 65.0
    /// A narrow drawer front has room for less.
    static let drawerRail = 45.0
    /// How far the panel goes into the frame's groove, and the glass into its rebate.
    static let groove = 9.0
    static let panel = 6.0
    static let glassThick = 4.0
    /// Between two grooves of a grooved door, and how wide one is.
    static let grooveEvery = 50.0
    static let grooveWide = 4.0
    /// A frame smaller than this has no panel left to speak of.
    static let smallestFrame = 200.0
}

/// The edge banding of melamine.
enum KEdge: String, Codable, CaseIterable, Identifiable {
    case half, one, two
    var id: String { rawValue }
    var mm: Double { self == .half ? 0.5 : self == .one ? 1 : 2 }
    var label: String { self == .half ? "0.5 mm" : self == .one ? "1 mm" : "2 mm" }
}

// MARK: worktops

enum KTop: String, Codable, CaseIterable, Identifiable {
    case whiteQuartz, veinedQuartz, greyQuartz, blackGranite, beigeGranite, whiteMarble, blackMarble, concrete, steel, whiteLaminate, oakLaminate, oakBlock, parotaSlab
    var id: String { rawValue }

    enum Kind { case stone, marble, laminate, wood, steel, concrete }

    private var facts: (en: String, es: String, mm: Double, density: Double, kind: Kind, tint: KTint) {
        switch self {
        case .whiteQuartz: return ("White quartz", "Cuarzo blanco", 20, 2400, .stone, KTint(SIMD3(0.93, 0.93, 0.92), .stone))
        case .veinedQuartz: return ("White quartz, grey veins", "Cuarzo blanco con veta gris", 20, 2400, .stone, KTint(SIMD3(0.94, 0.94, 0.94), .veined))
        case .greyQuartz: return ("Grey quartz", "Cuarzo gris", 20, 2400, .stone, KTint(SIMD3(0.60, 0.61, 0.62), .stone))
        case .blackGranite: return ("Black granite", "Granito negro", 20, 2900, .stone, KTint(SIMD3(0.12, 0.12, 0.13), .stone))
        case .beigeGranite: return ("Beige granite", "Granito beige", 20, 2700, .stone, KTint(SIMD3(0.76, 0.68, 0.57), .stone))
        case .whiteMarble: return ("White marble, grey veins", "Mármol blanco con veta gris", 20, 2700, .marble, KTint(SIMD3(0.90, 0.89, 0.87), .veined))
        case .blackMarble: return ("Black marble, white veins", "Mármol negro con veta blanca", 20, 2700, .marble, KTint(SIMD3(0.13, 0.13, 0.14), .veined))
        case .concrete: return ("Polished concrete", "Concreto pulido", 50, 2400, .concrete, KTint(SIMD3(0.62, 0.61, 0.59), .stone))
        case .steel: return ("Stainless steel on board", "Acero inoxidable sobre tablero", 30, 900, .steel, KTint(SIMD3(0.74, 0.75, 0.76), .metal))
        case .whiteLaminate: return ("White laminate", "Laminado blanco sobre tablero", 30, 750, .laminate, KTint(SIMD3(0.95, 0.95, 0.94)))
        case .oakLaminate: return ("Oak laminate", "Laminado encino sobre tablero", 30, 750, .laminate, KTint(KTone.lightOak, upright: false))
        case .oakBlock: return ("Solid oak", "Encino macizo", 40, 750, .wood, KTint(SIMD3(0.76, 0.60, 0.40), .wood, upright: false))
        case .parotaSlab: return ("Parota slab", "Tablón de parota", 40, 520, .wood, KTint(KTone.parota, upright: false))
        }
    }

    var label: String { facts.en }
    var nombre: String { facts.es }
    /// The whole worktop's thickness when nobody has typed another.
    var thickness: Double { facts.mm }
    var density: Double { facts.density }
    var kind: Kind { facts.kind }
    var tint: KTint { facts.tint }
    /// Whether the edge of a hole cut in it can stay in the open, as under a sink hung from below.
    var takesUndermount: Bool { kind == .stone || kind == .marble || kind == .concrete }

    /// What it is like to live with, beside the choice.
    var care: String {
        switch kind {
        case .stone: return self == .blackGranite || self == .beigeGranite ? "Takes hot pans. Seal it once in a while." : "No sealing needed, but a hot pan can mark it: use a trivet."
        case .marble: return "Lemon, vinegar and wine leave dull marks on marble, and it needs sealing. Lovely away from the sink, hard work beside it."
        case .laminate: return "Light and the cheapest here. Water gets in at a bare cut edge, so the sink's hole has to be sealed."
        case .wood: return "Warm and easy to repair. It needs oil, and water must not stand on it."
        case .steel: return "Takes heat and water. It scratches, and the scratches blend in with time."
        case .concrete: return "Made on the spot, with no joints. Fine cracks are normal, and it needs sealing."
        }
    }

    /// What it changes on the workshop's sheet: the hole for the sink, the edge, and where two lengths meet.
    var sheetNotes: [String] {
        switch kind {
        case .stone, .marble:
            return ["La corta y la pule el marmolero con plantilla tomada sobre los gabinetes ya instalados y nivelados",
                    "Hueco de la tarja: con la plantilla de la pieza, esquinas redondeadas y canto pulido si queda a la vista",
                    "En el rincón van dos piezas: junta a tope, nunca sobre el hueco de la tarja ni de la parrilla",
                    "Los gabinetes llevan travesaños en todo el contorno: apoyarla completa, sin volar más de lo dibujado"]
                + (kind == .marble ? ["Sellar el mármol antes de usarlo: el limón y el vinagre lo manchan"] : [])
        case .concrete:
            return ["Se cuela en obra, en una sola pieza: prever cimbra, varilla y el hueco de la tarja antes de colar",
                    "Por su peso, que alguien calificado revise los gabinetes y el piso"]
        case .laminate:
            return ["En el rincón, las dos piezas se unen con tornillos de cubierta por abajo y la junta se sella",
                    "Sellar con silicón todo el canto del hueco de la tarja: el tablero no debe quedar expuesto al agua",
                    "Tarja de sobreponer: el canto cortado no puede quedar a la vista"]
        case .wood:
            return ["Fijarla con ranuras, no con tornillos firmes: la madera se mueve a lo ancho",
                    "Aceite o barniz por las dos caras y en el canto del hueco de la tarja antes de montarla",
                    "En el rincón, junta a tope con tornillos de cubierta por abajo"]
        case .steel:
            return ["Lámina doblada sobre tablero, con el hueco de la tarja cortado antes de doblar",
                    "En el rincón, soldada y pulida, o junta a tope a la vista"]
        }
    }
    /// What a desk's or a table's top is made of besides the doors' own board.
    static let forTables: [KTop] = [.whiteLaminate, .oakLaminate, .oakBlock, .parotaSlab]
}

// MARK: handles

enum KMetal: String, Codable, CaseIterable, Identifiable {
    case steel, chrome, darkGrey, black, brass, bronze
    var id: String { rawValue }

    var label: String {
        switch self {
        case .steel: return "Brushed steel"
        case .chrome: return "Chrome"
        case .black: return "Matt black"
        case .darkGrey: return "Dark gray"
        case .brass: return "Brass"
        case .bronze: return "Old bronze"
        }
    }

    var nombre: String {
        switch self {
        case .steel: return "acero cepillado"
        case .chrome: return "cromo"
        case .black: return "negro mate"
        case .darkGrey: return "gris oscuro"
        case .brass: return "latón"
        case .bronze: return "bronce viejo"
        }
    }

    var tint: KTint {
        switch self {
        case .steel: return KTint(SIMD3(0.66, 0.67, 0.68), .metal)
        case .chrome: return KTint(SIMD3(0.84, 0.84, 0.85), .metal)
        case .black: return KTint(SIMD3(0.07, 0.07, 0.07))
        case .darkGrey: return KTint(SIMD3(0.25, 0.26, 0.28), .metal)
        case .brass: return KTint(SIMD3(0.80, 0.63, 0.30), .metal)
        case .bronze: return KTint(SIMD3(0.36, 0.25, 0.17), .metal)
        }
    }
}

enum KHandleStyle: String, Codable, CaseIterable, Identifiable {
    case bar, knob, cup, edge, none
    var id: String { rawValue }

    var label: String {
        switch self {
        case .bar: return "Bar"
        case .knob: return "Knob"
        case .cup: return "Cup on drawers, knob on doors"
        case .edge: return "Edge profile"
        case .none: return "None, push to open"
        }
    }

    /// How far it stands out of the door.
    var reach: Double {
        switch self {
        case .bar: return 35
        case .knob: return 28
        case .cup: return 28
        case .edge: return 18
        case .none: return 0
        }
    }

    /// Between a bar's two screws, as bars are sold. Over all it is longer: 190 mm for 128 on the ones Home Depot México sells.
    static let barHoles = [128.0, 160, 192, 320]
    static let barPast = 62.0
    static let knobAcross = 30.0
    static let cupLong = 96.0
    static let cupHigh = 38.0
    static let edgeLong = 150.0
}

// MARK: hinges and slides

enum KHinge: String, Codable, CaseIterable, Identifiable {
    case soft, plain, wide, push
    var id: String { rawValue }

    var label: String {
        switch self {
        case .soft: return "Concealed, soft close, 110°"
        case .plain: return "Concealed, with a spring, 110°"
        case .wide: return "Concealed, soft close, opens 155°"
        case .push: return "Concealed, no spring, for push to open"
        }
    }

    var about: String {
        switch self {
        case .soft: return "The door brakes by itself for the last few centimetres."
        case .plain: return "The simplest one. It snaps shut."
        case .wide: return "The door clears the inside completely, so a drawer behind it can come out."
        case .push: return "A latch behind the door pushes it open. A hinge with a spring would hold it shut."
        }
    }

    /// Blum's numbers for a door that covers the whole side, and half of it.
    func model(half: Bool) -> String {
        switch self {
        case .soft: return half ? "71B3650" : "71B3550"
        case .plain: return half ? "71T3650" : "71T3550"
        case .wide: return half ? "71B7650" : "71B7550"
        case .push: return half ? "70T3650.TL" : "70T3550.TL"
        }
    }

    var opens: Int { self == .wide ? 155 : 110 }
    /// How deep the cup is drilled.
    var cup: Double { self == .wide ? 11.7 : 13 }
    /// The least and the most their sheets leave between the cup and the door's edge.
    var edge: ClosedRange<Double> { self == .wide ? 3...8 : 3...7 }

    /// The line for the hardware list.
    func name(half: Bool, chosen: Bool = false) -> String {
        let how: String
        switch self {
        case .soft, .wide: how = "cierre suave"
        case .plain: how = "con resorte"
        case .push: how = "sin resorte, para abrir al empujar"
        }
        return "Bisagra de cazoleta 35 mm, \(half ? "semicurva (media cubierta)" : "recta (cubierta total)"), \(opens)°, \(how). \(chosen ? "Elegida" : "Sugerida"): Blum \(model(half: half)) o equivalente"
    }

    /// The fronts it can be screwed to. Under 16 mm less than 3 mm of door is left behind the cup; over 24 mm a door
    /// this close to its neighbour no longer turns past it.
    static let thinnest = 16.0
    static let thickest = 24.0
}

enum KSlide: String, Codable, CaseIterable, Identifiable {
    case full, soft, push
    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "Full extension"
        case .soft: return "Full extension, soft close"
        case .push: return "Full extension, push to open"
        }
    }

    var nombre: String {
        switch self {
        case .full: return "Par de correderas telescópicas de extensión total"
        case .soft: return "Par de correderas telescópicas de extensión total y cierre suave"
        case .push: return "Par de correderas telescópicas de extensión total que abren al empujar"
        }
    }
}

enum KFeet: String, Codable, CaseIterable, Identifiable {
    case kick, legs
    var id: String { rawValue }
    var label: String { self == .kick ? "Toe kick" : "Legs in sight" }
    static let legHeight = 120.0
}

// MARK: what was chosen

/// Everything a person, or a suggested look, can decide. nil is "not decided here".
struct KChoices: Codable, Equatable {
    var frontMaterial: KMaterial?
    var frontTone: KTone?
    var door: KDoorStyle?
    /// Door board, when somebody typed it.
    var frontMM: Double?
    var boxMaterial: KMaterial?
    var boxTone: KTone?
    var boxMM: Double?
    var edge: KEdge?
    var handle: KHandleStyle?
    /// Between a bar's screws.
    var barHoles: Double?
    var metal: KMetal?
    var hinge: KHinge?
    /// A hinge, a handle or a worktop picked from a shop. It counts while the kind it stands for is still the one chosen.
    /// Kept together and off to the side: with a dozen sizes each, they would make every copy of a plan heavy.
    private var shop: [String: KShopPart] = [:]
    var hingePart: KShopPart? { get { shop["hinge"] } set { shop["hinge"] = newValue } }
    var hingeHalfPart: KShopPart? { get { shop["half"] } set { shop["half"] = newValue } }
    var handlePart: KShopPart? { get { shop["handle"] } set { shop["handle"] = newValue } }
    var topPart: KShopPart? { get { shop["top"] } set { shop["top"] = newValue } }
    var slide: KSlide?
    var top: KTop?
    var topMM: Double?
    var feet: KFeet?

    init() {}

    /// A word this version does not know loses only itself.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        frontMaterial = read(.frontMaterial); frontTone = read(.frontTone); door = read(.door); frontMM = read(.frontMM)
        boxMaterial = read(.boxMaterial); boxTone = read(.boxTone); boxMM = read(.boxMM); edge = read(.edge)
        handle = read(.handle); barHoles = read(.barHoles); metal = read(.metal)
        hinge = read(.hinge); shop = read(.shop) ?? [:]; slide = read(.slide)
        top = read(.top); topMM = read(.topMM); feet = read(.feet)
    }

    var isEmpty: Bool { self == KChoices() }

    /// This one's choices, and the other's where this one has none.
    func over(_ other: KChoices) -> KChoices {
        var out = self
        out.frontMaterial = frontMaterial ?? other.frontMaterial
        out.frontTone = frontTone ?? other.frontTone
        out.door = door ?? other.door
        out.frontMM = frontMM ?? other.frontMM
        out.boxMaterial = boxMaterial ?? other.boxMaterial
        out.boxTone = boxTone ?? other.boxTone
        out.boxMM = boxMM ?? other.boxMM
        out.edge = edge ?? other.edge
        out.handle = handle ?? other.handle
        out.barHoles = barHoles ?? other.barHoles
        out.metal = metal ?? other.metal
        out.hinge = hinge ?? other.hinge
        out.hingePart = hingePart ?? other.hingePart
        out.hingeHalfPart = hingeHalfPart ?? other.hingeHalfPart
        out.handlePart = handlePart ?? other.handlePart
        out.topPart = topPart ?? other.topPart
        out.slide = slide ?? other.slide
        out.top = top ?? other.top
        out.topMM = topMM ?? other.topMM
        out.feet = feet ?? other.feet
        return out
    }
}

/// A look the app proposed, as it was put on the room.
struct KRoomLook: Codable, Equatable, Identifiable {
    enum Author: String, Codable {
        /// The app's own set of looks, matched by rules.
        case rules
        /// Apple's model on the phone, from the person's own words.
        case phone
    }
    var id: String
    var name: String
    var nombre: String
    /// Why it suits this room.
    var why: String
    var choices: KChoices
    var author = Author.rules
}

/// One thing that was decided, and by whom.
struct KDecision<Value: Equatable>: Equatable {
    var value: Value
    var by: KBy
    init(_ value: Value, _ by: KBy = .usual) {
        self.value = value
        self.by = by
    }
}

/// Every choice for one piece, settled so that it can be built.
struct KFinishing: Equatable {
    var frontMaterial = KDecision(KMaterial.lacquer)
    /// nil while nobody has said a colour.
    var frontTone = KDecision<KTone?>(nil)
    var door = KDecision(KDoorStyle.flat)
    var boxMaterial = KDecision(KMaterial.melamine)
    var boxTone = KDecision<KTone?>(nil)
    var edge = KDecision<KEdge?>(nil)
    var handle = KDecision(KHandleStyle.bar)
    var barHoles = KDecision(128.0)
    var metal = KDecision<KMetal?>(nil)
    var hinge = KDecision(KHinge.soft)
    /// Parts from a shop that are in use, for a full and for a half overlay door.
    var hingeParts: (full: KShopPart?, half: KShopPart?) { (fullPart, halfPart) }
    private var shop: [String: KShopPart] = [:]
    private var fullPart: KShopPart? { get { shop["hinge"] } set { shop["hinge"] = newValue } }
    private var halfPart: KShopPart? { get { shop["half"] } set { shop["half"] = newValue } }
    private(set) var handlePart: KShopPart? { get { shop["handle"] } set { shop["handle"] = newValue } }
    private(set) var topPart: KShopPart? { get { shop["top"] } set { shop["top"] = newValue } }
    var slide = KDecision(KSlide.full)
    var top = KDecision<KTop?>(nil)
    var feet = KDecision(KFeet.kick)
    /// Board thicknesses nobody typed follow the material, once one is decided.
    var frontMM: Double?
    var boxMM: Double?
    var topMM: Double?
    /// What was changed to make it possible, for the app.
    var fitted: [String] = []

    /// How long a bar handle is, end to end.
    var barLong: Double { handlePart?.long ?? barHoles.value + KHandleStyle.barPast }
}

extension KFinishing {
    /// `layers` go from the most particular to the most general: this piece's own, the room's, the look's.
    init(_ layers: [(choices: KChoices, by: KBy)], kind: KItemKind) {
        func pick<T: Equatable>(_ key: KeyPath<KChoices, T?>, _ usual: T) -> KDecision<T> {
            for layer in layers { if let v = layer.choices[keyPath: key] { return KDecision(v, layer.by) } }
            return KDecision(usual)
        }
        func maybe<T: Equatable>(_ key: KeyPath<KChoices, T?>) -> KDecision<T?> {
            for layer in layers { if let v = layer.choices[keyPath: key] { return KDecision(v, layer.by) } }
            return KDecision(nil)
        }
        frontMaterial = pick(\.frontMaterial, .lacquer)
        frontTone = maybe(\.frontTone)
        door = pick(\.door, .flat)
        boxMaterial = pick(\.boxMaterial, .melamine)
        boxTone = maybe(\.boxTone)
        edge = maybe(\.edge)
        handle = pick(\.handle, .bar)
        barHoles = pick(\.barHoles, 128)
        metal = maybe(\.metal)
        hinge = pick(\.hinge, .soft)
        slide = pick(\.slide, .full)
        top = maybe(\.top)
        feet = pick(\.feet, kind == .media ? .legs : .kick)

        // What does not go together. The person's own word stands against a suggestion, and the board against what it is cut into.
        if !KMaterial.forBoxes.contains(boxMaterial.value) {
            boxMaterial = KDecision(.melamine, .fitted)
            fitted.append("The box is melamine: \(pick(\.boxMaterial, .melamine).value.label.lowercased()) is for doors.")
        }
        func rank(_ by: KBy) -> Int { by == .chosen ? 2 : by == .suggested ? 1 : 0 }
        if let tone = frontTone.value, !frontMaterial.value.tones.contains(tone) {
            let makers = KMaterial.allCases.filter { $0.tones.contains(tone) }
            if rank(frontTone.by) > rank(frontMaterial.by), let other = makers.first(where: { $0.doors.contains(door.value) }) ?? makers.first {
                // Nobody asked for this material: the colour decides.
                fitted.append("Fronts are \(other.label.lowercased()), because \(tone.label.lowercased()) does not come in \(frontMaterial.value.label.lowercased()).")
                frontMaterial = KDecision(other, .fitted)
            } else {
                let only = frontMaterial.value.tones
                fitted.append("\(frontMaterial.value.label) does not come in \(tone.label.lowercased()).")
                frontTone = only.count == 1 ? KDecision(only[0], .fitted) : KDecision(nil)
            }
        } else if frontTone.value == nil, frontMaterial.value.tones.count == 1 {
            frontTone = KDecision(frontMaterial.value.tones[0], frontMaterial.by)
        }
        if !frontMaterial.value.doors.contains(door.value) {
            let was = door.value
            if rank(door.by) > rank(frontMaterial.by), let other = KMaterial.allCases.first(where: { m in
                m.doors.contains(was) && (frontTone.value.map { m.tones.contains($0) } ?? true)
            }) {
                fitted.append("Fronts are \(other.label.lowercased()), because \(was.label.lowercased()) doors are not made of \(frontMaterial.value.label.lowercased()).")
                frontMaterial = KDecision(other, .fitted)
            } else {
                door = KDecision(frontMaterial.value.doors[0], door.by == .usual ? .usual : .fitted)
                if door.by == .fitted { fitted.append("\(frontMaterial.value.label) doors are made \(door.value.label.lowercased()), not \(was.label.lowercased()).") }
            }
        }
        if let tone = boxTone.value, !boxMaterial.value.tones.contains(tone) {
            let only = boxMaterial.value.tones
            fitted.append("The box does not come in \(tone.label.lowercased()).")
            boxTone = only.count == 1 ? KDecision(only[0], .fitted) : KDecision(nil)
        } else if boxTone.value == nil, boxMaterial.value.tones.count == 1 {
            boxTone = KDecision(boxMaterial.value.tones[0], boxMaterial.by)
        }
        // Without a handle the door has to push itself open, and only a hinge with no spring lets it.
        if handle.value == .none {
            if hinge.value != .push {
                if hinge.by == .chosen { fitted.append("Push to open needs hinges without a spring.") }
                hinge = KDecision(.push, hinge.by == .usual ? handle.by : .fitted)
            }
            slide = KDecision(.push, slide.value == .push ? slide.by : slide.by == .usual ? handle.by : .fitted)
        } else {
            if hinge.value == .push {
                if hinge.by == .chosen { fitted.append("A door with a handle and no spring would not stay shut.") }
                hinge = KDecision(.soft, .fitted)
            }
            if slide.value == .push { slide = KDecision(.soft, .fitted) }
        }
        // A shop's part counts while what it is agrees with what was chosen, here or for the room.
        handlePart = maybe(\.handlePart).value.flatMap { p in
            (p.style ?? .bar) == handle.value && (p.holes == nil || handle.value != .bar || p.holes == barHoles.value) && (p.metal == nil || p.metal == metal.value) ? p : nil
        }
        fullPart = maybe(\.hingePart).value.flatMap { $0.hinge == hinge.value ? $0 : nil }
        halfPart = maybe(\.hingeHalfPart).value.flatMap { $0.hinge == hinge.value ? $0 : nil }
        if handle.value == .none, maybe(\.hingePart).value != nil || maybe(\.hingeHalfPart).value != nil {
            fitted.append("The shop's hinge has a spring, and push to open needs one without.")
        }
        if !KHandleStyle.barHoles.contains(barHoles.value), handlePart == nil { barHoles = KDecision(128) }
        if kind == .desk, let t = top.value, !KTop.forTables.contains(t) { top = KDecision(nil) }
        topPart = maybe(\.topPart).value.flatMap { $0.look == nil || $0.look == top.value ? $0 : nil }
        if !kind.canHaveLegs { feet = KDecision(.kick) }

        // Thicknesses: typed, or the material's own once somebody has decided it.
        func typed(_ key: KeyPath<KChoices, Double?>) -> Double? { layers.lazy.compactMap { $0.choices[keyPath: key] }.first }
        frontMM = typed(\.frontMM) ?? (frontMaterial.by == .usual ? nil : frontMaterial.value.front)
        boxMM = typed(\.boxMM) ?? (boxMaterial.by == .usual ? nil : boxMaterial.value.box)
        topMM = typed(\.topMM) ?? top.value?.thickness
    }

    /// As the cut list writes a board: "Melamina blanco 1.6".
    func material(_ board: KPanel.Board, thick: Double) -> String {
        let size = tallerCm(thick)
        switch board {
        case .carcass, .thick: return [boxMaterial.value.nombre, size, boxTone.value.flatMap { boxMaterial.value.tones.count > 1 ? $0.nombre : nil }].compactMap { $0 }.joined(separator: " ")
        case .front: return [frontMaterial.value.nombre, size, frontTone.value.flatMap { frontMaterial.value.tones.count > 1 ? $0.nombre : nil }].compactMap { $0 }.joined(separator: " ")
        case .back: return "MDF \(size)"
        case .panel: return [frontMaterial.value.nombre, size, frontTone.value.flatMap { frontMaterial.value.tones.count > 1 ? $0.nombre : nil }].compactMap { $0 }.joined(separator: " ")
        case .glass: return "Vidrio templado \(size)"
        case .top: return [top.value?.nombre ?? frontMaterial.value.nombre, size].joined(separator: " ")
        case .wood: return "\(frontMaterial.value == .parota ? "Parota" : "Madera") maciza \(size)"
        }
    }

    /// kg per cubic metre.
    func density(_ board: KPanel.Board) -> Double {
        switch board {
        case .carcass, .thick: return boxMaterial.value.density
        case .front, .panel: return frontMaterial.value.density
        case .back: return 800
        case .glass: return 2500
        case .top: return top.value?.density ?? frontMaterial.value.density
        case .wood: return 650
        }
    }

    /// Whether edges are banded: a painted or a solid board has none to cover.
    func edges(_ board: KPanel.Board, _ which: String) -> String {
        guard !which.isEmpty else { return which }
        switch board {
        case .front, .panel:
            guard frontMaterial.value == .melamine else { return frontMaterial.by == .usual && frontTone.value == nil ? which : frontMaterial.value == .lacquer ? "pintados" : "barnizados" }
        case .carcass, .thick: break
        case .top, .wood: return "barnizados"
        case .back, .glass: return which
        }
        return edge.value.map { "\(which), \($0.mm == 0.5 ? "0.5" : "\(Int($0.mm))") mm" } ?? which
    }

    /// The colours the 3D view draws with. nil keeps the plain colours of something nobody has decided.
    var frontTint: KTint? { frontTone.value.map { KTint($0) } }
    var boxTint: KTint? { boxTone.value.map { KTint($0) } }
    var topTint: KTint? { top.value?.tint }
    var metalTint: KTint? { metal.value?.tint }

    /// Whether anything at all comes from a look nobody has confirmed.
    var hasSuggestions: Bool {
        [frontMaterial.by, frontTone.by, door.by, boxMaterial.by, boxTone.by, edge.by, handle.by, barHoles.by, metal.by, hinge.by, slide.by, top.by, feet.by].contains(.suggested)
    }
}

// MARK: in the room

extension KItemKind {
    /// Whether it can stand on legs in sight.
    var canHaveLegs: Bool { [.media, .shelving, .vanity].contains(self) }
    /// Pieces of furniture that are no kitchen or bathroom cabinet.
    var isFurniture: Bool { [.closet, .shelving, .desk, .media].contains(self) }
}

extension KitchenPlan {
    /// What was typed for the room before there were finishes: handles there count as chosen.
    private var typedStyle: KChoices {
        var c = KChoices()
        guard let old = cabinets else { return c }
        let usual = KCabinetStyle()
        if old.handle != usual.handle { c.handle = old.handle }
        if old.board != usual.board { c.boxMM = old.board }
        if old.front != usual.front { c.frontMM = old.front }
        if old.worktop != usual.worktop { c.topMM = old.worktop }
        return c
    }

    private var roomLayers: [(choices: KChoices, by: KBy)] {
        var out: [(choices: KChoices, by: KBy)] = []
        if let picks { out.append((picks, .chosen)) }
        out.append((typedStyle, .chosen))
        if let look { out.append((look.choices, .suggested)) }
        return out
    }

    /// Everything decided for one piece, and by whom.
    func finishing(_ it: KItem) -> KFinishing {
        KFinishing((it.picks.map { [(choices: $0, by: KBy.chosen)] } ?? []) + roomLayers, kind: it.kind)
    }

    /// The same for the room as a whole.
    var roomFinishing: KFinishing { KFinishing(roomLayers, kind: .base) }

    private func style(_ f: KFinishing) -> KCabinetStyle {
        var s = cabinets ?? KCabinetStyle()
        if let mm = f.boxMM { s.board = mm }
        if let mm = f.frontMM { s.front = mm }
        if let mm = f.topMM { s.worktop = mm }
        s.handle = f.handle.value
        s.finish = f
        return s
    }

    /// How one piece is built: the room's sizes with this piece's boards and hardware.
    func cabinetStyle(for it: KItem) -> KCabinetStyle {
        let f = finishing(it)
        var s = style(f)
        // One worktop runs over them all.
        if it.kind.hasCounter { s.worktop = cabinetStyle.worktop }
        if f.feet.value == .legs, s.kickHeight == KCabinetStyle().kickHeight { s.kickHeight = KFeet.legHeight }
        return s
    }

    var cabinetStyle: KCabinetStyle { style(roomFinishing) }

    /// Puts a proposed look on the whole room. The room's own choices give way, what was chosen for one piece stays.
    mutating func put(_ look: KRoomLook) {
        self.look = look
        // Board thicknesses typed for the workshop are no part of a look.
        var kept = KChoices()
        kept.boxMM = picks?.boxMM; kept.frontMM = picks?.frontMM
        picks = kept.isEmpty ? nil : kept
    }

    /// The person says the look is what they want: from then on it is their choice, not a suggestion.
    mutating func confirmLook() {
        guard let look else { return }
        picks = (picks ?? KChoices()).over(look.choices)
        self.look = nil
    }

    /// Pieces that keep something of their own under a look for the room.
    var ownPicks: [KItem] { items.filter { $0.picks?.isEmpty == false } }
}

// MARK: for the sheet

/// One line of "Acabados y herrajes".
struct KFinishRow: Equatable {
    var what: String
    var value: String
    var by: KBy
    /// Nothing has been said at all.
    var open = false
    var tint: KTint?

    /// What the app calls the ones that can be left open.
    static let english = ["Color de puertas y frentes": "the color of the fronts", "Color de las cajas": "the color of the boxes", "Cubrecanto": "the edge banding",
                          "Acabado de las jaladeras": "the handles' finish", "Cubierta": "the worktop"]
}

extension KFinishing {
    /// Each decision in the order a workshop asks for them. `counters`: whether the pieces carry a worktop.
    func rows(counters: Bool, style s: KCabinetStyle) -> [KFinishRow] {
        func line(_ what: String, _ value: String, _ by: KBy, open: Bool = false, _ tint: KTint? = nil) -> KFinishRow { KFinishRow(what: what, value: value, by: by, open: open, tint: tint) }
        func least(_ a: KBy, _ b: KBy) -> KBy { a == .usual || b == .usual ? .usual : a == .suggested || b == .suggested ? .suggested : a == .fitted || b == .fitted ? .fitted : .chosen }
        var out: [KFinishRow] = []
        out.append(line("Puertas y frentes", "\(frontMaterial.value.nombre) de \(tallerCm(s.front)) cm, \(door.value.nombre)", frontMaterial.by == door.by ? door.by : door.by == .usual ? frontMaterial.by : least(frontMaterial.by, door.by)))
        out.append(line("Color de puertas y frentes", frontTone.value.map { $0.nombre + ($0.isWood ? ", veta vertical" : "") } ?? "POR DEFINIR", frontTone.by, open: frontTone.value == nil, frontTint))
        out.append(line("Cajas y repisas", "\(boxMaterial.value.nombre) de \(tallerCm(s.board)) cm", boxMaterial.by))
        out.append(line("Color de las cajas", boxTone.value?.nombre ?? "POR DEFINIR", boxTone.by, open: boxTone.value == nil, boxTint))
        out.append(line("Cubrecanto", edge.value.map { "PVC de \($0.mm == 0.5 ? "0.5" : "\(Int($0.mm))") mm, del color de su tablero" } ?? "POR DEFINIR", edge.by, open: edge.value == nil))
        out.append(line("Jaladeras", handleText, handle.by))
        if handle.value != .none {
            out.append(line("Acabado de las jaladeras", metal.value?.nombre ?? "POR DEFINIR", metal.by, open: metal.value == nil, metalTint))
        }
        let how = hinge.value == .plain ? "con resorte" : hinge.value == .push ? "sin resorte" : "cierre suave"
        func says(_ shop: KShopPart?, _ half: Bool) -> String {
            let what = half ? "Semicurva" : "Recta"
            if let shop { return "\(what): \(hingePart(half: half).model), \(shop.hingeWords)" }
            return "\(what): \(hingePart(half: half).model), \(hinge.value.opens)°, \(how), con placa Blum \(KHingePart.plateModel), o equivalente"
        }
        if fullPart == nil, halfPart == nil {
            out.append(line("Bisagras", "De cazoleta 35 mm, \(hinge.value.opens)°, \(how): \(hingePart(half: false).model) recta y \(hingePart(half: true).model) semicurva, con placa Blum \(KHingePart.plateModel), o equivalente", hinge.by))
        } else {
            out.append(line("Bisagras", says(fullPart, false) + ". " + says(halfPart, true), hinge.by))
        }
        out.append(line("Correderas de cajón", slide.value.nombre.replacingOccurrences(of: "Par de correderas telescópicas", with: "Telescópicas"), slide.by))
        if counters {
            out.append(line("Cubierta", (topPart?.line ?? top.value?.nombre ?? "POR DEFINIR") + ", \(tallerCm(s.worktop)) cm de grueso", top.by, open: top.value == nil, topTint))
        }
        return out
    }

    /// The hinge to buy. Where a shop has none for half a side, Blum's.
    func hingePart(half: Bool) -> KHingePart {
        if let p = half ? halfPart : fullPart { return KHingePart(shop: p, half: half) }
        return .blum(hinge.value, half: half)
    }

    /// The hinge to buy is above; this is the handle: the one picked, or one found on sale that is the same.
    var barPart: KBarPart {
        handlePart.map { KBarPart(shop: $0, holes: barHoles.value) } ?? KBarPart.sold(holes: barHoles.value, metal: metal.value)
            ?? KBarPart(name: KSay("Bar handle, \(tallerCm(barHoles.value)) cm between holes", "Jaladera de barra, \(tallerCm(barHoles.value)) cm entre tornillos"), holes: barHoles.value, long: barLong)
    }

    var handleText: String {
        if let p = handlePart { return p.line + (p.holes.map { ", \(tallerCm($0)) cm entre tornillos" } ?? (p.style == .knob ? "" : ". Medir en la pieza la distancia entre tornillos")) }
        switch handle.value {
        case .bar: return "De barra, \(tallerCm(barLong)) cm de largo, \(tallerCm(barHoles.value)) cm entre tornillos"
        case .knob: return "Perilla de 3 cm"
        case .cup: return "De concha en cajones (\(tallerCm(KHandleStyle.cupLong)) cm entre tornillos) y perilla de 3 cm en puertas"
        case .edge: return "Perfil de canto de \(tallerCm(KHandleStyle.edgeLong)) cm"
        case .none: return "Sin jaladeras: abre al empujar"
        }
    }

    /// Where this piece departs from the room, for its own page.
    func differences(from room: KFinishing, counters: Bool, style s: KCabinetStyle, room roomStyle: KCabinetStyle) -> [KFinishRow] {
        let all = room.rows(counters: counters, style: roomStyle)
        return rows(counters: counters, style: s).filter { mine in !all.contains { $0.what == mine.what && $0.value == mine.value } }
    }
}
