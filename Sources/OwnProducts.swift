import Foundation
import simd

// Something the person already owns: working out what it is from the words on
// its label, its sizes with where each one came from, and its shape for the 3D
// view. No UIKit, so Tests/main.swift checks it.
//
// Lengths are MILLIMETRES, like the rest of the plan.

/// Two numbers in either order, for this file's shapes. Swift's own `...` stops the app when the first is the
/// larger, and the shapes are redrawn while a size is still being typed ("8" on the way to "85.7").
fileprivate func ... (a: Double, b: Double) -> ClosedRange<Double> {
    ClosedRange(uncheckedBounds: (lower: min(a, b), upper: max(a, b)))
}

// MARK: what it looks like

enum KFinish: String, Codable, CaseIterable, Identifiable {
    case steel, silver, blackSteel, black, white
    var id: String { rawValue }
    var label: String {
        switch self {
        case .steel: return "Stainless steel"
        case .silver: return "Silver"
        case .blackSteel: return "Black steel"
        case .black: return "Black"
        case .white: return "White"
        }
    }
}

enum KSide: String, Codable, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
}

enum KDoors: String, Codable, CaseIterable, Identifiable {
    case french, sideBySide, topFreezer, bottomFreezer, single
    var id: String { rawValue }
    var label: String {
        switch self {
        case .french: return "French door"
        case .sideBySide: return "Side by side"
        case .topFreezer: return "Freezer on top"
        case .bottomFreezer: return "Freezer below"
        case .single: return "One door"
        }
    }
}

enum KHandles: String, Codable, CaseIterable, Identifiable {
    case bar, curved, hidden
    var id: String { rawValue }
    var label: String { self == .bar ? "Straight bar" : self == .curved ? "Curved bar" : "Hidden" }
}

/// One bowl of a sink, seen from above. `x` is from the sink's left edge and
/// `front` from its front edge.
struct KBowl: Codable, Equatable {
    var x: Double
    var front: Double
    var width: Double
    var depth: Double
    /// How far down it goes.
    var deep: Double
    /// Corner radius at the back and at the front.
    var backRound: Double = 60
    var frontRound: Double = 60
}

/// The features that make a model recognisable. Only those of its own kind are used.
struct KLook: Codable, Equatable {
    var finish: KFinish = .steel
    // A fridge.
    var doors: KDoors = .french
    var freezerDrawers: Int = 1
    /// The door with the water or ice dispenser, as you face the fridge.
    var dispenser: KSide?
    var handles: KHandles = .bar
    // A stove or a cooktop.
    var burners: Int = 0
    /// A glass cover over the burners. Drawn closed.
    var glassLid = false
    // A sink.
    var bowls: [KBowl] = []
    /// Where the tap hole is, from the sink's left edge.
    var tapAt: Double?
    var tap = false
    // A washing machine.
    var frontLoad = true

    init() {}

    /// A field that is missing or unknown keeps its usual value, so one odd word from the server loses nothing else.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? usual }
        finish = read(.finish, .steel)
        doors = read(.doors, .french)
        freezerDrawers = min(3, max(0, read(.freezerDrawers, 1)))
        dispenser = try? c.decodeIfPresent(KSide.self, forKey: .dispenser)
        handles = read(.handles, .bar)
        burners = min(8, max(0, read(.burners, 0)))
        glassLid = read(.glassLid, false)
        bowls = read(.bowls, [])
        tapAt = try? c.decodeIfPresent(Double.self, forKey: .tapAt)
        tap = read(.tap, false)
        frontLoad = read(.frontLoad, true)
    }
}

extension KItemKind {
    /// The kinds with a shape of their own when the product is known.
    var hasProductShape: Bool {
        switch self {
        case .fridge, .stove, .cooktop, .sink, .hood, .washer, .dishwasher, .microwave: return true
        default: return false
        }
    }

    /// Set into a cabinet, so the plan's item is that cabinet and not the piece itself.
    var isSetIntoCabinet: Bool { self == .sink || self == .cooktop }
}

extension KLook {
    /// The features a store's product name gives away ("FRENCH DOOR ... DISPENSADOR", "5 QUEMADORES", "2 TINAS").
    static func guess(_ kind: KItemKind, from name: String) -> KLook {
        let words = LabelReader.tokens(name)
        let text = " " + words.joined(separator: " ") + " "
        func has(_ any: String...) -> Bool { any.contains { text.contains(" " + $0) } }
        func number(before stems: String...) -> Int? {
            for (i, w) in words.enumerated() where i > 0 && stems.contains(where: { w.hasPrefix($0) }) {
                if let n = Int(words[i - 1]), n > 0, n < 10 { return n }
            }
            return nil
        }
        var look = KLook()
        if has("BLANC", "WHITE") { look.finish = .white }
        if has("NEGR", "BLACK") { look.finish = has("ACERO", "INOX", "STAINLESS") ? .blackSteel : .black }
        if has("PLATA", "SILVER", "PLATINUM", "PLATEAD") { look.finish = .silver }
        switch kind {
        case .fridge:
            if has("FRENCH") { look.doors = .french }
            else if has("DUPLEX", "SIDE BY SIDE") { look.doors = .sideBySide }
            else if has("BOTTOM") { look.doors = .bottomFreezer }
            else if has("FRIGOBAR") || number(before: "PUERTA") == 1 { look.doors = .single }
            else { look.doors = .topFreezer }
            if has("DISPENSADOR", "DESPACHADOR", "DISPENSER") { look.dispenser = .left }
        case .stove, .cooktop:
            look.burners = number(before: "QUEMADOR", "HORNILLA", "BURNER") ?? (kind == .stove ? 4 : 5)
            look.glassLid = has("CAPELO")
        case .washer:
            look.frontLoad = has("FRONTAL", "FRONT")
        default:
            break
        }
        return look
    }

    /// Bowls for a sink whose drawing is not known: `count` side by side with an even rim.
    static func evenBowls(_ count: Int, width: Double, depth: Double, deep: Double) -> [KBowl] {
        guard count > 0, width > 200, depth > 200 else { return [] }
        let rim = 40.0, back = 80.0
        let each = (width - rim * Double(count + 1)) / Double(count)
        return (0..<count).map { i in
            KBowl(x: rim + (each + rim) * Double(i), front: rim, width: each, depth: depth - rim - back, deep: deep > 0 ? deep : 200)
        }
    }
}

// MARK: what was found

/// Where a size came from. Shown beside it, so a guess never reads as a measurement.
enum KSizeFrom: String, Codable {
    case printed, maker, store, typed, estimated

    var label: String {
        switch self {
        case .printed: return "printed on the box"
        case .maker: return "from the maker"
        case .store: return "from the store's page, check it"
        case .typed: return "typed by you"
        case .estimated: return "estimated, measure it"
        }
    }
}

enum KMeasure { case width, depth, height }

