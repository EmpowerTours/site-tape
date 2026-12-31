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
// The hood goes in the way the app's own Add button puts it: the first free stretch of the wall at its height.
var hood = KItem(kind: .hood, wall: 1)
hood.offset = plan.nextFreeOffset(wall: 1, width: 760, mount: hood.mount, height: hood.height)
hood.width = 745; hood.depth = 470; hood.height = 315
plan.items.append(hood)
// The appliances already bought.
for i in plan.items.indices {
    switch plan.items[i].kind {
    case .stove:
        plan.items[i].name = "LG LRGL5841S"; plan.items[i].width = 759; plan.items[i].depth = 683; plan.items[i].height = 912
        plan.items[i].own = KOwnPiece(brand: "LG", model: "LRGL5841S", widthMM: 759, depthMM: 683, heightMM: 912)
    case .fridge:
        plan.items[i].name = "LG GM28LIP"; plan.items[i].width = 908; plan.items[i].depth = 857; plan.items[i].height = 1772
        plan.items[i].own = KOwnPiece(brand: "LG", model: "GM28LIP", widthMM: 908, depthMM: 857, heightMM: 1772)
    case .sink:
        plan.items[i].name = "Teka sink"
        plan.items[i].own = KOwnPiece(brand: "Teka", model: "Tekaway DM 33.22 2C 9\"", widthMM: 840, depthMM: 560, heightMM: 228, minBaseMM: 900, mounting: "empotrar o submontar")
    case .hood: plan.items[i].name = "Hood"
    default: break
    }
}
for it in plan.items { print("ITEM \(it.title) wall \(it.wall ?? -1) from \(plan.offset(of: it)) w \(it.width) d \(it.depth) h \(it.height) front clear \(plan.frontClearance(it) ?? -1)") }
func say(_ what: String, _ p: KitchenPlan) { print("ISSUES \(what)"); for i in p.issues() { print("  \(i.level) \(i.text)") } }
say("as listed", plan)
var big = plan
for i in big.items.indices {
    if big.items[i].kind == .stove { big.items[i].depth = 743; big.items[i].height = 957 }
    if big.items[i].kind == .fridge { big.items[i].depth = 921 }
}
say("larger stove, fridge with handles", big)
for piece in plan.workshopPieces { print("PIECE \(piece.number) \(piece.what) \(piece.size) \(piece.notes)") }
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
let views = [GuideView(id: 0, label: "", said: "", eye: start + across * 100 + down * 3300, target: start + across * 2000 + down * 300)]
print("3D"); for (i, v) in views.enumerated() { save(Room3DView.guide(plan: plan, from: v), "room\(i).png") }
#endif
