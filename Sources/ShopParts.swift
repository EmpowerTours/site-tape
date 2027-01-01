import Foundation

// Hinges, handles and worktops as a shop sells them: found by SKU, by model or in plain words, put on the kitchen and on
// the workshop's sheet. What the shop's page does not say stays unsaid until somebody measures the part.

enum KPartKind: String, Codable, CaseIterable, Identifiable {
    case hinge, handle, top
    var id: String { rawValue }
    var label: String { self == .hinge ? "hinge" : self == .handle ? "handle" : "worktop" }
}

struct KShopPart: Codable, Equatable, Identifiable {
    var kind: KPartKind
    /// As the shop writes it.
    var name: String
    var brand = ""
    var model = ""
    var sku = ""
    var shop = "Home Depot México"
    var url = ""
    var image = ""
    /// In pesos, on the day the page was read, as yyyy-MM-dd.
    var price: Double?
    var readOn = ""

    // A handle.
    var style: KHandleStyle?
    var holes: Double?
    var long: Double?
    var out: Double?
    var metal: KMetal?

    // A hinge.
    /// For a door that covers half of its board, as two doors that share one do.
    var half: Bool?
    var opens: Int?
    var soft: Bool?
    var platesInBox: Bool?
    var cup: Double?
    var cupDeep: Double?
    /// From the door's edge to the middle of the cup.
    var centre: Double?
    var cupScrews: Double?
    /// From the side's front edge to the plate's screws.
    var plateFront: Double?
    var plateScrews: Double?

    // A worktop.
    var look: KTop?
    var thick: Double?

    /// How many come for that price, when it is more than one.
    var pieces: Int?
    /// The distance between its holes comes from its name alone.
    var fromName: Bool?
    /// Its own page was not opened yet, only the list it was found in.
    var partial: Bool?
    /// The store's own sizes as it labels them, to look at and not to cut from.
    var pageSizes: String?

    /// Sizes somebody took from the part itself, by their `Size.rawValue`.
    var measured: [String] = []

    var id: String { sku.isEmpty ? (url.isEmpty ? name : url) : sku }

    init(kind: KPartKind, name: String) { self.kind = kind; self.name = name }