/// A product worked out from a photo: everything the person confirms or corrects before it goes in the design.
struct ProductFinding: Codable, Equatable {
    var kind: String = KItemKind.other.rawValue
    var name = ""
    var brand = ""
    var model = ""
    var width: Double = 0
    /// Front to back without handles.
    var depth: Double = 0
    /// For a sink, its deepest bowl.
    var height: Double = 0
    var widthFrom: KSizeFrom = .estimated
    var depthFrom: KSizeFrom = .estimated
    var heightFrom: KSizeFrom = .estimated
    /// Front to back with the handles; 0 when not known.
    var depthWithHandles: Double = 0
    /// A fridge's cabinet alone: without its doors, and without the hinges on top; 0 when not known.
    var bodyDepth: Double = 0
    var bodyHeight: Double = 0
    var minBase: Double = 0
    var mounting = ""
    var notes: [String] = []
    var look = KLook()
    /// The store's number for it and its photo, so a picture of the room can copy the real product.
    var sku = ""
    var image = ""
    /// The page the sizes were read from.
    var url = ""
    var source = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? usual }
        kind = read(.kind, KItemKind.other.rawValue)
        name = read(.name, "")
        brand = read(.brand, "")
        model = read(.model, "")
        width = read(.width, 0)
        depth = read(.depth, 0)
        height = read(.height, 0)
        widthFrom = read(.widthFrom, .estimated)
        depthFrom = read(.depthFrom, .estimated)
        heightFrom = read(.heightFrom, .estimated)
        depthWithHandles = read(.depthWithHandles, 0)
        bodyDepth = read(.bodyDepth, 0)
        bodyHeight = read(.bodyHeight, 0)
        minBase = read(.minBase, 0)
        mounting = read(.mounting, "")
        notes = read(.notes, [])
        look = read(.look, KLook())
        sku = read(.sku, "")
        image = read(.image, "")
        url = read(.url, "")
        source = read(.source, "")
    }

    var itemKind: KItemKind { KItemKind(rawValue: kind) ?? .other }
    /// "LG GM28LIP", or what it is when neither is known.
    var title: String {
        let named = [brand, model].filter { !$0.isEmpty }.joined(separator: " ")
        return named.isEmpty ? (name.isEmpty ? itemKind.label : name) : named
    }

    /// Fills what is still missing with the kind's usual size, marked as estimated.
    mutating func fillSizes() {
        let usual = itemKind.isSetIntoCabinet ? (width: itemKind == .sink ? 800.0 : 600.0, depth: 520.0, height: itemKind == .sink ? 200.0 : 50.0)
            : (width: itemKind.defaults.width, depth: itemKind.defaults.depth, height: itemKind.defaults.height)
        if width <= 0 { width = usual.width; widthFrom = .estimated }
        if depth <= 0 { depth = usual.depth; depthFrom = .estimated }
        if height <= 0 { height = usual.height; heightFrom = .estimated }
    }

    /// Somebody measured it: the size and what is drawn from it follow, and it says so.
    mutating func type(_ side: KMeasure, _ mm: Double) {
        // In proportion, so passing through "8" on the way to "84" ends where it began.
        func ratio(_ old: Double) -> Double { max(mm, 1) / max(old, 1) }
        switch side {
        case .width:
            let k = ratio(width)
            for i in look.bowls.indices { look.bowls[i].x *= k; look.bowls[i].width *= k }
            look.tapAt = look.tapAt.map { $0 * k }
            width = mm; widthFrom = .typed
        case .depth:
            let k = ratio(depth)
            for i in look.bowls.indices { look.bowls[i].front *= k; look.bowls[i].depth *= k }
            depthWithHandles *= k; bodyDepth *= k
            depth = mm; depthFrom = .typed
        case .height:
            let k = ratio(height)
            for i in look.bowls.indices { look.bowls[i].deep *= k }
            bodyHeight *= k
            height = mm; heightFrom = .typed
        }
    }

    /// It is another kind of thing: nothing measured on the first kind holds for it.
    mutating func become(_ other: KItemKind) {
        guard other.rawValue != kind else { return }
        kind = other.rawValue
        width = 0; depth = 0; height = 0
        depthWithHandles = 0; bodyDepth = 0; bodyHeight = 0; minBase = 0
        mounting = ""; notes = []
        forgetSource()
        let finish = look.finish
        look = KLook.guess(other, from: name)
        look.finish = finish
        fillSizes()
        if other == .sink { look.bowls = KLook.evenBowls(1, width: width, depth: depth, deep: height) }
    }

    /// The page, the photo and the store's number belong to the product that was found, and to no other.
    private mutating func forgetSource() {
        sku = ""; image = ""; url = ""
        source = ""
    }

    /// The model corrected by hand. Sizes read for the other model are only a start until they are measured.
    mutating func correct(model new: String) {
        let same = LabelReader.tokens(new) == LabelReader.tokens(model)
        model = new
        guard !same else { return }
        forgetSource()
        if widthFrom != .typed { widthFrom = .estimated }
        if depthFrom != .typed { depthFrom = .estimated }
        if heightFrom != .typed { heightFrom = .estimated }
    }

    mutating func correct(brand new: String) {
        let same = LabelReader.tokens(new) == LabelReader.tokens(brand)
        brand = new
        if !same { forgetSource() }
    }

    /// The model as one word, to tell whether two entries are the same product. "PK607 FC" and "PK607 FI" are not.
    var identity: String {
        let words = model.isEmpty ? LabelReader.modelWords(in: name).first ?? name : model
        return LabelReader.tokens(brand + " " + words).joined()
    }

    /// Two shops' sizes for one model are the same when nothing published differs by more than 2 cm.
    func agrees(with other: ProductFinding) -> Bool {
        func same(_ a: Double, _ af: KSizeFrom, _ b: Double, _ bf: KSizeFrom) -> Bool {
            af == .estimated || bf == .estimated || abs(a - b) <= 20
        }
        return kind == other.kind && same(width, widthFrom, other.width, other.widthFrom)
            && same(depth, depthFrom, other.depth, other.depthFrom) && same(height, heightFrom, other.height, other.heightFrom)
    }

    /// How many of its sizes were read somewhere.
    var knownSizes: Int { [widthFrom, depthFrom, heightFrom].filter { $0 != .estimated }.count }

    /// Sizes from a store's page. Some pages repeat the height as the depth: such a depth is not believed.
    mutating func takeStoreSizes(width w: Double, depth d: Double, height h: Double) {
        width = max(0, w); widthFrom = .store
        height = max(0, h); heightFrom = .store
        depth = max(0, d); depthFrom = .store
        let boxy: Set<KItemKind> = [.fridge, .stove, .washer, .hood, .sink, .cooktop]
        if boxy.contains(itemKind), d > 0, abs(d - h) < 1 {
            depth = 0
            notes.append("The store's page gives the same number for depth and height, so the depth here is a usual one. Measure it.")
        }
        if itemKind == .fridge, w > 1300 {
            width = 0
            notes.append("The store's page gives a width no fridge has, so the width here is a usual one. Measure it.")
        }
        fillSizes()
    }

    /// What /read-box read: only sizes that are printed.
    init(box: BoxReading) {
        self.init()
        kind = box.kind; name = box.name; brand = box.brand; model = box.model
        width = box.width; depth = box.depth; height = box.height
        widthFrom = .printed; depthFrom = .printed; heightFrom = .printed
        minBase = box.minBase; mounting = box.mounting; notes = box.notes
        look = KLook.guess(itemKind, from: box.name + " " + box.notes.joined(separator: " "))
        source = "Read from your photo"
        fillSizes()
    }

    /// What is known of something owned that is already in the plan, to look at again or correct.
    init?(ownedIn item: KItem) {
        guard let own = item.own else { return nil }
        self.init()
        kind = item.kind.rawValue
        brand = own.brand; model = own.model
        name = item.name
        // The plan's item is the cabinet of a sink or a hob, so only the piece's own sizes count for those.
        let inside = item.kind.isSetIntoCabinet
        width = own.widthMM > 0 ? own.widthMM : (inside ? 0 : item.width)
        depth = own.depthMM > 0 ? own.depthMM : (inside ? 0 : item.depth)
        height = own.heightMM > 0 ? own.heightMM : (inside ? 0 : item.height)
        // Pieces added before sizes said where they came from were read from a box; what was not printed there is 0.
        widthFrom = own.widthMM > 0 ? own.widthFrom ?? .printed : .estimated
        depthFrom = own.depthMM > 0 ? own.depthFrom ?? .printed : .estimated
        heightFrom = own.heightMM > 0 ? own.heightFrom ?? .printed : .estimated
        depthWithHandles = own.depthWithHandlesMM ?? 0
        bodyDepth = own.bodyDepthMM ?? 0
        bodyHeight = own.bodyHeightMM ?? 0
        minBase = own.minBaseMM; mounting = own.mounting; notes = own.notes
        look = item.look ?? KLook.guess(item.kind, from: item.name)
        sku = own.sku ?? ""; image = own.image ?? ""; url = own.url ?? ""; source = own.source ?? ""
        fillSizes()
    }
}

