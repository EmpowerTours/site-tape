import Foundation

/// Real products with their published sizes, read from a store's website by
/// tools/hd_catalog.py and bundled as Sources/Catalog/homedepot-acapulco.json.
/// Price and stock are a snapshot from `readAt`; the link is what to trust.
struct CatalogShop: Codable, Identifiable {
    let id: String
    let name: String
    let address: String
    let phone: String
    let hours: String

    /// "tel:" link for the phone number.
    var telURL: URL? {
        let digits = phone.filter(\.isNumber)
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }
}

struct CatalogOffer: Codable {
    let priceMXN: Double?
    let stock: Int?
}

/// Sold on its own page and needed with a product: the tank of a toilet bowl.
struct CatalogPart: Codable {
    let sku: String
    let name: String
    let url: String
    let image: String?
    let stores: [String: CatalogOffer]

    var lowestPrice: Double? { stores.values.compactMap(\.priceMXN).filter { $0 > 0 }.min() }
    var totalStock: Int { stores.values.compactMap(\.stock).reduce(0, +) }
}

struct CatalogItem: Codable, Identifiable {
    let id: String
    let kind: String
    let sku: String
    let name: String
    let brand: String
    let url: String
    /// The product's large catalogue photo.
    let image: String?
    let model: String?
    let widthMM: Double?
    let depthMM: Double?
    let heightMM: Double?
    let stores: [String: CatalogOffer]
    /// What has to be bought with it (a bowl's tank). Paired by tools/hd_catalog.py.
    let parts: [CatalogPart]?
    /// Why this product alone is not a working fixture, when nothing in the catalogue completes it.
    let caution: String?

    /// Its own price plus the parts it needs.
    var fullPrice: Double? {
        guard var total = lowestPrice else { return nil }
        for part in parts ?? [] { total += part.lowestPrice ?? 0 }
        return total
    }
    /// In stock only when every part is too.
    var fullStock: Int { ([totalStock] + (parts ?? []).map(\.totalStock)).min() ?? 0 }

    var itemKind: KItemKind { KItemKind(rawValue: kind) ?? .other }
    /// Has both sizes a plan needs.
    var hasFootprint: Bool { (widthMM ?? 0) > 0 && (depthMM ?? 0) > 0 }
    /// Has at least a width (a shower door has no depth of its own).
    var canPlace: Bool { (widthMM ?? 0) > 0 }
    var lowestPrice: Double? { stores.values.compactMap(\.priceMXN).filter { $0 > 0 }.min() }
    var totalStock: Int { stores.values.compactMap(\.stock).reduce(0, +) }

    var sizeText: String {
        func cm(_ mm: Double) -> String {
            let v = (mm / 10 * 10).rounded() / 10
            return abs(v - v.rounded()) < 0.05 ? String(Int(v.rounded())) : String(format: "%.1f", v)
        }
        guard let w = widthMM, w > 0 else { return "no size published" }
        guard let d = depthMM, d > 0 else { return "\(cm(w)) cm wide, depth not published" }
        if let h = heightMM, h > 0 { return "\(cm(w)) × \(cm(d)) × \(cm(h)) cm" }
        return "\(cm(w)) × \(cm(d)) cm"
    }

    /// The reference a placed item keeps.
    func reference(readAt: String) -> KProductRef {
        KProductRef(sku: sku, name: name, brand: brand, model: model ?? "", url: url,
                    priceMXN: lowestPrice, readAt: readAt,
                    parts: (parts ?? []).isEmpty ? nil : (parts ?? []).map {
                        KProductPart(sku: $0.sku, name: $0.name, url: $0.url, priceMXN: $0.lowestPrice)
                    },
                    image: image)
    }
}

struct Catalog: Codable {
    let source: String
    let readAt: String
    let note: String
    let stores: [CatalogShop]
    let items: [CatalogItem]

    /// The bundled store files, in the order they are offered.
    static let files = ["homedepot-acapulco", "liverpool-guerrero"]