    /// Anything a later version cannot read is left out, and the part stays.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        kind = try c.decode(KPartKind.self, forKey: .kind)
        name = try c.decode(String.self, forKey: .name)
        brand = read(.brand) ?? ""; model = read(.model) ?? ""; sku = read(.sku) ?? ""; shop = read(.shop) ?? "Home Depot México"
        url = read(.url) ?? ""; image = read(.image) ?? ""; price = read(.price); readOn = read(.readOn) ?? ""
        style = read(.style); holes = read(.holes); long = read(.long); out = read(.out); metal = read(.metal)
        half = read(.half); opens = read(.opens); soft = read(.soft); platesInBox = read(.platesInBox)
        cup = read(.cup); cupDeep = read(.cupDeep); centre = read(.centre); cupScrews = read(.cupScrews)
        plateFront = read(.plateFront); plateScrews = read(.plateScrews)
        look = read(.look); thick = read(.thick); pieces = read(.pieces); fromName = read(.fromName); partial = read(.partial); pageSizes = read(.pageSizes); measured = read(.measured) ?? []
    }

    /// The sizes the sheet needs, for the person to take from the part when the page lacks them.
    enum Size: String, CaseIterable, Identifiable {
        case holes, long, out, cup, cupDeep, centre, cupScrews, plateFront, plateScrews, thick
        var id: String { rawValue }

        var key: WritableKeyPath<KShopPart, Double?> {
            switch self {
            case .holes: return \.holes
            case .long: return \.long
            case .out: return \.out
            case .cup: return \.cup
            case .cupDeep: return \.cupDeep
            case .centre: return \.centre
            case .cupScrews: return \.cupScrews
            case .plateFront: return \.plateFront
            case .plateScrews: return \.plateScrews
            case .thick: return \.thick
            }
        }

        var ask: String {
            switch self {
            case .holes: return "Between its two screws, middle to middle"
            case .long: return "Its whole length"
            case .out: return "How far it stands off the door"
            case .cup: return "The round cup, across"
            case .cupDeep: return "How deep the cup goes into the door"
            case .centre: return "From the door's edge to the middle of the cup"
            case .cupScrews: return "Between the cup's two screws"
            case .plateFront: return "From the cabinet's front edge to the plate's screws"
            case .plateScrews: return "Between the plate's two screws"
            case .thick: return "How thick it is"
            }
        }

        /// What it can sensibly be, in millimetres. Anything else is a slip of the finger.
        var range: ClosedRange<Double> {
            switch self {
            case .holes: return 32...1200
            case .long: return 15...1300
            case .out: return 5...120
            case .cup: return 20...45
            case .cupDeep: return 5...20
            case .centre: return 15...45
            case .cupScrews: return 30...65
            case .plateFront: return 15...90
            case .plateScrews: return 15...70
            case .thick: return 6...80
            }
        }
    }

    var sizes: [Size] {
        switch kind {
        case .hinge: return [.cup, .cupDeep, .centre, .cupScrews, .plateFront, .plateScrews]
        case .top: return [.thick]
        case .handle:
            switch style ?? .bar {
            case .knob: return [.long, .out]
            case .none: return []
            default: return [.holes, .long, .out]
            }
        }
    }

    var missing: [Size] { sizes.filter { self[keyPath: $0.key] == nil } }

    /// A size typed from the part. Out of reason is not taken.
    @discardableResult
    mutating func measure(_ size: Size, _ mm: Double?) -> Bool {
        if let mm, !size.range.contains(mm) { return false }
        self[keyPath: size.key] = mm
        measured.removeAll { $0 == size.rawValue }
        if mm != nil { measured.append(size.rawValue) }
        if size == .holes { fromName = nil }
        return true
    }

    /// The app's own kind of hinge it stands for.
    var hinge: KHinge { soft == false ? .plain : (opens ?? 110) >= 150 ? .wide : .soft }

    /// "Rish, SKU 137048".
    var short: String { [brand, sku.isEmpty ? model : "SKU \(sku)"].filter { !$0.isEmpty }.joined(separator: ", ") }

    /// For the sheet: the shop's words, where, and how much on which day.
    var line: String {
        var s = name + (brand.isEmpty || name.localizedCaseInsensitiveContains(brand) ? "" : ", \(brand)")
        if !model.isEmpty, !name.localizedCaseInsensitiveContains(model) { s += " \(model)" }
        s += " (\(shop)\(sku.isEmpty ? "" : ", SKU \(sku)")"
        if let price, !readOn.isEmpty { s += ", $\(KShopPart.pesos(price)) el \(KShopPart.day(readOn, spanish: true))\(pieces.map { ", paquete de \($0)" } ?? "")" }
        return s + ")"
    }

    static func pesos(_ v: Double) -> String {
        let whole = v == v.rounded()
        let digits = whole ? String(Int(v)) : String(format: "%.2f", v)
        let head = digits.split(separator: ".").first.map(String.init) ?? digits
        var out = ""
        for (i, c) in head.reversed().enumerated() { if i > 0, i % 3 == 0 { out.append(",") }; out.append(c) }
        return String(out.reversed()) + (whole ? "" : "." + (digits.split(separator: ".").last.map(String.init) ?? "00"))
    }

    /// "31 dic 2026" or "Dec 31, 2026".
    static func day(_ iso: String, spanish: Bool) -> String {
        let p = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return iso }
        let es = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"], en = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return spanish ? "\(p[2]) \(es[p[1] - 1]) \(p[0])" : "\(en[p[1] - 1]) \(p[2]), \(p[0])"
    }
}

