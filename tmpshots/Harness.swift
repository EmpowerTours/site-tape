import SwiftUI
import UIKit
import SceneKit
import simd

/// Temporary: opens one screen of the app, or writes pictures, for a look at it on a simulator.
enum Shots {
    static let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static func save(_ image: UIImage?, _ name: String) {
        guard let d = image?.pngData() else { print("no \(name)"); return }
        try? d.write(to: out.appendingPathComponent(name))
    }
    static func known(_ typed: String) -> ProductFinding { ProductShelf.shared.find(typed: typed).first?.finding ?? ProductFinding() }
    static let start = P2(0, 0)
    static let turn = 38.6 * Double.pi / 180
    static let across = P2(cos(turn), sin(turn)), down = P2(-sin(turn), cos(turn))
    static func kitchen(own: Bool) -> KitchenPlan {
        func wall(_ d: String, _ mm: Double, _ m: Bool = true) -> SketchWall { SketchWall(direction: d, length: mm, measured: m) }
        let reading = SketchReading(roomType: "kitchen",
            walls: [wall("right", 2839), wall("down", 2563), wall("up", 1708, false)], openings: [],
            items: [SketchItem(kind: "stove", label: "Stove", wall: 0, offset: 0.0, width: 762.0, measured: true),
                    SketchItem(kind: "base", label: "Space", wall: 0, offset: 762.0, width: 431.8, measured: true),
                    SketchItem(kind: "sink", label: "Single sink", wall: 0, offset: 1193.8, width: 914.4, measured: true),
                    SketchItem(kind: "base", label: "Corner cabinet", wall: 0, offset: 2108.2, width: 698.5, measured: true),
                    SketchItem(kind: "base", label: "Cabinet", wall: 1, offset: 0.0, width: 1600.2, measured: true),
                    SketchItem(kind: "fridge", label: "Refrigerator", wall: 1, offset: 1625.6, width: 908.0, measured: true)],
            questions: [])
        var room = KitchenPlan(name: "Cocina", corners: [start + down * 1708, start, start + across * 2839, start + across * 2839 + down * 2563], closed: false)
        room.source = "scan"
        let drawing = KitchenPlan.fromSketch(reading, name: "K")!
        var plan = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])
        for i in plan.items.indices where plan.items[i].corner != nil {
            plan.items[i].depth = 609.6
            plan.items[i].corner?.depth = 609.6
        }
        if own {
            for (kind, model) in [(KItemKind.stove, "LRGL5841S"), (.sink, "DM 33.22 2C"), (.fridge, "GM28LIP")] {
                plan.replace(plan.places(for: kind)[0].id, with: known(model))
            }
        }
        return plan
    }
    /// An invented label, to try the phone's own reader on: no real one is used here.
    static func label(_ rows: [(String, CGFloat)], code: String) -> UIImage {
        let size = CGSize(width: 1500, height: 1100)
        return UIGraphicsImageRenderer(size: size).image { c in
            UIColor(white: 0.86, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
            c.cgContext.translateBy(x: 60, y: 90); c.cgContext.rotate(by: 0.05)
            var y: CGFloat = 40
            for (t, s) in rows {
                (t as NSString).draw(at: CGPoint(x: 80, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: s, weight: .semibold), .foregroundColor: UIColor(white: 0.12, alpha: 1)])
                y += s * 1.5
            }
            UIColor.white.setFill(); c.fill(CGRect(x: 80, y: y, width: 1100, height: 240))
            let f = CIFilter(name: "CICode128BarcodeGenerator")!
            f.setValue(code.data(using: .ascii), forKey: "inputMessage")
            if let ci = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 5, y: 5)), let cg = CIContext().createCGImage(ci, from: ci.extent) {
                UIImage(cgImage: cg).draw(at: CGPoint(x: 160, y: y + 30))
            }
        }
    }
    @MainActor static func pictures() async {
        var log = ""
        for (name, rows, code) in [
            ("model", [("LG", 90), ("REFRIGERADOR", 50), ("MODELO: GM28LIP", 70), ("127 V~ 60 Hz 3,0 A", 40)], "X1"),
            ("small", [("LG ELECTRONICS MEXICO", 26), ("LRGL5841S", 30), ("ESTUFA DE PISO", 26)], "X2"),
            ("bars", [("PRODUCTO", 40)], "8806091534040"),
            ("sink", [("Teka", 80), ("Tekaway DM 33.22 2C 9\"", 44), ("STAINLESS STEEL SINK", 40)], "X3"),
            ("unknown", [("ACME", 80), ("MODEL: ZQ-4410X", 44)], "X4")] as [(String, [(String, CGFloat)], String)] {
            let r = await LabelScanner.read(label(rows, code: code))
            let hits = ProductShelf.shared.find(lines: r.lines, codes: r.codes)
            log += "READER \(name): lines \(r.lines) codes \(r.codes) -> \(hits.map { "\($0.finding.title) \($0.how)" }) guess \(LabelReader.modelGuess(r.lines) ?? "none")\n"
        }
        for typed in ["RF32CG5A10S9EM", "axr 80 ss", "PCK75", "GM28LIP", "gm 28 lip", "LRGL5841S", "33.22", "172404", "LRGL5845S", "WF20T6000AV", "ZZZ999"] {
            let t = Date(); let h = ProductShelf.shared.find(typed: typed)
            log += "TYPED \(typed): \(h.map { "\($0.finding.title) | \($0.finding.name) | \($0.finding.width)x\($0.finding.depth)x\($0.finding.height) \($0.how)" }) \(Int(Date().timeIntervalSince(t) * 1000)) ms\n"
        }
        let mine = kitchen(own: true), before = kitchen(own: false)
        for it in mine.items { log += "ITEM \(it.title) wall \(it.wall ?? -1) at \(mine.offset(of: it)) \(it.width)x\(it.depth)x\(it.height)\n" }
        for i in mine.issues() { log += "ISSUE \(i.level) \(i.text)\n" }
        let front = start + across * 100 + down * 3300, look = start + across * 2000 + down * 300
        save(Room3DView.tmpShot(plan: mine, eye: front, high: 1.6, target: look, low: 0.85, fov: 62), "kitchen-own.png")
        save(Room3DView.tmpShot(plan: before, eye: front, high: 1.6, target: look, low: 0.85, fov: 62), "kitchen-before.png")
        save(Room3DView.tmpShot(plan: mine, eye: start + across * 650 + down * 2300, high: 1.6, target: start + across * 700 + down * 200, low: 0.75, fov: 62), "stove-side.png")
        save(Room3DView.tmpShot(plan: mine, eye: start + across * 1600 + down * 1450, high: 1.95, target: start + across * 1640 + down * 250, low: 0.9, fov: 60), "sink-close.png")
        save(Room3DView.tmpShot(plan: mine, eye: start + across * 300 + down * 2350, high: 1.5, target: start + across * 2500 + down * 2050, low: 0.85, fov: 58), "fridge-close.png")
        for (m, n) in [("GM28LIP", "fridge"), ("LRGL5841S", "stove"), ("DM 33.22 2C", "sink")] {
            var one = KitchenPlan(name: n, corners: [P2(0, 0), P2(3000, 0)], closed: false)
            var it = KItem(owned: known(m), wall: 0); it.offset = 1000; one.items = [it]
            let c = P2(1000 + it.width / 2, it.depth / 2)
            let sink = it.kind == .sink
            save(Room3DView.tmpShot(plan: one, eye: c + P2(-900, (sink ? 1500 : it.height * 1.25 + 700)), high: sink ? 1.9 : it.height / 1000 * 0.9 + 0.2, target: c, low: Float(it.height / 1000) * (sink ? 0.95 : 0.5), fov: 48), "alone-\(n).png")
        }
        try? log.write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        try? "done".write(to: out.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}

struct ShotRoot: View {
    let which = ProcessInfo.processInfo.environment["SHOT"] ?? "none"
    @StateObject private var store = KitchenStore()
    @State private var plan = Shots.kitchen(own: false)
    @State private var id: UUID?
    var body: some View {
        Group {
            switch which {
            case "pictures": Text("Drawing").task { await Shots.pictures() }
            case "start": OwnProductScreen(plan: plan) { _, _ in }
            case "review-fridge": OwnProductScreen(plan: plan, starting: Shots.known("GM28LIP")) { _, _ in }
            case "review-stove": OwnProductScreen(plan: plan, starting: Shots.known("LRGL5841S")) { _, _ in }
            case "review-sink": OwnProductScreen(plan: plan, starting: Shots.known("DM 33.22 2C")) { _, _ in }
            case "editor":
                NavigationStack {
                    if let id { KitchenEditor(kitchens: store, planID: id) }
                }.onAppear { if id == nil { id = store.add(Shots.kitchen(own: true)) } }
            default: Text(which)
            }
        }
    }
}