// MARK: reading a label

/// A product a label can be matched to.
struct LabelKey: Equatable {
    var id: Int
    var brand: String
    var models: [String]
    var skus: [String] = []
    var codes: [String] = []
}

struct LabelMatch: Equatable {
    enum How: Int, Equatable {
        /// Not certain: one letter could have been misread (0 for O), or the words are ones other brands use too.
        case near = 0
        /// What was typed is a part of its model.
        case part
        case sku, model, barcode
    }
    var id: Int
    var how: How
}

/// Finds a product by the words and bars on its label. Matching is on whole
/// words, so "GM28LIP" is never found inside a longer model number.
struct LabelReader {
    private var byModel: [String: [Int]] = [:]
    private var byNear: [String: [Int]] = [:]
    private var bySKU: [String: [Int]] = [:]
    private var byCode: [String: [Int]] = [:]
    private var brands: [Int: [String]] = [:]
    private static let mostWords = 7

    init(_ keys: [LabelKey]) {
        for key in keys {
            brands[key.id] = LabelReader.tokens(key.brand)
            for model in key.models {
                let whole = LabelReader.tokens(model).joined()
                guard whole.count >= 5, whole.contains(where: \.isNumber) else { continue }
                byModel[whole, default: []].append(key.id)
                byNear[LabelReader.alike(whole), default: []].append(key.id)
            }
            for sku in key.skus where sku.count >= 5 { bySKU[sku, default: []].append(key.id) }
            for code in key.codes where !code.isEmpty {
                let whole = LabelReader.bars(code)
                byCode[whole, default: []].append(key.id)
                // Printed under the bars, the first digit stands apart and is often not read.
                if whole.count == 13, !whole.hasPrefix("0") { byCode["0" + whole.dropFirst(), default: []].append(key.id) }
            }
        }
    }

    /// Words in capitals without accents or punctuation.
    static func tokens(_ line: String) -> [String] {
        line.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).uppercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }

    /// Letters and digits that a camera mixes up, made the same.
    static func alike(_ word: String) -> String {
        String(word.map { c -> Character in
            switch c {
            case "O", "Q", "D": return "0"
            case "I", "L": return "1"
            case "S": return "5"
            case "B": return "8"
            case "Z": return "2"
            case "G": return "6"
            default: return c
            }
        })
    }

    /// A 12-digit UPC is the same product as its 13-digit form.
    static func bars(_ code: String) -> String {
        let digits = code.filter(\.isNumber)
        return digits.count == 12 ? "0" + digits : digits
    }

    /// Best first; the ones that match equally well stay in the order the products were given.
    func matches(lines: [String], codes: [String]) -> [LabelMatch] {
        var best: [Int: LabelMatch.How] = [:]
        func add(_ ids: [Int], _ how: LabelMatch.How) {
            for id in ids where (best[id]?.rawValue ?? -1) < how.rawValue { best[id] = how }
        }
        for code in codes { add(byCode[LabelReader.bars(code)] ?? [], .barcode) }
        let read = lines.map(LabelReader.tokens)
        let seen = Set(read.joined())
        /// Whether the product's brand is on the label: a bare number means nothing without it.
        func branded(_ id: Int) -> Bool {
            let brand = brands[id] ?? []
            return !brand.isEmpty && brand.allSatisfy(seen.contains)
        }
        for words in read {
            for start in words.indices {
                var run = ""
                for end in start..<min(words.count, start + LabelReader.mostWords) {
                    run += words[end]
                    if run.count > 24 { break }
                    if run.count < 5 { continue }
                    let number = run.allSatisfy(\.isNumber)
                    if let ids = byModel[run] {
                        // "VITRO 4" is on many a hob's box: a short or thin number needs the brand beside it.
                        let telling = !number && (run.filter(\.isNumber).count >= 4 || (start == end && run.count >= 7))
                        add(ids.filter { telling || branded($0) }, .model)
                        if !number, !telling { add(ids, .near) }
                    }
                    if number {
                        if run.count >= 12, let ids = byCode[LabelReader.bars(run)] { add(ids, .barcode) }
                        if let ids = bySKU[run] { add(ids.filter(branded), .sku) }
                    } else if run.count >= 6, run.contains(where: \.isNumber), let ids = byNear[LabelReader.alike(run)] {
                        add(ids.filter(branded), .near)
                    }
                }
            }
        }
        let top = best.values.map(\.rawValue).max() ?? 0
        // A misread guess is only offered when nothing was read outright.
        return best.filter { top == 0 || $0.value != .near }
            .map { LabelMatch(id: $0.key, how: $0.value) }
            .sorted { ($0.how.rawValue, $1.id) > ($1.how.rawValue, $0.id) }
    }

    /// Products for a model, a store's number or a bar code that somebody typed, whole or in part.
    func typed(_ text: String) -> [LabelMatch] {
        let whole = LabelReader.tokens(text).joined()
        guard whole.count >= 3 else { return [] }
        var best: [Int: LabelMatch.How] = [:]
        func add(_ ids: [Int]?, _ how: LabelMatch.How) {
            for id in ids ?? [] where (best[id]?.rawValue ?? -1) < how.rawValue { best[id] = how }
        }
        add(byModel[whole], .model)
        add(bySKU[whole], .sku)
        if whole.count >= 12, whole.allSatisfy(\.isNumber) { add(byCode[LabelReader.bars(whole)], .barcode) }
        if best.isEmpty {
            for (model, ids) in byModel where (whole.count >= 4 && model.contains(whole)) || (model.count >= 6 && whole.contains(model)) {
                add(ids, .part)
            }
        }
        if best.isEmpty, whole.count >= 5 { add(byNear[LabelReader.alike(whole)], .near) }
        return best.map { LabelMatch(id: $0.key, how: $0.value) }.sorted { ($0.how.rawValue, $1.id) > ($1.how.rawValue, $0.id) }
    }

    /// The most likely model number on a label nothing matched: after "MODEL" or "MODELO", else the first
    /// word that mixes letters and digits like one. Serial numbers are passed over.
    static func modelGuess(_ lines: [String]) -> String? {
        func looksLikeOne(_ w: String) -> Bool {
            w.count <= 16 && mixes(w)
        }
        var first: String?
        for line in lines {
            let words = tokens(line)
            if let at = words.firstIndex(where: { ["MODEL", "MODELO", "MOD"].contains($0) }), at + 1 < words.count {
                let next = words[(at + 1)...].prefix(4).joined(separator: " ")
                if next.count >= 3, next.contains(where: \.isNumber) { return next }
            }
            if words.contains(where: { ["SERIAL", "SERIE", "SN", "N"].contains($0) }) { continue }
            if first == nil { first = words.first(where: looksLikeOne) }
        }
        return first
    }

    /// Model numbers inside a store's product name, for shops that give no model field.
    static func modelWords(in name: String) -> [String] {
        tokens(name).filter(mixes)
    }

    /// Letters and digits together, and not a size like "908MM" or "100CM".
    private static func mixes(_ w: String) -> Bool {
        guard w.count >= 5, w.filter(\.isNumber).count >= 2, w.filter(\.isLetter).count >= 2 else { return false }
        if w.hasSuffix("MM"), w.dropLast(2).last?.isNumber == true { return false }
        return !(w.first!.isNumber && w.drop(while: \.isNumber).allSatisfy(\.isLetter))
    }
}

/// A product whose sizes and features were read from its maker and its box, kept in the app.
struct KnownProduct: Codable, Equatable {
    var aliases: [String]
    var skus: [String]
    var barcodes: [String]
    var finding: ProductFinding
}

// MARK: into the plan