extension KShopPart.Size {
    /// For the sheet's list of what to measure first.
    var mide: String {
        switch self {
        case .holes: return "distancia entre tornillos"
        case .long: return "largo"
        case .out: return "cuánto sale"
        case .cup: return "diámetro de la cazoleta"
        case .cupDeep: return "fondo de la cazoleta"
        case .centre: return "del canto de la puerta al centro de la cazoleta"
        case .cupScrews: return "tornillos de la cazoleta, entre sí"
        case .plateFront: return "del frente del costado a los tornillos de la placa"
        case .plateScrews: return "tornillos de la placa, entre sí"
        case .thick: return "grueso"
        }
    }
}

extension KitchenPlan {
    /// What to measure on the parts picked from a shop before any hole, where their page does not say.
    var partsToMeasure: [BeforeCutting] {
        var seen: [KShopPart] = []
        for it in madePieces {
            let f = finishing(it), parts: [KShopPart?] = [f.hingeParts.full, f.hingeParts.half, f.handlePart, f.topPart]
            for p in parts.compactMap({ $0 }) where !seen.contains(p) { seen.append(p) }
        }
        return seen.compactMap { p in
            var open = p.missing
            if p.fromName == true { open.append(.holes) }
            guard !open.isEmpty else { return nil }
            return BeforeCutting(es: "Medir en la pieza, antes de barrenar o cortar, \(p.short.isEmpty ? p.name : p.short): " + open.map(\.mide).joined(separator: ", "),
                                 en: "Measure on the \(p.kind.label) itself, \(p.short.isEmpty ? p.name : p.short): \(open.count) size\(open.count == 1 ? "" : "s") its page does not give.")
        }
    }
}

// MARK: reading a page's words

extension KShopPart {
    static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).lowercased()
    }

    /// The finish its words name, or nil.
    static func metal(in text: String) -> KMetal? {
        let t = plain(text)
        func has(_ any: [String]) -> Bool { any.contains { t.contains($0) } }
        if has(["gris oscuro", "grafito", "antracita", "gunmetal"]) { return .darkGrey }
        if has(["laton", "dorad", "oro ", "brass", "gold"]) { return .brass }
        if has(["bronce", "cobre", "bronze", "antiguo"]) { return .bronze }
        if has(["negr", "black"]) { return .black }
        if has(["cromo", "cromad", "brillante", "chrome"]) { return .chrome }
        if has(["niquel", "satinad", "acero", "plata", "nickel", "steel", "gris"]) { return .steel }
        return nil
    }

    static func handle(in text: String) -> KHandleStyle? {
        let t = plain(text)
        func has(_ any: [String]) -> Bool { any.contains { t.contains($0) } }
        if has(["concha", "media luna", "cup"]) { return .cup }
        if has(["perilla", "boton", "knob"]) { return .knob }
        if has(["perfil", "oculta", "canto", "edge"]) { return .edge }
        if has(["jaladera", "tirador", "barra", "pull", "handle", "asa "]) { return .bar }
        return nil
    }

    /// The app's worktop that looks most like it, or nil when its words name none.
    static func top(in text: String) -> KTop? {
        let t = plain(text)
        func has(_ any: [String]) -> Bool { any.contains { t.contains($0) } }
        let dark = has(["negr", "black", "oscur"]), beige = has(["beige", "crema", "arena", "cafe"])
        if has(["marmol", "marble"]) { return dark ? .blackMarble : .whiteMarble }
        if has(["granito", "granite"]) { return beige ? .beigeGranite : .blackGranite }
        if has(["cuarzo", "quartz"]) { return has(["gris", "grey", "gray"]) ? .greyQuartz : has(["veta", "vein", "calacat", "carrara"]) ? .veinedQuartz : .whiteQuartz }
        if has(["concreto", "concrete"]) { return .concrete }
        if has(["inoxidable", "stainless"]) { return .steel }
        if has(["parota"]) { return .parotaSlab }
        if has(["encino maciz", "madera maciza", "butcher", "solid wood", "solid oak"]) { return .oakBlock }
        if has(["encino", "roble", "nogal", "madera", "oak", "wood"]) { return .oakLaminate }
        if has(["laminad", "postformad", "formica", "blanc", "laminate"]) { return .whiteLaminate }
        return nil
    }

    /// Fills from its own words what the page's table left out. Never a size.
    mutating func readWords() {
        let all = name + " " + model
        switch kind {
        case .handle:
            if style == nil { style = Self.handle(in: all) ?? .bar }
            if metal == nil { metal = Self.metal(in: all) }
        case .hinge:
            let t = Self.plain(all)
            if half == nil {
                if ["media cubierta", "semicurva", "semi curva", "cobertura media", "half overlay"].contains(where: t.contains) { half = true }
                if ["cubierta total", "cubierta completa", "cobertura completa", "full overlay", " recta"].contains(where: t.contains) { half = false }
            }
            if soft == nil, t.contains("cierre suave") || t.contains("soft clos") { soft = true }
            if opens == nil, let n = t.split(whereSeparator: { !$0.isNumber }).compactMap({ Int($0) }).first(where: { [90, 95, 100, 105, 107, 110, 120, 125, 135, 155, 165, 170, 175].contains($0) }) { opens = n }
        case .top:
            if look == nil { look = Self.top(in: all) }
        }
    }
}

