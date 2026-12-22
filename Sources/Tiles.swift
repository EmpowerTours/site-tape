import SwiftUI

/// Floor and wall tile for one room: optional for each surface, with the
/// square metres, the boxes to buy and what they cost.
struct TilesScreen: View {
    @Binding var plan: KitchenPlan
    @Environment(\.dismiss) private var dismiss
    @State private var picking: Surface?

    enum Surface: String, Identifiable {
        case floor, walls
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    surface(.floor, tile: plan.floorTile, need: plan.floorTileNeed, area: plan.floorSquareMetres)
                } header: {
                    Text("Floor")
                } footer: {
                    Text(plan.closed
                         ? "The whole floor: tile runs under cabinets and fixtures. Leave it as it is if the floor is already done."
                         : "Close the room's outline to measure its floor.")
                }
                Section {
                    surface(.walls, tile: plan.wallTile, need: plan.wallTileNeed, area: plan.wallSquareMetres)
                    if plan.wallTile != nil {
                        Toggle("Tile up to the ceiling", isOn: Binding(
                            get: { plan.wallTileHeight == nil },
                            set: { plan.wallTileHeight = $0 ? nil : min(1200, plan.ceiling) }))
                        if plan.wallTileHeight != nil {
                            Stepper("Up to \(Int((plan.tiledHeight / 10).rounded())) cm from the floor",
                                    value: Binding(get: { plan.tiledHeight }, set: { plan.wallTileHeight = $0 }),
                                    in: 100...max(100, plan.ceiling), step: 50)
                        }
                    }
                } header: {
                    Text("Walls")
                } footer: {
                    Text("Every wall of the room up to that height, less doors and windows.")
                }
                if let total = totalCost {
                    Section {
                        LabeledContent("Tile for this room", value: String(format: "$%.0f MXN", total))
                    } footer: {
                        Text("Tile only, at the price per box when the catalogue was read (\(TileCatalog.shared?.readAt.prefix(10) ?? "")). Adhesive, grout and labour are not included. Buy every box from the same lot so the shade matches.")
                    }
                }
                if let shops = TileCatalog.shared?.stores {
                    Section("Interceramic") {
                        ForEach(shops) { shop in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shop.name).font(.subheadline)
                                Text(shop.address).font(.caption).foregroundStyle(.secondary)
                            }
                            if let tel = shop.telURL {
                                Link(destination: tel) { Label("Call \(shop.phone)", systemImage: "phone") }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Tiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $picking) { which in
                TilePicker(forFloor: which == .floor) { tile in
                    if which == .floor { plan.floorTile = tile } else { plan.wallTile = tile }
                }
            }
        }
    }

    private var totalCost: Double? {
        let costs = [plan.floorTileNeed?.cost, plan.wallTileNeed?.cost].compactMap { $0 }
        return costs.isEmpty ? nil : costs.reduce(0, +)
    }

    @ViewBuilder
    private func surface(_ which: Surface, tile: KTile?, need: KTileNeed?, area: Double) -> some View {
        LabeledContent("Area", value: String(format: "%.2f m²", area))
        if let tile, let need {
            VStack(alignment: .leading, spacing: 4) {
                Text(tile.name).font(.subheadline.weight(.semibold))
                Text("\(tile.sizeText) · a box covers \(String(format: "%.2f", tile.boxM2)) m²")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Buy", value: "\(need.boxes) \(need.boxes == 1 ? "box" : "boxes")")
            Text("\(String(format: "%.2f", need.area)) m² plus \(Int((need.waste * 100).rounded())) % for cuts\(tile.waste == nil ? " (usual allowance; the maker gives none)" : " (the maker's allowance)") is \(String(format: "%.2f", need.areaToBuy)) m². \(need.boxes) \(need.boxes == 1 ? "box covers" : "boxes cover") \(String(format: "%.2f", need.boxesArea)) m².")
                .font(.caption).foregroundStyle(.secondary)
            if let cost = need.cost, let price = tile.priceMXN {
                LabeledContent("Cost", value: String(format: "$%.0f MXN", cost))
                Text(String(format: "$%.2f per box when read", price)).font(.caption).foregroundStyle(.secondary)
            }
            if let link = URL(string: tile.url) {
                Link(destination: link) { Label("Open the product page", systemImage: "safari") }
            }
            Button("Choose another tile") { picking = which }
            Button("Keep what is there now", role: .destructive) {
                if which == .floor { plan.floorTile = nil } else { plan.wallTile = nil; plan.wallTileHeight = nil }
            }
        } else {
            Label("Kept as it is: no new tile", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            Button("Choose a tile") { picking = which }
                .disabled(TileCatalog.shared == nil)
        }
    }
}

/// The tile catalogue, filtered to what suits the surface.
private struct TilePicker: View {
    let forFloor: Bool
    let onPick: (KTile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var look = ""
    @State private var inStockOnly = false

    private var all: [CatalogTile] {
        (TileCatalog.shared?.tiles ?? []).filter { forFloor ? $0.forFloor : $0.forWall }
    }

    private var looks: [String] { Array(Set(all.map(\.look).filter { !$0.isEmpty })).sorted() }

    private var shown: [CatalogTile] {
        all.filter { t in
            if inStockOnly && t.totalStock <= 0 { return false }
            if !look.isEmpty && t.look != look { return false }
            return search.isEmpty || t.name.localizedCaseInsensitiveContains(search)
        }
        .sorted { ($0.pricePerM2 ?? .greatestFiniteMagnitude) < ($1.pricePerM2 ?? .greatestFiniteMagnitude) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Look", selection: $look) {
                        Text("Any").tag("")
                        ForEach(looks, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("In stock near me only", isOn: $inStockOnly)
                }
                Section {
                    ForEach(shown) { tile in
                        Button {
                            onPick(tile.chosen(readAt: TileCatalog.shared?.readAt ?? ""))
                            dismiss()
                        } label: {
                            row(tile)
                        }
                    }
                } header: {
                    Text("\(shown.count) tiles, least expensive first")
                } footer: {
                    Text(TileCatalog.shared?.note ?? "")
                }
            }
            .searchable(text: $search, prompt: "Name")
            .navigationTitle(forFloor ? "Floor tile" : "Wall tile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func row(_ t: CatalogTile) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: URL(string: t.image)) { shown in
                shown.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.2)
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(.subheadline).foregroundStyle(Color.primary).lineLimit(2)
                Text("\(Int(t.widthMM / 10)) × \(Int(t.lengthMM / 10)) cm · \(t.finish) · \(t.use)")
                    .font(.caption).foregroundStyle(.secondary)
                if let perM2 = t.pricePerM2, let box = t.lowestPrice {
                    Text(String(format: "$%.0f per m² · $%.0f per box of %.2f m²", perM2, box, t.boxM2))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.primary)
                } else {
                    Text("Price not published for this area").font(.caption).foregroundStyle(.orange)
                }
                Text(t.totalStock > 0 ? "\(t.totalStock) boxes in stock" : (t.toOrder ? "To order" : "No stock listed: call first"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