extension KItem {
    /// What it looks like: the owned piece's own features, or what a store product's name says.
    var look: KLook? {
        guard kind.hasProductShape, corner == nil else { return nil }
        if let own { return own.look }
        if kind.isSetIntoCabinet { return nil }
        return product.map { KLook.guess(kind, from: $0.name) }
    }

    /// A new item for something the person owns.
    init(owned f: ProductFinding, wall: Int?) {
        self.init(kind: f.itemKind, wall: wall)
        take(f)
        guard kind.isSetIntoCabinet else { return }
        func upToCm(_ mm: Double) -> Double { (mm / 10).rounded(.up) * 10 }
        width = upToCm(max(f.minBase, f.width + 60))
        if f.depth + 40 > depth { depth = upToCm(f.depth + 40) }
    }

    /// Becomes this product where it stands. A sink or a cooktop goes into the
    /// cabinet that is there, which keeps its size; anything else takes the product's.
    mutating func take(_ f: ProductFinding) {
        name = f.title
        product = nil
        scanned = false
        own = KOwnPiece(brand: f.brand, model: f.model, widthMM: f.width, depthMM: f.depth, heightMM: f.height,
                        minBaseMM: f.minBase, mounting: f.mounting, notes: f.notes)
        own?.look = f.look
        own?.widthFrom = f.widthFrom
        own?.depthFrom = f.depthFrom
        own?.heightFrom = f.heightFrom
        own?.depthWithHandlesMM = f.depthWithHandles > f.depth ? f.depthWithHandles : nil
        own?.bodyDepthMM = f.bodyDepth > 0 ? f.bodyDepth : nil
        own?.bodyHeightMM = f.bodyHeight > 0 ? f.bodyHeight : nil
        own?.sku = f.sku.isEmpty ? nil : f.sku
        own?.image = f.image.isEmpty ? nil : f.image
        own?.url = f.url.isEmpty ? nil : f.url
        own?.source = f.source.isEmpty ? nil : f.source
        if kind.isSetIntoCabinet { return }
        unmeasured = nil
        if f.width > 0 { width = f.width }
        if f.depth > 0 { depth = f.depth }
        if f.height > 0 { height = f.height }
    }
}

extension KItem {
    /// Another kind picked in the item's own sheet. A sink or a hob has its own size inside its cabinet's, so
    /// what was known of the product means nothing once it stops being one, or becomes one.
    mutating func become(_ other: KItemKind) {
        guard other != kind else { return }
        if own != nil {
            if kind.isSetIntoCabinet || other.isSetIntoCabinet { own = nil } else { own?.look = KLook.guess(other, from: name) }
        }
        kind = other
    }

    /// A size typed in the item's own sheet. For something owned it is that product's size, now measured.
    mutating func measure(_ side: KMeasure, _ mm: Double) {
        if var piece = own, !kind.isSetIntoCabinet {
            let now = side == .width ? width : side == .depth ? depth : height
            // The field shows one decimal: rounding to it is not somebody measuring.
            guard abs(mm - now) >= 0.6 else { return }
            // What is drawn from the size follows in proportion, and comes back when a 0 is typed over.
            let k = max(mm, 1) / max(now, 1)
            switch side {
            case .width: piece.widthMM = mm; piece.widthFrom = .typed
            case .depth:
                piece.depthMM = mm; piece.depthFrom = .typed
                piece.depthWithHandlesMM = piece.depthWithHandlesMM.map { $0 * k }
                piece.bodyDepthMM = piece.bodyDepthMM.map { $0 * k }
            case .height:
                piece.heightMM = mm; piece.heightFrom = .typed
                piece.bodyHeightMM = piece.bodyHeightMM.map { $0 * k }
            }
            own = piece
        }
        switch side {
        case .width: width = mm
        case .depth: depth = mm
        case .height: height = mm
        }
        if kind.isCabinetry, product == nil { settle(side == .width ? .along : side == .depth ? .depth : .height) }
    }

    /// Somebody gave this size: it is no longer a usual one, nor one to be measured.
    mutating func settle(_ size: KCornerSize) {
        corner?.toMeasure.removeAll { $0 == size }
        unmeasured?.removeAll { $0 == size }
        drawn?.removeAll { $0 == size }
        if drawn?.isEmpty == true { drawn = nil }
        if given?.contains(size) != true { given = (given ?? []) + [size] }
    }
}

extension KitchenPlan {
    /// Something owned, new in the plan: at the next free place on the wall, or in the middle of the room.
    mutating func add(_ f: ProductFinding, wall: Int?) -> UUID {
        var it = KItem(owned: f, wall: wallCount == 0 ? nil : wall)
        if let w = it.wall {
            it.offset = nextFreeOffset(wall: w, width: it.width, mount: it.mount, height: it.height)
        } else {
            var c = P2(0, 0)
            for p in corners { c += p }
            if !corners.isEmpty { c /= Double(corners.count) }
            it.centre = P2((c.x / 10).rounded() * 10, (c.y / 10).rounded() * 10)
        }
        items.append(it)
        return it.id
    }

    /// What a product of this kind could take the place of.
    func places(for kind: KItemKind) -> [KItem] {
        items.filter { $0.kind == kind && $0.corner == nil }
    }

    /// Makes the item already in the plan this product, where it stands. One that stood against
    /// the wall's right end stays there; otherwise its left edge stays.
    mutating func replace(_ id: UUID, with f: ProductFinding) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].corner == nil else { return }
        let before = items[i]
        items[i].kind = f.itemKind
        items[i].take(f)
        guard let w = before.wall, w >= 0, w < wallCount else { return }
        let length = wallLength(w)
        if before.offset > 5, abs(before.offset + before.width - length) < 5 {
            items[i].offset = max(0, length - items[i].width)
        }
    }
}

// MARK: its shape

/// One solid of a product's shape, in the item's own frame: x from its left
/// edge as you face it, y up from its bottom, z out from the wall.
struct KPart: Equatable {
    enum Shape: Equatable {
        case box(SIMD3<Double>, round: Double)
        /// Lying along x, y or z (0, 1, 2).
        case tube(radius: Double, length: Double, axis: Int)
        /// Flat and level: an outline from above (x, z) with holes, `thick` high.
        case plate([P2], holes: [[P2]], thick: Double)
        /// A bent bar: its outline along x or y (0, 1) and out from the wall (z), `wide` across.
        case bow([P2], wide: Double, axis: Int)
    }
    enum Skin: String, Equatable {
        /// The product's own finish, on its front and on its sides.
        case finish, side
        case steel, chrome, black, glossBlack, window, screen, seam, clearGlass, cabinet, door, board, worktop, inside
    }
    var shape: Shape
    /// A plate's outline is already in place, so only the height of its middle counts, and for a bow only
    /// where it is across.
    var centre: SIMD3<Double>
    var skin: Skin
    /// Radians about x, then about y.
    var tilt: Double = 0
    var turn: Double = 0
    /// Its own colour, where somebody has chosen one. nil keeps the skin's.
    var tint: KTint? = nil

    /// The smallest and largest corner it reaches.
    var reach: (lo: SIMD3<Double>, hi: SIMD3<Double>) {
        switch shape {
        case .box(let size, _):
            let a = abs(cos(tilt)), b = abs(sin(tilt)), c = abs(cos(turn)), d = abs(sin(turn))
            let y = size.y * a + size.z * b, z = size.y * b + size.z * a
            let half = SIMD3(size.x * c + z * d, y, size.x * d + z * c) / 2
            return (centre - half, centre + half)
        case .tube(let r, let length, let axis):
            var half = SIMD3(r, r, r)
            half[axis] = length / 2
            return (centre - half, centre + half)
        case .plate(let outline, _, let thick):
            var lo = SIMD3(Double.infinity, centre.y - thick / 2, Double.infinity)
            var hi = SIMD3(-Double.infinity, centre.y + thick / 2, -Double.infinity)
            for p in outline {
                lo.x = min(lo.x, p.x); lo.z = min(lo.z, p.y)
                hi.x = max(hi.x, p.x); hi.z = max(hi.z, p.y)
            }
            return (lo, hi)
        case .bow(let outline, let wide, let axis):
            let along = outline.map(\.x), out = outline.map(\.y), across = centre[1 - axis]
            let a = SIMD2(along.min() ?? 0, along.max() ?? 0), b = SIMD2(across - wide / 2, across + wide / 2)
            let x = axis == 0 ? a : b, y = axis == 0 ? b : a
            return (SIMD3(x.x, y.x, out.min() ?? 0), SIMD3(x.y, y.y, out.max() ?? 0))
        }
    }