// MARK: known without asking anybody

extension KShopPart {
    private static func rish(_ name: String, _ sku: String, _ price: Double, out: Double, _ metal: KMetal, _ url: String) -> KShopPart {
        var p = KShopPart(kind: .handle, name: name)
        p.brand = "Rish"; p.sku = sku; p.price = price; p.readOn = "2026-12-31"; p.style = .bar; p.holes = 128; p.long = 190; p.out = out; p.metal = metal
        p.url = "https://www.homedepot.com.mx/p/" + url
        return p
    }

    /// Read by hand on Home Depot México's own pages on December 31, 2026.
    static let known: [KShopPart] = {
        var hinge = KShopPart(kind: .hinge, name: "Bisagra bidimensional acero níquel 6.3 x 10 cm, 110°, cierre suave")
        hinge.brand = "Handy Home"; hinge.model = "3643"; hinge.sku = "248645"; hinge.price = 25; hinge.readOn = "2026-12-31"
        hinge.opens = 110; hinge.soft = true; hinge.platesInBox = true
        hinge.url = "https://www.homedepot.com.mx/p/handy-home-bisagra-bidimensional-acero-niquel-63-x-10-cm-para-puerta-3643-248645"
        return [rish("Jaladera barra metal gris oscuro 128 mm", "137048", 88, out: 37, .darkGrey, "rish-jaladera-barra-metal-gris-oscuro-128-mm-para-mueble-137048"),
                rish("Jaladera barra metal negro mate 128 mm", "137039", 88, out: 32, .black, "rish-jaladera-barra-metal-negro-mate-128-mm-para-cajon-137039"),
                rish("Jaladera barra metal plata brillante 128 mm", "137141", 82, out: 32, .chrome, "rish-jaladera-barra-metal-plata-128-mm-para-cajon-y-closet-64566-n-137141"),
                hinge]
    }()

    /// The built-in ones that answer a SKU, a model or some words. They work with no connection.
    static func find(_ words: String, kind: KPartKind) -> [KShopPart] {
        let asked = plain(words).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !asked.isEmpty else { return [] }
        let english = ["black": "negro", "dark": "oscuro", "grey": "gris", "gray": "gris", "silver": "plata", "bar": "barra", "handle": "jaladera", "hinge": "bisagra", "soft": "suave", "matte": "mate"]
        let skip: Set<String> = ["de", "para", "con", "the", "a", "for", "with", "una", "un", "me", "find", "busca", "home", "depot", "mm", "cm", "sku"]
        let need = asked.filter { !skip.contains($0) }.map { english[$0] ?? $0 }
        return known.filter { $0.kind == kind }.filter { p in
            let text = plain([p.name, p.brand, p.model, p.sku].joined(separator: " "))
            if need.contains(p.sku) || (!p.model.isEmpty && need.contains(plain(p.model))) { return true }
            return !need.isEmpty && need.allSatisfy { text.contains($0) }
        }
    }
}

