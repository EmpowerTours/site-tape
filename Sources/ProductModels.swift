import SceneKit
import SwiftUI
import UIKit

/// 3D models of store products, made on the server from the catalogue photo.
/// A model is fetched the first time its product is shown, kept on the phone,
/// and from then on opens without the network. Making a new one costs money on
/// the server, so that only happens when the button is pressed.
final class ProductModels: ObservableObject {
    static let shared = ProductModels()
    static let server = "https://web-production-4d59e.up.railway.app"

    enum State: Equatable {
        /// Not looked for yet.
        case unknown
        /// Being fetched or opened.
        case looking
        /// The server has none.
        case none
        /// The server is making it; the text says which step.
        case making(String)
        case ready
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]
    /// Opened models, as they came: not yet turned or sized.
    private var nodes: [String: SCNNode] = [:]
    /// 3D views to draw again when a product's model arrives or is turned.
    /// Each answers false once its view has gone.
    private var watchers: [ObjectIdentifier: (String) -> Bool] = [:]

    /// The kinds whose models come out well. Showers stay drawn as glass.
    static func takes(_ kind: KItemKind) -> Bool {
        kind == .toilet || kind == .tub || kind == .vanity
    }

    /// The product number to ask the server for, when this item can have a model.
    static func sku(of it: KItem) -> String? {
        guard takes(it.kind), let sku = it.product?.sku else { return nil }
        guard sku.count >= 3, sku.count <= 12, sku.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return sku
    }

    /// The catalogue photo the server makes the model from.
    static func photo(of it: KItem) -> String? {
        guard let product = it.product else { return nil }
        if let image = product.image, !image.isEmpty { return image }
        return Catalog.shared?.items.first { $0.sku == product.sku }?.image
    }

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ProductModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func file(_ sku: String) -> URL {
        folder.appendingPathComponent("\(sku).usdz")
    }

    func state(_ sku: String) -> State {
        states[sku] ?? .unknown
    }

    func watch(_ view: AnyObject, _ redraw: @escaping (String) -> Bool) {
        watchers[ObjectIdentifier(view)] = redraw
    }

    private func changed(_ sku: String) {
        let all = watchers
        var gone: [ObjectIdentifier] = []
        for (id, redraw) in all where !redraw(sku) { gone.append(id) }
        for id in gone { watchers[id] = nil }
    }

    // MARK: Fetching

    /// Looks on the phone, then on the server, for a model that already exists. Costs nothing.
    func check(_ sku: String) {
        guard state(sku) == .unknown else { return }
        states[sku] = .looking
        if FileManager.default.fileExists(atPath: Self.file(sku).path) {
            open(sku)
        } else {
            fetch(sku, missing: .none)
        }
    }

    private func fetch(_ sku: String, missing: State) {
        guard let url = URL(string: "\(Self.server)/product-model/\(sku).usdz") else {
            states[sku] = missing
            return
        }
        let file = Self.file(sku)
        URLSession.shared.downloadTask(with: url) { temp, response, _ in
            var saved = false
            if let temp, (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.removeItem(at: file)
                saved = (try? FileManager.default.moveItem(at: temp, to: file)) != nil
            }
            DispatchQueue.main.async {
                if saved {
                    self.open(sku)
                } else {
                    self.states[sku] = missing
                }
            }
        }.resume()
    }

    private func open(_ sku: String) {
        let file = Self.file(sku)
        DispatchQueue.global(qos: .userInitiated).async {
            let node = Self.read(file)
            DispatchQueue.main.async {
                if let node {
                    self.nodes[sku] = node
                    self.states[sku] = .ready
                    self.changed(sku)
                } else {
                    try? FileManager.default.removeItem(at: file)
                    self.states[sku] = .failed("The model file could not be opened.")
                }
            }
        }
    }

    /// The file as one node, with plain materials that match the rest of the room's lighting.
    private static func read(_ file: URL) -> SCNNode? {
        guard let scene = try? SCNScene(url: file, options: nil) else { return nil }
        let flat = scene.rootNode.flattenedClone()
        guard let geometry = flat.geometry else { return nil }
        for m in geometry.materials {
            m.lightingModel = .blinn
            m.specular.contents = UIColor(white: 0.22, alpha: 1)
            m.isDoubleSided = true
        }
        let (lo, hi) = flat.boundingBox
        guard hi.x - lo.x > 1e-5, hi.y - lo.y > 1e-5, hi.z - lo.z > 1e-5 else { return nil }
        return flat
    }

    // MARK: Making

    /// Asks the server to make the model from the product's photo, then follows it until it is ready.
    func make(_ sku: String, image: String) {
        if case .making = state(sku) { return }
        states[sku] = .making("Starting")
        ask(sku, image: image, tries: 0)
    }