    static func reach(of parts: [KPart]) -> (lo: SIMD3<Double>, hi: SIMD3<Double>) {
        var lo = SIMD3(repeating: Double.infinity), hi = SIMD3(repeating: -Double.infinity)
        for p in parts {
            let r = p.reach
            for i in 0..<3 {
                lo[i] = min(lo[i], r.lo[i])
                hi[i] = max(hi[i], r.hi[i])
            }
        }
        return (lo, hi)
    }
}

/// A rectangle from above with rounded corners. `a` is its back-left corner, `b` its front-right.
func roundedOutline(_ a: P2, _ b: P2, back: Double, front: Double) -> [P2] {
    let most = min(b.x - a.x, b.y - a.y) / 2
    let rb = max(0, min(back, most)), rf = max(0, min(front, most))
    var points: [P2] = []
    func corner(_ c: P2, _ r: Double, from start: Double) {
        if r < 1 { points.append(c); return }
        for k in 0...6 {
            let t = start + Double(k) / 6 * Double.pi / 2
            points.append(c + P2(cos(t), sin(t)) * r)
        }
    }
    corner(rb < 1 ? a : a + P2(rb, rb), rb, from: Double.pi)
    corner(rb < 1 ? P2(b.x, a.y) : P2(b.x - rb, a.y + rb), rb, from: -Double.pi / 2)
    corner(rf < 1 ? b : b - P2(rf, rf), rf, from: 0)
    corner(rf < 1 ? P2(a.x, b.y) : P2(a.x + rf, b.y - rf), rf, from: Double.pi / 2)
    return points
}

extension KItem {
    /// The product drawn from solids at this item's exact width, depth and height. Handles and a tap reach
    /// past that box, as they do on the real thing. nil for what stays a plain box.
    var productParts: [KPart]? {
        guard let look, isRealSize else { return nil }
        switch kind {
        case .fridge: return fridgeParts(look)
        case .stove: return stoveParts(look)
        case .sink: return carrierParts() + sinkParts(look, KCabinetStyle())
        case .cooktop: return carrierParts() + cooktopParts(look, KCabinetStyle())
        case .hood: return hoodParts()
        case .washer: return washerParts(look)
        case .dishwasher: return dishwasherParts()
        case .microwave: return microwaveParts()
        default: return nil
        }
    }

    /// Below these no such product exists: the size is a slip, or still being typed, and a plain box shows it.
    private var isRealSize: Bool {
        switch kind {
        case .fridge, .stove, .dishwasher: return width >= 200 && depth >= 200 && height >= 400
        case .washer: return width >= 200 && depth >= 200 && height >= 300
        case .sink, .cooktop:
            let own = own ?? KOwnPiece()
            return width >= 200 && depth >= 200 && height >= 300
                && (own.widthMM <= 0 || own.widthMM >= 150) && (own.depthMM <= 0 || own.depthMM >= 150)
        case .hood: return width >= 200 && depth >= 150 && height >= 40
        default: return width >= 200 && depth >= 150 && height >= 120
        }
    }

    /// How far the handles stand out: as measured, or a usual amount.
    private var handleReach: Double {
        if let whole = own?.depthWithHandlesMM, whole > depth { return min(whole - depth, 150) }
        return 45
    }

    /// A box by its two corners.
    private func box(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>, _ z: ClosedRange<Double>, _ skin: KPart.Skin,
                     round: Double = 0) -> KPart {
        KPart(shape: .box(SIMD3(x.upperBound - x.lowerBound, y.upperBound - y.lowerBound, z.upperBound - z.lowerBound), round: round),
              centre: SIMD3(x.lowerBound + x.upperBound, y.lowerBound + y.upperBound, z.lowerBound + z.upperBound) / 2, skin: skin)
    }

    /// A handle from `a` to `b` along x or y, standing `out` from the face at `z`. A curved one bows out from its ends.
    private func handle(along axis: Int, from a: Double, to b: Double, at other: Double, face z: Double, out: Double, curved: Bool) -> [KPart] {
        let thick = min(16.0, out * 0.5), wide = 24.0
        guard b - a > 60, out > 6 else { return [] }
        func piece(_ mid: Double, _ length: Double, _ depth: Double) -> KPart {
            let size = axis == 1 ? SIMD3(wide, length, thick) : SIMD3(length, wide, thick)
            let at = axis == 1 ? SIMD3(other, mid, depth) : SIMD3(mid, other, depth)
            return KPart(shape: .box(size, round: 5), centre: at, skin: .chrome)
        }
        let front = z + out - thick / 2
        if !curved {
            var parts = [piece((a + b) / 2, b - a, front)]
            for end in [a + 30, b - 30] {
                let size = axis == 1 ? SIMD3(wide * 0.8, 24, out - thick / 2) : SIMD3(24, wide * 0.8, out - thick / 2)
                let at = axis == 1 ? SIMD3(other, end, z + (out - thick / 2) / 2) : SIMD3(end, other, z + (out - thick / 2) / 2)
                parts.append(KPart(shape: .box(size, round: 3), centre: at, skin: .chrome))
            }
            return parts
        }
        let steps = 40
        // The bar's middle line, then its two sides at half its thickness from that.
        let line = (0...steps).map { k -> P2 in
            let t = Double(k) / Double(steps)
            return P2(a + (b - a) * t, z + thick / 2 + (out - thick) * pow(max(0, sin(Double.pi * t)), 0.55))
        }
        func edge(_ k: Int, _ side: Double) -> P2 {
            let way = simd_normalize(line[min(k + 1, steps)] - line[max(k - 1, 0)])
            let p = line[k] + P2(-way.y, way.x) * (side * thick / 2)
            return P2(p.x, max(z, p.y))
        }
        let outline = (0...steps).map { edge($0, 1) } + (0...steps).reversed().map { edge($0, -1) }
        let at = axis == 1 ? SIMD3(other, 0, 0) : SIMD3(0, other, 0)
        return [KPart(shape: .bow(outline, wide: wide, axis: axis), centre: at, skin: .chrome)]
    }

    // MARK: a fridge