// MARK: on the kitchen

extension KChoices {
    /// Puts a part on: what it looks like and how it is drilled are its own, and everything that follows from that.
    mutating func use(_ part: KShopPart) {
        switch part.kind {
        case .handle:
            handlePart = part
            handle = part.style ?? .bar
            if let holes = part.holes, handle == .bar { barHoles = holes }
            if let metal = part.metal { self.metal = metal }
            if hinge == .push { hinge = .soft }
            if slide == .push { slide = .soft }
        case .hinge:
            if part.half == true { hingeHalfPart = part } else { hingePart = part }
            hinge = part.hinge
            // The other one has to open and close alike.
            if part.half == true, let other = hingePart, other.hinge != part.hinge { hingePart = nil }
            if part.half != true, let other = hingeHalfPart, other.hinge != part.hinge { hingeHalfPart = nil }
        case .top:
            // The thickness of the one before goes with it.
            drop(.top)
            topPart = part
            if let look = part.look { top = look }
            if let thick = part.thick { topMM = thick }
        }
    }

    /// A worktop from the app's own list. A store's one goes, with the thickness it brought.
    mutating func useTop(_ new: KTop?) {
        drop(.top)
        top = new
    }

    /// Back to the app's own, keeping the look it had.
    mutating func drop(_ kind: KPartKind) {
        switch kind {
        case .handle:
            handlePart = nil
            if let b = barHoles, !KHandleStyle.barHoles.contains(b) { barHoles = nil }
        case .hinge: hingePart = nil; hingeHalfPart = nil
        case .top:
            if topPart?.thick != nil { topMM = nil }
            topPart = nil
        }
    }
}

// MARK: what the store search answers

/// The answer of the server's product search, and what of it can be put on a kitchen.
struct KStoreAnswer {
    var parts: [KShopPart] = []
    /// One line to show when there is nothing, or when what was found is something else.
    var note = ""

    private struct Item: Decodable {
        var sku: String?, match: String?, kind: String?, name: String?, brand: String?, model: String?
        var priceMXN: Double?, priceReadAt: String?
        var lengthMM: Double?, widthMM: Double?, heightMM: Double?, depthMM: Double?
        var holeSpacingMM: Double?, holeSpacingFrom: String?
        var openingDegrees: Double?, softClose: Bool?, pieces: Double?
        var colour: String?, material: String?, image: String?, url: String?, detailed: Bool?
    }
    private struct Body: Decodable { var items: [Item], note: String? }

    init?(_ data: Data, kind: KPartKind, zone: TimeZone = .current) {
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        note = body.note ?? ""
        var other: String?
        for i in body.items {
            guard let name = i.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            guard (i.kind ?? kind.asked) == kind.asked else { if other == nil { other = name }; continue }
            parts.append(Self.part(i, name, kind, zone))
        }
        if parts.isEmpty, let other { note = "The store has \"\(other)\", which is not a \(kind.label)." }
    }

