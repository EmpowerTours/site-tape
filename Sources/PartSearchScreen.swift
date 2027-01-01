import SwiftUI

/// Asks the server to look in Home Depot México. Each new question costs its owner, so it is asked on a button and never
/// while typing.
enum PartSearch {
    static func find(_ words: String, kind: KPartKind) async throws -> KStoreAnswer {
        guard let url = URL(string: ProductLookup.server + "/find-products") else { throw SketchService.Failure(message: "The server's address is wrong.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["question": String(words.prefix(200)), "kind": kind.asked])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is URLError {
            throw SketchService.Failure(message: "The store could not be reached. Check the connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let answer = KStoreAnswer(data, kind: kind) { return answer }
        if status == 404 || status == 405 { throw SketchService.Failure(message: "Searching the store online is not available yet.") }
        let said = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        throw SketchService.Failure(message: said ?? "The store did not answer (\(status)). Try again.")
    }
}

/// Finds a hinge, a handle or a worktop at Home Depot México by SKU, model or in plain words, and asks for whatever size
/// its page leaves out. What the app already knows answers first, with no connection.
struct PartSearchScreen: View {
    let kind: KPartKind
    /// The ones in use, to correct their sizes.
    var current: [KShopPart] = []
    let onUse: (KShopPart) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var found: [KShopPart] = []
    @State private var asked = false
    @State private var looking = false
    @State private var problem: String?
    @State private var note = ""
    @State private var picked: KShopPart?
    /// Goes up with every search, so a late answer does not land on a newer one.
    @State private var turn = 0

    private var example: String {
        switch kind {
        case .hinge: return "248645, or soft close half overlay"
        case .handle: return "137048, or black bar 128 mm"
        case .top: return "A SKU, or white marble worktop"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(example, text: $words)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { search() }
                        Button("Find") { search() }.disabled(words.trimmingCharacters(in: .whitespaces).count < 2 || looking)
                    }
                    if looking {
                        HStack(spacing: 10) { ProgressView(); Text("Looking at Home Depot México") }
                    }
                    if let problem { Label(problem, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.orange) }
                } footer: {
                    Text("By SKU, by model, or in your own words, in Spanish or English.")
                }
                if !found.isEmpty {
                    Section("Found") { ForEach(found) { row($0) } }
                } else if asked, !looking, problem == nil {
                    Section { Text(!note.isEmpty ? note : "Nothing found for that. Try the SKU on the shelf label, or fewer words.").foregroundStyle(.secondary) }
                }
                let ready = KShopPart.known.filter { $0.kind == kind }
                if !ready.isEmpty, found.isEmpty {
                    Section {
                        ForEach(ready) { row($0) }
                    } header: {
                        Text("Already in the app")
                    } footer: {
                        Text("These work with no connection.")
                    }
                }
            }
            .navigationTitle("Find a \(kind.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(item: $picked) { part in
                PartReview(part: part) { done in
                    onUse(done)
                    dismiss()
                }
            }
            .onAppear { if found.isEmpty, !asked { found = current } }
        }
    }

    private func row(_ part: KShopPart) -> some View {
        Button { picked = part } label: { PartRow(part: part) }.foregroundStyle(.primary)
    }

    private func search() {
        let asking = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard asking.count >= 2 else { return }
        turn += 1
        let mine = turn, known = KShopPart.find(asking, kind: kind).map { k in current.first { $0.sku == k.sku } ?? k }
        found = known
        problem = nil
        note = ""
        looking = true
        asked = true
        Task { @MainActor in
            do {
                let answer = try await PartSearch.find(asking, kind: kind)
                guard mine == turn else { return }
                note = answer.note
                found = KShopPart.together(answer.parts, known, using: current)
            } catch {
                guard mine == turn else { return }
                problem = error.localizedDescription + (known.isEmpty ? " The ones already in the app still work." : " These are from the app itself.")
            }
            looking = false
        }
    }
}

extension KShopPart: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct PartRow: View {
    let part: KShopPart
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: part.image.hasPrefix("https://") ? URL(string: part.image) : nil) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    Image(systemName: part.kind == .hinge ? "door.left.hand.open" : part.kind == .handle ? "capsule.portrait" : "square.3.layers.3d.top.filled")
                        .foregroundStyle(Color.gray)
                }
            }
            .frame(width: 54, height: 54)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(part.name).font(.subheadline)
                Text(part.short).font(.caption).foregroundStyle(.secondary)
                if let price = part.price {
                    Text("$\(KShopPart.pesos(price))\(part.readOn.isEmpty ? "" : " on \(KShopPart.day(part.readOn, spanish: false))")\(part.pieces.map { ", \($0) pieces" } ?? "")").font(.caption.weight(.semibold))
                }
                if !part.missing.isEmpty { Text("Its page lacks \(part.missing.count) size\(part.missing.count == 1 ? "" : "s") the sheet needs").font(.caption).foregroundStyle(.orange) }
            }
        }
    }
}

