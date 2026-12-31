import SwiftUI
import UIKit
import Vision

// Something already bought: photograph its label or its box, confirm what was
// found, and it goes into the design at its real size and in its own shape.

// MARK: reading the photo on the phone

/// The words and bar codes in a photo, read on the phone itself. Nothing is sent anywhere.
enum LabelScanner {
    struct Read {
        var lines: [String] = []
        var codes: [String] = []
        var isEmpty: Bool { lines.isEmpty && codes.isEmpty }
    }

    static func read(_ image: UIImage) async -> Read {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: scan(image)) }
        }
    }

    private static func scan(_ image: UIImage) -> Read {
        guard let picture = image.cgImage else { return Read() }
        let words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.recognitionLanguages = ["es-ES", "en-US"]
        // Model numbers are not words: "correcting" them breaks them.
        words.usesLanguageCorrection = false
        words.minimumTextHeight = 0.008
        let bars = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: picture, orientation: turn(image.imageOrientation))
        // One failing must not lose the other.
        try? handler.perform([words])
        try? handler.perform([bars])
        var read = Read()
        for seen in words.results ?? [] {
            // The second reading of a line often has the letter the first one missed.
            read.lines.append(contentsOf: seen.topCandidates(2).map(\.string))
        }
        read.codes = (bars.results ?? []).compactMap(\.payloadStringValue)
        return read
    }

    private static func turn(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

// MARK: the products the app knows

/// The app's own short list, read from makers' pages and boxes, and then every store product in the catalogue.
struct ProductShelf {
    static let shared = ProductShelf()

    private struct File: Codable { let products: [KnownProduct] }
    private let known: [KnownProduct]
    private let stocked: [CatalogItem]
    private let reader: LabelReader

    private init() {
        let data = Bundle.main.url(forResource: "known-products", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        known = data.flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.products ?? []
        // Every kind but the bathroom's, which the store list already handles with its own models.
        stocked = (Catalog.shared?.items ?? []).filter { $0.itemKind.hasProductShape }
        var keys = known.enumerated().map { i, k in
            LabelKey(id: i, brand: k.finding.brand, models: k.aliases, sku: k.skus.first ?? "", codes: k.barcodes)
        }
        for (i, p) in stocked.enumerated() {
            let models = (p.model.map { [$0] } ?? []) + LabelReader.modelWords(in: p.name)
            keys.append(LabelKey(id: known.count + i, brand: p.brand, models: models, sku: p.sku))
        }
        reader = LabelReader(keys)
    }

    struct Hit: Identifiable {
        let id: Int
        let how: LabelMatch.How
        let finding: ProductFinding
    }

    /// The products a label may be, best first.
    func find(lines: [String], codes: [String]) -> [Hit] { hits(reader.matches(lines: lines, codes: codes)) }

    /// The products a typed model may be.
    func find(typed: String) -> [Hit] { hits(reader.typed(typed)) }

    /// Each model once. Two shops that publish different sizes for it stay two, so the person sees which is right.
    private func hits(_ matches: [LabelMatch]) -> [Hit] {
        var out: [Hit] = []
        func word(_ f: ProductFinding) -> String {
            LabelReader.tokens(f.brand + " " + (LabelReader.modelWords(in: f.model + " " + f.name).first ?? f.model)).joined()
        }
        for match in matches {
            let hit = Hit(id: match.id, how: match.how,
                          finding: match.id < known.count ? known[match.id].finding : Self.finding(stocked[match.id - known.count]))
            let same = out.indices.filter { word(out[$0].finding) == word(hit.finding) }
            // Read by hand from the maker and the box: no shop's numbers beside it.
            if same.contains(where: { out[$0].id < known.count }) { continue }
            if let i = same.first(where: { out[$0].finding.agrees(with: hit.finding) }) {
                if hit.finding.knownSizes > out[i].finding.knownSizes { out[i] = hit }
                continue
            }
            out.append(hit)
            if out.count == 6 { break }
        }
        return out
    }

    private static func finding(_ p: CatalogItem) -> ProductFinding {
        var f = ProductFinding()
        f.kind = p.kind
        f.name = p.name.capitalized
        f.brand = p.brand.count <= 3 ? p.brand.uppercased() : p.brand.capitalized
        f.model = (p.model ?? LabelReader.modelWords(in: p.name).first ?? "").uppercased()
        f.look = KLook.guess(p.itemKind, from: p.name)
        f.sku = p.sku
        f.image = p.image ?? ""
        f.url = p.url
        f.source = "A store's page"
        f.takeStoreSizes(width: p.widthMM ?? 0, depth: p.depthMM ?? 0, height: p.heightMM ?? 0)
        if p.itemKind == .sink {
            let two = p.name.uppercased().contains("2 TINA") || p.name.uppercased().contains("DOBLE")
            f.look.bowls = KLook.evenBowls(two ? 2 : 1, width: f.width, depth: f.depth, deep: f.height)
        }
        return f
    }
}

// MARK: looking a model up online

/// Asks the server, which has the AI read the photo and look for the maker's
/// own page. The key for the AI service lives on that server.
enum ProductLookup {
    static let server = "https://web-production-4d59e.up.railway.app"

    static func look(image: UIImage?, model: String, lines: [String]) async throws -> ProductFinding {
        guard let url = URL(string: server + "/read-product") else { throw SketchService.Failure(message: "The server's address is wrong.") }
        var body: [String: Any] = ["model": model, "lines": Array(lines.prefix(80))]
        if let image, let photo = SketchService.dataURL(image) { body["image"] = photo }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, var found = try? JSONDecoder().decode(ProductFinding.self, from: data) {
            found.fillSizes()
            return found
        }
        // A server without the online search still reads sizes that are printed on a box.
        if status == 404 || status == 405 {
            guard let image else {
                throw SketchService.Failure(message: "Looking models up online is not switched on yet. Type its sizes below instead.")
            }
            return ProductFinding(box: try await BoxService.read(image: image))
        }
        let said = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        throw SketchService.Failure(message: said ?? "The server could not look it up (\(status)).")
    }
}

// MARK: the screen

struct OwnProductScreen: View {
    let plan: KitchenPlan
    /// The item it was opened from, offered first as the place.
    var target: UUID? = nil
    /// The finished product, and the item it takes the place of (nil adds a new one).
    let onUse: (ProductFinding, UUID?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var typed = ""
    @State private var read = LabelScanner.Read()
    @State private var hits: [ProductShelf.Hit] = []
    @State private var finding: ProductFinding?
    @State private var place: UUID?
    @State private var reading = false
    @State private var looking = false
    @State private var asked = false
    @State private var problem: String?
    /// The model the photo itself seemed to show, when it was put in the field for the person.
    @State private var guess = ""
    /// Goes up whenever the person moves on, so an answer to something earlier is not put over what they do now.
    @State private var turn = 0

    init(plan: KitchenPlan, target: UUID? = nil, starting: ProductFinding? = nil, onUse: @escaping (ProductFinding, UUID?) -> Void) {
        self.plan = plan
        self.target = target
        self.onUse = onUse
        _finding = State(initialValue: starting)
        if let starting { _place = State(initialValue: Self.usualPlace(for: starting.itemKind, in: plan, target: target)) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let finding {
                    ProductReview(finding: Binding(get: { self.finding ?? finding }, set: { self.finding = $0 }))
                    placeSection(finding)
                } else {
                    photoSection
                    if !hits.isEmpty { hitsSection }
                    if asked { unknownSection }
                }
            }
            .navigationTitle(finding == nil ? "Something I own" : "Is this it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if finding == nil {
                        Button("Close") { dismiss() }
                    } else {
                        Button("Back") { finding = nil }
                    }
                }
                if let finding {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Use it") {
                            onUse(finding, place)
                            dismiss()
                        }
                        .disabled(finding.width < 100 || finding.depth < 100 || finding.height < 30)
                    }
                }
            }
        }
        .onChange(of: image) { _, new in
            guard let new else { return }
            scan(new)
        }
    }

    private var photoSection: some View {
        Section {
            PhotoSource(image: $image)
            HStack {
                TextField("Or type its model, like GM28LIP", text: $typed)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { search() }
                Button("Find") { search() }
                    .disabled(typed.trimmingCharacters(in: .whitespaces).count < 3)
            }
            if reading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading the label")
                }
            }
        } footer: {
            Text("Photograph the label with the model number or bar code, on the box or on the product. The photo is read on this phone.")
        }
    }

    private var hitsSection: some View {
        Section {
            ForEach(hits) { hit in
                Button { choose(hit.finding) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hit.finding.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                        Text(hit.finding.name).font(.caption).foregroundStyle(.secondary)
                        Text(sizes(hit.finding)).font(.caption).foregroundStyle(.secondary)
                        if hit.how == .near {
                            Text("Not certain. Compare it with the label.").font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }
            }
        } header: {
            Text(hits.count == 1 ? "Found" : "It may be one of these")
        }
    }

    private func sizes(_ f: ProductFinding) -> String {
        "\(cmText(f.width)) wide, " + (f.depthFrom == .estimated ? "depth not known" : "\(cmText(f.depth)) deep") + ", \(f.look.finish.label.lowercased())"
    }

    private var unknownSection: some View {
        Section {
            if hits.isEmpty {
                Text(typed.isEmpty ? "I couldn't tell which model this is. Type the model above, or photograph the label that shows it."
                     : "\(typed) is not in the app's lists.")
            }
            Button { lookOnline() } label: {
                if looking {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for the maker's page. This can take a minute.")
                    }
                } else {
                    Label("Look it up online", systemImage: "globe")
                }
            }
            .disabled(looking || (image == nil && typed.isEmpty))
            if let problem { Text(problem).foregroundStyle(.red) }
            Menu {
                ForEach(KItemKind.allCases.filter { $0.hasProductShape && $0.offered(in: plan.roomType) }) { kind in
                    Button(kind == .sink ? "Sink" : kind == .cooktop ? "Cooktop" : kind.label) { byHand(kind) }
                }
            } label: {
                Label("Enter it by hand", systemImage: "square.and.pencil")
            }
        } header: {
            Text(hits.isEmpty ? "Not found" : "Not one of these?")
        } footer: {
            Text("Looking it up sends the photo and the model to the EmpowerTours server and to Anthropic's Claude, which searches for the maker's sizes. You check them before anything changes.")
        }
    }

    private func placeSection(_ finding: ProductFinding) -> some View {
        let spots = plan.places(for: finding.itemKind)
        return Section {
            if !spots.isEmpty {
                Picker("Goes", selection: $place) {
                    ForEach(spots) { it in
                        Text("In place of \(it.title)" + (it.wall.map { ", wall \($0 + 1)" } ?? "")).tag(Optional(it.id))
                    }
                    Text("In as something new").tag(UUID?.none)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } else {
                Text("It goes in as something new, on the wall you picked.")
            }
        } header: {
            Text("Where it goes")
        } footer: {
            if finding.itemKind.isSetIntoCabinet {
                if let id = place, let it = spots.first(where: { $0.id == id }), it.width + 0.5 < max(finding.minBase, finding.width) {
                    Text("It needs a cabinet at least \(cmText(max(finding.minBase, finding.width))) wide, and this one is \(cmText(it.width)). The Checks tab will say so until you widen it.")
                        .foregroundStyle(.orange)
                } else {
                    Text("It is set into the cabinet that is there, which keeps its own size.")
                }
            } else {
                Text("It keeps its place on the wall and takes the sizes above.")
            }
        }
        .onChange(of: finding.kind) { _, _ in
            place = Self.usualPlace(for: self.finding?.itemKind ?? .other, in: plan, target: target)
        }
    }

    private static func usualPlace(for kind: KItemKind, in plan: KitchenPlan, target: UUID?) -> UUID? {
        let spots = plan.places(for: kind)
        if let target, spots.contains(where: { $0.id == target }) { return target }
        return spots.first?.id
    }

    private func choose(_ found: ProductFinding) {
        moveOn()
        place = Self.usualPlace(for: found.itemKind, in: plan, target: target)
        finding = found
    }

    /// Leaves whatever is still being read or looked up behind.
    private func moveOn() {
        turn += 1
        reading = false
        looking = false
        problem = nil
    }

    private func byHand(_ kind: KItemKind) {
        var f = ProductFinding()
        f.kind = kind.rawValue
        f.model = typed.trimmingCharacters(in: .whitespaces)
        f.look = KLook.guess(kind, from: "")
        f.source = "Entered by hand"
        f.fillSizes()
        if kind == .sink { f.look.bowls = KLook.evenBowls(1, width: f.width, depth: f.depth, deep: f.height) }
        choose(f)
    }

    private func scan(_ photo: UIImage) {
        moveOn()
        let mine = turn
        reading = true
        asked = false
        hits = []
        guess = ""
        typed = ""
        Task { @MainActor in
            let found = await LabelScanner.read(photo)
            guard mine == turn else { return }
            reading = false
            read = found
            hits = ProductShelf.shared.find(lines: found.lines, codes: found.codes)
            asked = true
            if hits.isEmpty, typed.isEmpty {
                guess = LabelReader.modelGuess(found.lines) ?? ""
                typed = guess
            }
            // Only one, and read outright: straight to checking it.
            if hits.count == 1, let only = hits.first, only.how != .near { choose(only.finding) }
        }
    }

    private func search() {
        let wanted = typed.trimmingCharacters(in: .whitespaces)
        guard wanted.count >= 3 else { return }
        moveOn()
        hits = ProductShelf.shared.find(typed: wanted)
        asked = true
    }

    private func lookOnline() {
        moveOn()
        let mine = turn
        looking = true
        // A model the person typed stands alone: the photo in hand may be of something else.
        let model = typed.trimmingCharacters(in: .whitespaces), fromPhoto = model.isEmpty || model == guess
        Task { @MainActor in
            do {
                let found = try await ProductLookup.look(image: fromPhoto ? image : nil, model: model, lines: fromPhoto ? read.lines : [])
                if mine == turn { choose(found) }
            } catch {
                guard mine == turn else { return }
                problem = error.localizedDescription
                looking = false
            }
        }
    }
}

