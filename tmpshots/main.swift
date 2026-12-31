import SwiftUI
import UIKit
import simd

let out = CommandLine.arguments[1]
func wall(_ d: String, _ mm: Double, _ m: Bool = true) -> SketchWall { SketchWall(direction: d, length: mm, measured: m) }
let reading = SketchReading(
    roomType: "kitchen",
    walls: [wall("right", 2839), wall("down", 2563), wall("up", 1708, false)], openings: [],
    items: [SketchItem(kind: "stove", label: "Stove", wall: 0, offset: 0, width: 762, measured: true),
            SketchItem(kind: "base", label: "Space", wall: 0, offset: 762, width: 533, measured: true),
            SketchItem(kind: "sink", label: "Single sink", wall: 0, offset: 1295, width: 813, measured: true),
            SketchItem(kind: "base", label: "Corner cabinet", wall: 0, offset: 2108, width: 698, measured: true),
            SketchItem(kind: "base", label: "Cabinet", wall: 1, offset: 0, width: 1626, measured: true),
            SketchItem(kind: "fridge", label: "Refrigerator", wall: 1, offset: 1626, width: 914, measured: true)],
    questions: [])
let a = 38.6 * Double.pi / 180
let across = P2(cos(a), sin(a)), down = P2(-sin(a), cos(a)), start = P2(0, 0)
var room = KitchenPlan(name: "Cocina", corners: [start + down * 1708, start, start + across * 2839, start + across * 2839 + down * 2563], closed: false)
room.source = "scan"
let drawing = KitchenPlan.fromSketch(reading, name: "K")!
let plan = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])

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
#if THREED
let views = [GuideView(id: 0, label: "", said: "", eye: start + across * 300 + down * 3600, target: start + across * 2300 + down * 500)]
print("3D"); for (i, v) in views.enumerated() { save(Room3DView.guide(plan: plan, from: v), "room\(i).png") }
#endif