    private func fridgeParts(_ look: KLook) -> [KPart] {
        let w = width, d = depth, h = height, gap = 6.0, foot = 35.0
        let body = min(d - 30, own?.bodyDepthMM ?? (d - 75))
        let top = min(h, own?.bodyHeightMM ?? h * 0.982)
        let small = h < 1000
        var parts = [box(20...(w - 20), 0...foot, 40...(body - 20), .black),
                     box(0...w, foot...top, 0...body, .side, round: 4),
                     box(8...(w - 8), (foot + 6)...(top - 6), body...(body + 10), .seam)]
        if h - top > 4 {
            // The hinge covers, which are the highest point.
            for x in [12.0...112.0, (w - 112)...(w - 12)] { parts.append(box(x, top...h, (body - 70)...(body + 40), .side, round: 4)) }
        }
        let z = (body + 10)...d

        func door(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>, dispenser: Bool = false) {
            guard dispenser, x.upperBound - x.lowerBound > 330, y.upperBound - y.lowerBound > 700 else {
                parts.append(box(x, y, z, .finish, round: 8))
                return
            }
            // The door is built round the dispenser's opening, so the recess is a real one.
            let mid = x.lowerBound + (x.upperBound - x.lowerBound) * 0.56, half = 118.0
            let low = y.lowerBound + min(190, (y.upperBound - y.lowerBound) * 0.17), high = low + 415
            let hole = (mid - half)...(mid + half)
            parts.append(box(x.lowerBound...hole.lowerBound, y, z, .finish))
            parts.append(box(hole.upperBound...x.upperBound, y, z, .finish))
            parts.append(box(hole, y.lowerBound...low, z, .finish))
            parts.append(box(hole, high...y.upperBound, z, .finish))
            parts.append(box(hole, low...high, (d - 62)...(d - 58), .steel))
            parts.append(box(hole, low...(low + 14), (d - 60)...(d - 2), .black))
            parts.append(box(hole.lowerBound...(hole.lowerBound + 6), low...high, (d - 60)...(d - 1), .black))
            parts.append(box((hole.upperBound - 6)...hole.upperBound, low...high, (d - 60)...(d - 1), .black))
            // The panel with the display, the spout and the lever.
            parts.append(box((mid - 100)...(mid + 100), (high - 118)...(high + 12), (d - 20)...(d + 4), .steel, round: 4))
            parts.append(box((mid - 84)...(mid + 84), (high - 62)...(high - 26), (d + 3)...(d + 5), .screen))
            parts.append(box((mid - 36)...(mid + 36), (high - 160)...(high - 118), (d - 50)...(d - 10), .steel, round: 6))
            parts.append(box((mid - 30)...(mid + 30), (high - 262)...(high - 160), (d - 56)...(d - 46), .chrome, round: 4))
        }

        func upright(_ x: Double, _ y: ClosedRange<Double>) {
            guard look.handles != .hidden else { return }
            let span = y.upperBound - y.lowerBound
            parts += handle(along: 1, from: y.lowerBound + span * 0.12, to: y.upperBound - span * 0.10, at: x, face: d,
                            out: handleReach, curved: look.handles == .curved)
        }
        func across(_ x: ClosedRange<Double>, _ y: Double) {
            guard look.handles != .hidden else { return }
            let span = x.upperBound - x.lowerBound
            parts += handle(along: 0, from: x.lowerBound + span * 0.06, to: x.upperBound - span * 0.06, at: y, face: d,
                            out: handleReach, curved: look.handles == .curved)
        }

        let tall = top - foot
        switch look.doors {
        case .french, .bottomFreezer:
            let drawers = max(1, look.freezerDrawers)
            let split = foot + tall * (drawers > 1 ? 0.45 : 0.375)
            let each = (split - foot) / Double(drawers)
            for k in 0..<drawers {
                let low = foot + each * Double(k)
                door(0...w, low...(low + each - gap))
                across(0...w, low + each - gap - min(70, each * 0.2))
            }
            if look.doors == .french {
                let half = (w - gap) / 2
                door(0...half, split...top, dispenser: look.dispenser == .left)
                door((half + gap)...w, split...top, dispenser: look.dispenser == .right)
                upright(half - 40, split...top)
                upright(half + gap + 40, split...top)
            } else {
                door(0...w, split...top)
                upright(w - 50, split...top)
            }
        case .sideBySide:
            let cut = w * 0.44
            door(0...(cut - gap / 2), foot...top, dispenser: look.dispenser == .left)
            door((cut + gap / 2)...w, foot...top, dispenser: look.dispenser == .right)
            upright(cut - 45, (foot + tall * 0.2)...(top - tall * 0.1))
            upright(cut + 45, (foot + tall * 0.2)...(top - tall * 0.1))
        case .topFreezer:
            let split = foot + tall * 0.68
            door(0...w, foot...(split - gap))
            door(0...w, split...top)
            upright(50, (split - gap - tall * 0.38)...(split - gap))
            upright(50, split...(split + tall * 0.24))
        case .single:
            door(0...w, foot...top)
            upright(small ? 40 : 50, (foot + tall * 0.35)...(top - tall * 0.1))
        }
        return parts
    }

    // MARK: a stove

    /// Burners with their grates over an area `x` by `z` whose surface is at `y`. Nothing is higher than `top`.
    private func burnerParts(_ count: Int, x: ClosedRange<Double>, z: ClosedRange<Double>, y: Double, top: Double) -> [KPart] {
        guard count > 0, top - y > 12 else { return [] }
        let w = x.upperBound - x.lowerBound, d = z.upperBound - z.lowerBound
        var spots: [(P2, Double)] = []
        // An odd one goes in the middle and is the big one.
        let pairs = count / 2
        for k in 0..<pairs {
            let u = pairs == 1 ? 0.5 : (count % 2 == 1 || pairs == 2 ? (k == 0 ? 0.17 : 0.83) : (Double(k) + 0.5) / Double(pairs))
            let across = count % 2 == 1 && pairs > 2 ? (Double(k) + 0.5) / Double(pairs) : u
            spots.append((P2(across, 0.27), 34))
            spots.append((P2(across, 0.74), 42))
        }
        if count % 2 == 1 { spots.append((P2(0.5, 0.5), 58)) }
        var parts: [KPart] = []
        let rise = top - y
        for (at, r) in spots {
            let c = P2(x.lowerBound + at.x * w, z.lowerBound + at.y * d)
            let size = min(r, w * 0.09, d * 0.11)
            parts.append(KPart(shape: .tube(radius: size, length: rise * 0.30, axis: 1), centre: SIMD3(c.x, y + rise * 0.15, c.y), skin: .steel))
            parts.append(KPart(shape: .tube(radius: size * 0.78, length: rise * 0.22, axis: 1), centre: SIMD3(c.x, y + rise * 0.41, c.y), skin: .black))
        }
        // Cast grates in sections side by side.
        let sections = w > 640 ? 3 : 2, bar = 11.0
        let lower = top - bar
        for s in 0..<sections {
            let a = x.lowerBound + w * Double(s) / Double(sections) + 5, b = x.lowerBound + w * Double(s + 1) / Double(sections) - 5
            let n = z.lowerBound + 8, f = z.upperBound - 8
            for zz in [n, (n + f) / 2 - bar / 2, f - bar] { parts.append(box(a...b, lower...top, zz...(zz + bar), .black, round: 2)) }
            for xx in [a, (a + b) / 2 - bar / 2, b - bar] { parts.append(box(xx...(xx + bar), lower...top, n...f, .black, round: 2)) }
            for xx in [a, b - bar] {
                for zz in [n, f - bar] { parts.append(box(xx...(xx + bar), y...lower, zz...(zz + bar), .black)) }
            }
        }
        return parts
    }

    private func knob(_ x: Double, _ y: Double, face z: Double, radius r: Double) -> [KPart] {
        [KPart(shape: .tube(radius: r, length: 10, axis: 2), centre: SIMD3(x, y, z + 5), skin: .steel),
         KPart(shape: .tube(radius: r * 0.82, length: 24, axis: 2), centre: SIMD3(x, y, z + 20), skin: .chrome),
         box((x - 3)...(x + 3), (y - r * 0.7)...(y + r * 0.7), (z + 31)...(z + 34), .seam)]
    }

