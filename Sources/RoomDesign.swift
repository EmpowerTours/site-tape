import PhotosUI
import SwiftUI
import UIKit

/// Layout suggestions and photo renders, asked of the same server that reads
/// drawings. Keys for the AI services stay on that server.
enum DesignService {
    private static var base: URL { SketchService.endpoint.deletingLastPathComponent() }

    private static func post(_ path: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return data }
        let object = try? JSONSerialization.jsonObject(with: data)
        let said = (object as? [String: Any])?["error"] as? String
        throw SketchService.Failure(message: said ?? "The server returned an error (\(status)).")
    }

    private static func fields(_ brief: RoomBrief) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(brief))
        return object as? [String: Any] ?? [:]
    }

    private struct ArrangeAnswer: Decodable { let layouts: [ArrangedLayout] }

    /// Up to three alternative layouts for this room. New fixtures and
    /// appliances may be store products taken from `candidates`.
    static func arrange(_ plan: KitchenPlan, wishes: String, avoid: [String],
                        candidates: [CatalogItem]) async throws -> [ArrangedLayout] {
        var body = try fields(plan.brief)
        body["wishes"] = wishes
        body["avoid"] = avoid
        body["candidates"] = candidates.map(product)
        let data = try await post("room-arrange", body, timeout: 180)
        guard let answer = try? JSONDecoder().decode(ArrangeAnswer.self, from: data) else {
            throw SketchService.Failure(message: "The layouts came back unreadable. Try again.")
        }
        return answer.layouts
    }

    struct Used: Decodable, Equatable {
        let sku: String
        let kind: String
        let name: String
    }

    /// One picture and the image service that made it.
    struct Picture: Identifiable {
        let by: String
        let image: UIImage
        var id: String { by }
    }

    struct Render {
        let pictures: [Picture]
        /// Services that were asked and did not deliver, with the reason.
        let failed: [String]
        let lighting: [String]
        /// Drawn over the app's own to-scale model of the room.
        let scaled: Bool
        let notes: [String]
        /// What the edit was told, kept so a product swap can keep the layout.
        let instruction: String
        let used: [Used]
    }

    private struct RenderAnswer: Decodable {
        struct Made: Decodable {
            let by: String
            let image: String
        }
        struct Failed: Decodable {
            let by: String
            let error: String
        }
        let images: [Made]
        let failed: [Failed]
        let lighting: [String]
        let scaled: Bool
        let notes: [String]
        let instruction: String
        let used: [Used]
    }

    private static func product(_ p: CatalogItem) -> [String: Any] {
        ["id": p.sku, "sku": p.sku, "kind": p.kind, "name": p.name, "width": p.widthMM ?? 0,
         "depth": p.depthMM ?? 0, "height": p.heightMM ?? 0, "price": p.fullPrice ?? 0,
         "parts": (p.parts ?? []).map { ["sku": $0.sku, "name": $0.name] }, "image": p.image ?? ""]
    }

    /// A picture of the design from each image service the server has.
    /// With `plan` and a `guide` (the app's to-scale model of the room, see
    /// `Room3DView.guide`) the picture keeps the guide's geometry, and a photo
    /// only lends its finishes. With `plan` and only a photo, the photo is
    /// edited. Without a plan the design is made from the photo: `chosen`
    /// products are used as given and the server may pick more from `candidates`.
    static func render(photo: UIImage?, plan: KitchenPlan?, guide: UIImage? = nil, view: String = "",
                       room: KRoomType, wishes: String,
                       chosen: [CatalogItem] = [], candidates: [CatalogItem] = [],
                       keep: String = "", floorTile: KTile? = nil, wallTile: KTile? = nil) async throws -> Render {
        var body: [String: Any] = [:]
        if let plan {
            body = try fields(plan.brief)
            if let guide, let guideURL = SketchService.dataURL(guide) {
                body["guide"] = guideURL
                body["view"] = view
            }
        } else {
            body["roomType"] = room.rawValue
            body["items"] = chosen.map(product)
            body["candidates"] = candidates.map(product)
            if !keep.isEmpty { body["keep"] = keep }
            // Tiles picked for a photo design, sent the way a room sends its own.
            for (key, tile) in [("floorTile", floorTile), ("wallTile", wallTile)] {
                if let tile {
                    body[key] = ["sku": tile.sku, "name": tile.name, "widthMM": tile.widthMM,
                                 "lengthMM": tile.lengthMM, "image": tile.image] as [String: Any]
                }
            }
        }
        if let photo {
            guard let photoURL = SketchService.dataURL(photo) else {
                throw SketchService.Failure(message: "The photo could not be prepared.")
            }
            body["photo"] = photoURL
        }
        body["wishes"] = wishes
        let data = try await post("room-render", body, timeout: 300)
        guard let answer = try? JSONDecoder().decode(RenderAnswer.self, from: data) else {
            throw SketchService.Failure(message: "The picture came back unreadable. Try again.")
        }
        var pictures: [Picture] = []
        for made in answer.images {
            if let comma = made.image.firstIndex(of: ","),
               let bytes = Data(base64Encoded: String(made.image[made.image.index(after: comma)...])),
               let image = UIImage(data: bytes) {
                pictures.append(Picture(by: made.by, image: image))
            }
        }
        if pictures.isEmpty { throw SketchService.Failure(message: "The picture came back unreadable. Try again.") }
        return Render(pictures: pictures, failed: answer.failed.map { "\($0.by): \($0.error)" },
                      lighting: answer.lighting, scaled: answer.scaled, notes: answer.notes,
                      instruction: answer.instruction, used: answer.used)
    }
}