    private func ask(_ sku: String, image: String, tries: Int) {
        guard let url = URL(string: "\(Self.server)/product-model") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["sku": sku, "image": image])
        URLSession.shared.dataTask(with: request) { data, _, error in
            let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let problem = error?.localizedDescription
            DispatchQueue.main.async {
                let status = reply?["status"] as? String ?? ""
                if status == "ready" {
                    self.states[sku] = .looking
                    self.fetch(sku, missing: .failed("The model was made but could not be downloaded."))
                } else if status == "working", tries < 60 {
                    let step = reply?["step"] as? String ?? ""
                    self.states[sku] = .making(step == "converting" ? "Finishing the file" : "Building the shape")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                        self.ask(sku, image: image, tries: tries + 1)
                    }
                } else if status == "working" {
                    self.states[sku] = .failed("It is taking longer than expected. Try again in a few minutes.")
                } else {
                    let said = reply?["error"] as? String
                    self.states[sku] = .failed(said ?? problem ?? "The server did not answer.")
                }
            }
        }.resume()
    }

    // MARK: Placing

    private static func turnKey(_ sku: String) -> String { "productModelTurn.\(sku)" }

    /// Quarter turns the user gave this product's model, kept on this phone.
    func turns(_ sku: String) -> Int {
        UserDefaults.standard.integer(forKey: Self.turnKey(sku))
    }

    func turn(_ sku: String) {
        UserDefaults.standard.set((turns(sku) + 1) % 4, forKey: Self.turnKey(sku))
        objectWillChange.send()
        changed(sku)
    }

    /// The model standing upright, its front out from the wall, stretched to
    /// the product's published size (metres). It sits in the item's own frame:
    /// x along the width from 0, y up from 0, z out from the wall, which is
    /// towards -z when `outward` is negative. nil until the model has arrived;
    /// asking starts the free look for one.
    func placed(_ sku: String, width: Double, depth: Double, height: Double, outward: Float) -> SCNNode? {
        guard let model = nodes[sku] else {
            if state(sku) == .unknown {
                // Not now: this is called while a view is being drawn.
                DispatchQueue.main.async { self.check(sku) }
            }
            return nil
        }
        guard width > 0, depth > 0, height > 0 else { return nil }
        let (lo, hi) = model.boundingBox
        let low = simd_float3(lo.x, lo.y, lo.z), high = simd_float3(hi.x, hi.y, hi.z)
        let size = high - low, mid = (low + high) / 2

        // The models are made with their origin at the middle of the base, so
        // the one axis the box is not centred on is the way up.
        var up = simd_float3(0, 1, 0)
        var most: Float = 0.2
        for i in 0..<3 where size[i] > 0 {
            let off = abs(mid[i]) / size[i]
            if off > most {
                most = off
                up = simd_float3(0, 0, 0)
                up[i] = mid[i] > 0 ? 1 : -1
            }
        }
        // They are made facing along x.
        let front = abs(up.x) > 0.5 ? simd_float3(0, 1, 0) : simd_float3(1, 0, 0)
        let right = simd_cross(up, front)
        let wide = abs(simd_dot(size, right)), deep = abs(simd_dot(size, front)), tall = abs(simd_dot(size, up))
        guard wide > 0, deep > 0, tall > 0 else { return nil }

        // If it fits the product's proportions clearly better a quarter turn round, start from there.
        let wanted = log(width / depth)
        let asMade = abs(log(Double(wide / deep)) - wanted), turned = abs(log(Double(deep / wide)) - wanted)
        var quarters = turns(sku) + (turned + 0.15 < asMade ? 1 : 0)
        if outward < 0 { quarters += 2 }
        let odd = quarters % 2 != 0

        let basis = simd_float3x3(rows: [right, up, front])
        let spin = simd_float3x3(simd_quatf(angle: Float(quarters) * Float.pi / 2, axis: simd_float3(0, 1, 0)))
        let stretch = simd_float3(Float(width) / (odd ? deep : wide), Float(height) / tall, Float(depth) / (odd ? wide : deep))
        let m = simd_float3x3(diagonal: stretch) * spin * basis
        let centre = m * mid
        let base = min(simd_dot(low, up), simd_dot(high, up)) * stretch.y
        let shift = simd_float3(Float(width) / 2 - centre.x, -base, (outward < 0 ? -1 : 1) * Float(depth) / 2 - centre.z)

        let node = model.clone()
        node.simdTransform = simd_float4x4(simd_float4(m.columns.0, 0), simd_float4(m.columns.1, 0),
                                           simd_float4(m.columns.2, 0), simd_float4(shift, 1))
        return node
    }
}

/// The item sheet's section for a product's 3D model: make it, see it being made, turn it.
struct ProductModelSection: View {
    let item: KItem
    @ObservedObject private var models = ProductModels.shared

    var body: some View {
        if let sku = ProductModels.sku(of: item) {
            Section {
                switch models.state(sku) {
                case .unknown, .looking:
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Checking for a 3D model")
                    }
                case .none:
                    makeButton(sku, "Make a 3D model of this product")
                case .making(let step):
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("\(step). About two minutes; you can close this.")
                    }
                case .ready:
                    Label("3D model in use", systemImage: "cube.fill")
                    Button { models.turn(sku) } label: {
                        Label("Turn the model a quarter", systemImage: "rotate.right")
                    }
                case .failed(let why):
                    Text(why).foregroundStyle(.secondary)
                    makeButton(sku, "Try again")
                }
            } header: {
                Text("3D model")
            } footer: {
                switch models.state(sku) {
                case .ready:
                    Text("Shown in the 3D view and the walk-through, at the product's published size. If it faces the wrong way, turn it; that is remembered for this product on this phone.")
                case .none, .failed:
                    Text("Made once from the store's photo and then kept. Each new model costs about US$0.40 of 3D credits.")
                default:
                    EmptyView()
                }
            }
            .onAppear { models.check(sku) }
        }
    }

    @ViewBuilder private func makeButton(_ sku: String, _ title: String) -> some View {
        if let image = ProductModels.photo(of: item) {
            Button { models.make(sku, image: image) } label: { Label(title, systemImage: "cube") }
        } else {
            Text("This product has no catalogue photo to make a model from.").foregroundStyle(.secondary)
        }
    }
}