    /// Every bundled store's products as one catalogue. nil when the app was built without any.
    static let shared: Catalog? = {
        var read: [Catalog] = []
        for name in files {
            if let url = Bundle.main.url(forResource: name, withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let one = try? JSONDecoder().decode(Catalog.self, from: data) {
                read.append(one)
            }
        }
        guard let first = read.first else { return nil }
        return Catalog(source: read.map(\.source).joined(separator: "; "), readAt: first.readAt, note: first.note,
                       stores: read.flatMap(\.stores), items: read.flatMap(\.items))
    }()

    /// The shops that list this product.
    func shops(for item: CatalogItem) -> [CatalogShop] { stores.filter { item.stores[$0.id] != nil } }

    /// A short list for the design server to choose from: for each kind the
    /// room uses, up to `perKind` products that have both sizes and are no
    /// wider than `maxWidth` nor deeper than `maxDepth` (0 = no limit). Those a
    /// store has in stock come first; the list is spread over different
    /// widths so the server has sizes to fit into the room. Price plays no part.
    func candidates(for room: KRoomType, maxWidth: Double = 0, maxDepth: Double = 0, perKind: Int = 8) -> [CatalogItem] {
        var out: [CatalogItem] = []
        for kind in kinds(for: room) where kind != .other {
            // A product that is not a working fixture on its own (a bowl for a flush valve) is never offered.
            let fit = items.filter { p in
                guard p.itemKind == kind, p.hasFootprint, p.lowestPrice != nil, p.caution == nil else { return false }
                if maxWidth > 0, (p.widthMM ?? 0) > maxWidth { return false }
                if maxDepth > 0, (p.depthMM ?? 0) > maxDepth { return false }
                return true
            }
            // In stock first, then by width, so the list is a spread of sizes and price plays no part.
            let ranked = fit.sorted { a, b in
                if (a.fullStock > 0) != (b.fullStock > 0) { return a.fullStock > 0 }
                return (a.widthMM ?? 0) < (b.widthMM ?? 0)
            }
            // A glass door or fixed panel is listed with the showers but is not a place to stand.
            let usable = kind == .shower ? ranked.filter { ($0.depthMM ?? 0) >= 600 } : ranked
            var picked: [CatalogItem] = []
            for p in usable where picked.count < perKind {
                let w = p.widthMM ?? 0
                if !picked.contains(where: { abs(($0.widthMM ?? 0) - w) < 50 }) {
                    picked.append(p)
                }
            }
            // Fewer distinct widths than places: fill up with the rest, in the same order.
            for p in usable where picked.count < perKind && !picked.contains(where: { $0.sku == p.sku }) {
                picked.append(p)
            }
            out.append(contentsOf: picked)
        }
        return out
    }

    /// Kinds this catalogue has, in catalogue order, for one kind of room.
    func kinds(for room: KRoomType) -> [KItemKind] {
        KItemKind.allCases.filter { k in k.offered(in: room) && items.contains { $0.itemKind == k } }
    }
}

// MARK: tiles

/// A floor or wall tile read from its maker's site by tools/interceramic_tiles.py.
struct CatalogTile: Codable, Identifiable {
    let sku: String
    let name: String
    let url: String
    let image: String
    let widthMM: Double
    let lengthMM: Double
    let boxM2: Double
    let waste: Double?
    /// "Piso y pared", "Pared", "Piso".
    let use: String
    let look: String
    let finish: String
    let colour: String
    let toOrder: Bool
    let stores: [String: CatalogOffer]

    var id: String { sku }
    var lowestPrice: Double? { stores.values.compactMap(\.priceMXN).filter { $0 > 0 }.min() }
    /// Boxes in stock across the areas read.
    var totalStock: Int { stores.values.compactMap(\.stock).reduce(0, +) }
    var forFloor: Bool { use.lowercased().contains("piso") }
    var forWall: Bool { use.lowercased().contains("pared") || use.lowercased().contains("muro") }
    var pricePerM2: Double? { lowestPrice.flatMap { boxM2 > 0 ? $0 / boxM2 : nil } }

    func chosen(readAt: String) -> KTile {
        KTile(sku: sku, name: name, url: url, image: image, widthMM: widthMM, lengthMM: lengthMM,
              boxM2: boxM2, waste: waste, priceMXN: lowestPrice, readAt: readAt)
    }
}

struct TileCatalog: Codable {
    let source: String
    let readAt: String
    let note: String
    let stores: [CatalogShop]
    let tiles: [CatalogTile]

    /// nil when the app was built without the tile file.
    static let shared: TileCatalog? = {
        guard let url = Bundle.main.url(forResource: "interceramic-tiles", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TileCatalog.self, from: data)
    }()
}