/// One product before it goes on the kitchen: what its page says, and what has to be taken from the part.
private struct PartReview: View {
    @State var part: KShopPart
    /// As its page gave it, to tell what was changed by hand.
    @State private var first: KShopPart
    let onUse: (KShopPart) -> Void

    init(part: KShopPart, onUse: @escaping (KShopPart) -> Void) {
        _part = State(initialValue: part)
        _first = State(initialValue: part)
        self.onUse = onUse
    }

    @Environment(\.openURL) private var openURL
    @State private var reading = false
    @State private var problem: String?
    /// Draws the size fields again when its page brought new ones.
    @State private var filled = 0

    private var page: URL? {
        guard let url = URL(string: part.url), url.scheme == "https", let host = url.host, host == "homedepot.com.mx" || host.hasSuffix(".homedepot.com.mx") else { return nil }
        return url
    }

    var body: some View {
        Form {
            Section {
                PartRow(part: part)
                if let page { Button { openURL(page) } label: { Label("Open its page", systemImage: "safari") } }
                if let sizes = part.pageSizes { Text("The store's sizes: \(sizes). It sometimes swaps them.").font(.footnote).foregroundStyle(.secondary) }
                if part.partial == true, !part.sku.isEmpty {
                    Button { readPage() } label: { Label(reading ? "Reading its page" : "Read its page for sizes", systemImage: "text.magnifyingglass") }.disabled(reading)
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            }
            Section {
                switch part.kind {
                case .handle:
                    Picker("Shape", selection: Binding(get: { part.style ?? .bar }, set: { part.style = $0 })) {
                        ForEach([KHandleStyle.bar, .knob, .cup, .edge]) { Text($0.label).tag($0) }
                    }
                    Picker("Finish", selection: $part.metal) {
                        Text("Not said").tag(KMetal?.none)
                        ForEach(KMetal.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                case .hinge:
                    Picker("It is for", selection: Binding(get: { part.half ?? false }, set: { part.half = $0 })) {
                        Text("A door that covers the whole side").tag(false)
                        Text("Two doors that share one board").tag(true)
                    }
                    Picker("Soft close", selection: $part.soft) {
                        Text("Not said").tag(Bool?.none)
                        Text("Yes").tag(Optional(true))
                        Text("No").tag(Optional(false))
                    }
                case .top:
                    Picker("Looks like", selection: $part.look) {
                        Text("Not said").tag(KTop?.none)
                        ForEach(KTop.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                }
            } header: {
                Text("What it is")
            } footer: {
                if part.kind == .hinge, part.half == nil {
                    Text("Its page does not say which doors it is for. Ask in the store for \"cubierta completa\" or \"media cubierta\" before buying.")
                }
            }
            Section {
                ForEach(part.sizes) { size in
                    SizeField(part: $part, size: size).id("\(size.rawValue)\(filled)")
                }
            } header: {
                Text("Sizes")
            } footer: {
                Text(part.missing.isEmpty ? "Everything the sheet needs is here."
                     : "Empty ones are not on its page. Take them from the part with a ruler, or leave them: the sheet will say to measure them before drilling. Never use another brand's.")
            }
        }
        .navigationTitle("Use this one?")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Use it") { onUse(part) }.disabled(reading) } }
    }

    /// One product at a time, by its SKU: the list only had its name and price.
    private func readPage() {
        reading = true
        problem = nil
        let sku = part.sku, kind = part.kind
        Task { @MainActor in
            do {
                let answer = try await PartSearch.find(sku, kind: kind)
                if let full = answer.parts.first(where: { $0.sku == sku }) {
                    part = full.keeping(part, since: first)
                    first = full
                    filled += 1
                } else {
                    problem = answer.note.isEmpty ? "Its page did not answer." : answer.note
                }
            } catch { problem = error.localizedDescription }
            reading = false
        }
    }
}

private struct SizeField: View {
    @Binding var part: KShopPart
    let size: KShopPart.Size
    @State private var text = ""
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(size.ask).font(.subheadline)
                Spacer()
                TextField("mm", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text("mm").foregroundStyle(.secondary)
            }
            if wrong {
                Text("That does not fit a \(part.kind.label). It should be \(Int(size.range.lowerBound)) to \(Int(size.range.upperBound)) mm.").font(.caption).foregroundStyle(.orange)
            } else if part.measured.contains(size.rawValue) {
                Text("Measured on the part").font(.caption).foregroundStyle(.teal)
            } else if size == .holes, part.fromName == true {
                Text("Only its name says this. Check it on the part before drilling.").font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { if let mm = part[keyPath: size.key] { text = KArt.mm(mm) } }
        .onChange(of: text) { _, new in
            let typed = new.replacingOccurrences(of: ",", with: ".")
            if let now = part[keyPath: size.key], typed == KArt.mm(now) { wrong = false; return }
            if typed.isEmpty { part.measure(size, nil); wrong = false; return }
            if let mm = Double(typed), part.measure(size, mm) { wrong = false; return }
            // The digits typed before the slip are no measurement either.
            part.measure(size, nil)
            wrong = true
        }
    }
}