    private func stoveParts(_ look: KLook) -> [KPart] {
        let w = width, d = depth, h = height
        // Heights as shares of the whole, taken from a 91 cm range.
        func at(_ share: Double) -> Double { h * share }
        let foot = at(0.022), skin = 45.0, back = d - skin
        let lid = look.glassLid ? 6.0 : 0
        let hob = h - 48
        var parts: [KPart] = []
        for x in [70.0, w - 70] {
            for z in [70.0, d - 90] {
                parts.append(KPart(shape: .tube(radius: 20, length: foot, axis: 1), centre: SIMD3(x, foot / 2, z), skin: .black))
            }
        }
        parts.append(box(0...w, foot...(hob - 10), 0...back, .side, round: 3))
        // Storage drawer, oven door with its window, and the band that carries the handle.
        parts.append(box(0...w, foot...(at(0.195) - 3), back...d, .finish, round: 4))
        parts.append(box(0...w, at(0.195)...at(0.735), back...(d - 2), .glossBlack, round: 4))
        parts.append(box((w * 0.165)...(w * 0.835), at(0.43)...at(0.71), (d - 3)...d, .window, round: 2))
        parts.append(box(0...w, at(0.735)...(at(0.87) - 4), back...d, .finish, round: 4))
        if look.handles != .hidden {
            parts += handle(along: 0, from: w * 0.02, to: w * 0.98, at: at(0.805), face: d, out: handleReach, curved: look.handles == .curved)
        }
        // Control panel: burner knobs on both sides of the oven's display and dial.
        let face = d - 6
        parts.append(box(0...w, at(0.87)...(hob + 6), back...face, .finish, round: 6))
        let y = (at(0.87) + hob + 6) / 2 - 2, r = min(31.0, w * 0.042)
        let left = (look.burners + 1) / 2, right = look.burners / 2
        for k in 0..<left { parts += knob(w * 0.067 + Double(k) * w * 0.103, y, face: face, radius: r) }
        for k in 0..<right { parts += knob(w * 0.933 - Double(k) * w * 0.103, y, face: face, radius: r) }
        let from = w * 0.067 + Double(max(left, 1) - 1) * w * 0.103 + r + 24
        let to = min(from + w * 0.305, w * 0.933 - Double(max(right, 1) - 1) * w * 0.103 - r - 16)
        if to - from > 90 {
            parts.append(box(from...to, (y - 38)...(y + 38), (face - 2)...(face + 3), .glossBlack, round: 2))
            parts.append(box((from + 26)...(from + 74), (y - 9)...(y + 9), (face + 2)...(face + 4), .screen))
            parts += knob(to - 56, y, face: face + 2, radius: r * 0.8)
        }
        // The hob, its burners and the glass cover lying closed.
        parts.append(box(0...w, (hob - 10)...hob, 0...back, .steel, round: 3))
        parts.append(box(14...(w - 14), hob...(hob + 3), 40...(d - 70), .glossBlack))
        parts += burnerParts(look.burners, x: 20...(w - 20), z: 50...(d - 78), y: hob + 3, top: h - lid - 2)
        if lid > 0 {
            parts.append(box(6...(w - 6), (h - lid)...h, 20...(d - 60), .clearGlass, round: 2))
            parts.append(box(6...(w - 6), hob...h, 6...20, .steel, round: 2))
        } else {
            parts.append(box(0...w, hob...h, 0...18, .steel, round: 2))
        }
        return parts
    }

    // MARK: set into a cabinet

    /// The cabinet that carries a sink or a cooktop: open on top, with its doors. A plain box while a size is still being typed.
    private func carrierParts() -> [KPart] {
        if let cabinet = KCabinet.plain(self, style: KCabinetStyle()) { return cabinet.parts() }
        return [box(0...width, 0...max(height - 40, 1), 0...depth, .cabinet)]
    }

    /// The worktop and the sink or hob in it, without the cabinet. nil for sizes no such thing has.
    func setIntoParts(_ style: KCabinetStyle) -> [KPart]? {
        guard kind.isSetIntoCabinet, corner == nil, isRealSize else { return nil }
        // One that nobody has chosen yet is drawn as a usual one.
        let look = own?.look ?? KLook.guess(kind, from: name)
        return kind == .sink ? sinkParts(look, style) : cooktopParts(look, style)
    }

    /// What of a sink meets its cabinet or leaves too little worktop, or nil when it fits.
    func sinkClash(_ style: KCabinetStyle) -> KitchenPlan.BeforeCutting? {
        guard kind == .sink, let own, own.widthMM > 0, own.depthMM > 0, own.widthFrom != .estimated, own.depthFrom != .estimated else { return nil }
        let top = depth + style.overhang, (a, b) = insetCorners(style), t = style.board
        let left = min(a.y, top - b.y)
        func clash(_ es: String, _ en: String) -> KitchenPlan.BeforeCutting { .init(es: es, en: en) }
        if left < 20 {
            return clash("la pieza mide \(tallerCm(own.depthMM)) cm de fondo y la cubierta \(tallerCm(top)) cm: solo quedan \(tallerCm(max(0, left))) cm de cubierta delante o detrás de ella",
                         "it is \(cmText(own.depthMM)) deep and the worktop \(cmText(top)), so only \(cmText(max(0, left))) of worktop is left in front of or behind it.")
        }
        let dividers = KCabinet.plain(self, style: style)?.panels.filter { $0.role == .divider } ?? []
        for bowl in own.look?.bowls ?? [] {
            let x = a.x + bowl.x, z = b.y - bowl.front
            if x < t || x + bowl.width > width - t { return clash("una tina choca con el costado del mueble", "a bowl meets the side of its cabinet.") }
            if z > depth - style.front - KCabinetStyle.bumper - t { return clash("una tina choca con el travesaño del frente", "a bowl meets the front rail of its cabinet.") }
            if z - bowl.depth < t { return clash("una tina choca con el travesaño trasero", "a bowl meets the back rail of its cabinet.") }
            let low = height - max(bowl.deep, 60)
            if dividers.contains(where: { x < $0.hi.x - 0.5 && x + bowl.width > $0.lo.x + 0.5 && low < $0.hi.y - 0.5 && z > $0.lo.z && z - bowl.depth < $0.hi.z }) {
                return clash("una tina choca con la división entre las puertas: no cortar así. Hacer el mueble con dos puertas, sin división, o cambiar su ancho",
                             "a bowl meets the upright board between the doors. Give the cabinet two doors, so it has no such board, or another width.")
            }
        }
        return nil
    }

    /// Where the piece sits on the worktop: in the middle, or as near as it fits. Back-left and front-right corners.
    func insetCorners(_ style: KCabinetStyle) -> (a: P2, b: P2) {
        let w = own?.widthMM ?? 0, d = own?.depthMM ?? 0, top = depth + style.overhang
        let wide = w > 0 ? w : width - 60, deep = d > 0 ? d : depth - 60
        let a = P2((width - wide) / 2, max(0, (top - deep) / 2))
        return (a, a + P2(wide, deep))
    }