/// What was found, number by number, beside its shape: the person corrects it here.
struct ProductReview: View {
    @Binding var finding: ProductFinding

    var body: some View {
        let kind = finding.itemKind
        Section {
            if kind.hasProductShape {
                ProductPreview(item: KItem(owned: finding, wall: nil))
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
            }
            Picker("What it is", selection: Binding(get: { finding.kind }, set: { finding.become(KItemKind(rawValue: $0) ?? .other) })) {
                ForEach(KItemKind.allCases.filter { $0.hasProductShape || $0.rawValue == finding.kind }) {
                    Text($0 == .sink ? "Sink" : $0 == .cooktop ? "Cooktop" : $0.label).tag($0.rawValue)
                }
            }
            LabeledContent("Brand") { TextField("Brand", text: $finding.brand).multilineTextAlignment(.trailing) }
            LabeledContent("Model") {
                TextField("Model", text: $finding.model).multilineTextAlignment(.trailing).autocorrectionDisabled()
            }
        } footer: {
            Text("Drawn from this model's features at the sizes below. Compare it with the real one and correct what differs.")
        }
        Section {
            size("Width", .width, finding.width, finding.widthFrom)
            size("Depth", .depth, finding.depth, finding.depthFrom)
            size(kind == .sink ? "Bowl depth" : "Height", .height, finding.height, finding.heightFrom)
            if finding.depthWithHandles > finding.depth { LabeledContent("Depth with handles", value: cmText(finding.depthWithHandles)) }
            if finding.minBase > 0 { LabeledContent("Needs a cabinet at least", value: cmText(finding.minBase)) }
            if !finding.mounting.isEmpty { LabeledContent("Fitting", value: finding.mounting) }
            ForEach(finding.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Size")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !finding.source.isEmpty { Text(finding.source + ".") }
                if let link = URL(string: finding.url), link.scheme == "https" { Link("Open the page", destination: link) }
            }
        }
        lookSection(kind)
    }

