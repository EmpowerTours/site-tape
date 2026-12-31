import SwiftUI
import UIKit
import simd

let out = CommandLine.arguments[1]
func wall(_ d: String, _ mm: Double, _ m: Bool = true) -> SketchWall { SketchWall(direction: d, length: mm, measured: m) }
let reading = SketchReading(
    roomType: "kitchen",
    walls: [wall("right", 2839), wall("down", 2563), wall("up", 1708, false)], openings: [],
    items: [SketchItem(kind: "stove", label: "Stove", wall: 0, offset: 0.0, width: 762.0, measured: true),
            SketchItem(kind: "base", label: "Space", wall: 0, offset: 762.0, width: 431.8, measured: true),
            SketchItem(kind: "sink", label: "Single sink", wall: 0, offset: 1193.8, width: 914.4, measured: true),
            SketchItem(kind: "base", label: "Corner cabinet", wall: 0, offset: 2108.2, width: 698.5, measured: true),
            SketchItem(kind: "base", label: "Cabinet", wall: 1, offset: 0.0, width: 1600.2, measured: true),
            SketchItem(kind: "fridge", label: "Refrigerator", wall: 1, offset: 1625.6, width: 908.0, measured: true)],
    questions: [])
let a = 38.6 * Double.pi / 180
let across = P2(cos(a), sin(a)), down = P2(-sin(a), cos(a)), start = P2(0, 0)
var room = KitchenPlan(name: "Cocina", corners: [start + down * 1708, start, start + across * 2839, start + across * 2839 + down * 2563], closed: false)
room.source = "scan"
let drawing = KitchenPlan.fromSketch(reading, name: "K")!
var plan = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])

for i in plan.items.indices {
    if plan.items[i].corner != nil {
        plan.items[i].depth = 609.6
        plan.items[i].corner?.depth = 609.6
        plan.items[i].corner?.toMeasure = [.curve, .height]
    }
    if plan.items[i].kind == .fridge { plan.items[i].depth = 857; plan.items[i].height = 1772 }
}
func save(_ image: UIImage?, _ name: String) {
    guard let data = image?.pngData() else { print("no \(name)"); return }
    try! data.write(to: URL(fileURLWithPath: out + "/" + name)); print("wrote \(name)")
}
MainActor.assumeIsolated {
    for (name, p) in [("drawing", drawing), ("plan", plan)] {
        let r = ImageRenderer(content: KitchenPlanCanvas(plan: p, selected: nil, flagged: [], dark: true, zoom: 1, pan: .zero)
            .frame(width: 420, height: 330).background(Color(white: 0.17)))
        r.scale = 2
        save(r.uiImage, name + ".png")
    }
    for w in 1...2 {
        let r = ImageRenderer(content: WallElevationCanvas(plan: plan, wall: w, selected: nil, flagged: []).frame(width: 420, height: 330).background(Color(white: 0.17)))
        r.scale = 2
        save(r.uiImage, "wall\(w + 1).png")
    }
}
let pdf = try! WorkshopSheet.pdf(for: plan)
try? FileManager.default.removeItem(atPath: out + "/sheet.pdf")
try! FileManager.default.copyItem(at: pdf, to: URL(fileURLWithPath: out + "/sheet.pdf"))
print("wrote sheet")
var odd = KitchenPlan(name: "Box", corners: [P2(0, 0), P2(3000, 0), P2(3000, 2400), P2(0, 2400)], closed: true)
var piece = KItem(kind: .base, wall: 0, offset: 1800)
piece.width = 1200; piece.depth = 600
piece.corner = KCorner(atLeft: false, length: 600, depth: 600, toMeasure: [.along, .height])
odd.items = [piece]
let second = try! WorkshopSheet.pdf(for: odd)
try? FileManager.default.removeItem(atPath: out + "/box.pdf")
try! FileManager.default.copyItem(at: second, to: URL(fileURLWithPath: out + "/box.pdf"))
#if THREED
let views = [GuideView(id: 0, label: "", said: "", eye: start + across * 100 + down * 3300, target: start + across * 2000 + down * 300)]
print("3D"); for (i, v) in views.enumerated() { save(Room3DView.guide(plan: plan, from: v), "room\(i).png") }
#endif