/// Take a photo or choose one, with a preview.
struct PhotoSource: View {
    @Binding var image: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var showCamera = false
    @State private var problem: String?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .frame(maxWidth: .infinity)
            }
            Button {
                showCamera = true
            } label: {
                Label(image == nil ? "Take a photo" : "Take it again", systemImage: "camera")
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            PhotosPicker(selection: $picked, matching: .images) {
                Label("Choose from photos", systemImage: "photo")
            }
            if let problem {
                Text(problem).foregroundStyle(.red)
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            SketchCamera { shot in
                showCamera = false
                if let shot { image = shot }
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let opened = UIImage(data: data) {
                    image = opened
                    problem = nil
                } else {
                    problem = "That photo could not be opened."
                }
            }
        }
    }
}

// MARK: layouts

/// Asks for alternative layouts of a room and shows each one with the result
/// of the app's own checks. Choosing one saves it as a new room; the room it
/// started from is not changed.
struct ArrangeScreen: View {
    let plan: KitchenPlan
    /// Saves a design as a room of its own.
    let onUse: (KitchenPlan) -> Void
    /// Adds a picture to a design that was already saved as a room.
    var onPicture: (UUID, KPicture) -> Void = { _, _ in }
    @Environment(\.dismiss) private var dismiss

    /// One suggestion, as the room it would be.
    struct Design: Identifiable {
        let id = UUID()
        let layout: ArrangedLayout
        var plan: KitchenPlan
        var saved = false
    }

    @State private var wishes = ""
    @State private var designs: [Design] = []
    @State private var busy = false
    @State private var stage = ""
    @State private var problem: String?
    /// Why the modern narrow bathroom does not fit this room, if it was tried.
    @State private var modernProblem: String?
    /// The design being looked at in 3D.
    @State private var viewing: KitchenPlan?
    /// The design being rendered to scale.
    @State private var rendering: UUID?
    /// The design being walked through.
    @State private var walking: UUID?

    /// Store products the server may use: only those that can physically go
    /// in this room, in several sizes of each kind.
    private var offered: [CatalogItem] {
        var longest = 0.0
        for w in 0..<plan.wallCount { longest = max(longest, plan.wallLength(w)) }
        let box = plan.extent
        let shorter = plan.closed ? min(box.hi.x - box.lo.x, box.hi.y - box.lo.y) : 0
        return Catalog.shared?.candidates(for: plan.roomType, maxWidth: longest, maxDepth: shorter) ?? []
    }