    private func size(_ label: String, _ side: KMeasure, _ now: Double, _ from: KSizeFrom) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            NumberField(label: label, value: Binding(
                get: { now },
                set: { new in
                    // The field shows one decimal: rounding to it is not somebody typing.
                    if abs(new - now) >= 0.6 { finding.type(side, new) }
                }))
            Text(from.label)
                .font(.caption)
                .foregroundStyle(from == .estimated ? Color.orange : Color.secondary)
        }
    }

    @ViewBuilder private func lookSection(_ kind: KItemKind) -> some View {
        if kind.hasProductShape {
            Section("Look") {
                if kind != .sink {
                    Picker("Finish", selection: $finding.look.finish) { ForEach(KFinish.allCases) { Text($0.label).tag($0) } }
                }
                switch kind {
                case .fridge:
                    Picker("Doors", selection: $finding.look.doors) { ForEach(KDoors.allCases) { Text($0.label).tag($0) } }
                    if finding.look.doors == .french || finding.look.doors == .bottomFreezer {
                        Stepper("Freezer drawers: \(max(1, finding.look.freezerDrawers))", value: $finding.look.freezerDrawers, in: 1...3)
                    }
                    if finding.look.doors == .french || finding.look.doors == .sideBySide {
                        Picker("Water dispenser", selection: $finding.look.dispenser) {
                            Text("None").tag(KSide?.none)
                            Text("Left door").tag(Optional(KSide.left))
                            Text("Right door").tag(Optional(KSide.right))
                        }
                    }
                    handles
                case .stove:
                    Stepper("Burners: \(finding.look.burners)", value: $finding.look.burners, in: 1...8)
                    Toggle("Glass cover", isOn: $finding.look.glassLid)
                    handles
                case .cooktop:
                    Stepper("Burners: \(finding.look.burners)", value: $finding.look.burners, in: 1...8)
                case .sink:
                    Stepper("Bowls: \(max(1, finding.look.bowls.count))", value: Binding(
                        get: { max(1, finding.look.bowls.count) },
                        set: { finding.look.bowls = KLook.evenBowls($0, width: finding.width, depth: finding.depth, deep: finding.height) }), in: 1...3)
                    Toggle("With its tap", isOn: $finding.look.tap)
                case .washer:
                    Toggle("Loads from the front", isOn: $finding.look.frontLoad)
                default:
                    EmptyView()
                }
            }
        }
    }

    private var handles: some View {
        Picker("Handles", selection: $finding.look.handles) { ForEach(KHandles.allCases) { Text($0.label).tag($0) } }
    }
}
