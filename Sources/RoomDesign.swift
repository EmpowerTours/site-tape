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
                       keep: String = "") async throws -> Render {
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
    let onUse: (KitchenPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var wishes = ""
    @State private var layouts: [ArrangedLayout] = []
    @State private var busy = false
    @State private var problem: String?
    /// The suggested layout being looked at in 3D.
    @State private var viewing: KitchenPlan?

    /// Store products the server may use for new fixtures and appliances.
    private var offered: [CatalogItem] { Catalog.shared?.candidates(for: plan.roomType) ?? [] }

    /// Those products as items at their real sizes, by SKU.
    private var products: [String: KItem] {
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $wishes)
                        .frame(minHeight: 90)
                } header: {
                    Text("What you want")
                } footer: {
                    Text("Optional. For example: \"regadera en lugar de la tina, lavabo doble, que la taza no se vea desde la puerta\". Doors, windows and walls stay where they are. What is already in the room keeps its size; what is added comes from Home Depot Acapulco at its real size, and you can swap any of it afterwards.")
                }
                Section {
                    Button {
                        ask()
                    } label: {
                        if busy {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Working out layouts. This can take a minute.")
                            }
                        } else {
                            Label(layouts.isEmpty ? "Generate a design for me" : "Generate again", systemImage: "wand.and.stars")
                        }
                    }
                    .disabled(busy || plan.wallCount == 0)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                } footer: {
                    Text("The room and your words are sent to the EmpowerTours server and to Anthropic's Claude. Every suggestion is then checked here against the same rules as the Checks tab.")
                }
                ForEach(Array(layouts.enumerated()), id: \.offset) { _, layout in
                    option(layout)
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
                        Text("Drag to turn, pinch to zoom, two fingers to move. Boxes are the real sizes, not pictures of the products.")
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
        }
    }

    @ViewBuilder private func option(_ layout: ArrangedLayout) -> some View {
        let candidate = plan.applying(layout, name: "\(plan.name) · \(layout.title)", products: products)
        let found = candidate.issues()
        let errors = found.filter { $0.level == .error }
        let warnings = found.filter { $0.level == .warning }
        Section {
            KitchenPlanCanvas(plan: candidate, selected: nil,
                              flagged: Set(found.filter { $0.level != .note }.flatMap(\.items)),
                              dark: true, zoom: 1, pan: .zero)
                .frame(height: 220)
                .allowsHitTesting(false)
            if !layout.why.isEmpty {
                Text(layout.why).font(.subheadline)
            }
            let real = candidate.items.filter { item in item.product != nil && !plan.items.contains { $0.id == item.id } }
            if !real.isEmpty {
                Text("Home Depot models: " + real.map(\.title).joined(separator: ", "))
                    .font(.footnote)
            }
            if !layout.lighting.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Lighting", systemImage: "lightbulb").font(.footnote.weight(.semibold))
                    ForEach(Array(layout.lighting.enumerated()), id: \.offset) { _, line in
                        Text("• " + line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if errors.isEmpty && warnings.isEmpty {
                Label("Passes every check", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            } else {
                Label("\(errors.count) error\(errors.count == 1 ? "" : "s"), \(warnings.count) warning\(warnings.count == 1 ? "" : "s")",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(errors.isEmpty ? Color.orange : Color.red)
                ForEach(Array((errors + warnings).prefix(4).enumerated()), id: \.offset) { _, issue in
                    Text(issue.text).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Button {
                viewing = candidate
            } label: {
                Label("View in 3D", systemImage: "cube")
            }
            Button {
                onUse(candidate)
                dismiss()
            } label: {
                Label("Save as a new room", systemImage: "plus.square.on.square")
            }
        } header: {
            Text(layout.title)
        }
    }

    private func ask() {
        busy = true
        problem = nil
        // What the checks found wrong with the last suggestions goes back with the request.
        var avoid: [String] = []
        for layout in layouts {
            for issue in plan.applying(layout, name: "", products: products).issues() where issue.level == .error && !avoid.contains(issue.text) {
                avoid.append(issue.text)
            }
        }
        let said = wishes
        let known = Array(avoid.prefix(10))
        Task { @MainActor in
            do {
                layouts = try await DesignService.arrange(plan, wishes: said, avoid: known, candidates: offered)
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: renders

/// A photo of the real room, edited to show a design in it.
/// With a plan, it shows that plan. Without one, "Generate a design for me"
/// lets the server choose Home Depot models; each one used can then be
/// swapped for another and the picture made again with the same layout.
struct RenderScreen: View {
    let plan: KitchenPlan?
    @Environment(\.dismiss) private var dismiss
    @State private var photo: UIImage?
    @State private var viewID = 0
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
                    if !result.notes.isEmpty {
                        Section("Notes") {
                            ForEach(Array(result.notes.enumerated()), id: \.offset) { _, note in
                                Text(note).font(.footnote)
                            }
                        }
                    }
                }
                if let plan {
                    let views = GuideView.all(for: plan)
                    Section {
                        Picker("Seen", selection: $viewID) {
                            ForEach(views) { Text($0.label).tag($0.id) }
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
                        Text("This is the room as measured, drawn by the phone. The picture is made over it, so everything stays where the plan puts it.")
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
                Section {
                    TextEditor(text: $wishes)
                        .frame(minHeight: 80)
                } header: {
                    Text("How you want it")
                } footer: {
                    Text("Optional. For example: \"moderno, azulejo blanco, cocina en L con estufa junto a la ventana\".")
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
            .onAppear {
                if let plan { room = plan.roomType }
                drawPreview()
            }
            .onChange(of: viewID) { _, _ in drawPreview() }
        }
    }

    private func drawPreview() {
        guard let plan else { return }
        let views = GuideView.all(for: plan)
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
        if let plan {
            let views = GuideView.all(for: plan)
            if let view = views.first(where: { $0.id == viewID }) ?? views.first {
                guide = Room3DView.guide(plan: plan, from: view)
                seen = view.said
            }
        }
        let shot = photo
        let chosen = keepLayout ? used : []
        let keep = keepLayout ? (result?.instruction ?? "") : ""
        let offered = plan == nil && !keepLayout ? (Catalog.shared?.candidates(for: room) ?? []) : []
        Task { @MainActor in
            do {
                let made = try await DesignService.render(photo: shot, plan: plan, guide: guide, view: seen,
                                                          room: room, wishes: said,
                                                          chosen: chosen, candidates: offered, keep: keep)
                result = made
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