    private func sinkParts(_ look: KLook, _ style: KCabinetStyle) -> [KPart] {
        let top = height, (a, b) = insetCorners(style), front = depth + style.overhang, thick = max(style.worktop, 1)
        let deepest = own?.heightMM ?? 0
        let bowls = look.bowls.isEmpty ? KLook.evenBowls(1, width: b.x - a.x, depth: b.y - a.y, deep: deepest) : look.bowls
        func outline(_ bowl: KBowl, grow: Double = 0) -> [P2] {
            // The sink's front edge is the one away from the wall.
            let right = b.y - bowl.front
            return roundedOutline(P2(a.x + bowl.x - grow, right - bowl.depth - grow), P2(a.x + bowl.x + bowl.width + grow, right + grow),
                                  back: bowl.backRound + grow, front: bowl.frontRound + grow)
        }
        var parts: [KPart] = []
        let slab = [P2(0, 0), P2(width, 0), P2(width, front), P2(0, front)]
        let cut = roundedOutline(a + P2(12, 12), b - P2(12, 12), back: 20, front: 20)
        parts.append(KPart(shape: .plate(slab, holes: [cut], thick: thick), centre: SIMD3(0, top - thick / 2, 0), skin: .worktop))
        // The steel rim with the bowls cut out of it, lying on the worktop.
        parts.append(KPart(shape: .plate(roundedOutline(a, b, back: 22, front: 22), holes: bowls.map { outline($0) }, thick: 3),
                           centre: SIMD3(0, top + 1.5, 0), skin: .steel))
        for bowl in bowls {
            let deep = min(max(bowl.deep, 60), height - 160)
            parts.append(KPart(shape: .plate(outline(bowl, grow: 3), holes: [outline(bowl)], thick: deep), centre: SIMD3(0, top - deep / 2, 0), skin: .inside))
            parts.append(KPart(shape: .plate(outline(bowl, grow: 3), holes: [], thick: 3), centre: SIMD3(0, top - deep - 1.5, 0), skin: .inside))
            let mid = P2(a.x + bowl.x + bowl.width / 2, b.y - bowl.front - bowl.depth * 0.72)
            parts.append(KPart(shape: .tube(radius: 57, length: 3, axis: 1), centre: SIMD3(mid.x, top - deep + 1.5, mid.y), skin: .chrome))
            parts.append(KPart(shape: .tube(radius: 38, length: 4, axis: 1), centre: SIMD3(mid.x, top - deep + 2.2, mid.y), skin: .seam))
        }
        if look.tap {
            // A tall curved tap. Its size is a usual one: boxes do not print it.
            let x = a.x + (look.tapAt ?? (b.x - a.x) / 2), z = a.y + 42, r = 13.0, bend = 85.0, up = 250.0
            parts.append(KPart(shape: .tube(radius: 26, length: 40, axis: 1), centre: SIMD3(x, top + 23, z), skin: .chrome))
            parts.append(KPart(shape: .tube(radius: r, length: up, axis: 1), centre: SIMD3(x, top + 3 + up / 2, z), skin: .chrome))
            parts.append(box((x + 20)...(x + 80), (top + 30)...(top + 44), (z - 7)...(z + 7), .chrome, round: 4))
            let steps = 12
            for k in 0..<steps {
                let t = (Double(k) + 0.5) / Double(steps) * Double.pi
                let length = bend * Double.pi / Double(steps) + 5
                var p = KPart(shape: .box(SIMD3(r * 2, length, r * 2), round: 10),
                              centre: SIMD3(x, top + 3 + up + bend * sin(t), z + bend - bend * cos(t)), skin: .chrome)
                p.tilt = t
                parts.append(p)
            }
            parts.append(KPart(shape: .tube(radius: 17, length: 110, axis: 1), centre: SIMD3(x, top + 3 + up - 50, z + 2 * bend), skin: .chrome))
        }
        return parts
    }

    private func cooktopParts(_ look: KLook, _ style: KCabinetStyle) -> [KPart] {
        let top = height, (a, b) = insetCorners(style), front = depth + style.overhang, thick = max(style.worktop, 1)
        var parts: [KPart] = []
        let slab = [P2(0, 0), P2(width, 0), P2(width, front), P2(0, front)]
        parts.append(KPart(shape: .plate(slab, holes: [], thick: thick), centre: SIMD3(0, top - thick / 2, 0), skin: .worktop))
        let dark = look.finish == .black || look.finish == .blackSteel
        parts.append(KPart(shape: .plate(roundedOutline(a, b, back: 12, front: 12), holes: [], thick: 8), centre: SIMD3(0, top + 4, 0),
                           skin: dark ? .glossBlack : .steel))
        parts += burnerParts(look.burners, x: (a.x + 20)...(b.x - 20), z: (a.y + 15)...(b.y - 75), y: top + 8, top: top + 48)
        for k in 0..<look.burners {
            let x = (a.x + b.x) / 2 + (Double(k) - Double(look.burners - 1) / 2) * 62
            parts.append(KPart(shape: .tube(radius: 19, length: 22, axis: 1), centre: SIMD3(x, top + 19, b.y - 38), skin: .chrome))
        }
        return parts
    }

    // MARK: the rest

    private func hoodParts() -> [KPart] {
        let w = width, d = depth, h = height
        if h < 420 {
            return [box(0...w, 0...h, 0...d, .finish, round: 5),
                    box((w * 0.06)...(w * 0.94), -3...2, (d * 0.12)...(d * 0.8), .black),
                    box((w * 0.38)...(w * 0.62), (h * 0.12)...(h * 0.12 + min(26, h * 0.3)), (d - 1)...(d + 2), .glossBlack)]
        }
        let canopy = 75.0
        var parts = [box(0...w, 0...canopy, 0...d, .finish, round: 4),
                     box((w * 0.06)...(w * 0.94), -3...2, (d * 0.12)...(d * 0.85), .black),
                     box((w * 0.4)...(w * 0.6), 24...50, (d - 1)...(d + 2), .glossBlack)]
        // Steps that narrow from the canopy to the chimney.
        let steps = 6, rise = min(180, h * 0.22), pipe = min(300, w * 0.4), out = min(280, d * 0.6)
        for k in 0..<steps {
            let t = (Double(k) + 0.5) / Double(steps)
            let ww = w * 0.94 + (pipe - w * 0.94) * t, dd = d * 0.94 + (out - d * 0.94) * t
            let low = canopy + rise * Double(k) / Double(steps)
            parts.append(box(((w - ww) / 2)...((w + ww) / 2), low...(low + rise / Double(steps)), 0...dd, .finish))
        }
        parts.append(box(((w - pipe) / 2)...((w + pipe) / 2), (canopy + rise)...h, 0...out, .finish, round: 2))
        return parts
    }

    private func washerParts(_ look: KLook) -> [KPart] {
        let w = width, d = depth, h = height
        guard look.frontLoad else {
            let lid = h - 130
            return [box(0...w, 0...lid, 0...d, .finish, round: 14),
                    box(0...w, lid...h, 0...(d * 0.22), .glossBlack, round: 10),
                    box((w * 0.07)...(w * 0.93), (lid - 2)...(lid + 10), (d * 0.24)...(d * 0.95), .window, round: 6)]
        }
        let r = min(w, h) * 0.32, mid = h * 0.46
        return [box(0...w, 0...h, 0...(d - 12), .finish, round: 10),
                box(6...(w - 6), (h * 0.85)...(h - 8), (d - 14)...(d - 4), .glossBlack, round: 4),
                KPart(shape: .tube(radius: r, length: 14, axis: 2), centre: SIMD3(w / 2, mid, d - 9), skin: .chrome),
                KPart(shape: .tube(radius: r * 0.8, length: 14, axis: 2), centre: SIMD3(w / 2, mid, d - 7), skin: .window),
                KPart(shape: .tube(radius: h * 0.045, length: 12, axis: 2), centre: SIMD3(w / 2, h * 0.92, d - 6), skin: .steel)]
    }

    private func dishwasherParts() -> [KPart] {
        let w = width, d = depth, body = height - 40
        return [box(10...(w - 10), 0...95, 20...(d - 60), .black),
                box(0...w, 95...body, 0...(d - 25), .side),
                box(3...(w - 3), 98...(body - 4), (d - 25)...d, .finish, round: 4),
                KPart(shape: .plate([P2(0, 0), P2(w, 0), P2(w, d + 20), P2(0, d + 20)], holes: [], thick: 40), centre: SIMD3(0, height - 20, 0), skin: .worktop)]
            + handle(along: 0, from: w * 0.08, to: w * 0.92, at: body - 70, face: d, out: handleReach, curved: false)
    }

    private func microwaveParts() -> [KPart] {
        let w = width, d = depth, h = height
        return [box(0...w, 0...h, 0...(d - 10), .finish, round: 6),
                box(6...(w * 0.76), 8...(h - 8), (d - 12)...(d - 2), .glossBlack, round: 3),
                box((w * 0.08)...(w * 0.66), (h * 0.18)...(h * 0.82), (d - 3)...d, .window, round: 2),
                box((w * 0.78)...(w - 6), 8...(h - 8), (d - 12)...(d - 2), .glossBlack, round: 3),
                box((w * 0.81)...(w * 0.95), (h * 0.74)...(h * 0.86), (d - 3)...d, .screen)]
            + handle(along: 1, from: h * 0.12, to: h * 0.88, at: w * 0.735, face: d - 2, out: min(40, handleReach), curved: false)
    }
}