    private static func part(_ i: Item, _ name: String, _ kind: KPartKind, _ zone: TimeZone) -> KShopPart {
        var p = KShopPart(kind: kind, name: name == name.uppercased() ? name.prefix(1).uppercased() + name.dropFirst().lowercased() : name)
        p.brand = (i.brand ?? "").capitalized; p.model = i.model ?? ""; p.sku = i.sku ?? ""
        p.url = KShopPart.storeAddress(i.url); p.image = KShopPart.storeAddress(i.image)
        p.price = i.priceMXN
        p.readOn = KShopPart.localDay(i.priceReadAt ?? "", zone: zone)
        p.pieces = i.pieces.flatMap { $0 >= 2 && $0 <= 500 ? Int($0) : nil }
        p.partial = i.detailed == false ? true : nil
        func sane(_ mm: Double?, _ size: KShopPart.Size) -> Double? { mm.flatMap { size.range.contains($0) ? $0 : nil } }
        switch kind {
        case .handle:
            p.holes = sane(i.holeSpacingMM, .holes)
            if p.holes != nil, i.holeSpacingFrom == "name" { p.fromName = true }
            // The store mixes its labels up, so a length has to reach past the holes to be one.
            let least = p.holes ?? 0
            p.long = [i.lengthMM, i.heightMM].compactMap { sane($0, .long) }.first { $0 >= least }
            p.out = sane(i.depthMM, .out)
            p.metal = KShopPart.metal(in: [i.colour ?? "", i.material ?? ""].joined(separator: " "))
            // The colour's own word wins over the metal it is made of.
            if let colour = i.colour, let m = KShopPart.metal(in: colour) { p.metal = m }
        case .hinge:
            p.opens = i.openingDegrees.flatMap { $0 >= 60 && $0 <= 270 ? Int($0) : nil }
            p.soft = i.softClose
        case .top:
            p.look = KShopPart.top(in: [name, i.material ?? "", i.colour ?? ""].joined(separator: " "))
        }
        p.readWords()
        let sizes = [("length", i.lengthMM), ("width", i.widthMM), ("height", i.heightMM), ("depth", i.depthMM)].compactMap { w, v in v.map { "\(w) \(KShopPart.number($0 / 10))" } }
        if !sizes.isEmpty { p.pageSizes = sizes.joined(separator: ", ") + " cm" }
        return p
    }
}

extension KPartKind {
    /// The word the server knows it by.
    var asked: String { self == .top ? "worktop" : rawValue }
}

extension KShopPart {
    /// Only the store's own pages and pictures, over https.
    static func storeAddress(_ text: String?) -> String {
        guard let text, let url = URL(string: text), url.scheme == "https", let host = url.host?.lowercased(), host == "homedepot.com.mx" || host.hasSuffix(".homedepot.com.mx") else { return "" }
        return text
    }

    /// The day where the person is, of a moment written in UTC.
    static func localDay(_ stamp: String, zone: TimeZone) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = stamp.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        guard let date = parser.date(from: stamp) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func number(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// What the person set by hand on `mine` since it was `first` stays, over what its page says.
    func keeping(_ mine: KShopPart, since first: KShopPart) -> KShopPart {
        var p = self
        if mine.style != first.style { p.style = mine.style }
        if mine.metal != first.metal { p.metal = mine.metal }
        if mine.half != first.half { p.half = mine.half }
        if mine.soft != first.soft { p.soft = mine.soft }
        if mine.look != first.look { p.look = mine.look }
        for size in p.sizes where mine.measured.contains(size.rawValue) { p.measure(size, mine[keyPath: size.key]) }
        return p
    }

    /// "95°, anunciada con cierre suave": only what its page or the person said.
    var hingeWords: String {
        (opens.map { "\($0)°" } ?? "apertura sin dato") + ", " + (soft.map { $0 ? "anunciada con cierre suave" : "sin cierre suave" } ?? "cierre suave sin dato")
    }

    /// What the store says today put over what the app was built with, whose sizes were read by hand.
    func updated(by fresh: KShopPart) -> KShopPart {
        var p = self
        if let price = fresh.price { p.price = price; p.readOn = fresh.readOn }
        if !fresh.image.isEmpty { p.image = fresh.image }
        if !fresh.url.isEmpty { p.url = fresh.url }
        return p
    }

    /// The store's answer with what the app already knows: the same product once, the store's order, then the rest.
    /// The ones already in use come with the sizes somebody measured on them.
    static func together(_ online: [KShopPart], _ known: [KShopPart], using: [KShopPart] = []) -> [KShopPart] {
        online.map { fresh in (using + KShopPart.known).first { !fresh.sku.isEmpty && $0.sku == fresh.sku }?.updated(by: fresh) ?? fresh }
            + known.filter { k in !online.contains { $0.sku == k.sku } }
    }
}