    /// Those products as items at their real sizes, by SKU.
    private func sized(_ offered: [CatalogItem]) -> [String: KItem] {
        var out: [String: KItem] = [:]
        let readAt = Catalog.shared?.readAt ?? ""
        for p in offered {
            var it = KItem(kind: p.itemKind, wall: nil)
            if let w = p.widthMM, w > 0 { it.width = w }
            if let d = p.depthMM, d > 0 { it.depth = d }
            if let h = p.heightMM, h > 0 { it.height = h }
            let model = (p.model ?? "").trimmingCharacters(in: .whitespaces)
            it.name = model.isEmpty ? String(p.name.prefix(40)).capitalized : "\(p.brand.capitalized) \(model)"
            it.product = p.reference(readAt: readAt)
            out[p.sku] = it
        }
        return out
    }

    private static func errors(_ plan: KitchenPlan) -> [String] {
        plan.issues().filter { $0.level == .error }.map(\.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $wishes)
                        .frame(minHeight: 90)
                } header: {
                    Text("What you want")
                } footer: {
                    Text("Optional. For example: \"regadera en lugar de la tina, lavabo doble, que la taza no se vea desde la puerta\". Doors, windows and walls stay where they are, at the room's measured sizes. What you placed or drew keeps its place unless you ask otherwise; fixtures and appliances become real store models chosen to fit where they go, and you can swap any of them afterwards.")
                }
                Section {
                    Button {
                        ask()
                    } label: {
                        if busy {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(stage)
                            }
                        } else {
                            Label(designs.isEmpty ? "Generate a design for me" : "Generate again", systemImage: "wand.and.stars")
                        }
                    }
                    .disabled(busy || plan.wallCount == 0)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                } footer: {
                    Text("The room and your words are sent to the EmpowerTours server and to Anthropic's Claude. Every suggestion is then checked here against the same rules as the Checks tab; if something does not fit, the designs are corrected once before you see them. Each design you save becomes a room of its own in the rooms list, with its product list and any picture you keep.")
                }
                if plan.roomType == .bathroom {
                    Section {
                        Button {
                            useModernBathroom()
                        } label: {
                            Label("Modern narrow bathroom (from the reference video)", systemImage: "shower")
                        }
                        if let modernProblem {
                            Text(modernProblem).foregroundStyle(.red)
                        }
                    } footer: {
                        Text("Laid out on this phone from the room's measured walls, with no internet. A walk-in shower with a glass screen across the end opposite the door, and along one long wall a floating vanity near the door and a wall-hung toilet with a concealed cistern. A tall cabinet goes on the opposite wall when there is room. Fixture sizes stay realistic; the vanity width and the gaps follow the measurements, and doors, windows and the door swing stay clear. If the room is too small for this, it says why.")
                    }
                }
                ForEach(designs) { design in
                    option(design)
                }
            }
            .navigationTitle("Design this room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .sheet(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
                NavigationStack {
                    VStack(spacing: 0) {
                        if let viewing {
                            Room3DView(plan: viewing, selected: nil)
                        }
                        Text("Drag to turn, pinch to zoom, two fingers to move. Everything is at its real size.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(8)
                    }
                    .navigationTitle(viewing?.name ?? "3D")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { viewing = nil } }
                    }
                }
            }
            .sheet(isPresented: Binding(get: { rendering != nil }, set: { if !$0 { rendering = nil } })) {
                if let design = designs.first(where: { $0.id == rendering }) {
                    RenderScreen(plan: design.plan) { picture in keep(picture, in: design.id) }
                }
            }
            .fullScreenCover(isPresented: Binding(get: { walking != nil }, set: { if !$0 { walking = nil } })) {
                if let design = designs.first(where: { $0.id == walking }) {
                    WalkScreen(plan: design.plan) { picture in keep(picture, in: design.id) }
                }
            }
        }
    }

    @ViewBuilder private func option(_ design: Design) -> some View {
        let candidate = design.plan
        let found = candidate.issues()
        let errors = found.filter { $0.level == .error }
        let warnings = found.filter { $0.level == .warning }
        Section {
            KitchenPlanCanvas(plan: candidate, selected: nil,
                              flagged: Set(found.filter { $0.level != .note }.flatMap(\.items)),
                              dark: true, zoom: 1, pan: .zero)
                .frame(height: 220)
                .allowsHitTesting(false)
            if !design.layout.why.isEmpty {
                Text(design.layout.why).font(.subheadline)
            }
            if errors.isEmpty && warnings.isEmpty {
                Label("Everything fits and passes every check", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            } else {
                Label("\(errors.count) error\(errors.count == 1 ? "" : "s"), \(warnings.count) warning\(warnings.count == 1 ? "" : "s")",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(errors.isEmpty ? Color.orange : Color.red)
                ForEach(Array((errors + warnings).prefix(4).enumerated()), id: \.offset) { _, issue in
                    Text(issue.text).font(.footnote).foregroundStyle(.secondary)
                }
            }
            PlanProductRows(items: candidate.items.filter { $0.product != nil })
            if !design.layout.lighting.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Lighting", systemImage: "lightbulb").font(.footnote.weight(.semibold))
                    ForEach(Array(design.layout.lighting.enumerated()), id: \.offset) { _, line in
                        Text("• " + line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                viewing = candidate
            } label: {
                Label("View in 3D", systemImage: "cube")
            }
            Button {
                walking = design.id
            } label: {
                Label("Walk through it", systemImage: "figure.walk")
            }
            Button {
                rendering = design.id
            } label: {
                Label("Render this design to scale", systemImage: "photo.artframe")
            }
            Button {
                save(design.id)
            } label: {
                Label(design.saved ? "Saved as a room" : "Save this design as a room",
                      systemImage: design.saved ? "checkmark.circle" : "plus.square.on.square")
            }
            .disabled(design.saved)
        } header: {
            Text(design.layout.title)
        }
    }

    private func save(_ id: UUID) {
        guard let i = designs.firstIndex(where: { $0.id == id }), !designs[i].saved else { return }
        onUse(designs[i].plan)
        designs[i].saved = true
    }

    private func useModernBathroom() {
        modernProblem = nil
        let made = plan.modernNarrowBathroom()
        guard let fitted = made.plan else {
            modernProblem = made.problem
            return
        }
        var why = "Fitted to the measured room: the shower spans the end wall, and the vanity and toilet sit along one long wall with room beside the toilet."
        if !made.notes.isEmpty { why += " " + made.notes.joined(separator: " ") }
        let layout = ArrangedLayout(
            title: "Modern narrow bathroom", why: why, items: [], remove: [],
            lighting: ["Recessed ceiling lights.",
                       "Lit niches in the wall beside the toilet and in the shower.",
                       "Light around the mirror above the vanity, and under the floating vanity."])
        designs.removeAll { $0.layout.title == layout.title }
        designs.insert(Design(layout: layout, plan: fitted), at: 0)
    }

    /// A rendered picture kept: it goes with the design, which is saved as a room if it was not yet.
    private func keep(_ picture: KPicture, in id: UUID) {
        guard let i = designs.firstIndex(where: { $0.id == id }) else { return }
        designs[i].plan.pictures = (designs[i].plan.pictures ?? []) + [picture]
        if designs[i].saved {
            onPicture(designs[i].plan.id, picture)
        } else {
            onUse(designs[i].plan)
            designs[i].saved = true
        }
    }

    private func ask() {
        busy = true
        problem = nil
        stage = "Working out layouts. This can take a minute."
        // What the checks found wrong with the last suggestions goes back with the request.
        var avoid: [String] = []
        for design in designs {
            for text in Self.errors(design.plan) where !avoid.contains(text) { avoid.append(text) }
        }
        let said = wishes
        let room = plan
        let items = offered
        let real = sized(items)
        Task { @MainActor in
            do {
                var made: [Design] = []
                let first = try await DesignService.arrange(room, wishes: said, avoid: Array(avoid.prefix(10)), candidates: items)
                for layout in first {
                    made.append(Design(layout: layout, plan: room.applying(layout, name: "\(room.name) · \(layout.title)", products: real)))
                }
                // Anything that does not fit goes back once, so the designs shown are the corrected ones.
                var wrong: [String] = []
                for design in made {
                    for text in Self.errors(design.plan) where !wrong.contains(text) { wrong.append(text) }
                }
                if !wrong.isEmpty {
                    stage = "Some things did not fit. Correcting the designs."
                    if let second = try? await DesignService.arrange(room, wishes: said, avoid: Array(wrong.prefix(12)), candidates: items) {
                        for layout in second {
                            made.append(Design(layout: layout, plan: room.applying(layout, name: "\(room.name) · \(layout.title)", products: real)))
                        }
                    }
                }
                var ranked: [(count: Int, design: Design)] = []
                for design in made { ranked.append((Self.errors(design.plan).count, design)) }
                ranked.sort { $0.count < $1.count }
                designs = ranked.prefix(4).map { $0.design }
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A store product's catalogue photo, so it can be recognised without opening the store's site.
struct ProductPhoto: View {
    let product: KProductRef
    var side: CGFloat = 64

    private var address: URL? {
        let own = product.image ?? ""
        let found = own.isEmpty ? (Catalog.shared?.items.first { $0.sku == product.sku }?.image ?? "") : own
        guard found.hasPrefix("https://") else { return nil }
        return URL(string: found)
    }

    var body: some View {
        if let address {
            AsyncImage(url: address) { shown in
                shown.resizable().scaledToFit()
            } placeholder: {
                Color.gray.opacity(0.2)
            }
            .frame(width: side, height: side)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Copies a product's SKU, to paste into the store's site or read out on the phone.
struct CopySKUButton: View {
    let sku: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = sku
            copied = true
        } label: {
            Label(copied ? "SKU \(sku) copied" : "Copy SKU \(sku)", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}

/// The store products in a room: photo, size, price and SKU of each, with the total.
struct PlanProductRows: View {
    let items: [KItem]

    private func cm(_ mm: Double) -> String {
        let v = (mm / 10 * 10).rounded() / 10
        return abs(v - v.rounded()) < 0.05 ? String(Int(v.rounded())) : String(format: "%.1f", v)
    }

    private func facts(_ item: KItem) -> String {
        var text = "\(cm(item.width)) × \(cm(item.depth)) × \(cm(item.height)) cm"
        if let price = item.product?.priceMXN {
            text += " · $\(Int(price.rounded())) MXN"
        }
        if let sku = item.product?.sku {
            text += " · SKU \(sku)"
        }
        return text
    }

    var body: some View {
        if !items.isEmpty {
            Label("Store products", systemImage: "cart").font(.footnote.weight(.semibold))
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 10) {
                    if let product = item.product {
                        ProductPhoto(product: product)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.product?.name.capitalized ?? item.title).font(.footnote.weight(.semibold))
                        Text(facts(item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            if let sku = item.product?.sku {
                                CopySKUButton(sku: sku).labelStyle(.titleOnly)
                            }
                            if let link = item.product?.url, let url = URL(string: link) {
                                Link("Product page", destination: url)
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }
                }
            }
            let total = items.compactMap { $0.product?.priceMXN }.reduce(0, +)
            if total > 0 {
                Text("Products total: $\(Int(total.rounded())) MXN at the prices last read. Call the store to confirm price and stock.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The tiles laid in a picture, each with its size and a link to its page.
struct TileRows: View {
    let floor: KTile?
    let wall: KTile?

    @ViewBuilder private func row(_ where_: String, _ tile: KTile) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AsyncImage(url: URL(string: tile.image)) { shown in
                shown.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.2)
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(where_): \(tile.name.capitalized)").font(.footnote.weight(.semibold))
                Text("\(cmText(tile.widthMM)) × \(cmText(tile.lengthMM)) · SKU \(tile.sku)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    CopySKUButton(sku: tile.sku).labelStyle(.titleOnly)
                    if let url = URL(string: tile.url) {
                        Link("Tile page", destination: url)
                    }
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
        }
    }

    var body: some View {
        if let floor { row("Floor", floor) }
        if let wall { row("Walls", wall) }
        if floor == nil && wall == nil {
            Text("No tile was chosen, so the floor and walls keep their finish. Choose real tiles first and render again to see them laid.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Rendered pictures kept with rooms, as files in the app's documents.
enum RoomPictures {
    static func save(_ image: UIImage, by: String) -> KPicture? {
        guard let data = image.jpegData(compressionQuality: 0.9) else { return nil }
        let folder = KitchenStore.picturesDirectory
        let file = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(file), options: .atomic)
        } catch {
            return nil
        }
        return KPicture(file: file, by: by)
    }

    static func image(_ picture: KPicture) -> UIImage? {
        UIImage(contentsOfFile: KitchenStore.picturesDirectory.appendingPathComponent(picture.file).path)
    }

    static func delete(_ picture: KPicture) {
        try? FileManager.default.removeItem(at: KitchenStore.picturesDirectory.appendingPathComponent(picture.file))
    }
}

// MARK: renders

/// A photo of the real room, edited to show a design in it.
/// With a plan, it shows that plan. Without one, "Generate a design for me"
/// lets the server choose Home Depot models; each one used can then be
/// swapped for another and the picture made again with the same layout.
struct RenderScreen: View {
    let plan: KitchenPlan?
    /// A spot already chosen, on a walk through the room.
    var start: GuideView? = nil
    /// Keeps a picture with the room it shows. nil when there is no room to keep it with.
    var onKeep: ((KPicture) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// The services whose picture of the current result was kept.
    @State private var kept: Set<String> = []
    /// Tiles picked for a design made from a photo alone. A room carries its own.
    @State private var floorTile: KTile?
    @State private var wallTile: KTile?
    /// Which surface a tile is being picked for: true the floor, false the walls.
    @State private var pickingFloor: Bool?
    @State private var photo: UIImage?
    @State private var viewID = 0
    /// The spot and the way looked when "Where I choose on the plan" is picked.
    @State private var spot = P2(0, 0)
    @State private var heading = 0.0
    @State private var began = false
    /// Where the pictures now shown were made from.
    @State private var madeFrom: GuideView?
    /// The to-scale drawing for the chosen spot, kept so typing does not redraw it.
    @State private var preview: UIImage?
    @State private var room = KRoomType.kitchen
    @State private var wishes = ""
    @State private var result: DesignService.Render?
    @State private var used: [CatalogItem] = []
    @State private var swapping: String?
    @State private var changed = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    ForEach(result.pictures) { picture in
                        Section {
                            Image(uiImage: picture.image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                            ShareLink(item: Image(uiImage: picture.image),
                                      preview: SharePreview("Room design", image: Image(uiImage: picture.image))) {
                                Label("Save or share this picture", systemImage: "square.and.arrow.up")
                            }
                            if let onKeep {
                                Button {
                                    if var saved = RoomPictures.save(picture.image, by: picture.by) {
                                        if let from = madeFrom {
                                            let way = from.target - from.eye
                                            saved.at = from.eye
                                            saved.heading = atan2(way.y, way.x) * 180 / Double.pi
                                        }
                                        onKeep(saved)
                                        kept.insert(picture.by)
                                    } else {
                                        problem = "The picture could not be saved on this phone."
                                    }
                                } label: {
                                    Label(kept.contains(picture.by) ? "Kept with this room" : "Keep this picture with the room",
                                          systemImage: kept.contains(picture.by) ? "checkmark.circle" : "tray.and.arrow.down")
                                }
                                .disabled(kept.contains(picture.by))
                            }
                        } header: {
                            Text("Made by \(picture.by)")
                        }
                    }
                    Section {
                        ForEach(result.failed, id: \.self) { line in
                            Text(line).font(.footnote).foregroundStyle(.orange)
                        }
                        Text(result.scaled
                             ? "Drawn over this room's own measured model, so walls, openings and each item's position and size follow the plan. The image model can still drift a little: compare it with the 3D tab. Products are copied from their Home Depot photos as closely as the model manages."
                             : "Made from the photo alone, so sizes are judged by eye and are not to scale. For a picture in scale, scan or type the room first and render it from the room's menu.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !result.lighting.isEmpty {
                        Section("Lighting") {
                            ForEach(Array(result.lighting.enumerated()), id: \.offset) { _, line in
                                Label(line, systemImage: "lightbulb").font(.footnote)
                            }
                        }
                    }
                    if plan == nil { products }
                    if let plan, plan.items.contains(where: { $0.product != nil }) {
                        Section {
                            PlanProductRows(items: plan.items.filter { $0.product != nil })
                        } header: {
                            Text("In this picture")
                        }
                    }
                    Section {
                        TileRows(floor: plan?.floorTile ?? floorTile, wall: plan?.wallTile ?? wallTile)
                    } header: {
                        Text("Tiles in this picture")
                    }
                    if !result.notes.isEmpty {
                        Section("Notes") {
                            ForEach(Array(result.notes.enumerated()), id: \.offset) { _, note in
                                Text(note).font(.footnote)
                            }
                        }
                    }
                }
                if let plan {
                    Section {
                        Picker("Seen", selection: $viewID) {
                            ForEach(views) { Text($0.label).tag($0.id) }
                        }
                        if viewID == -1 {
                            StandMap(plan: plan, spot: $spot, heading: $heading)
                                .frame(height: 220)
                                .background(Color.black.opacity(0.75))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Text("Tap the plan where you stand, then drag from there the way you look.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let drawn = preview {
                            Image(uiImage: drawn)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                        }
                    } header: {
                        Text("To scale, from this spot")
                    } footer: {
                        Text("This is the room as measured, drawn by the phone. The picture is made over it, so everything stays where the plan puts it. Choose any door or corner, or \"Where I choose on the plan\" to stand anywhere and look any way.")
                    }
                }
                Section {
                    PhotoSource(image: $photo)
                } header: {
                    Text(plan == nil ? "The room as it is" : "A photo of the room (optional)")
                } footer: {
                    Text(plan == nil
                         ? "Stand in a corner or the doorway so the photo takes in as much of the room as possible, windows included."
                         : "With a photo, the picture takes the look of your real walls, floor and windows.")
                }
                if plan == nil {
                    Section {
                        Picker("Room", selection: $room) {
                            ForEach(KRoomType.allCases) { Text($0.label).tag($0) }
                        }
                    }
                }
                if plan == nil {
                    Section {
                        Button { pickingFloor = true } label: {
                            LabeledContent("Floor tile", value: floorTile?.name.capitalized ?? "Choose")
                        }
                        Button { pickingFloor = false } label: {
                            LabeledContent("Wall tile", value: wallTile?.name.capitalized ?? "Choose")
                        }
                        if floorTile != nil || wallTile != nil {
                            Button("Clear the tiles", role: .destructive) {
                                floorTile = nil
                                wallTile = nil
                            }
                        }
                    } header: {
                        Text("Tiles (optional)")
                    } footer: {
                        Text("Real Interceramic tiles. The one you choose is laid in the picture from its own photo; a surface with none chosen keeps the finish it has.")
                    }
                }
                Section {
                    TextEditor(text: $wishes)
                        .frame(minHeight: 80)
                } header: {
                    Text("How you want it")
                } footer: {
                    Text(plan == nil
                         ? "Optional. For example: \"moderno, regadera sin tina, cocina en L con estufa junto a la ventana\". Say what you do not want too."
                         : "Optional, for the look: \"moderno, luz cálida\". The picture shows what is in this room's plan; to change a fixture, change it in the plan or generate another design. Tiles come from the room's Tiles button.")
                }
                Section {
                    Button {
                        make(keepLayout: false)
                    } label: {
                        if busy {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Making the picture. This can take a couple of minutes.")
                            }
                        } else {
                            Label(buttonTitle, systemImage: "sparkles")
                        }
                    }
                    .disabled((plan == nil && photo == nil) || busy)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                } footer: {
                    Text("The pictures are sent to the EmpowerTours server, to Anthropic's Claude and to the image services of Google and OpenAI, whichever the server has. Each one returns its own picture so you can compare. Windows and doors are kept.")
                }
            }
            .navigationTitle(plan == nil ? "Design on a photo" : "Render this room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .sheet(isPresented: Binding(get: { swapping != nil }, set: { if !$0 { swapping = nil } })) {
                let old = used.first { $0.sku == swapping }
                CatalogSheet(room: room, startKind: old?.itemKind) { picked, _ in
                    if let i = used.firstIndex(where: { $0.sku == swapping }), !used.contains(where: { $0.sku == picked.sku }) {
                        used[i] = picked
                        changed = true
                    }
                    swapping = nil
                }
            }
            .sheet(isPresented: Binding(get: { pickingFloor != nil }, set: { if !$0 { pickingFloor = nil } })) {
                let floor = pickingFloor ?? true
                TilePicker(forFloor: floor) { tile in
                    if floor { floorTile = tile } else { wallTile = tile }
                    pickingFloor = nil
                }
            }
            .onAppear {
                if let plan { room = plan.roomType }
                if !began {
                    began = true
                    if let start {
                        let way = start.target - start.eye
                        spot = start.eye
                        heading = atan2(way.y, way.x) * 180 / Double.pi
                        viewID = -1
                    } else if let plan {
                        spot = GuideView.middle(of: plan)
                    }
                }
                drawPreview()
            }
            .onChange(of: viewID) { _, _ in drawPreview() }
            .onChange(of: spot) { _, _ in drawPreview() }
            .onChange(of: heading) { _, _ in drawPreview() }
        }
    }

    /// Every spot the room can be drawn from: each door and corner, then the one chosen on the plan.
    private var views: [GuideView] {
        guard let plan else { return [] }
        return GuideView.all(for: plan) + [GuideView.at(spot, heading: heading, in: plan)]
    }

    private func drawPreview() {
        guard let plan else { return }
        guard let view = views.first(where: { $0.id == viewID }) ?? views.first else { return }
        preview = Room3DView.guide(plan: plan, from: view, size: CGSize(width: 640, height: 480))
    }

    private var buttonTitle: String {
        if plan != nil { return result == nil ? "Render this room to scale" : "Render again" }
        return result == nil ? "Generate a design for me" : "Generate a different design"
    }

    @ViewBuilder private var products: some View {
        Section {
            if used.isEmpty {
                Text("No store products were used in this picture.").foregroundStyle(.secondary)
            }
            ForEach(used) { p in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        if let link = p.image, let url = URL(string: link) {
                            AsyncImage(url: url) { shown in
                                shown.resizable().scaledToFit()
                            } placeholder: {
                                Color.gray.opacity(0.2)
                            }
                            .frame(width: 64, height: 64)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name.capitalized).font(.subheadline.weight(.semibold))
                            Text(p.sizeText).font(.caption).foregroundStyle(.secondary)
                            if let price = p.fullPrice {
                                Text("$\(Int(price.rounded())) MXN · \(p.stores.values.contains { $0.stock == nil } ? "call the store for stock" : (p.fullStock > 0 ? "in stock in Acapulco" : "to order"))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(p.parts ?? [], id: \.sku) { part in
                                if let url = URL(string: part.url) {
                                    Link("Includes: " + part.name.capitalized, destination: url).font(.caption)
                                }
                            }
                        }
                    }
                    HStack(spacing: 18) {
                        Button("Swap for another") { swapping = p.sku }
                        if let url = URL(string: p.url) {
                            Link("Product page", destination: url)
                        }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            if changed {
                Button {
                    make(keepLayout: true)
                } label: {
                    Label("Render again with these models", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(busy)
            }
        } header: {
            Text("Home Depot models used")
        } footer: {
            Text("Swap any of them for a different model, then render again: the layout is kept and only the products change.")
        }
    }

    private func make(keepLayout: Bool) {
        if plan == nil && photo == nil { return }
        busy = true
        problem = nil
        let said = wishes
        var guide: UIImage?
        var seen = ""
        var from: GuideView?
        if let plan, let view = views.first(where: { $0.id == viewID }) ?? views.first {
            guide = Room3DView.guide(plan: plan, from: view)
            seen = view.said
            from = view
        }
        let shot = photo
        let took = from
        let chosen = keepLayout ? used : []
        let keep = keepLayout ? (result?.instruction ?? "") : ""
        let offered = plan == nil && !keepLayout ? (Catalog.shared?.candidates(for: room, perKind: 6) ?? []) : []
        Task { @MainActor in
            do {
                let made = try await DesignService.render(photo: shot, plan: plan, guide: guide, view: seen,
                                                          room: room, wishes: said,
                                                          chosen: chosen, candidates: offered, keep: keep,
                                                          floorTile: floorTile, wallTile: wallTile)
                result = made
                madeFrom = took
                kept = []
                let items = Catalog.shared?.items ?? []
                used = made.used.compactMap { u in items.first { $0.sku == u.sku } }
                changed = false
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}
