import Foundation
import simd

// Geometry check, run by CI:
//   swiftc Sources/Geometry.swift Sources/PointCloud.swift Sources/Terrain.swift Sources/Kitchen.swift Sources/OwnProducts.swift Sources/Cabinets.swift Sources/Finishes.swift Sources/Furniture.swift Sources/LookRules.swift Sources/ShopParts.swift Sources/HardwareGuide.swift Sources/Measuring.swift Sources/WallCabinets.swift Tests/main.swift -o geocheck && ./geocheck
// Exits non-zero on the first wrong number.

var failures = 0

func expect(_ label: String, _ got: Float, _ want: Float, tolerance: Float = 0.0005) {
    if !got.isFinite || abs(got - want) > tolerance {
        failures += 1
        print("FAIL \(label): got \(got), want \(want)")
    } else {
        print("ok   \(label): \(got)")
    }
}

func expect(_ label: String, _ got: Bool, _ want: Bool) {
    if got != want {
        failures += 1
        print("FAIL \(label): got \(got), want \(want)")
    } else {
        print("ok   \(label): \(got)")
    }
}

func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3<Float>(x, y, z) }

// 1 m square on flat ground.
let square = [p(0, 0, 0), p(1, 0, 0), p(1, 0, 1), p(0, 0, 1)]
expect("square surface", surfaceArea(square), 1)
expect("square flat", flatArea(square), 1)
expect("square perimeter", perimeter(square), 4)
expect("square crosses", outlineCrossesItself(square), false)
expect("square reversed", surfaceArea(Array(square.reversed())), 1)

// Street slab 3 m wide, 4 m of run, rising 3 m: 5 m along the slope.
let slope = [p(0, 0, 0), p(3, 0, 0), p(3, 3, 4), p(0, 3, 4)]
expect("slope surface", surfaceArea(slope), 15)
expect("slope flat", flatArea(slope), 12)
expect("slope perimeter", perimeter(slope), 16)
expect("slope side", sideLength(slope, 1), 5)

// L shape (non-convex): 2x2 square with a 1x1 corner missing.
let ell = [p(0, 0, 0), p(2, 0, 0), p(2, 0, 1), p(1, 0, 1), p(1, 0, 2), p(0, 0, 2)]
expect("L surface", surfaceArea(ell), 3)
expect("L flat", flatArea(ell), 3)
expect("L crosses", outlineCrossesItself(ell), false)

// Same square far from the origin and at height: the answer must not move.
let far = square.map { $0 + p(250, 12, -310) }
expect("far surface", surfaceArea(far), 1, tolerance: 0.002)

// Triangle.
expect("triangle", surfaceArea([p(0, 0, 0), p(4, 0, 0), p(0, 0, 3)]), 6)

// Corners tapped out of order make a bow tie.
let bowTie = [p(0, 0, 0), p(1, 0, 0), p(0, 0, 1), p(1, 0, 1)]
expect("bow tie crosses", outlineCrossesItself(bowTie), true)

// One even slope is fine; a ridge inside the outline is flagged.
expect("square one plane", slopeChangesInside(square), false)
expect("slope one plane", slopeChangesInside(slope), false)
expect("L one plane", slopeChangesInside(ell), false)
let ridge = [p(0, 0, 0), p(2, 0, 0), p(2, 1, 1), p(2, 0, 2), p(0, 0, 2), p(0, 1, 1)]
expect("ridge flagged", slopeChangesInside(ridge), true)
// 20 m of street, 6 m wide, with a 12 cm sag in the middle: not worth a warning.
let sag = [p(0, 0, 0), p(6, 0, 0), p(6, -0.12, 10), p(6, 0, 20), p(0, 0, 20), p(0, -0.12, 10)]
expect("gentle sag not flagged", slopeChangesInside(sag), false)

// Too few corners.
expect("two points", surfaceArea([p(0, 0, 0), p(1, 0, 0)]), 0)
expect("no points perimeter", perimeter([]), 0)

let PADS_FOR_TEST = [p(-3.89, -1.54, -4.65), p(-0.41, -1.37, -6.21), p(0.86, -0.74, -3.69), p(-2.64, -1.46, -1.90)]

// Point cloud: one point per 5 cm voxel.
let builder = VoxelCloudBuilder(voxelSize: 0.05, maxPoints: 5)
let red = SIMD3<UInt8>(255, 0, 0), blue = SIMD3<UInt8>(0, 0, 255)
expect("voxel first point", builder.add(p(0.01, 0, 0.01), red), true)
expect("voxel same cube dropped", builder.add(p(0.02, 0.01, 0.02), red), false)
expect("voxel next cube kept", builder.add(p(0.10, 0, 0.01), blue), true)
expect("voxel negative side kept", builder.add(p(-0.01, 0, 0.01), blue), true)
expect("voxel rejects NaN", builder.add(p(.nan, 0, 0), red), false)
let near = VoxelCloudBuilder(voxelSize: 0.05, maxPoints: 10)
near.add(p(0.01, 0, 0.01), red, distance: 4)
near.add(p(0.02, 0, 0.02), blue, distance: 3.5)
expect("slightly closer reading ignored", near.cloud.colors[0] == red, true)
near.add(p(0.03, 0, 0.03), blue, distance: 1)
expect("much closer reading replaces", near.cloud.colors[0] == blue && near.cloud.positions[0] == p(0.03, 0, 0.03), true)
expect("replacing adds no point", Float(near.cloud.count), 1)
for k in 0..<10 { builder.add(p(Float(k), 1, 0), red) }
expect("voxel cap holds", Float(builder.cloud.count), 5)
expect("voxel reports full", builder.isFull, true)
expect("coverage has cells", builder.coverageCells.isEmpty, false)

// PLY round trip keeps every point and colour exactly.
var sample = PointCloud()
sample.positions = [p(1.5, -2.25, 3), p(-0.001, 10.5, -7.75), p(250, 12, -310)]
sample.colors = [red, blue, SIMD3<UInt8>(10, 200, 30)]
do {
    let back = try PLY.decode(PLY.encode(sample))
    expect("ply count", Float(back.count), 3)
    expect("ply positions", back.positions == sample.positions, true)
    expect("ply colours", back.colors == sample.colors, true)
} catch {
    failures += 1
    print("FAIL ply round trip threw \(error)")
}
do {
    var cut = PLY.encode(sample)
    cut.removeLast(4)
    _ = try PLY.decode(cut)
    failures += 1
    print("FAIL ply truncated file was accepted")
} catch {
    print("ok   ply truncated file rejected")
}

// Top-down: the highest point wins its pixel; size follows the bounds.
var stack = PointCloud()
stack.positions = [p(0, 0, 0), p(0, 2, 0), p(4, 0, 2)]
stack.colors = [red, blue, red]
if let r = TopDownRaster.make(stack, maxSide: 100, margin: 0, voxelSize: 0.05) {
    expect("raster width", Float(r.width), 100, tolerance: 1)
    expect("raster height", Float(r.height), 50, tolerance: 1)
    let (x0, z0) = r.pixel(x: 0, z: 0)
    expect("raster top point shows", r.pixels[z0 * r.width + x0] == TopDownRaster.rgba(0, 0, 255), true)
    expect("raster empty is background", r.pixels[25 * r.width + 50] == TopDownRaster.background, true)
    let (x1, z1) = r.pixel(x: 4, z: 2)
    let edge = min(z1, r.height - 1) * r.width + min(x1, r.width - 1)
    expect("raster far-edge point kept", r.pixels[edge] == TopDownRaster.rgba(255, 0, 0), true)
} else {
    failures += 1
    print("FAIL raster was nil")
}
expect("raster of nothing is nil", TopDownRaster.make(PointCloud()) == nil, true)
var line = PointCloud()
line.positions = [p(0, 0, 0), p(0, 0, 100)]
line.colors = [red, red]
if let r = TopDownRaster.make(line, maxSide: 300, margin: 0) {
    expect("thin scan padded to 1:3", Float(r.width), 100, tolerance: 1)
}

// Height grid: a plane rising 30 cm per metre along x.
var plane = PointCloud()
for i in 0..<200 {
    for k in 0..<200 {
        let x = Float(i) * 0.05, z = Float(k) * 0.05
        plane.positions.append(p(x, 0.3 * x, z))
        plane.colors.append(red)
    }
}
if let g = HeightGrid.build(plane, cell: 0.25) {
    expect("grid height mid", g.height(x: 5, z: 5) ?? -1, 1.5, tolerance: 0.08)
    expect("grid slope mid", g.slope(x: 5, z: 5) ?? -1, 30, tolerance: 1.5)
    expect("grid outside is nil", g.height(x: 50, z: 50) == nil, true)
    let seg = g.contour(level: 1.5)
    expect("contour found", seg.isEmpty, false)
    let worst = seg.map { max(abs($0.0.x - 5), abs($0.1.x - 5)) }.max() ?? 99
    expect("contour sits at x = 5", worst, 0, tolerance: 0.15)
    let prof = g.profile(from: SIMD2(1, 5), to: SIMD2(9, 5), samples: 8)
    expect("profile samples", Float(prof.count), 9)
    expect("profile rise", (prof.last!.height ?? 0) - (prof.first!.height ?? 0), 2.4, tolerance: 0.1)
} else {
    failures += 1
    print("FAIL height grid was nil")
}

// A lone boulder on flat ground shows up as steep.
var rockField = PointCloud()
for i in 0..<120 {
    for k in 0..<120 {
        let x = Float(i) * 0.05, z = Float(k) * 0.05
        let d = ((x - 3) * (x - 3) + (z - 3) * (z - 3)).squareRoot()
        rockField.positions.append(p(x, d < 0.8 ? 1.0 : 0, z))
        rockField.colors.append(red)
    }
}
if let g = HeightGrid.build(rockField, cell: 0.25) {
    expect("rock top height", g.height(x: 3, z: 3) ?? -1, 1, tolerance: 0.05)
    expect("rock edge is steep", (g.slope(x: 3.8, z: 3) ?? 0) > 100, true)
    expect("flat ground is flat", g.slope(x: 0.6, z: 0.6) ?? 99, 0, tolerance: 0.5)
} else {
    failures += 1
    print("FAIL boulder grid was nil")
}

// A saddle square joins its crossings the way its middle height says.
var saddle = HeightGrid(cell: 1, originX: 0, originZ: 0, nx: 2, nz: 2, heights: [-1, 2, 2, -1], slopes: [.nan, .nan, .nan, .nan])
let pieces = saddle.contour(level: 0)
expect("saddle gives two pieces", Float(pieces.count), 2)
saddle.heights = [-1, -1, -1, -1]
expect("no crossing, no contour", saddle.contour(level: 0).isEmpty, true)

// Placing pads: recover a known turn and shift from two corners.
let truth = PadAlignment(group: nil, yaw: 1.1, tx: 12.5, ty: -0.8, tz: -4.25)
let oldA = p(-3.89, -1.54, -4.65), oldB = p(-0.41, -1.37, -6.21)
if let got = PadAlignment.from(oldA: oldA, oldB: oldB, newA: truth.apply(oldA), newB: truth.apply(oldB), group: nil) {
    let probe = p(2, -1.2, 7)
    expect("alignment moves other corners", simd_distance(got.apply(probe), truth.apply(probe)), 0, tolerance: 0.001)
    let moved = PADS_FOR_TEST.map(got.apply)
    expect("alignment keeps area", surfaceArea(moved), surfaceArea(PADS_FOR_TEST), tolerance: 0.001)
} else {
    failures += 1
    print("FAIL alignment was nil")
}
expect("alignment needs two distinct corners", PadAlignment.from(oldA: oldA, oldB: oldA, newA: oldA, newB: oldB, group: nil) == nil, true)
// Least-squares fit over four corners shrugs off one sloppy tap.
let fourOld = PADS_FOR_TEST
var fourNew = fourOld.map(truth.apply)
fourNew[2] += p(0.2, 0, -0.1)
if let f = PadAlignment.fit(old: fourOld, new: fourNew, group: nil) {
    let probe = p(10, 0, 30)
    expect("four-corner fit stays close 40 m away", simd_distance(f.alignment.apply(probe), truth.apply(probe)), 0, tolerance: 1.2)
    expect("four-corner fit reports the sloppy tap", f.rms > 0.05 && f.rms < 0.2, true)
} else {
    failures += 1
    print("FAIL four-corner fit was nil")
}

// Which placement a pad gets: its own, else the latest "this and later", else the group's.
let early = Date(timeIntervalSince1970: 1000), late = Date(timeIntervalSince1970: 2000)
let base = PadAlignment(group: nil, yaw: 0, tx: 1, ty: 0, tz: 0)
let later = PadAlignment(group: nil, yaw: 0, tx: 2, ty: 0, tz: 0).scoped(.fromHere, anchor: UUID(), date: late)
let lone = UUID()
let own = PadAlignment(group: nil, yaw: 0, tx: 3, ty: 0, tz: 0).scoped(.only, anchor: lone, date: early)
expect("group placement covers early pads", base.covers(id: UUID(), createdAt: early), true)
expect("later placement skips earlier pads", later.covers(id: UUID(), createdAt: early), false)
expect("later placement covers later pads", later.covers(id: UUID(), createdAt: late), true)
expect("own placement covers only its pad", own.covers(id: lone, createdAt: early) && !own.covers(id: UUID(), createdAt: late), true)
expect("contour step small rise", contourInterval(rise: 2), 0.1)
expect("contour step hill", contourInterval(rise: 11), 0.5)

// Surface from a height grid: every block of four squares gives two upward triangles.
var flat = PointCloud()
for i in 0..<40 {
    for k in 0..<40 {
        flat.positions.append(p(Float(i) * 0.05, 0, Float(k) * 0.05))
        flat.colors.append(red)
    }
}
if let g = HeightGrid.build(flat, cell: 0.25) {
    let s = g.surface()
    expect("surface corners", Float(s.vertices.count), Float(g.nx * g.nz))
    expect("surface triangles", Float(s.indices.count / 3), Float(2 * (g.nx - 1) * (g.nz - 1)))
    let a = s.vertices[Int(s.indices[0])], b = s.vertices[Int(s.indices[1])], c = s.vertices[Int(s.indices[2])]
    expect("surface faces up", simd_cross(b - a, c - a).y > 0, true)
} else {
    failures += 1
    print("FAIL flat grid was nil")
}

// Mesh PLY round trip.
var tri = ColouredMesh()
tri.vertices = [p(0, 0, 0), p(1, 0, 0), p(0, 0.5, 1), p(2, 1, 2)]
tri.colors = [red, blue, red, blue]
tri.indices = [0, 2, 1, 1, 2, 3]
do {
    let back = try MeshPLY.decode(MeshPLY.encode(tri))
    expect("mesh ply vertices", back.vertices == tri.vertices, true)
    expect("mesh ply colours", back.colors == tri.colors, true)
    expect("mesh ply faces", back.indices == tri.indices, true)
} catch {
    failures += 1
    print("FAIL mesh ply threw \(error)")
}

// Mesh colouring looks up the nearest scan point.
let paint = VoxelCloudBuilder(voxelSize: 0.05, maxPoints: 10)
paint.add(p(1, 0, 1), blue)
expect("colour near a point", paint.colour(near: p(1.04, 0.02, 1.03)) == blue, true)
expect("no colour far away", paint.colour(near: p(5, 5, 5)) == nil, true)

// Editing outlines: nearest side and corner, inside test.
let box = [p(0, 0, 0), p(4, 0, 0), p(4, 0, 2), p(0, 0, 2)]
expect("nearest side is the bottom edge", Float(nearestSide(box, to: SIMD2(2, 2.3))?.index ?? -1), 2)
expect("nearest side distance", nearestSide(box, to: SIMD2(2, 2.3))?.distance ?? -1, 0.3, tolerance: 0.001)
expect("nearest corner", Float(nearestCorner(box, to: SIMD2(3.9, 0.1))?.index ?? -1), 1)
expect("inside the box", outlineContains(box, SIMD2(1, 1)), true)
expect("outside the box", outlineContains(box, SIMD2(5, 1)), false)
// Bulging a side out with an inserted point adds area.
var bulged = box
bulged.insert(p(2, 0, 2.5), at: 3)
expect("inserted point adds the bulge", surfaceArea(bulged), 9, tolerance: 0.001)
// unapply undoes apply.
let probe2 = p(3.3, -1.2, 8.8)
expect("unapply reverses apply", simd_distance(truth.unapply(truth.apply(probe2)), probe2), 0, tolerance: 0.0001)

// MARK: kitchen

func kp(_ x: Double, _ y: Double) -> P2 { P2(x, y) }
func expectD(_ label: String, _ got: Double, _ want: Double, tolerance: Double = 0.01) {
    expect(label, Float(got), Float(want), tolerance: Float(tolerance))
}

// A 3.00 x 2.40 m room. Wall 1 is the top of the plan, then clockwise.
var kroom = KitchenPlan(name: "test", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
expectD("room area", kroom.floorSquareMetres, 7.2)
expectD("wall 1 normal points in", kroom.frame(0).normal.y, 1)
expectD("wall 2 left end x", kroom.frame(1).origin.x, 3000)
expectD("wall 2 left end y", kroom.frame(1).origin.y, 0)
expectD("wall 2 normal points in", kroom.frame(1).normal.x, -1)
expectD("wall 3 left end x", kroom.frame(2).origin.x, 3000)
expectD("wall 3 left end y", kroom.frame(2).origin.y, 2400)
expectD("wall 4 left end y", kroom.frame(3).origin.y, 2400)

func kitem(_ kind: KItemKind, wall: Int, at offset: Double, width: Double) -> KItem {
    var it = KItem(kind: kind, wall: wall, offset: offset)
    it.width = width
    return it
}
let kSink = kitem(.sink, wall: 0, at: 1200, width: 800)
let kCook = kitem(.cooktop, wall: 1, at: 1400, width: 600)
let kFridge = kitem(.fridge, wall: 3, at: 0, width: 750)
let kBaseA = kitem(.base, wall: 0, at: 600, width: 600)
kroom.items = [
    kBaseA, kSink,
    kitem(.base, wall: 0, at: 2000, width: 400),
    kitem(.filler, wall: 0, at: 2400, width: 600),
    kitem(.base, wall: 1, at: 600, width: 800),
    kCook,
    kitem(.base, wall: 1, at: 2000, width: 400),
    kFridge,
    kitem(.base, wall: 3, at: 750, width: 450),
]
kroom.openings = [
    KOpening(kind: .door, wall: 2, offset: 1000, width: 800, sill: 0, height: 2000),
    KOpening(kind: .window, wall: 0, offset: 1200, width: 800, sill: 1000, height: 1000),
]

let kSinkPrint = kroom.footprint(kSink)
expectD("sink back-left x", kSinkPrint[0].x, 1200)
expectD("sink front-right x", kSinkPrint[2].x, 2000)
expectD("sink front-right y", kSinkPrint[2].y, 600)
let kFridgePrint = kroom.footprint(kFridge)
expectD("fridge back-left y", kFridgePrint[0].y, 2400)
expectD("fridge front-right x", kFridgePrint[2].x, 750)
expectD("fridge front-right y", kFridgePrint[2].y, 1650)

expect("units side by side do not overlap", outlinesOverlap(kroom.footprint(kBaseA), kSinkPrint), false)
expect("units 10 cm into each other overlap",
       outlinesOverlap(kroom.footprint(kBaseA), kroom.footprint(kitem(.base, wall: 0, at: 1100, width: 600))), true)

expectD("clear in front of the sink", kroom.frontClearance(kSink) ?? -1, 1800)
expectD("clear in front of the fridge", kroom.frontClearance(kFridge) ?? -1, 1650)
expectD("clear in front of the first base unit", kroom.frontClearance(kBaseA) ?? -1, 1050)

let kSinkLanding = kroom.landing(for: kSink)
expectD("worktop left of the sink", kSinkLanding.left, 600)
expectD("worktop right of the sink, round the corner", kSinkLanding.right, 1800)
let kCookLanding = kroom.landing(for: kCook)
expectD("worktop left of the cooktop, round the corner", kCookLanding.left, 1800)
expectD("worktop right of the cooktop", kCookLanding.right, 400)
expectD("worktop beside the fridge", kroom.landing(for: kFridge).right, 450)

expectD("worktop length", kroom.counterLength, 4650)
expectD("worktop area", kroom.counterSquareMetres, 2.79)

if let tri = kroom.workTriangle {
    expectD("triangle sink to cooking", simd_distance(tri.sink, tri.cook), 1360.15, tolerance: 0.05)
    expectD("triangle cooking to fridge", simd_distance(tri.cook, tri.fridge), 1681.70, tolerance: 0.05)
    expectD("triangle fridge to sink", simd_distance(tri.fridge, tri.sink), 1659.25, tolerance: 0.05)
} else {
    failures += 1
    print("FAIL no work triangle found")
}

func kcount(_ plan: KitchenPlan, _ level: KIssueLevel) -> Float {
    let found = plan.issues().filter { $0.level == level }
    for f in found { print("     [\(level)] \(f.text)") }
    return Float(found.count)
}
expect("good kitchen: no errors", kcount(kroom, .error), 0)
expect("good kitchen: no warnings", kcount(kroom, .warning), 0)
expect("good kitchen: notes only for unmarked water and drain", kcount(kroom, .note), 2)

// Each mistake is caught.
var kBad = kroom
var kOverWindow = KItem(kind: .wallCabinet, wall: 0, offset: 1300)
kBad.items.append(kOverWindow)
expect("wall cabinet over the window is an error", kcount(kBad, .error), 1)
kBad = kroom
kBad.items.append(kitem(.base, wall: 0, at: 1100, width: 600))
expect("overlapping units are errors", kcount(kBad, .error) >= 2, true)   // with the base unit and with the sink
kBad = kroom
kBad.items.append(kitem(.tall, wall: 2, at: 1200, width: 600))
expect("tall unit in the doorway is an error", kcount(kBad, .error) >= 1, true)
kBad = kroom
kBad.items[8].width = 2000
expect("unit past the end of its wall is an error", kcount(kBad, .error) >= 1, true)
kBad = kroom
var kIsland = KItem(kind: .island, wall: nil)
kIsland.centre = kp(1500, 1500)
kBad.items.append(kIsland)
expectD("island leaves 45 cm at the sink", kBad.frontClearance(kSink) ?? -1, 450)
expect("tight aisle is a warning", kcount(kBad, .warning) >= 1, true)
kBad = kroom
var kHood = KItem(kind: .hood, wall: 1, offset: 1400)
kHood.width = 600
kHood.mount = 1300
kBad.items.append(kHood)
expect("hood 40 cm over the cooktop is a warning", kcount(kBad, .warning), 1)
kOverWindow.mount = 2000
kBad = kroom
kBad.items.append(kOverWindow)
expect("cabinet through the ceiling is an error", kcount(kBad, .error) >= 1, true)

// Typed wall lengths.
var kScan = KitchenPlan(name: "scan", corners: [kp(0, 0), kp(2950, 0), kp(2950, 2400), kp(0, 2400)], closed: true)
kScan.setLength(wall: 0, to: 3000)
expectD("typed wall is the typed length", kScan.wallLength(0), 3000)
expectD("the opposite wall follows", kScan.wallLength(2), 3000)
expectD("side walls untouched", kScan.wallLength(1), 2400)
expectD("room still closes", kScan.closureGap, 0)
kScan.setLength(wall: 2, to: 2990)
expectD("two typed lengths that disagree leave a gap", kScan.closureGap, 10)

var kSkew = KitchenPlan(name: "skew", corners: [kp(0, 0), kp(3000, 0), kp(3050, 2400), kp(0, 2400)], closed: true)
kSkew.squareUp()
expectD("squared corner", kSkew.cornerAngle(1) ?? -1, 90)
expectD("squared room closes", kSkew.closureGap, 0)
expectD("squared wall splits the difference", kSkew.wallLength(0), 3025)

// A room scan: walls in any order and direction, one of them split in two.
let kWalls = [
    RawWall(a: kp(3000, 2400), b: kp(3000, 0)),
    RawWall(a: kp(0, 0), b: kp(1500, 0)),
    RawWall(a: kp(1500, 0), b: kp(3000, 0)),
    RawWall(a: kp(0, 2400), b: kp(0, 0)),
    RawWall(a: kp(3000, 2400), b: kp(0, 2400)),
]
let kChain = chainWalls(kWalls)
expect("scan: all walls joined", Float(kChain.used), 5)
expect("scan: room closes", kChain.closed, true)
expect("scan: the split wall is one wall", Float(kChain.corners.count), 4)
let kFromScan = KitchenPlan.fromScan(
    name: "scan", walls: kWalls, ceiling: 2500,
    openings: [RawOpening(kind: .door, centre: kp(1400, 2430), width: 800, sill: 0, height: 2000)],
    objects: [RawObject(kind: .sink, centre: kp(1600, 300), widthAxis: kp(1, 0), width: 800, depth: 600, height: 900, mount: 0)])
expectD("scan: floor area", kFromScan.plan.floorSquareMetres, 7.2)
expect("scan: nothing dropped", Float(kFromScan.dropped), 0)
expect("scan: door is on the long wall it sits in", Float(kFromScan.plan.openings.first?.wall ?? -1), 0)
expectD("scan: door offset from the left end", kFromScan.plan.openings.first?.offset ?? -1, 1200)
expectD("scan: sink offset from the left end", kFromScan.plan.items.first?.offset ?? -1, 1200)
expectD("scan: sink is against the wall", kFromScan.plan.items.first?.gap ?? -1, 0)
expect("scan: scanned walls are flagged", kFromScan.plan.issues().contains { $0.text.contains("scanned length") }, true)

// A 2.40 x 2.00 m bathroom.
var kBath = KitchenPlan(name: "bath", corners: [kp(0, 0), kp(2400, 0), kp(2400, 2000), kp(0, 2000)], closed: true)
kBath.roomType = .bathroom
let kToilet = kitem(.toilet, wall: 0, at: 200, width: 400)
var kShower = kitem(.shower, wall: 2, at: 0, width: 950)
kShower.depth = 950
kBath.items = [kToilet, kitem(.vanity, wall: 0, at: 800, width: 600), kShower]
expectD("toilet centre to the wall and to the basin", kBath.sideClearance(kToilet) ?? -1, 400)
expectD("clear in front of the toilet", kBath.frontClearance(kToilet) ?? -1, 1300)
expectD("clear in front of the shower", kBath.frontClearance(kShower) ?? -1, 1050)
expect("good bathroom: no errors", kcount(kBath, .error), 0)
expect("good bathroom: no warnings", kcount(kBath, .warning), 0)
expect("good bathroom: notes for 40 cm at the toilet and unmarked plumbing", kcount(kBath, .note), 7)
var kBathBad = kBath
kBathBad.items[0].offset = 100
expect("toilet 30 cm from the wall is a warning", kcount(kBathBad, .warning), 1)
kBathBad = kBath
kBathBad.items[2].width = 700
expect("70 cm shower is a warning", kcount(kBathBad, .warning), 1)
kBathBad = kBath
kBathBad.items.append(kitem(.washer, wall: 2, at: 1500, width: 600))
expect("washer 70 cm in front of the toilet is flagged", kcount(kBathBad, .warning) >= 1, true)
let kBathScan = KitchenPlan.fromScan(
    name: "scan", walls: kWalls, ceiling: 2500, openings: [],
    objects: [RawObject(kind: .toilet, centre: kp(400, 350), widthAxis: kp(1, 0), width: 400, depth: 700, height: 750, mount: 0),
              RawObject(kind: .sink, centre: kp(1600, 300), widthAxis: kp(1, 0), width: 600, depth: 450, height: 850, mount: 0)])
expect("scan with a toilet is a bathroom", kBathScan.plan.roomType == .bathroom, true)
expect("its sink becomes a basin", kBathScan.plan.items.contains { $0.kind == .vanity }, true)
expect("offered kinds: no cooktop in a bathroom", KItemKind.cooktop.offered(in: .bathroom), false)
expect("offered kinds: toilet in a bathroom", KItemKind.toilet.offered(in: .bathroom), true)

// A drawing read as a 3.00 x 2.40 m bathroom, walls clockwise from the top.
// Wall 3 (the bottom) runs right to left, so it starts at the bottom-right corner.
func sketchWall(_ d: String, _ mm: Double, _ measured: Bool = true) -> SketchWall {
    SketchWall(direction: d, length: mm, measured: measured)
}
var kSketch = SketchReading(
    roomType: "bathroom",
    walls: [sketchWall("right", 3000), sketchWall("down", 2400), sketchWall("left", 3000, false), sketchWall("up", 2400)],
    openings: [SketchOpening(kind: "door", wall: 2, offset: 200, width: 800, measured: true),
               SketchOpening(kind: "window", wall: 0, offset: 1000, width: 0, measured: false)],
    items: [SketchItem(kind: "toilet", label: "taza", wall: 0, offset: 300, width: 0, measured: false),
            SketchItem(kind: "shower", label: "regadera", wall: 1, offset: 1500, width: 900, measured: true),
            SketchItem(kind: "jacuzzi", label: "?", wall: -1, offset: 0, width: 0, measured: false)],
    questions: [])
expectD("sketch: a rectangle closes exactly", kSketch.closureGap, 0)
expect("sketch: four walls that meet are a room", kSketch.closes, true)
if let p = KitchenPlan.fromSketch(kSketch, name: "Bath") {
    expect("sketch: closed room", p.closed, true)
    expect("sketch: four corners", Float(p.corners.count), 4)
    expectD("sketch: floor 3.00 x 2.40 = 7.2 m²", p.floorSquareMetres, 7.2)
    expect("sketch: bathroom", p.roomType == .bathroom, true)
    expect("sketch: a written length is typed", p.typed[0] == 3000, true)
    expect("sketch: an estimated length is not", p.typed[2] == nil, true)
    // Clockwise on the page, a wall's start corner is its left end from inside.
    expectD("sketch: door 200 from the bottom wall's start", p.openings[0].offset, 200)
    expectD("sketch: door keeps its width", p.openings[0].width, 800)
    expectD("sketch: window with no width gets the usual 1000", p.openings[1].width, 1000)
    expectD("sketch: toilet 300 along the top wall", p.items[0].offset, 300)
    expectD("sketch: toilet with no width gets its usual one", p.items[0].width, KItemKind.toilet.defaults.width)
    expectD("sketch: shower 1500 down the right wall", p.items[1].offset, 1500)
    let showerBox = p.footprint(p.items[1])
    expectD("sketch: shower's back sits on the right wall, x = 3000", showerBox[0].x, 3000)
    expectD("sketch: shower starts 1500 down, y = 1500", min(showerBox[0].y, showerBox[1].y), 1500)
    expect("sketch: an unknown kind stands free as 'other'", p.items[2].kind == .other && p.items[2].wall == nil, true)
    expectD("sketch: free item in the middle, x = 1500", p.items[2].centre.x, 1500)
} else {
    expect("sketch: rectangle builds", false, true)
}
// The same room drawn the other way round: down the left side first.
// Its wall 2 (the bottom) runs left to right, so 300 from its start is
// 3000 - 300 - 600 = 2100 from its left end as seen from inside.
let kSketchBack = SketchReading(
    roomType: "kitchen",
    walls: [sketchWall("down", 2400), sketchWall("right", 3000), sketchWall("up", 2400), sketchWall("left", 3000)],
    openings: [],
    items: [SketchItem(kind: "base", label: "", wall: 1, offset: 300, width: 600, measured: true)],
    questions: [])
if let p = KitchenPlan.fromSketch(kSketchBack, name: "K") {
    expectD("sketch: anticlockwise drawing, offset turned round", p.items[0].offset, 2100)
    let box = p.footprint(p.items[0])
    expectD("sketch: and it still covers x = 300 to 900", min(box[0].x, box[1].x), 300)
    expectD("sketch: sitting on the bottom wall, y = 2400", box[0].y, 2400)
} else {
    expect("sketch: anticlockwise builds", false, true)
}
// One length misread: 2.70 instead of 3.00 leaves the walk 300 short.
kSketch.walls[2] = sketchWall("left", 2700)
expectD("sketch: a short wall leaves a 300 gap", kSketch.closureGap, 300)
if let p = KitchenPlan.fromSketch(kSketch, name: "Bath") {
    expect("sketch: still a room", p.closed, true)
    expectD("sketch: the gap is reported", p.closureGap, 300)
    expect("sketch: the closing wall is not marked as typed", p.typed[3] == nil, true)
    expect("sketch: the others are", p.typed[1] == 2400, true)
}
let kSketchOpen = SketchReading(roomType: "kitchen", walls: [sketchWall("right", 3000), sketchWall("down", 2000)],
                                openings: [], items: [], questions: [])
if let p = KitchenPlan.fromSketch(kSketchOpen, name: "K") {
    expect("sketch: two walls stay open", p.closed, false)
    expect("sketch: two walls, three corners", Float(p.corners.count), 3)
}
expect("sketch: an unknown direction is refused",
       KitchenPlan.fromSketch(SketchReading(roomType: "kitchen", walls: [sketchWall("north", 3000)],
                                            openings: [], items: [], questions: []), name: "K") == nil, true)
expect("sketch: no walls is refused", KitchenPlan.fromSketch(.empty, name: "K") == nil, true)
if let data = #"{"roomType":"bathroom","walls":[{"direction":"right","length":2400,"measured":true}],"openings":[],"items":[{"kind":"tub","label":"tina","wall":0,"offset":0,"width":1500,"measured":true}],"questions":["?"],"closureGap":2400}"#.data(using: .utf8),
   let read = try? JSONDecoder().decode(SketchReading.self, from: data) {
    expect("sketch: the server's JSON decodes", read.items[0].kind == "tub" && read.walls[0].length == 2400, true)
} else {
    expect("sketch: the server's JSON decodes", false, true)
}

// A drawing laid onto a scanned room. The drawing: 3.00 x 2.40, a toilet on the
// top wall, a free-standing table, a door in the bottom wall. The scan: 4.00 x 3.00.
var kDrawn = KitchenPlan(name: "D", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
var kDrawnToilet = KItem(kind: .toilet, wall: 0, offset: 300)
kDrawnToilet.width = 400
var kDrawnTable = KItem(kind: .other, wall: nil)
kDrawnTable.centre = kp(1500, 1200)
kDrawn.items = [kDrawnToilet, kDrawnTable]
kDrawn.openings = [KOpening(kind: .door, wall: 2, offset: 200, width: 800, sill: 0, height: 2000)]
var kScanned = KitchenPlan(name: "S", corners: [kp(0, 0), kp(4000, 0), kp(4000, 3000), kp(0, 3000)], closed: true)
kScanned.openings = [KOpening(kind: .door, wall: 2, offset: 267, width: 800, sill: 0, height: 2000)]
var kScannedSink = KItem(kind: .vanity, wall: 1, offset: 0)
kScannedSink.scanned = true
kScanned.items = [kScannedSink]
expect("lay: the drawing fits best unturned, its door near the scanned door", kScanned.turnsByFit(for: kDrawn).first == 0, true)
do {
    let laid = kScanned.taking(itemsOf: kDrawn, turns: 0)
    expect("lay: the scanned walls and door are kept", laid.corners == kScanned.corners && laid.openings == kScanned.openings, true)
    expect("lay: the scan's own item stays, two are added", Float(laid.items.count), 3)
    let toilet = laid.items[1]
    expect("lay: the toilet is a new item on the top wall", toilet.id != kDrawnToilet.id && toilet.wall == 0, true)
    // Its middle was 500 of 3000 along; on 4000 that is 666.67, less half its width.
    expectD("lay: at the same share of the longer wall", toilet.offset, 466.67)
    expectD("lay: its size is kept", toilet.width, 400)
    expect("lay: the table stays free, in the middle", laid.items[2].wall == nil && laid.items[2].centre == kp(2000, 1500), true)
    // A quarter turn clockwise takes the top wall to the right-hand wall.
    let turned = kScanned.taking(itemsOf: kDrawn, turns: 1)
    expect("lay: turned, the toilet is on the right-hand wall", turned.items[1].wall == 1, true)
    expectD("lay: 500 from that wall's start, less half its width", turned.items[1].offset, 300)
}
var kScannedSide = kScanned
kScannedSide.openings = [KOpening(kind: .door, wall: 3, offset: 200, width: 800, sill: 0, height: 2000)]
expect("lay: a door in the left wall turns the drawing a quarter", kScannedSide.turnsByFit(for: kDrawn).first == 1, true)
var kWide = kDrawnToilet
kWide.width = 9000
kDrawn.items = [kWide]
expectD("lay: an item wider than its wall starts at the wall's end", kScanned.taking(itemsOf: kDrawn, turns: 0).items[1].offset, 0)
expect("lay: the hint lists the scanned walls", kScanned.measuredHint.contains("4000, 3000, 4000, 3000"), true)

// A kitchen read from a drawing with no bottom wall and laid onto its scan. The reader
// listed the left wall last, so it is walked back up over the right one. The scan sits 38.6
// degrees round on the page, and has the left wall first.
let kTurnReading = SketchReading(
    roomType: "kitchen",
    walls: [sketchWall("right", 2839), sketchWall("down", 2563), sketchWall("up", 1708, false)],
    openings: [],
    items: [SketchItem(kind: "stove", label: "Stove", wall: 0, offset: 0, width: 762, measured: true),
            SketchItem(kind: "base", label: "Space", wall: 0, offset: 762, width: 533, measured: true),
            SketchItem(kind: "sink", label: "Single sink", wall: 0, offset: 1295, width: 813, measured: true),
            SketchItem(kind: "base", label: "Corner cabinet", wall: 0, offset: 2108, width: 698, measured: true),
            SketchItem(kind: "base", label: "Cabinet", wall: 1, offset: 0, width: 1626, measured: true),
            SketchItem(kind: "fridge", label: "Refrigerator", wall: 1, offset: 1626, width: 914, measured: true)],
    questions: [], cornersApart: true)
func kTurnRoom(_ degrees: Double, backwards: Bool = false, top: Double = 2839, right: Double = 2563) -> KitchenPlan {
    let a = degrees * Double.pi / 180
    let across = kp(cos(a), sin(a)), down = kp(-sin(a), cos(a)), start = kp(777, -1234)
    let pts: [P2] = [start + down * 1708, start, start + across * top, start + across * top + down * right]
    var room = KitchenPlan(name: "S", corners: backwards ? Array(pts.reversed()) : pts, closed: false)
    room.source = "scan"
    return room
}
/// Every item on the wall it was drawn on (the scan's second or third), where it was drawn, at its size.
func kTurnLands(_ laid: KitchenPlan, _ drawing: KitchenPlan, backwards: Bool = false) -> Bool {
    laid.items.count == drawing.items.count && zip(laid.items, drawing.items).allSatisfy { got, drawn in
        let wall = (drawn.wall ?? -9) + 1
        return got.wall == (backwards ? 2 - wall : wall) && abs(got.offset - drawn.offset) < 0.5 && got.width == drawn.width
    }
}
if let drawing = KitchenPlan.fromSketch(kTurnReading, name: "K") {
    let room = kTurnRoom(38.6)
    let laid = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])
    let wanted: [(Int, Double)] = [(1, 0), (1, 762), (1, 1295), (1, 2108), (2, 0), (2, 1626)]
    for (i, want) in wanted.enumerated() {
        let got = laid.items[i]
        expect("turned scan: \(got.name) is on scanned wall \(want.0 + 1)", Float(got.wall ?? -1), Float(want.0))
        expectD("turned scan: \(got.name) is where it was drawn", got.offset, want.1, tolerance: 0.5)
    }
    // The drawing's own corner and right-hand cabinets share the corner; laying it down adds no other clash.
    expect("turned scan: nothing overlaps that did not on the drawing",
           Float(laid.issues().filter { $0.level == .error }.count), Float(drawing.issues().filter { $0.level == .error }.count))
    var wrong: [Int] = []
    for degrees in stride(from: 0, to: 360, by: 5) {
        for backwards in [false, true] {
            let r = kTurnRoom(Double(degrees), backwards: backwards)
            if !kTurnLands(r.taking(itemsOf: drawing, turns: r.turnsByFit(for: drawing)[0]), drawing, backwards: backwards) { wrong.append(degrees) }
        }
    }
    expect("turned scan: right at every angle, whichever way its walls run \(wrong)", wrong.isEmpty, true)
    // Walls measured a few cm shorter than drawn: everything still fits, so it closes up and stays in order.
    let shorter = kTurnRoom(38.6, top: 2810, right: 2545)
    let snug = shorter.taking(itemsOf: drawing, turns: shorter.turnsByFit(for: drawing)[0])
    expect("turned scan: on shorter walls nothing new overlaps", Float(snug.issues().filter { $0.level == .error }.count), 1)
    expect("turned scan: and the order is kept", snug.items.map { $0.wall ?? -1 } == [1, 1, 1, 1, 2, 2]
           && snug.items[0].offset < snug.items[1].offset && snug.items[1].offset < snug.items[2].offset
           && snug.items[2].offset < snug.items[3].offset && snug.items[4].offset < snug.items[5].offset, true)
    // The button steps through four different ways and comes back.
    let order = room.turnsByFit(for: drawing)
    expect("turned scan: the button offers each quarter turn once", order.sorted() == [0, 1, 2, 3], true)
    let ways = order.map { t in room.taking(itemsOf: drawing, turns: t).items.map { "\($0.wall ?? -1) \(Int($0.offset.rounded()))" }.joined(separator: ",") }
    expect("turned scan: and each one lays the drawing differently", Float(Set(ways).count), 4)
} else {
    expect("turned scan: the drawing builds", false, true)
}
// The same drawing with the left wall left out altogether, and with a bottom wall the scan does not have.
for (label, walls) in [("left wall missing", Array(kTurnReading.walls.prefix(2))),
                       ("one wall more than the scan", [sketchWall("right", 2839), sketchWall("down", 2563), sketchWall("left", 2839), sketchWall("up", 2563)])] {
    var reading = kTurnReading
    reading.walls = walls
    if let drawing = KitchenPlan.fromSketch(reading, name: "K") {
        for degrees in [0.0, 38.6, 128.6, 218.6, 308.6] {
            let r = kTurnRoom(degrees)
            expect("turned scan: \(label), at \(degrees) degrees", kTurnLands(r.taking(itemsOf: drawing, turns: r.turnsByFit(for: drawing)[0]), drawing), true)
        }
    } else {
        expect("turned scan: \(label) builds", false, true)
    }
}
// A wall half as long as drawn: 300 wide then 1500 wide, side by side, stay side by side.
do {
    var drawing = KitchenPlan(name: "D", corners: [kp(0, 0), kp(4000, 0), kp(4000, 2000), kp(0, 2000)], closed: true)
    drawing.items = [kitem(.base, wall: 0, at: 200, width: 300), kitem(.base, wall: 0, at: 500, width: 1500)]
    let room = KitchenPlan(name: "S", corners: [kp(0, 0), kp(2000, 0), kp(2000, 2000), kp(0, 2000)], closed: true)
    let laid = room.taking(itemsOf: drawing, turns: 0)
    expectD("lay: on a much shorter wall the first keeps its share", laid.items[0].offset, 25)
    expectD("lay: and the second starts where it ends", laid.items[1].offset, 325)
}
// Something standing free turns with the drawing.
do {
    var drawing = kDrawn
    drawing.items = [kDrawnTable]
    let table = kTurnRoom(30).taking(itemsOf: drawing, turns: 0).items[0]
    expectD("turned scan: a free-standing table squares up with the room", table.angle, 30)
    expectD("turned scan: and a quarter turn turns it too", kTurnRoom(30).taking(itemsOf: drawing, turns: 1).items[0].angle, 120)
}

// The same kitchen with its two corner cabinets made one piece, as they have to be built.
var kOneReading = kTurnReading
kOneReading.cornersApart = nil
if let drawing = KitchenPlan.fromSketch(kOneReading, name: "K") {
    expect("corner: six things on the drawing are five to build", Float(drawing.items.count), 5)
    let room = kTurnRoom(38.6)
    let laid = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])
    if let whole = laid.items.first(where: { $0.corner != nil }), let corner = whole.corner {
        expect("corner: it keeps the drawing's name", whole.name == "Corner cabinet", true)
        expect("corner: it stands on the 2.56 m wall and turns at its left end", whole.wall == 2 && corner.atLeft, true)
        expectD("corner: 64 in along that wall", whole.width, 1626)
        expectD("corner: 27 1/2 in along the 2.84 m wall", corner.length, 698)
        expectD("corner: tight in the corner on its own wall", laid.stretch(of: whole, on: 2)?.a ?? -1, 0)
        expectD("corner: and on the other", laid.stretch(of: whole, on: 1)?.b ?? -1, laid.wallLength(1))
        expect("corner: nothing on the first wall", laid.stretch(of: whole, on: 0) == nil, true)
        expect("corner: depths, height and curve are not on the drawing",
               Set(corner.toMeasure) == Set([.depth, .sideDepth, .curve, .height]), true)
        if let shape = laid.cornerShape(whole) {
            // 698 along the wall less the 600 the other part is deep.
            expectD("corner: the largest curve that fits", shape.largestRadius, 98, tolerance: 0.1)
            var twice = 0.0
            for i in shape.outline.indices {
                let a = shape.outline[i], b = shape.outline[(i + 1) % shape.outline.count]
                twice += a.x * b.y - b.x * a.y
            }
            // Two parts of 600 deep, the corner counted once, and what the curve fills: r squared less a quarter circle.
            expectD("corner: its area", abs(twice) / 2, 1626 * 600 + 98 * 600 + 98 * 98 * (1 - Double.pi / 4), tolerance: 40)
            let apart = shape.curve.map { simd_distance($0, shape.inside) }
            expect("corner: the curve sweeps past the inside corner without touching it", (apart.min() ?? 0) > 35, true)
        } else {
            expect("corner: it has a shape", false, true)
        }
        let notes = laid.workshopPieces.first { $0.item.id == whole.id }?.notes.joined(separator: "\n") ?? ""
        expect("corner: the workshop sheet gives the written lengths", notes.contains("162.6 cm (64 pulg)") && notes.contains("69.8 cm (27 1/2 pulg)"), true)
        expect("corner: and no number for what nobody measured", notes.contains("Radio de la curva: POR MEDIR") && notes.contains("Alto: POR MEDIR")
               && notes.contains("fondo POR MEDIR") && !notes.contains("60 cm") && !notes.contains("90 cm"), true)
        expect("corner: one row in the list, with what is missing", laid.csv().contains("one piece round the corner") && laid.csv().contains("radius to be measured"), true)
        expect("corner: the spreadsheet has both walls", laid.csv().contains("the same piece round the corner\",2,"), true)

        // Depths typed, the radius not: the sheet says how large the curve can be.
        var deep = laid
        if let i = deep.items.firstIndex(where: { $0.id == whole.id }) {
            deep.items[i].depth = 609.6
            deep.items[i].corner?.depth = 609.6
            deep.items[i].corner?.toMeasure = [.curve, .height]
            let said = deep.cornerWorkshopNotes(deep.items[i])
            expect("corner: 24 in deep, the sheet gives the largest curve", said.contains("Radio de la curva: POR MEDIR, caben 8.8 cm (3 1/2 pulg) como máximo"), true)
            expect("corner: and always says to measure the finished walls", said.last?.hasSuffix("Medir las paredes ya terminadas antes de cortar") == true, true)
        }

        // Once it is measured.
        var done = laid
        if let i = done.items.firstIndex(where: { $0.id == whole.id }) {
            done.items[i].corner?.toMeasure = []
            done.items[i].corner?.radius = 90
            expect("corner: measured, the sheet gives the radius", done.cornerWorkshopNotes(done.items[i]).contains { $0.hasPrefix("Radio de la curva: 9 cm") }, true)
            expect("corner: and a curve that fits is no error", done.issues().contains { $0.level == .error }, false)
            done.items[i].corner?.radius = 300
            expect("corner: a curve that does not fit is an error", done.issues().contains { $0.level == .error && $0.text.contains("does not fit") }, true)
        }
        // Saved and loaded again.
        if let data = try? JSONEncoder().encode(laid), let back = try? JSONDecoder().decode(KitchenPlan.self, from: data) {
            expect("corner: survives saving", back.items == laid.items, true)
        } else {
            expect("corner: survives saving", false, true)
        }
    } else {
        expect("corner: the laid room has the corner cabinet", false, true)
    }
    expect("corner: nothing overlaps any more", Float(laid.issues().filter { $0.level == .error }.count), 0)
    let straight = laid.items.filter { $0.corner == nil }
    let wanted: [(String, Int, Double)] = [("Stove", 1, 0), ("Space", 1, 762), ("Single sink", 1, 1295), ("Refrigerator", 2, 1626)]
    for want in wanted {
        let got = straight.first { $0.name == want.0 }
        expect("corner: \(want.0) stays where it was drawn", got?.wall == want.1 && abs((got?.offset ?? -1) - want.2) < 0.5, true)
    }
    var wrong: [Int] = []
    for degrees in stride(from: 0, to: 360, by: 5) {
        for backwards in [false, true] {
            let r = kTurnRoom(Double(degrees), backwards: backwards)
            let l = r.taking(itemsOf: drawing, turns: r.turnsByFit(for: drawing)[0])
            if l.items.count != 5 || l.issues().contains(where: { $0.level == .error }) { wrong.append(degrees) }
        }
    }
    expect("corner: one piece at every angle, with nothing overlapping \(wrong)", wrong.isEmpty, true)
    // Turned the wrong way the room has no such corner: nothing is lost, it is two cabinets again.
    for t in 1...3 {
        let l = room.taking(itemsOf: drawing, turns: t)
        let pieces = l.items.count + l.items.filter { $0.corner != nil }.count
        expect("corner: turned \(t), every cabinet is still there", Float(pieces), 6)
    }
} else {
    expect("corner: the drawing builds", false, true)
}
// The same kitchen with the sizes its appliances need: a 36 in sink base, and 63 in to the fridge.
var kFitted = kOneReading
let kInch = 25.4
for (i, (offset, width)) in [(0.0, 30.0), (30, 17), (47, 36), (83, 27.5), (0, 63), (64, 35.75)].enumerated() {
    kFitted.items[i].offset = offset * kInch
    kFitted.items[i].width = width * kInch
}
if let drawing = KitchenPlan.fromSketch(kFitted, name: "K") {
    let room = kTurnRoom(38.6)
    var laid = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])
    if let i = laid.items.firstIndex(where: { $0.corner != nil }), let f = laid.items.firstIndex(where: { $0.kind == .fridge }),
       let s = laid.items.firstIndex(where: { $0.kind == .sink }) {
        laid.items[i].depth = 24 * kInch
        laid.items[i].corner?.depth = 24 * kInch
        laid.items[f].depth = 857
        laid.items[f].height = 1772
        let whole = laid.items[i]
        expectD("fitted: 63 in toward the fridge", whole.width, 1600.2)
        expectD("fitted: 27 1/2 in along the sink wall", whole.corner?.length ?? -1, 698.5)
        expectD("fitted: 24 in deep leaves a 3 1/2 in curve", laid.cornerShape(whole)?.largestRadius ?? -1, 88.9, tolerance: 0.1)
        expectD("fitted: an inch between the cabinet and the fridge", laid.items[f].offset - whole.width, 25.4, tolerance: 1)
        expect("fitted: the fridge ends before its wall does", laid.items[f].offset + laid.items[f].width < laid.wallLength(2), true)
        expectD("fitted: what is left on the sink wall is between the sink and the corner cabinet",
                (laid.stretch(of: whole, on: 1)?.a ?? 0) - laid.items[s].offset - laid.items[s].width, 2839 - 110.5 * kInch, tolerance: 1)
    } else {
        expect("fitted: corner cabinet, fridge and sink are there", false, true)
    }
    expect("fitted: nothing overlaps", laid.issues().contains { $0.level == .error }, false)
} else {
    expect("fitted: the drawing builds", false, true)
}
// By hand, the longer one on the first wall: it turns at its right end. Square inside corner.
do {
    var plan = KitchenPlan(name: "J", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
    plan.items = [kitem(.filler, wall: 1, at: 0, width: 900), kitem(.base, wall: 0, at: 1500, width: 1500), kitem(.base, wall: 0, at: 0, width: 600)]
    expect("corner: a cabinet away from the corner has no partner", plan.cornerPartner(of: plan.items[2]) == nil, true)
    expect("corner: joined from either one", plan.joinCorner(plan.items[0].id), true)
    expect("corner: two pieces are left", Float(plan.items.count), 2)
    if let i = plan.items.firstIndex(where: { $0.corner != nil }) {
        plan.items[i].corner?.curved = false
        let it = plan.items[i]
        expect("corner: the longer one turns at its right end", it.wall == 0 && it.corner?.atLeft == false && it.kind == .base, true)
        let want = [kp(3000, 0), kp(1500, 0), kp(1500, 600), kp(2400, 600), kp(2400, 900), kp(3000, 900)]
        let got = plan.outline(of: it)
        expect("corner: an L from above", got.count == 6 && zip(got, want).allSatisfy { simd_distance($0, $1) < 0.01 }, true)
        expect("corner: the floor inside its bend is free", pointInside(kp(2300, 700), got) || !pointInside(kp(2500, 700), got), false)
        expectD("corner: next to it on the second wall", plan.nextFreeOffset(wall: 1, width: 600, mount: 0, height: 900), 900)
        expectD("corner: and before it on the first", plan.nextFreeOffset(wall: 0, width: 600, mount: 0, height: 900), 600)
        let two = plan.splitCorner(it)
        expect("corner: split again, both are back where they were",
               two.count == 2 && two[0].wall == 0 && two[0].offset == 1500 && two[1].wall == 1 && two[1].offset == 0 && two[1].width == 900, true)
        // The first wall typed 20 cm longer: the cabinet stays in the corner.
        plan.setLength(wall: 0, to: 3200)
        expectD("corner: it follows the corner", plan.stretch(of: plan.items[i], on: 0)?.b ?? -1, 3200)
    } else {
        expect("corner: joined by hand", false, true)
    }
    var apart = KitchenPlan(name: "J", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
    apart.items = [kitem(.base, wall: 0, at: 2400, width: 600), kitem(.base, wall: 1, at: 600, width: 900)]
    expect("corner: side by side round the corner stay two", apart.cornerPartner(of: apart.items[0]) == nil, true)
    apart.items = [kitem(.stove, wall: 0, at: 2240, width: 760), kitem(.base, wall: 1, at: 0, width: 900)]
    expect("corner: a stove is never made part of a cabinet", apart.cornerPartner(of: apart.items[1]) == nil, true)
}
// One piece round the corner: what turning, splitting, odd sizes and missing measurements do to it.
do {
    let square = [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)]
    /// A cabinet at the first wall's right end, `width` long, meeting one of `side` on the second wall.
    func bend(_ width: Double, _ depth: Double, _ side: Double, _ sideDepth: Double, missing: [KCornerSize] = []) -> KitchenPlan {
        var plan = KitchenPlan(name: "J", corners: square, closed: true)
        var it = kitem(.base, wall: 0, at: 3000 - width, width: width)
        it.depth = depth
        it.corner = KCorner(atLeft: false, length: side, depth: sideDepth, toMeasure: missing)
        plan.items = [it]
        return plan
    }
    func area(_ p: [P2]) -> Double {
        var twice = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; twice += a.x * b.y - b.x * a.y }
        return abs(twice) / 2
    }

    let plain = bend(1500, 600, 900, 600)
    expect("corner piece: turning leaves it in its corner", plain.turned(plain.items[0], by: 90) == plain.items[0], true)

    let deep = bend(600, 900, 500, 800)
    expectD("corner piece: deeper than long both ways, all of it is there", area(deep.outline(of: deep.items[0])), 640_000)
    let box = bend(1200, 600, 600, 600)
    expectD("corner piece: a filler at the end makes a plain box", area(box.outline(of: box.items[0])), 720_000)
    expectD("corner piece: the box has clear floor to the far wall", box.frontClearance(box.items[0]) ?? -1, 1800)

    var round = bend(1200, 600, 1200, 600)
    round.items[0].corner?.radius = 400
    var table = KItem(kind: .island, wall: nil)
    table.width = 600
    table.depth = 600
    table.centre = P2(1950, 1050)
    expect("corner piece: the floor in front of its curve is free", round.overlap(round.items[0], table), false)
    table.width = 60
    table.depth = 60
    table.centre = P2(2360, 640)
    expect("corner piece: what the curve fills is not", round.overlap(round.items[0], table), true)

    var tight = bend(900, 600, 900, 600)
    var block = KItem(kind: .island, wall: nil)
    block.width = 600
    block.depth = 600
    block.centre = P2(2100, 1200)
    tight.items.append(block)
    expectD("corner piece: all curve, its front is still checked", tight.frontClearance(tight.items[0]) ?? -1, 300)

    // The long cabinet meets another at each end. Joined from the short one, it is that pair that becomes one.
    var three = KitchenPlan(name: "J", corners: square, closed: true)
    three.items = [kitem(.base, wall: 2, at: 0, width: 600), kitem(.base, wall: 1, at: 0, width: 2400), kitem(.base, wall: 0, at: 2400, width: 600)]
    let other = three.items[2].id
    expect("corner piece: joined from the short one", three.joinCorner(three.items[0].id, toMeasure: [.along]), true)
    expect("corner piece: the third cabinet is left alone", three.items.count == 2 && three.items.contains { $0.id == other && $0.corner == nil }, true)
    if let whole = three.items.first(where: { $0.corner != nil }) {
        expect("corner piece: it turns onto the short one's wall", whole.wall == 1 && three.cornerSide(whole)?.wall == 2, true)
        expect("corner piece: and the short one's length is the one to measure", whole.corner?.toMeasure == [.sideAlong], true)
    }

    // Two cabinets again: what nobody measured stays marked, and is still marked when they are joined again.
    var split = bend(1500, 600, 900, 600, missing: [.sideAlong, .depth, .sideDepth, .curve, .height])
    split.items = split.splitCorner(split.items[0])
    let sizes = split.workshopPieces.map(\.size)
    expect("corner piece: split, the sheet has no guessed size \(sizes)",
           sizes == ["150 × POR MEDIR × POR MEDIR cm", "POR MEDIR × POR MEDIR × POR MEDIR cm"], true)
    expect("corner piece: split, Checks says so", Float(split.issues().filter { $0.text.contains("still to be measured") }.count), 2)
    expect("corner piece: joined again", split.joinCorner(split.items[1].id, toMeasure: []), true)
    expect("corner piece: joined again, the same are missing",
           Set(split.items.first?.missingSizes ?? []) == Set([.sideAlong, .depth, .sideDepth, .curve, .height]), true)

    // Two wall cabinets, the shorter one hung too low over the stove. Made one piece, the warning stays.
    var hung = KitchenPlan(name: "J", corners: square, closed: true)
    let stove = kitem(.stove, wall: 1, at: 0, width: 500)
    var long = kitem(.wallCabinet, wall: 0, at: 1800, width: 1200), short = kitem(.wallCabinet, wall: 1, at: 0, width: 600)
    long.mount = stove.top + 550
    short.mount = stove.top + 550
    hung.items = [stove, long, short]
    func low(_ p: KitchenPlan) -> Int { p.issues().filter { $0.level == .warning && $0.text.contains("less than most manuals allow") }.count }
    expect("corner piece: a wall cabinet too low over the stove", Float(low(hung)), 1)
    expect("corner piece: two wall cabinets joined", hung.joinCorner(short.id) && hung.items.contains { $0.corner != nil && $0.wall == 0 }, true)
    expect("corner piece: joined, it is still too low over the stove", Float(low(hung)), 1)
    hung.items[0].wall = 0
    hung.items[0].offset = 2000
    expect("corner piece: and on its own wall", Float(low(hung)), 1)
    hung.items[0].offset = 600
    expect("corner piece: but not beside it", Float(low(hung)), 0)
    hung.items[0].wall = 1
    hung.items[0].offset = 700
    expect("corner piece: nor past its end on the other wall", Float(low(hung)), 0)

    var bare = bend(1500, 600, 900, 600, missing: [.curve])
    bare.items[0].corner?.curved = false
    expect("corner piece: a square corner has no radius to measure",
           bare.items[0].missingSizes.isEmpty && bare.cornerWorkshopNotes(bare.items[0]).last == "Medir las paredes ya terminadas antes de cortar", true)
    bare.items[0].corner?.curved = true
    bare.items[0].corner?.toMeasure = []
    expect("corner piece: a curve without a radius always has one", bare.items[0].missingSizes == [.curve], true)

    var guess = bend(1500, 600, 900, 600, missing: [.along])
    guess.items.append(kitem(.base, wall: 0, at: 0, width: 600))
    let steps = guess.chain(of: guess.items, on: 0)
    expect("corner piece: a guessed length is no number on the wall, nor is the gap beside it",
           steps == [KChainStep(span: KSpan(a: 0, b: 600), known: true), KChainStep(span: KSpan(a: 600, b: 1500), known: false),
                     KChainStep(span: KSpan(a: 1500, b: 3000), known: false)], true)
    expect("corner piece: the other wall's lengths are known", guess.chain(of: guess.items, on: 1).allSatisfy(\.known), true)
}
expect("inches: an eighth", tallerText(3.175) == "0.3 cm (1/8 pulg)", true)

// An arched door: 1000 wide, 2200 to the top, a half circle.
var kArch = KOpening(kind: .door, wall: 0, offset: 0, width: 1000, sill: 0, height: 2200)
expectD("arch: a square top is full height everywhere", kArch.clearHeight(at: 0), 2200)
kArch.arch = 500
expectD("arch: full height in the middle", kArch.clearHeight(at: 500), 2200)
expectD("arch: the curve starts 500 below the top at each side", kArch.clearHeight(at: 0), 1700)
expectD("arch: and at the other side", kArch.clearHeight(at: 1000), 1700)
expectD("arch: a half circle, a quarter of the way across", kArch.clearHeight(at: 250), 1700 + 500 * (0.75).squareRoot(), tolerance: 0.5)
kArch.arch = 5000
expectD("arch: the rise is never more than half the width", kArch.archRise, 500)
if let old = #"{"id":"00000000-0000-0000-0000-000000000001","kind":"door","wall":0,"offset":0,"width":800,"sill":0,"height":2000,"scanned":true}"#.data(using: .utf8),
   let read = try? JSONDecoder().decode(KOpening.self, from: old) {
    expect("arch: a door saved before arches still loads, square", read.archRise == 0, true)
} else {
    expect("arch: a door saved before arches still loads, square", false, true)
}

// What is sent to the design server, and a proposed layout applied to a room.
// A 3.00 x 2.40 m room, walls clockwise from the top: 0 top, 1 right, 2 bottom, 3 left.
var kArr = KitchenPlan(name: "Bath", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
kArr.roomType = .bathroom
var kArrToilet = KItem(kind: .toilet, wall: 0, offset: 300)
kArrToilet.width = 400
var kArrBasin = KItem(kind: .vanity, wall: 1, offset: 0)
kArrBasin.product = KProductRef(sku: "474547", name: "LAVABO", brand: "DICA", model: "", url: "", priceMXN: 749, readAt: "")
kArr.items = [kArrToilet, kArrBasin]
kArr.openings = [KOpening(kind: .door, wall: 2, offset: 200, width: 800, sill: 0, height: 2000)]
let kBrief = kArr.brief
expect("brief: four walls", Float(kBrief.walls.count), 4)
expectD("brief: top wall 3000", kBrief.walls[0].length, 3000)
expect("brief: the top wall's left end meets wall 3 (the left side)", kBrief.walls[0].leftNeighbour == 3, true)
expect("brief: and its right end meets wall 1", kBrief.walls[0].rightNeighbour == 1, true)
expect("brief: item ids are sent", kBrief.items[0].id == kArrToilet.id.uuidString, true)
expect("brief: a product's SKU is sent", kBrief.items[1].sku == "474547", true)
expect("brief: the door is sent", kBrief.openings[0].kind == "door" && kBrief.openings[0].wall == 2, true)
let kLayout = ArrangedLayout(
    title: "A", why: "",
    items: [ArrangedItem(id: kArrToilet.id.uuidString, kind: "tub", wall: 1, offset: 5000, width: 999, label: ""),
            ArrangedItem(id: "", kind: "shower", wall: 3, offset: 100, width: 900, label: "regadera"),
            ArrangedItem(id: "not-an-id", kind: "tub", wall: 0, offset: 0, width: 0, label: "")],
    remove: [kArrBasin.id.uuidString])
let kApplied = kArr.applying(kLayout, name: "Bath · A")
expect("arrange: the copy is a different room", kApplied.id != kArr.id, true)
expect("arrange: the original keeps its two items", Float(kArr.items.count), 2)
expect("arrange: toilet moved, basin removed, shower added", Float(kApplied.items.count), 2)
expect("arrange: the toilet is still a toilet, 400 wide", kApplied.items[0].kind == .toilet && kApplied.items[0].width == 400, true)
expect("arrange: on the right wall", kApplied.items[0].wall == 1, true)
// The right wall is 2400 long, so a 400-wide item can start at 2000 at most.
expectD("arrange: an offset past the wall's end is pulled back to 2000", kApplied.items[0].offset, 2000)
expect("arrange: new shower on the left wall", kApplied.items[1].kind == .shower && kApplied.items[1].wall == 3, true)
expectD("arrange: 900 wide as asked", kApplied.items[1].width, 900)
expectD("arrange: 100 from the wall's left end", kApplied.items[1].offset, 100)
expect("arrange: the door is untouched", kApplied.openings == kArr.openings, true)
// A bowl sold without its tank carries the tank along: into the brief for the server and into the shopping list.
var kBowlPlan = kArr
kBowlPlan.items[0].product = KProductRef(sku: "190813", name: "TAZA AGUAZUL", brand: "CATO", model: "", url: "https://x/taza", priceMXN: 799, readAt: "",
                                         parts: [KProductPart(sku: "190812", name: "TANQUE AGUAZUL", url: "https://x/tanque", priceMXN: 799)])
expect("parts: the tank goes to the server with its bowl", kBowlPlan.brief.items[0].parts == [BriefPart(sku: "190812", name: "TANQUE AGUAZUL")], true)
expect("parts: an item without parts sends none", kArr.brief.items[0].parts.isEmpty, true)
expect("parts: the tank has its own line in the list", kBowlPlan.csv().contains("\"+ TANQUE AGUAZUL\",,,,,190812,799,https://x/tanque"), true)
let kOldProduct = #"{"sku":"1","name":"n","brand":"b","model":"","url":"","readAt":""}"#
if let back = try? JSONDecoder().decode(KProductRef.self, from: Data(kOldProduct.utf8)) {
    expect("parts: a product saved before parts existed still reads", back.sku == "1" && back.parts == nil, true)
} else {
    expect("parts: a product saved before parts existed still reads", false, true)
}
// Tiles. The room is 3.00 x 2.40 m, ceiling 2400, with one door 800 wide and 2000 high.
var kTiled = kArr
expectD("tiles: floor area, 3.0 x 2.4", kTiled.floorSquareMetres, 7.2)
// Walls: perimeter 10.8 m x 2.4 m = 25.92, less the door 0.8 x 2.0 = 1.6.
expectD("tiles: wall area to the ceiling, less the door", kTiled.wallSquareMetres, 24.32)
kTiled.wallTileHeight = 1200
// To 1.2 m: 10.8 x 1.2 = 12.96, less the door's lower 1.2 m, 0.8 x 1.2 = 0.96.
expectD("tiles: wall area to 1.2 m", kTiled.wallSquareMetres, 12.0)
kTiled.openings.append(KOpening(kind: .window, wall: 0, offset: 500, width: 1000, sill: 1000, height: 1000))
// A window 1000 wide from 1000 to 2000 high: only its lowest 200 falls inside the tiled 1.2 m, 1.0 x 0.2.
expectD("tiles: only the part of a window inside the tiled band comes off", kTiled.wallSquareMetres, 11.8)
let kTile = KTile(sku: "8545", name: "Revival Ivory", url: "u", image: "", widthMM: 900, lengthMM: 1800, boxM2: 1.62, waste: 0.05, priceMXN: 2104.38, readAt: "")
// 7.2 m² + 5 % = 7.56 m²; 7.56 / 1.62 = 4.67, so 5 boxes covering 8.1 m², 5 x 2104.38 = 10521.90.
let kNeed = KitchenPlan.need(of: kTile, for: 7.2)
expect("tiles: boxes are rounded up", kNeed.boxes == 5, true)
expectD("tiles: area with the allowance", kNeed.areaToBuy, 7.56)
expectD("tiles: what the boxes cover", kNeed.boxesArea, 8.1)
expectD("tiles: cost", kNeed.cost ?? 0, 10521.9)
// Exactly two boxes' worth needs two boxes, not three: 3.24 m² at no allowance.
var kExact = kTile
kExact.waste = 0
expect("tiles: an exact fit is not rounded up again", KitchenPlan.need(of: kExact, for: 3.24).boxes == 2, true)
// No published allowance: the usual 10 %. 7.2 x 1.1 = 7.92 / 1.62 = 4.89, 5 boxes.
kExact.waste = nil
expect("tiles: the usual allowance when the maker gives none", KitchenPlan.need(of: kExact, for: 7.2).waste == 0.10, true)
expect("tiles: none chosen means none to buy", kArr.floorTileNeed == nil && kArr.brief.floorTile == nil, true)
kTiled.floorTile = kTile
expect("tiles: the floor tile is in the list with its boxes", kTiled.csv().contains("\"Revival Ivory\",floor,\"90 × 180 cm\",7.20,5,5,1.62,8545,2104.38,10521.90,u"), true)
expect("tiles: and goes to the server", kTiled.brief.floorTile?.sku == "8545" && kTiled.brief.wallTile == nil, true)
if let stored = try? JSONEncoder().encode(kArr), var text = String(data: stored, encoding: .utf8) {
    text = text.replacingOccurrences(of: "\"floorTile\"", with: "\"x\"")
    expect("tiles: a room saved before tiles still loads", (try? JSONDecoder().decode(KitchenPlan.self, from: Data(text.utf8))) != nil, true)
}
// A new item that names a store product takes that product's real size and reference.
var kArrTub = KItem(kind: .tub, wall: nil)
kArrTub.width = 1524
kArrTub.depth = 768
kArrTub.name = "Kohler Elmbrook"
kArrTub.product = KProductRef(sku: "151797", name: "TINA", brand: "KOHLER", model: "", url: "", priceMXN: 11199, readAt: "")
let kWithTub = kArr.applying(
    ArrangedLayout(title: "B", why: "", items: [ArrangedItem(id: "", kind: "tub", wall: 2, offset: 2000, width: 100, label: "tina", sku: "151797")],
                   remove: [], lighting: ["2 plafones 4000 K"]),
    name: "B", products: ["151797": kArrTub])
if let tub = kWithTub.items.last {
    expect("arrange: the product's own width is used, not the one suggested", tub.width == 1524 && tub.depth == 768, true)
    expect("arrange: it keeps its store reference", tub.product?.sku == "151797", true)
    expect("arrange: it is a new item on the bottom wall", tub.id != kArrTub.id && tub.wall == 2, true)
    // The bottom wall is 3000 long: a 1524 tub can start at 1476 at most.
    expectD("arrange: pulled back to fit, 3000 - 1524", tub.offset, 1476)
}
if let data = #"{"layouts":[{"title":"Uno","why":"x","items":[{"id":"","kind":"toilet","wall":0,"offset":300,"width":0,"label":"taza","sku":""}],"remove":[],"lighting":["luz general 3000 K"]}]}"#.data(using: .utf8),
   let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
   let inner = try? JSONSerialization.data(withJSONObject: top["layouts"] ?? []),
   let read = try? JSONDecoder().decode([ArrangedLayout].self, from: inner) {
    expect("arrange: the server's JSON decodes", read[0].items[0].label == "taza" && read[0].lighting.count == 1, true)
} else {
    expect("arrange: the server's JSON decodes", false, true)
}

// A design made from a room starts with no kept pictures, and rooms saved before pictures still load.
var kPictured = kArr
kPictured.pictures = [KPicture(file: "a.jpg", by: "Google")]
expect("pictures: a new design does not inherit the room's pictures",
       kPictured.applying(kLayout, name: "Bath · B").pictures == nil, true)
if let whole = try? JSONEncoder().encode(kArr),
   var fields = (try? JSONSerialization.jsonObject(with: whole)) as? [String: Any] {
    fields.removeValue(forKey: "pictures")
    let old = (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
    expect("pictures: a room saved before pictures still loads",
           (try? JSONDecoder().decode(KitchenPlan.self, from: old)) != nil, true)
} else {
    expect("pictures: a room saved before pictures still loads", false, true)
}

// Turning: an item taken off its wall stays where it was, facing the same way, then turns.
let kTurn0 = kroom.turned(kSink, by: 0)
let kTurnA = kroom.front(kSink), kTurnB = kroom.front(kTurn0)
expect("turn: off the wall it stands free", kTurn0.wall == nil, true)
expectD("turn: by nothing keeps the front where it was", simd_length(kTurnA.mid - kTurnB.mid), 0)
expectD("turn: by nothing keeps it facing the same way", simd_dot(kTurnA.normal, kTurnB.normal), 1)
let kTurn90 = kroom.turned(kSink, by: 90)
expectD("turn: a quarter turn faces it a quarter turn round", simd_dot(kTurnA.normal, kroom.front(kTurn90).normal), 0)
let kTurnPrint = kroom.footprint(kSink), kTurnedPrint = kroom.footprint(kTurn90)
expectD("turn: it turns about its own middle",
        simd_length((kTurnPrint[0] + kTurnPrint[2]) / 2 - (kTurnedPrint[0] + kTurnedPrint[2]) / 2), 0)
expectD("turn: four quarter turns come back round", kroom.turned(kroom.turned(kTurn90, by: 90), by: 180).angle, kTurn0.angle)
expectD("turn: the angle stays under a full turn", kroom.turned(kTurn0, by: -90 - kTurn0.angle).angle, 270)
var kPinned = KPicture(file: "b.jpg", by: "OpenAI")
kPinned.at = kp(1000, 1200)
kPinned.heading = 90
expect("pictures: where a picture was taken from survives saving",
       (try? JSONDecoder().decode(KPicture.self, from: (try? JSONEncoder().encode(kPinned)) ?? Data()))?.at == kp(1000, 1200), true)

// A box reading: a sink goes in as the cabinet that carries it.
let kBox = BoxReading(kind: "sink", name: "Tarja doble", brand: "Teka", model: "DM 33.22", width: 840, depth: 560,
                      height: 228, minBase: 900, mounting: "empotrar", notes: ["Tina grande 43.5 x 47.9 cm"])
let kBoxItem = KItem(box: kBox, wall: 0)
expectD("box: the sink's cabinet is as wide as its maker asks", kBoxItem.width, 900)
expectD("box: a sink that fits the usual depth keeps it", kBoxItem.depth, 600)
expect("box: it is named from what was read", kBoxItem.name == "Tarja doble Teka DM 33.22", true)
expectD("box: the piece keeps its own width", kBoxItem.own?.widthMM ?? 0, 840)
var kBoxWide = kBox
kBoxWide.minBase = 0
expectD("box: with no minimum the cabinet clears the sink", KItem(box: kBoxWide, wall: 0).width, 900)
var kBoxFridge = kBox
kBoxFridge.kind = "fridge"
expectD("box: an appliance takes its printed width", KItem(box: kBoxFridge, wall: 0).width, 840)
expect("box: a bought piece survives saving",
       (try? JSONDecoder().decode(KItem.self, from: (try? JSONEncoder().encode(kBoxItem)) ?? Data()))?.own?.minBaseMM == 900, true)

// The workshop's list: cabinets only, in order along the walls.
var kShop = kroom
kShop.items = []
var kShopWall = KItem(kind: .wallCabinet, wall: 0, offset: 0)
kShopWall.name = "2 puertas"
var kShopBase = KItem(kind: .base, wall: 0, offset: 900)
kShopBase.width = 455
var kShopSink = kBoxItem
kShopSink.offset = 0
kShop.items = [kShopWall, KItem(kind: .fridge, wall: 0, offset: 2000), kShopBase, kShopSink]
let kPieces = kShop.workshopPieces
expect("workshop: appliances are not on the list", kPieces.count == 3, true)
expect("workshop: floor units come first, left to right", kPieces.map { $0.item.id } == [kShopSink.id, kShopBase.id, kShopWall.id], true)
expect("workshop: sizes are in centimetres", kPieces[1].size == "45.5 × 60 × 90 cm", true)
expect("workshop: a bought piece is named with its minimum base",
       kPieces[0].notes.contains("Base mínima según el fabricante: 90 cm") && kPieces[0].notes[0].hasPrefix("Lleva pieza ya comprada: Teka DM 33.22, 84 × 56 cm"), true)
expect("workshop: a hung cabinet says how high", kPieces[2].notes.first?.hasPrefix("Colgado a") == true && kPieces[2].what == "Gabinete de pared: 2 puertas", true)
expect("brief: a bought piece is marked for the layout", kShop.brief.items.last?.own == true && kShop.brief.items.last?.minBase == 900, true)

// Something already bought, worked out from a photo of its label.
struct OwnFile: Codable { var note: String; var products: [KnownProduct] }
let oFile = FileManager.default.contents(atPath: "Sources/Catalog/known-products.json").flatMap { try? JSONDecoder().decode(OwnFile.self, from: $0) }
let oKnown = oFile?.products ?? []
expect("own: the app's own product list opens", oKnown.count >= 3 && oKnown.allSatisfy { $0.finding.itemKind.hasProductShape && !$0.finding.source.isEmpty }, true)
func own(_ model: String) -> ProductFinding { oKnown.first { $0.finding.model.hasPrefix(model) }?.finding ?? ProductFinding() }
var oKeys = oKnown.enumerated().map { i, k in
    LabelKey(id: i, brand: k.finding.brand, models: k.aliases, skus: k.skus, codes: k.barcodes)
}
oKeys.append(LabelKey(id: 90, brand: "LG", models: ["Lrgl5845s"], skus: ["191074"]))
oKeys.append(LabelKey(id: 91, brand: "TEKA", models: ["115260024"], skus: ["248298"]))
oKeys.append(LabelKey(id: 92, brand: "LG", models: ["GM29BIP"], skus: ["172406"]))
let oReader = LabelReader(oKeys)
func found(_ lines: [String], _ codes: [String] = []) -> String {
    oReader.matches(lines: lines, codes: codes).map { "\($0.id) \($0.how)" }.joined(separator: ", ")
}
// The words as they are printed on the labels of a fridge, a stove and a sink.
expect("label: a fridge's label gives its model",
       found(["GM28LIP", "(Internal Use Only / Solo Uso Interno)", "LGEMS", "127 V~ 60 Hz 3,0 A", "PET-Platinum Silver 3"]) == "0 model", true)
expect("label: a warehouse sheet with only the store's number is enough beside the brand",
       found(["SKU", "172404", "REFRIGERADOR LG 28 FT FRENCH DOOR S", "LG ELECTRONICS MEXICO SA DE CV"]) == "0 sku", true)
expect("label: the same number without the brand is not", found(["SKU", "172404", "REFRIGERADOR 28 FT"]) == "", true)
expect("label: the bars alone are enough", found([], ["8806091534040"]) == "1 barcode", true)
expect("label: the digits under the bars, with the first one missed", found(["806091'534040"]) == "1 barcode", true)
expect("label: a model written with points, spaces and an inch mark",
       found(["STAINLESS STEEL SINK:", "DM 33.22 2C 9\"", "Finish: Polished"]) == "2 model" && found(["DM 33.22. 2C 9 MJ"]) == "2 model", true)
expect("label: a longer model is not the shorter one", found(["LG", "MODEL: LRGL5841SOB"]) == "", true)
expect("label: one letter read wrong is offered as a maybe", found(["LG Electronics", "GM28L1P"]) == "0 near", true)
expect("label: and not when the right one was read too", found(["LG", "LRGL5845S", "GM28L1P"]) == "90 model", true)
expect("label: a model of digits alone needs its brand", found(["115260024"]) == "" && found(["TEKA 115260024"]) == "91 model", true)
expect("label: a serial number is not taken for the model", LabelReader.modelGuess(["SERIAL:404MMBE0X957", "HWX90B2"]) == "HWX90B2", true)
expect("label: what follows MODEL is", LabelReader.modelGuess(["ZZ1234", "SERIAL:404MMBE0X957", "Modelo: WX-90B"]) == "WX 90B", true)
expect("label: nothing to go on is said to be nothing", LabelReader.modelGuess(["CLAMP AREA", "35 3/4\"", "(908mm)", "EA206mm"]) == nil, true)
expect("label: a model is found in a store's product name, a size is not",
       LabelReader.modelWords(in: "Estufa de piso a Gas LP 100CM LRGL5841S de 5 quemadores") == ["LRGL5841S"], true)

expect("label: words any brand uses are only a maybe without the brand",
       LabelReader([LabelKey(id: 1, brand: "SUPRA", models: ["Vitro4"])]).matches(lines: ["VITRO 4 QUEMADORES"], codes: []).map(\.how) == [.near], true)
expect("label: and certain with it",
       LabelReader([LabelKey(id: 1, brand: "SUPRA", models: ["Vitro4"])]).matches(lines: ["SUPRA", "VITRO 4 QUEMADORES"], codes: []).map(\.how) == [.model], true)
func typedIn(_ t: String) -> String { oReader.typed(t).map { "\($0.id) \($0.how)" }.joined(separator: ", ") }
expect("typed: a whole model, however it is spaced", typedIn("gm 28 lip") == "0 model", true)
expect("typed: a part of one", typedIn("33.22") == "2 part" && typedIn("dm 33.22 2c") == "2 part", true)
expect("typed: a store's number or a model of digits needs no brand", typedIn("172404") == "0 sku" && typedIn("115260024") == "91 model", true)
expect("typed: one letter off", typedIn("GM28L1P") == "0 near", true)
expect("typed: what is not there is not there", typedIn("ZZZ999") == "" && typedIn("lg") == "", true)

// What a name gives away.
let oNamed = KLook.guess(.fridge, from: "REFRIGERADOR LG 28 FT FRENCH DOOR SILVER CON DISPENSADOR")
expect("look: a fridge's name gives doors, dispenser and colour", oNamed.doors == .french && oNamed.dispenser == .left && oNamed.finish == .silver, true)
expect("look: side by side", KLook.guess(.fridge, from: "REFRIGERADOR 27 PIES DUPLEX 2 PUERTAS NEGRO").doors == .sideBySide, true)
expect("look: burners are counted", KLook.guess(.stove, from: "ESTUFA DE PISO 30 PULGADAS 6 QUEMADORES CAPELO DE CRISTAL").burners == 6, true)

// Two shops, one model.
var oShopA = ProductFinding(); oShopA.kind = "fridge"; oShopA.takeStoreSizes(width: 908, depth: 861, height: 1778)
var oShopB = oShopA; oShopB.takeStoreSizes(width: 912, depth: 0, height: 1780)
expect("shops: the same sizes, or one that is silent, are one product", oShopA.agrees(with: oShopB) && oShopA.knownSizes == 3 && oShopB.knownSizes == 2, true)
oShopB.takeStoreSizes(width: 836, depth: 861, height: 1778)
expect("shops: 7 cm apart they are not", oShopA.agrees(with: oShopB), false)
oShopB.takeStoreSizes(width: 1778, depth: 861, height: 1778)
expect("shops: a fridge 178 cm wide is a slip in the page", oShopB.widthFrom == .estimated && oShopB.width < 1300, true)
var oHob = ProductFinding(); oHob.kind = "cooktop"; oHob.takeStoreSizes(width: 750, depth: 100, height: 100)
expect("shops: nor is a hob 10 cm deep", oHob.depthFrom == .estimated && oHob.depth > 400, true)

// Drawn at its exact size: only handles and a tap may reach past the item.
func reach(_ it: KItem) -> (lo: SIMD3<Double>, hi: SIMD3<Double>) { KPart.reach(of: it.productParts ?? []) }
let oFridge = KItem(owned: own("GM28LIP"), wall: 0), oStove = KItem(owned: own("LRGL5841S"), wall: 0), oSink = KItem(owned: own("DM 33.22"), wall: 0)
expectD("shape: the fridge is as wide as its box says", reach(oFridge).hi.x - reach(oFridge).lo.x, 908, tolerance: 0.01)
expectD("shape: and as high", reach(oFridge).hi.y, 1772, tolerance: 0.01)
expectD("shape: and as deep with its handles", reach(oFridge).hi.z, 921, tolerance: 1.5)
expectD("shape: its doors end where the box says", (oFridge.productParts ?? []).filter { $0.skin == .finish }.map(\.reach.hi.z).max() ?? 0, 857, tolerance: 0.01)
expectD("shape: the stove is as wide as its maker says", reach(oStove).hi.x - reach(oStove).lo.x, 758.8, tolerance: 0.01)
expectD("shape: and as high", reach(oStove).hi.y, 912.4, tolerance: 0.01)
expectD("shape: and as deep with its handle", reach(oStove).hi.z, 743.4, tolerance: 1.5)
expectD("shape: nothing goes into the wall or the floor", min(reach(oFridge).lo.z, reach(oStove).lo.z, reach(oSink).lo.z, reach(oFridge).lo.y, reach(oStove).lo.y, reach(oSink).lo.y), 0, tolerance: 0.01)
expect("shape: one dial for each burner and one for the oven", (oStove.productParts ?? []).filter { p in
    if case .tube(_, 24, 2) = p.shape { return p.skin == .chrome } else { return false } }.count == 6, true)
let oRim = (oSink.productParts ?? []).first { p in if case .plate(_, let holes, 3) = p.shape { return holes.count == 2 } else { return false } }
expectD("shape: the sink's rim is its own width", (oRim?.reach.hi.x ?? 0) - (oRim?.reach.lo.x ?? 0), 840, tolerance: 0.01)
expectD("shape: and its own depth", (oRim?.reach.hi.z ?? 0) - (oRim?.reach.lo.z ?? 0), 560, tolerance: 0.01)
expectD("shape: its bowls go down as far as the box says", (oSink.productParts ?? []).compactMap { p -> Double? in
    if case .plate(_, let holes, let thick) = p.shape, p.skin == .inside, !holes.isEmpty { return thick } else { return nil } }.max() ?? 0, 228, tolerance: 0.01)
for kind in KItemKind.allCases where kind.hasProductShape {
    var f = ProductFinding()
    f.kind = kind.rawValue
    f.look.burners = 5
    f.fillSizes()
    for doors in KDoors.allCases {
        f.look.doors = doors
        let it = KItem(owned: f, wall: 0)
        let r = reach(it)
        // A hob stands on the worktop and a worktop overhangs by 2 cm; a hood's filter is flush below.
        let up = kind == .cooktop ? 50.0 : kind == .sink ? 4.0 : 0.0
        let fits = abs(r.hi.x - r.lo.x - it.width) < 0.1 && r.lo.z >= -0.1 && r.hi.z < it.depth + 60 && r.lo.y >= -3.1 && r.hi.y <= it.height + up + 0.1
        if !fits { expect("shape: a \(kind.rawValue) (\(doors.rawValue)) keeps to its size: \(r) in \(it.width) x \(it.depth) x \(it.height)", false, true) }
    }
}
// A size is drawn while it is typed: no number on the way may stop the app.
var oDrawn = 0
for kind in KItemKind.allCases where kind.hasProductShape {
    for finding in [own("GM28LIP"), own("LRGL5841S"), own("DM 33.22"), ProductFinding()] {
        for doors in KDoors.allCases {
            var f = finding
            f.become(kind)
            f.look.doors = doors
            f.look.burners = 5
            f.look.dispenser = .right
            for mm in [0.0, 1, 5, 9, 45, 52, 80, 95, 150, 201, 260, 301, 401, 560, 900, 3000] {
                for side in 0..<3 {
                    var it = KItem(owned: f, wall: 0)
                    it.measure(side == 0 ? .width : side == 1 ? .depth : .height, mm)
                    oDrawn += it.productParts?.count ?? 0
                    f.type(side == 0 ? .width : side == 1 ? .depth : .height, mm)
                    oDrawn += KItem(owned: f, wall: 0).productParts?.count ?? 0
                }
            }
        }
    }
}
expect("shape: any size at all can be typed", oDrawn > 0, true)
expect("shape: a cabinet stays a plain box", KItem(kind: .base, wall: 0).productParts == nil && KItem(kind: .fridge, wall: 0).productParts == nil, true)

// Into the plan, in the place of what was drawn.
var oPlan = kroom
var oDrawnStove = KItem(kind: .stove, wall: 0, offset: 0), oDrawnSink = KItem(kind: .sink, wall: 0, offset: 900), oDrawnFridge = KItem(kind: .fridge, wall: 0)
oDrawnStove.width = 762
oDrawnSink.width = 914.4
oDrawnFridge.width = 900
oDrawnFridge.offset = oPlan.wallLength(0) - 900
oPlan.items = [oDrawnStove, oDrawnSink, oDrawnFridge]
expect("own: a drawn stove is offered as the place for a stove", oPlan.places(for: .stove).map(\.id) == [oDrawnStove.id], true)
oPlan.replace(oDrawnStove.id, with: own("LRGL5841S"))
oPlan.replace(oDrawnSink.id, with: own("DM 33.22"))
oPlan.replace(oDrawnFridge.id, with: own("GM28LIP"))
expect("own: nothing is added, each keeps its place", oPlan.items.map(\.id) == [oDrawnStove.id, oDrawnSink.id, oDrawnFridge.id], true)
expectD("own: the stove takes its real width", oPlan.items[0].width, 758.8)
expectD("own: and stays where it was", oPlan.items[0].offset, 0)
expectD("own: the sink's cabinet keeps its width", oPlan.items[1].width, 914.4)
expectD("own: while the sink keeps its own", oPlan.items[1].own?.widthMM ?? 0, 840)
expectD("own: a fridge at the wall's right end stays against it", oPlan.items[2].offset + oPlan.items[2].width, oPlan.wallLength(0))
for (it, model) in zip(oPlan.items, ["LRGL5841S", "DM 33.22", "GM28LIP"]) {
    var back = ProductFinding(ownedIn: it) ?? ProductFinding(), first = own(model)
    back.name = ""; first.name = ""
    expect("own: \(model) can be opened again to correct it, as it was found", back == first, true)
}
expect("own: there is nothing to correct on what is not owned", ProductFinding(ownedIn: oDrawnStove) == nil, true)
// Correcting it.
var oFix = own("DM 33.22")
for mm in [80.0, 8, 60, 600, 84, 840] { oFix.type(.width, mm) }
expectD("own: typing a width digit by digit leaves its bowls where they were", oFix.look.bowls[1].x, own("DM 33.22").look.bowls[1].x, tolerance: 0.001)
expect("own: and says who gave it", oFix.widthFrom == .typed && oFix.depthFrom == own("DM 33.22").depthFrom, true)
oFix.type(.width, 600)
expect("own: a narrower sink keeps its bowls inside", oFix.look.bowls.allSatisfy { $0.x > 0 && $0.x + $0.width < 600 }, true)
oFix = own("GM28LIP")
oFix.become(.sink)
expect("own: a fridge that is really a sink keeps none of the fridge's sizes",
       oFix.height < 400 && oFix.heightFrom == .estimated && oFix.bodyHeight == 0 && oFix.look.bowls.count == 1, true)
var oSheet = KItem(owned: own("LRGL5841S"), wall: 0)
oSheet.name = "Mom's stove"
oSheet.measure(.width, 759)
expect("own: a field rounding to a millimetre changes nothing", oSheet.width == 758.8 && oSheet.own?.widthFrom == own("LRGL5841S").widthFrom, true)
oSheet.measure(.width, 770)
expect("own: a width measured in the item's sheet is the product's from then on",
       oSheet.width == 770 && oSheet.own?.widthMM == 770 && oSheet.own?.widthFrom == .typed && oSheet.name == "Mom's stove", true)
expectD("own: and stays when it is opened again", ProductFinding(ownedIn: oSheet)?.width ?? 0, 770)
var oOld = KItem(kind: .sink, wall: 0)
oOld.width = 950
oOld.own = KOwnPiece(brand: "Teka", model: "X", widthMM: 0, depthMM: 500, heightMM: 200)
expect("own: a size an older box did not print is an estimate, not the cabinet's",
       ProductFinding(ownedIn: oOld).map { $0.widthFrom == .estimated && $0.depthFrom == .printed && $0.width != oOld.width } ?? false, true)
expect("typed: every shop's number for a product finds it", typedIn("1125099587") == "1 sku", true)
var oZero = KItem(owned: own("GM28LIP"), wall: 0)
oZero.measure(.depth, 0)
oZero.measure(.depth, 857)
expectD("own: typing 0 and then the size again leaves the shape as it was", oZero.own?.bodyDepthMM ?? 0, own("GM28LIP").bodyDepth, tolerance: 0.01)
expectD("own: handles too", oZero.own?.depthWithHandlesMM ?? 0, 921, tolerance: 0.01)
oZero.depth = 700
oZero.measure(.width, 950)
expect("own: a new width changes nothing else", oZero.width == 950 && oZero.depth == 700 && oZero.height == 1772, true)
var oTurned = KItem(owned: own("DM 33.22"), wall: 0)
oTurned.become(.base)
let oTurnedDepth = oTurned.depth
oTurned.measure(.width, 910)
expect("own: a sink's cabinet made a plain one keeps its size and drops the sink", oTurned.own == nil && oTurned.width == 910 && oTurned.depth == oTurnedDepth, true)
var oOther = own("LRGL5841S")
oOther.correct(model: "lrgl5841s")
expect("own: writing the same model another way", oOther.sku == own("LRGL5841S").sku, true)
oOther = own("LRGL5841S")
oOther.correct(model: "LRGL5845S")
expect("own: another model takes nothing from the first one's page", oOther.sku.isEmpty && oOther.url.isEmpty && oOther.image.isEmpty && oOther.widthFrom == .estimated && oOther.width == 758.8, true)
var oVariant = ProductFinding(); oVariant.brand = "KOBLENZ"; oVariant.model = "PK607 FC"
var oVariant2 = oVariant; oVariant2.model = "Pk607 Fi"
expect("own: two variants are two products", oVariant.identity == oVariant2.identity, false)
var oNoHandle = own("LRGL5841S")
let oHandled = KItem(owned: oNoHandle, wall: 0).productParts?.count ?? 0
oNoHandle.look.handles = .hidden
expect("shape: a stove can have hidden handles", (KItem(owned: oNoHandle, wall: 0).productParts?.count ?? 0) < oHandled, true)
var oGuess = own("DM 33.22"); oGuess.depth = 0; oGuess.fillSizes()
var oGuessPlan = kroom; oGuessPlan.items = [KItem(owned: oGuess, wall: 0)]
expect("own: the workshop is told to measure a size nobody read", oGuessPlan.workshopPieces.first?.notes.contains { $0.contains("84 × POR MEDIR cm") && $0.contains("No cortar") } ?? false, true)
let oAdded = oPlan.add(own("GM28LIP"), wall: nil)
expect("own: something new that stands free goes to the middle of the room", oPlan.items.last.map { $0.id == oAdded && $0.centre != P2(0, 0) } ?? false, true)
oPlan.items.removeLast()
expect("own: it survives saving", (try? JSONDecoder().decode(KitchenPlan.self, from: (try? JSONEncoder().encode(oPlan)) ?? Data())) == oPlan, true)
expect("own: a picture of the room can copy the real product",
       oPlan.brief.items.map(\.sku) == ["191076", "225415", "172404"] && oPlan.brief.items.allSatisfy(\.own), true)
expect("own: the workshop still builds the sink's cabinet and only that", oPlan.workshopPieces.map(\.item.id) == [oDrawnSink.id], true)
let oNarrow = "needs a cabinet at least 90 cm wide"
expect("own: a cabinet that is wide enough raises nothing", oPlan.issues().contains { $0.text.contains(oNarrow) }, false)
oPlan.items[1].width = 800
expect("own: one that is too narrow is said to be", oPlan.issues().contains { $0.text.contains(oNarrow) }, true)

// Sizes say where they came from.
var oStore = ProductFinding()
oStore.kind = "stove"
oStore.takeStoreSizes(width: 758, depth: 912, height: 912)
expect("own: a store page that repeats the height as the depth is not believed", oStore.depthFrom == .estimated && oStore.depth == 650 && oStore.widthFrom == .store, true)
expect("own: what was read off a box is marked as printed", ProductFinding(box: kBox).widthFrom == .printed && ProductFinding(box: kBox).depth == 560, true)
let oAnswer = #"{"kind":"fridge","brand":"Mabe","model":"X1","width":700,"widthFrom":"maker","look":{"doors":"french","finish":"purple","dispenser":null},"surprise":1}"#
let oDecoded = try? JSONDecoder().decode(ProductFinding.self, from: Data(oAnswer.utf8))
expect("own: an answer with gaps and odd words still opens",
       oDecoded?.width == 700 && oDecoded?.look.finish == .steel && oDecoded?.look.dispenser == nil && oDecoded?.heightFrom == .estimated, true)

// The modern narrow bathroom, fitted to measured rooms.
func mbath(_ w: Double, _ l: Double) -> KitchenPlan {
    var p = KitchenPlan(name: "bath", corners: [kp(0, 0), kp(w, 0), kp(w, l), kp(0, l)], closed: true)
    p.roomType = .bathroom
    return p
}
func mitem(_ p: KitchenPlan, _ kind: KItemKind) -> KItem? { p.items.first { $0.kind == kind } }
func merrors(_ p: KitchenPlan) -> Int { p.issues().filter { $0.level == .error }.count }
func mwarnings(_ p: KitchenPlan) -> Int { p.issues().filter { $0.level == .warning }.count }

var m1 = mbath(1600, 3000)
m1.openings = [KOpening(kind: .door, wall: 0, offset: 100, width: 700, sill: 0, height: 2100),
               KOpening(kind: .window, wall: 2, offset: 400, width: 800, sill: 1200, height: 900)]
let m1r = m1.modernNarrowBathroom()
expect("modern bath: 1.6 x 3.0 m fits", m1r.plan != nil, true)
if let q = m1r.plan {
    expect("modern bath: shower on the wall opposite the door", Float(mitem(q, .shower)?.wall ?? -1), 2)
    expectD("modern bath: shower spans the end wall", mitem(q, .shower)?.width ?? -1, 1600)
    expect("modern bath: vanity and toilet on one long wall", mitem(q, .vanity)?.wall == mitem(q, .toilet)?.wall, true)
    expect("modern bath: vanity floats", (mitem(q, .vanity)?.mount ?? 0) > 0, true)
    expectD("modern bath: vanity top at 85 cm", mitem(q, .vanity)?.top ?? -1, 850)
    expect("modern bath: screen stops at the window sill", (mitem(q, .shower)?.top ?? 0) <= 1200, true)
    expect("modern bath: no errors", Float(merrors(q)), 0)
    expect("modern bath: no warnings", Float(mwarnings(q)), 0)
    expect("modern bath: saved as a new room", q.id != m1.id, true)
    expect("modern bath: the measured room is unchanged", m1.items.isEmpty, true)
    if let t = mitem(q, .toilet) {
        expect("modern bath: 38.1 cm or more from the toilet centre to what is beside it", (q.sideClearance(t) ?? 0) >= KRule.toiletSideMin - 0.5, true)
    }
    if let s = mitem(q, .shower) {
        expect("modern bath: 53.3 cm or more in front of the shower screen", (q.frontClearance(s) ?? 0) >= KRule.fixtureFrontMin - 0.5, true)
    }
}
let m2 = mbath(1500, 2600).modernNarrowBathroom()
expect("modern bath: 1.5 x 2.6 m fits", m2.plan != nil, true)
if let q = m2.plan {
    expect("modern bath: 1.5 x 2.6 m no errors or warnings", Float(merrors(q) + mwarnings(q)), 0)
    expectD("modern bath: vanity at least 60 cm wide", mitem(q, .vanity)?.width ?? 0, 600)
}
let m3 = mbath(2000, 4000).modernNarrowBathroom()
if let q = m3.plan {
    expect("modern bath: 2.0 x 4.0 m no errors or warnings", Float(merrors(q) + mwarnings(q)), 0)
    expect("modern bath: vanity at least 100 cm wide in a long room", (mitem(q, .vanity)?.width ?? 0) >= 1000, true)
    expect("modern bath: tall cabinet when the room is wide enough", q.items.contains { $0.kind == .tall }, true)
    expectD("modern bath: shower 100 cm deep in a long room", mitem(q, .shower)?.depth ?? 0, 1000)
} else {
    expect("modern bath: 2.0 x 4.0 m fits", false, true)
}
// Turned round: the long walls are walls 0 and 2, no door.
let m4 = mbath(3000, 1600).modernNarrowBathroom()
expect("modern bath: room drawn the other way round fits", m4.plan != nil, true)
if let q = m4.plan {
    expect("modern bath: shower on a short wall", [1, 3].contains(mitem(q, .shower)?.wall ?? -1), true)
    expect("modern bath: no errors or warnings", Float(merrors(q) + mwarnings(q)), 0)
}
var m5 = mbath(1700, 3200)
m5.openings = [KOpening(kind: .door, wall: 2, offset: 900, width: 700, sill: 0, height: 2100)]
if let q = m5.modernNarrowBathroom().plan {
    expect("modern bath: door on wall 3 puts the shower on wall 1", Float(mitem(q, .shower)?.wall ?? -1), 0)
    expect("modern bath: door on wall 3, no errors or warnings", Float(merrors(q) + mwarnings(q)), 0)
} else { expect("modern bath: door on wall 3 fits", false, true) }
var m6 = mbath(1800, 3000)
m6.openings = [KOpening(kind: .door, wall: 1, offset: 200, width: 700, sill: 0, height: 2100)]
if let q = m6.modernNarrowBathroom().plan {
    expect("modern bath: door in a long wall, shower on a short wall", [0, 2].contains(mitem(q, .shower)?.wall ?? -1), true)
    expect("modern bath: door in a long wall, no errors", Float(merrors(q)), 0)
} else { expect("modern bath: door in a long wall fits", false, true) }
var m7 = mbath(1800, 3200)
m7.openings = [KOpening(kind: .door, wall: 0, offset: 500, width: 700, sill: 0, height: 2100),
               KOpening(kind: .window, wall: 1, offset: 300, width: 900, sill: 900, height: 1000)]
if let q = m7.modernNarrowBathroom().plan {
    expect("modern bath: low window in a long wall is not covered", Float(merrors(q)), 0)
} else { expect("modern bath: low window in a long wall fits", false, true) }
let m8 = mbath(1200, 3000).modernNarrowBathroom()
expect("modern bath: 1.2 m wide still fits", m8.plan != nil, true)
if let q = m8.plan { expect("modern bath: 1.2 m wide, no errors", Float(merrors(q)), 0) }
let m9 = mbath(1000, 3000).modernNarrowBathroom()
expect("modern bath: 1.0 m wide is refused", m9.plan == nil && m9.problem.contains("too narrow"), true)
let m10 = mbath(1600, 2000).modernNarrowBathroom()
expect("modern bath: 2.0 m long is refused", m10.plan == nil && m10.problem.contains("too short"), true)
var m11 = KitchenPlan(name: "L", corners: [kp(0, 0), kp(2000, 0), kp(2000, 1500), kp(3000, 1500), kp(3000, 3000), kp(0, 3000)], closed: true)
m11.roomType = .bathroom
expect("modern bath: a room that is not four walls is refused", m11.modernNarrowBathroom().plan == nil, true)
var m12 = mbath(1600, 3000)
m12.roomType = .kitchen
expect("modern bath: a kitchen is refused", m12.modernNarrowBathroom().plan == nil, true)
var m13 = mbath(1600, 3000)
m13.items = [KItem(kind: .tub, wall: 2, offset: 0)]
if let q = m13.modernNarrowBathroom().plan {
    expect("modern bath: an existing tub is replaced in the new design", q.items.contains { $0.kind == .tub }, false)
} else { expect("modern bath: room with a tub fits", false, true) }
var m14 = mbath(1600, 3000)
m14.openings = [KOpening(kind: .door, wall: 0, offset: 0, width: 800, sill: 0, height: 2100)]
if let q = m14.modernNarrowBathroom().plan {
    let swing = q.openings.first.map { q.doorSwing($0) } ?? []
    let hit = q.items.contains { $0.standsOnFloor && $0.kind != .shower && outlinesOverlap(swing, q.footprint($0)) }
    expect("modern bath: nothing stands in the door swing", hit, false)
} else { expect("modern bath: door at the corner fits", false, true) }

// The toilet stays beside the vanity, as in the reference video, and a 2.4 x 2.4 m room fits.
if let q = m3.plan, let v = mitem(q, .vanity), let t = mitem(q, .toilet), v.wall == t.wall {
    let gap = max(v.offset, t.offset) - min(v.offset + v.width, t.offset + t.width)
    expect("modern bath: 2.0 x 4.0 m toilet is beside the vanity (gap under 30 cm)", gap < 300, true)
    expect("modern bath: 2.0 x 4.0 m gap beside the toilet is at least 19.1 cm", gap >= 191 - 0.5, true)
    expect("modern bath: marked so the 3D view draws its look", q.modernBath == true, true)
    expect("modern bath: the measured room is not marked", mbath(2000, 4000).modernBath == nil, true)
} else { expect("modern bath: 2.0 x 4.0 m toilet beside vanity", false, true) }
let m15 = mbath(2400, 2400).modernNarrowBathroom()
expect("modern bath: 2.4 x 2.4 m fits", m15.plan != nil, true)
if let q = m15.plan {
    expect("modern bath: 2.4 x 2.4 m no errors", Float(merrors(q)), 0)
    expect("modern bath: 2.4 x 2.4 m shower at least 76.2 cm deep", (mitem(q, .shower)?.depth ?? 0) >= 761.5, true)
}
if let data = try? JSONEncoder().encode(m3.plan), let back = try? JSONDecoder().decode(KitchenPlan.self, from: data) {
    expect("modern bath: the look survives saving and loading", back.modernBath == true, true)
} else { expect("modern bath: design encodes", false, true) }
if let made = mbath(1600, 3000).modernNarrowBathroom().plan, let data = try? JSONEncoder().encode(made),
   var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
    json.removeValue(forKey: "modernBath")
    if let stripped = try? JSONSerialization.data(withJSONObject: json) {
        expect("modern bath: a room saved before this still loads", (try? JSONDecoder().decode(KitchenPlan.self, from: stripped)) != nil, true)
    }
}


// Bathroom fixes: the mirror above the vanity stays clear of windows, and nothing is cut by the shower glass.
func mirrorOverWindow(_ q: KitchenPlan) -> Bool {
    guard let v = mitem(q, .vanity), let wall = v.wall, let m = vanityMirrorHeights(v) else { return false }
    return q.openings.contains { o in
        o.kind == .window && o.wall == wall && v.offset < o.offset + o.width - 5 && o.offset < v.offset + v.width - 5
            && m.bottom < o.sill + o.height - 5 && o.sill < m.top - 5
    }
}
func nicheCrossesGlass(_ q: KitchenPlan) -> Bool {
    guard let vanity = q.items.first(where: { $0.kind == .vanity }), let vw = vanity.wall,
          let toilet = q.items.first(where: { $0.kind == .toilet }),
          let shower = q.items.first(where: { $0.kind == .shower }), let sw = shower.wall else { return true }
    func span(_ it: KItem, _ wall: Int) -> (Double, Double) {
        let xs = q.footprint(it).map { q.frame(wall).along($0) }
        return (xs.min() ?? 0, xs.max() ?? 0)
    }
    let entrance = (sw + 2) % 4
    let entranceAtLeft = q.neighbour(of: vw, atLeft: true)?.wall == entrance
    guard let screenAt = q.showerGlassMeets(wall: vw) else { return true }
    let t = span(toilet, vw)
    let toiletFar = entranceAtLeft ? t.1 : t.0
    let gapA = min(toiletFar, screenAt), gapB = max(toiletFar, screenAt)
    if gapB - gapA >= 420 {
        let mid = (gapA + gapB) / 2
        if q.wallSpanCrossesShowerGlass(wall: vw, a: mid - 180, b: mid + 180, depth: 30) { return true }
    }
    if let other = (0..<q.wallCount).first(where: { $0 != vw && $0 != sw && $0 != entrance }) {
        let olen = q.wallLength(other)
        let oLeft = q.neighbour(of: other, atLeft: true)?.wall == entrance
        let nicheFrom = max(200, shower.depth / 2 - 180)
        let fromEnd = olen - nicheFrom - 360
        let nicheA = oLeft ? fromEnd : olen - fromEnd - 360
        if q.wallSpanCrossesShowerGlass(wall: other, a: nicheA, b: nicheA + 360, depth: 30) { return true }
    }
    return false
}
let windowRooms: [(String, Double, Double, [KOpening])] = [
    ("window on long wall 2", 1800, 3200, [KOpening(kind: .door, wall: 0, offset: 500, width: 700, sill: 0, height: 2100),
                                          KOpening(kind: .window, wall: 1, offset: 300, width: 1400, sill: 1000, height: 1000)]),
    ("window on long wall 4", 1800, 3200, [KOpening(kind: .door, wall: 0, offset: 500, width: 700, sill: 0, height: 2100),
                                          KOpening(kind: .window, wall: 3, offset: 0, width: 1200, sill: 1100, height: 900)]),
    ("window on the shower wall", 1600, 3000, [KOpening(kind: .door, wall: 0, offset: 100, width: 700, sill: 0, height: 2100),
                                              KOpening(kind: .window, wall: 2, offset: 400, width: 800, sill: 1200, height: 900)]),
    ("window on the entrance wall", 2000, 3600, [KOpening(kind: .window, wall: 0, offset: 1200, width: 700, sill: 1000, height: 1000)]),
    ("wide window on long wall 2, room turned", 3400, 1900, [KOpening(kind: .window, wall: 0, offset: 1800, width: 1400, sill: 900, height: 1100)]),
    ("no window", 2000, 4000, []),
]
for (label, w, l, openings) in windowRooms {
    var room = mbath(w, l)
    room.openings = openings
    let made = room.modernNarrowBathroom()
    if let q = made.plan {
        expect("bathroom fix: \(label): vanity and its mirror clear of every window", mirrorOverWindow(q), false)
        expect("bathroom fix: \(label): no item cut by the shower glass", q.issues().contains { $0.text.contains("across its glass screen") }, false)
        expect("bathroom fix: \(label): niches clear of the shower glass", nicheCrossesGlass(q), false)
    } else {
        expect("bathroom fix: \(label): fits or says why", made.problem.isEmpty, false)
    }
}
// Windows along both long walls, sill above the vanity but below the top of its mirror: cannot fit, and says so.
var bothWindows = mbath(1800, 3200)
bothWindows.openings = [KOpening(kind: .door, wall: 0, offset: 500, width: 700, sill: 0, height: 2100),
                        KOpening(kind: .window, wall: 1, offset: 0, width: 3200, sill: 1000, height: 1000),
                        KOpening(kind: .window, wall: 3, offset: 0, width: 3200, sill: 1000, height: 1000)]
let bothMade = bothWindows.modernNarrowBathroom()
expect("bathroom fix: windows along both long walls is refused", bothMade.plan == nil, true)
expect("bathroom fix: the refusal mentions the mirror", bothMade.problem.contains("mirror"), true)

// The new checks, on a modern bathroom whose vanity was moved under a window.
if var q = mbath(1800, 3200).modernNarrowBathroom().plan, let vi = q.items.firstIndex(where: { $0.kind == .vanity }) {
    expect("bathroom fix: a clean modern bathroom has no error", q.issues().contains { $0.level == .error }, false)
    q.openings = [KOpening(kind: .window, wall: 1, offset: 200, width: 1200, sill: 1000, height: 1000)]
    q.items[vi].wall = 1
    q.items[vi].offset = 300
    expect("bathroom fix: the vanity itself is below the window sill", q.items[vi].top < 1000, true)
    expect("bathroom fix: the mirror over the window is flagged", q.issues().contains { $0.text.contains("mirror above") && $0.level == .error }, true)
    q.modernBath = nil
    expect("bathroom fix: no mirror check when the modern look is not drawn", q.issues().contains { $0.text.contains("mirror above") }, false)
} else { expect("bathroom fix: modern bathroom for the mirror check", false, true) }
do {
    var q = mbath(2000, 3000)
    var shower = KItem(kind: .shower, wall: 2)
    shower.width = 2000; shower.depth = 1000; shower.height = 2000
    q.items = [shower]
    // Wall 2 runs along y = 3000; the glass is at y = 2000. A cabinet on wall 1 across y = 2000.
    var across = KItem(kind: .tall, wall: 1)
    across.offset = 1800; across.width = 400; across.depth = 350; across.height = 2000
    q.items.append(across)
    expect("bathroom fix: a cabinet across the shower glass is flagged", q.issues().contains { $0.text.contains("across its glass screen") }, true)
    q.items[1].offset = 200
    expect("bathroom fix: a cabinet outside the shower is not flagged", q.issues().contains { $0.text.contains("across its glass screen") }, false)
    q.items[1].wall = 2
    q.items[1].offset = 100
    q.items[1].depth = 300
    expect("bathroom fix: a cabinet fully inside the shower is not flagged as across the glass", q.issues().contains { $0.text.contains("across its glass screen") }, false)
}

// Niches as real items, the lit glass cabinet, and the mirror and shower glass on the list.
if let q = m1r.plan {
    let niches = q.items.filter { $0.kind == .niche }
    expect("niches: the 1.6 x 3.0 m modern bathroom has two niche items", Float(niches.count), 2)
    expect("niches: one on the vanity wall and one in the shower on the other long wall",
           niches.contains { $0.wall == mitem(q, .vanity)?.wall } && niches.contains { $0.name.contains("shower") && $0.wall != mitem(q, .vanity)?.wall }, true)
    for n in niches {
        expectD("niches: 36 cm wide", n.width, 360)
        expectD("niches: starts 90 cm above the floor", n.mount, 900)
        expectD("niches: ends at 220 cm", n.top, 2200)
        expect("niches: not cut by the shower glass", q.issues().contains { $0.items.contains(n.id) && $0.text.contains("across its glass screen") }, false)
        expect("niches: clear of doors and windows", q.issues().contains { $0.items.contains(n.id) && ($0.text.contains("window") || $0.text.contains("door")) }, false)
    }
    expect("niches: the lit glass cabinet above the toilet is an item", q.items.contains { $0.kind == .wallCabinet && $0.name == KitchenPlan.litCabinetName }, true)
    let pieces = q.workshopPieces.filter { $0.item.kind == .niche }
    expect("niches: both are on the workshop sheet", Float(pieces.count), 2)
    expect("niches: the workshop sheet gives the wall position", pieces.allSatisfy { $0.notes.contains { $0.hasPrefix("Pared ") && $0.contains("esquina izquierda") } }, true)
    expect("niches: the workshop sheet gives the shelf cut list", pieces.allSatisfy { $0.notes.contains("Repisas de madera: 3 piezas de 31 × 9 × 1.6 cm (ancho × fondo × espesor)") }, true)
    expect("niches: the workshop sheet says the niche is built on site", pieces.allSatisfy { $0.notes.contains { $0.hasPrefix("Hecho en obra") } }, true)
    expect("niches: on the list", q.schedule().filter { $0.label.contains("Lit niche") }.count == 2, true)
    expect("niches: the list has the mirror with its position", q.schedule().contains { $0.label.hasPrefix("Mirror with light above") && $0.label.contains("105 cm to 200 cm") }, true)
    expect("niches: the list has the shower glass screen", q.schedule().contains { $0.label.hasPrefix("Shower glass screen") && $0.width == 1600 }, true)
    expect("niches: the shared list (CSV) has the niches", q.csv().contains("\"Lit niche\"") && q.csv().contains("\"Lit niche in the shower\""), true)
    expect("niches: a clean generated bathroom has no errors", Float(merrors(q)), 0)
    if let data = try? JSONEncoder().encode(q), let back = try? JSONDecoder().decode(KitchenPlan.self, from: data) {
        expect("niches: niche items survive saving and loading", Float(back.items.filter { $0.kind == .niche }.count), 2)
    }
    // Checks.
    if let ni = q.items.firstIndex(where: { $0.kind == .niche && $0.wall == mitem(q, .vanity)?.wall }),
       let shower = mitem(q, .shower), let vw = q.items[ni].wall, let screenAt = q.showerGlassMeets(wall: vw) {
        var moved = q
        moved.items[ni].offset = screenAt - 180
        expect("niches: a niche moved across the shower glass is flagged",
               moved.issues().contains { $0.items.contains(moved.items[ni].id) && $0.text.contains("across its glass screen") }, true)
        _ = shower
    } else { expect("niches: vanity-wall niche for the glass check", false, true) }
    if let ni = q.items.firstIndex(where: { $0.kind == .niche }) {
        var deep = q
        expect("niches: no wall-thickness check while the wall thickness is unknown", deep.issues().contains { $0.text.contains("wall it is built into") }, false)
        deep.wallThickness = 80
        expect("niches: a niche deeper than the wall is flagged", deep.issues().contains { $0.text.contains("more than the 8 cm wall") }, true)
        deep.wallThickness = 120
        expect("niches: a niche shallower than the wall is not flagged", deep.issues().contains { $0.text.contains("wall it is built into") }, false)
        var onWindow = q
        let n = onWindow.items[ni]
        if let w = n.wall {
            onWindow.openings.append(KOpening(kind: .window, wall: w, offset: n.offset, width: n.width, sill: 1000, height: 800))
            expect("niches: a niche over a window is flagged", onWindow.issues().contains { $0.items.contains(n.id) && $0.text.contains("covers part of the window") }, true)
            var onDoor = q
            onDoor.openings.append(KOpening(kind: .door, wall: w, offset: n.offset, width: n.width, sill: 0, height: 2100))
            expect("niches: a niche over a door is flagged", onDoor.issues().contains { $0.items.contains(n.id) && $0.text.contains("blocks the door") }, true)
        }
    }
    // Generating again from the design does not double the niches.
    let again = q.modernNarrowBathroom().plan
    expect("niches: generating again keeps two niches", Float(again?.items.filter { $0.kind == .niche }.count ?? -1), 2)
    expect("niches: generating again keeps one lit glass cabinet", Float(again?.items.filter { $0.name == KitchenPlan.litCabinetName }.count ?? -1), 1)
}
expect("niches: offered in a bathroom only", KItemKind.niche.offered(in: .bathroom) && !KItemKind.niche.offered(in: .kitchen), true)
if let data = try? JSONEncoder().encode(mbath(1600, 3000)),
   let back = try? JSONDecoder().decode(KitchenPlan.self, from: data) {
    expect("niches: a room saved before wall thickness still loads", back.wallThickness == nil, true)
}
for (label, w, l, openings) in windowRooms {
    var room = mbath(w, l)
    room.openings = openings
    if let q = room.modernNarrowBathroom().plan {
        let niches = q.items.filter { $0.kind == .niche }
        expect("niches: \(label): at least one niche item", niches.isEmpty, false)
        expect("niches: \(label): no errors", Float(merrors(q)), 0)
    }
}



// MARK: cabinets built board by board

/// Whether two boards take up the same place, looked at every few millimetres.
func boardsMeet(_ a: KPanel, _ b: KPanel) -> Bool {
    let lo = simd_max(a.lo, b.lo) + SIMD3(repeating: 0.3), hi = simd_min(a.hi, b.hi) - SIMD3(repeating: 0.3)
    guard lo.x < hi.x, lo.y < hi.y, lo.z < hi.z else { return false }
    if a.outline.isEmpty && b.outline.isEmpty { return true }
    let nx = max(2, Int((hi.x - lo.x) / 8)), nz = max(2, Int((hi.z - lo.z) / 8))
    for i in 0...nx {
        for j in 0...nz {
            let at = P2(lo.x + (hi.x - lo.x) * Double(i) / Double(nx), lo.z + (hi.z - lo.z) * Double(j) / Double(nz))
            if pointInside(at, a.plan) && pointInside(at, b.plan) { return true }
        }
    }
    return false
}

/// What is wrong with a cabinet's boards: two in one place, a cut size that is not the board's own, or one past the cabinet's edge.
func boardFaults(_ c: KCabinet) -> [String] {
    var out: [String] = []
    let deep = max(c.size.z, c.side?.x ?? 0)
    for (i, p) in c.panels.enumerated() {
        for q in c.panels[(i + 1)...] where boardsMeet(p, q) { out.append("\(p.name) and \(q.name) meet") }
        let size = p.hi - p.lo
        if p.outline.isEmpty {
            let real = [size.x, size.y, size.z].sorted(), cut = [p.length.mm, p.width.mm, p.thick].sorted()
            if zip(real, cut).contains(where: { abs($0 - $1) > 0.01 }) { out.append("\(p.name) is cut \(cut) and drawn \(real)") }
        } else if !p.role.isFront {
            let real = [size.x, size.z].sorted(), cut = [p.length.mm, p.width.mm].sorted()
            if zip(real, cut).contains(where: { abs($0 - $1) > 0.01 }) || abs(size.y - p.thick) > 0.01 { out.append("\(p.name) is cut \(cut) and drawn \(real)") }
        }
        if p.lo.x < -0.01 || p.lo.z < -0.01 || p.lo.y < -0.01 || p.hi.x > c.size.x + 0.01 || p.hi.z > deep + 0.01 || p.hi.y > c.top + 0.01 { out.append("\(p.name) is past the cabinet's edge") }
        if min(size.x, size.y, size.z) <= 0 { out.append("\(p.name) has no size") }
    }
    return out
}
/// What is wrong with a cabinet's drawings: a number that is not the length it stands beside, a whole size that is not there, or a board past the edges.
func drawingFaults(_ c: KCabinet, _ it: KItem) -> [String] {
    var out: [String] = [], drawings = [(c.topDrawing(), "top")]
    for arm in 0..<(c.isCorner ? 2 : 1) {
        drawings += [(c.frontDrawing(arm), "front \(arm)"), (c.insideDrawing(arm), "inside \(arm)"), (c.sideDrawing(arm), "side \(arm)")]
        let whole = tallerCm(it.height), deep = tallerCm(arm == 0 ? it.depth : it.corner?.depth ?? 0), long = tallerCm(arm == 0 ? it.width : it.corner?.length ?? 0)
        let front = c.frontDrawing(arm).dims.filter { $0.known }.map(\.text)
        if !c.missing.contains(.height), !front.contains(whole) { out.append("front \(arm) has no height \(whole)") }
        if !c.missing.contains(arm == 0 ? .along : .sideAlong), !front.contains(long) { out.append("front \(arm) has no width \(long)") }
        if !c.missing.contains(arm == 0 ? .depth : .sideDepth), !c.sideDrawing(arm).dims.contains(where: { $0.text == deep }) { out.append("side \(arm) has no depth \(deep)") }
    }
    for (d, name) in drawings + c.shapedDrawings.map({ ($0, $0.title) }) {
        for m in d.dims where m.known {
            guard let said = m.text.split(separator: " ").compactMap({ Double($0) }).first else { out.append("\(name): \(m.text) is no number"); continue }
            if abs(said * 10 - simd_distance(m.a, m.b)) > 0.51 { out.append("\(name): \(m.text) stands beside \(simd_distance(m.a, m.b))") }
        }
        if !name.hasPrefix("top"), d.shapes.contains(where: { $0.look != .wall && $0.look != .hidden && $0.points.contains { $0.y > max(it.height, it.width, it.corner?.length ?? 0) + 0.01 } }) { out.append("\(name): something is past the cabinet") }
    }
    return out
}
func boards(_ c: KCabinet?, _ role: KPanel.Role) -> [KPanel] { c?.panels.filter { $0.role == role } ?? [] }

// A size and the sum behind it.
let bHigh = KSize(.height, 900), bRun = (KSize(.sideAlong, 1600) - KSize(.depth, 600) - KSize(.curve, 90)) * 0.5 - 3
expect("sizes: a known one is a number", (bHigh - 140).text([]) == "76", true)
expect("sizes: a missing one is a sum to finish on site", (bHigh - 140).text([.height]) == "H − 14", true)
expect("sizes: only what is missing stays a letter", bRun.text([.curve]) == "49.7 − R/2" && bRun.text([.sideAlong, .depth, .curve]) == "B/2 − FA/2 − R/2 − 0.3", true)
expect("sizes: a size that does not hang on it is known", bRun.isKnown([.height]) && !bRun.isKnown([.curve]), true)
expect("sizes: what cancels out is not missing", (bHigh - bHigh + 20).isKnown([.height]), true)

// One plain base cabinet, every board by hand: 600 x 600 x 900.
let bPlain = KCabinet.plain(KItem(kind: .base, wall: 0), style: KCabinetStyle())
expect("cabinet: nothing wrong with its boards \(bPlain.map(boardFaults) ?? ["none"])", bPlain.map { boardFaults($0).isEmpty } ?? false, true)
func bCut(_ c: KCabinet?, _ name: String) -> String { c?.cutList.filter { $0.name == name }.map { "\($0.count) of \($0.length) x \($0.width)" }.joined(separator: "; ") ?? "" }
// 900 less a 40 worktop and a 100 toe kick; 600 less a 20 door and a 6 back.
expect("cabinet: its sides \(bCut(bPlain, "Costado"))", bCut(bPlain, "Costado") == "2 of 76 x 57.4", true)
expect("cabinet: its floor fits between them", bCut(bPlain, "Piso") == "1 of 56.8 x 57.4", true)
expect("cabinet: two rails on top", bCut(bPlain, "Travesaño superior") == "2 of 56.8 x 10", true)
expect("cabinet: its back covers it", bCut(bPlain, "Respaldo") == "1 of 60 x 76", true)
expect("cabinet: one shelf that slides in", bCut(bPlain, "Repisa") == "1 of 56.6 x 55.4", true)
expect("cabinet: one door", bCut(bPlain, "Puerta") == "1 of 75.7 x 59.7", true)
expect("cabinet: a toe kick", bCut(bPlain, "Zoclo") == "1 of 60 x 10", true)
expect("cabinet: three hinges on a door of over 6 kg", bPlain?.hardware.first?.count == 3 && bPlain?.hardware.first?.name.contains("cubierta total") == true, true)
expect("cabinet: the cup goes where the hinge maker's sheet puts it for 16 mm board", KCabinet.cupCentre(half: false, style: KCabinetStyle()) == 21 && KCabinet.cupCentre(half: true, style: KCabinetStyle()) == 22.5, true)
var bThick = KCabinetStyle(); bThick.board = 30
expect("cabinet: and with a board those hinges don't fit it gives no number", KCabinet.cupCentre(half: false, style: bThick) == nil, true)
expect("cabinet: two on a lighter one, more on a tall one", KCabinet.hinges(width: 450, height: 757, thick: 18) == 2 && KCabinet.hinges(width: 600, height: 1950, thick: 18) == 4, true)

// Every kind, front and size: boards that add up, never two in one place.
var bFaults: [String] = [], bBuilt = 0
for kind in KItemKind.allCases where kind.isCabinetry {
    for width in [90.0, 150, 300, 431.8, 600, 700, 914.4, 1200, 1500, 2400, 3300] {
        for front in KFront.allCases {
            for (depth, height) in [(600.0, kind.defaults.height), (350, 700)] {
                for doors in [nil, 1, 3] as [Int?] {
                    var it = KItem(kind: kind, wall: 0)
                    it.width = width; it.depth = depth; it.height = height
                    it.build = KCabinetBuild(front: front, doors: doors, shelves: doors == 3 ? 3 : nil)
                    guard let c = KCabinet.plain(it, style: KCabinetStyle(), hinge: .right) else { continue }
                    bBuilt += 1
                    for f in boardFaults(c) + (depth == 350 ? drawingFaults(c, it) : []) where bFaults.count < 12 && !bFaults.contains(where: { $0.hasSuffix(f) }) { bFaults.append("\(kind.rawValue) \(front.rawValue) \(width) x \(depth) x \(height): \(f)") }
                    // Doors and the gaps between them fill the front.
                    let wide = c.doors.map { $0.width.mm + 3 }.reduce(0, +)
                    if !c.doors.isEmpty, abs(wide - width) > 0.01, bFaults.count < 12 { bFaults.append("\(kind.rawValue) \(width): doors add up to \(wide)") }
                }
            }
        }
    }
}
expect("cabinet: \(bBuilt) cabinets with no board out of place \(bFaults)", bFaults.isEmpty && bBuilt > 500, true)

// Round a corner, at either end, with small and large curves and none.
func bCorner(_ a: Double, _ fa: Double, _ b: Double, _ fb: Double, radius: Double?, curved: Bool = true, left: Bool = true, missing: [KCornerSize] = [], front: KFront? = nil) -> KItem {
    var it = KItem(kind: .base, wall: 0)
    it.width = a; it.depth = fa; it.height = 900
    it.corner = KCorner(atLeft: left, length: b, depth: fb, curved: curved, radius: radius, toMeasure: missing)
    if let front { it.build = KCabinetBuild(front: front) }
    return it
}
bFaults = []; bBuilt = 0
for left in [true, false] {
    for (a, fa, b, fb) in [(1600.2, 609.6, 698.5, 609.6), (698.5, 609.6, 1600.2, 609.6), (900, 600, 900, 600), (1200, 600, 1200, 600), (1500, 600, 900, 500), (2400, 600, 2000, 650), (1000, 600, 640, 600), (1050, 600, 1050, 600)] {
        for (radius, curved) in [(nil, true), (89, true), (30, true), (250, true), (440, true), (nil, false)] as [(Double?, Bool)] {
            for front in [nil, .drawers, .open] as [KFront?] {
                for hang in [[true, true], [false, false]] {
                    let it = bCorner(a, fa, b, fb, radius: radius, curved: curved, left: left, front: front)
                    guard let c = KCabinet.cornered(it, style: KCabinetStyle(), hangAtEnd: hang) else { continue }
                    bBuilt += 1
                    for f in boardFaults(c) + drawingFaults(c, it) where bFaults.count < 12 && !bFaults.contains(where: { $0.hasSuffix(f) }) { bFaults.append("\(a) x \(b), radius \(radius ?? -1) \(curved), left \(left), \(front?.rawValue ?? "usual"): \(f)") }
                }
            }
        }
    }
}
expect("corner cabinet: \(bBuilt) with no board out of place \(bFaults)", bFaults.isEmpty && bBuilt > 300, true)
expect("corner cabinet: a front with no room for a straight door gets a curved one",
       KCabinet.cornered(bCorner(900, 600, 900, 600, radius: 300), style: KCabinetStyle())?.doors.map(\.name) == ["Puerta curva"], true)
expect("corner cabinet: with a small curve and no straight front it says so",
       KCabinet.cornered(bCorner(700, 600, 700, 600, radius: 90), style: KCabinetStyle())?.notes.contains { $0.contains("falta decidir cómo se abre") } ?? false, true)

// Sizes still being typed must not stop the app.
var bTyped = 0
for kind in KItemKind.allCases where kind.isCabinetry {
    for mm in [0.0, 1, 9, 45, 95, 150, 201, 260, 401, 560, 900, 3000, 9000] {
        for side in 0..<3 {
            var it = KItem(kind: kind, wall: 0)
            it.measure(side == 0 ? .width : side == 1 ? .depth : .height, mm)
            bTyped += KCabinet.plain(it, style: KCabinetStyle())?.parts(open: 1).count ?? 0
            var turn = bCorner(1600, 600, 900, 600, radius: mm > 0 ? mm : nil)
            if side == 0 { turn.width = mm } else if side == 1 { turn.depth = mm } else { turn.corner?.length = mm }
            bTyped += KCabinet.cornered(turn, style: KCabinetStyle())?.parts(open: 1).count ?? 0
        }
    }
}
var bOdd = KCabinetStyle()
for mm in [0.0, 1, 15, 160, 900] {
    bOdd.board = mm; bOdd.front = mm; bOdd.back = mm; bOdd.kickHeight = mm; bOdd.kickRecess = mm; bOdd.worktop = mm; bOdd.overhang = mm; bOdd.gap = mm
    bTyped += KCabinet.plain(KItem(kind: .base, wall: 0), style: bOdd)?.parts().count ?? 0
    bTyped += KCabinet.cornered(bCorner(1600, 600, 900, 600, radius: 90), style: bOdd)?.parts().count ?? 0
}
expect("cabinet: any size at all can be typed", bTyped > 0, true)

// G's own kitchen as the app saved it: the cabinet by the stove 21 in, the sink's 32 in, and the stove, sink and fridge already bought.
func bKitchen() -> KitchenPlan? {
    guard let drawing = KitchenPlan.fromSketch(kOneReading, name: "K") else { return nil }
    let room = kTurnRoom(38.6)
    var plan = room.taking(itemsOf: drawing, turns: room.turnsByFit(for: drawing)[0])
    for (kind, model) in [(KItemKind.stove, "LRGL5841S"), (.sink, "DM 33.22"), (.fridge, "GM28LIP")] {
        guard let place = plan.places(for: kind).first else { return nil }
        plan.replace(place.id, with: own(model))
    }
    return plan
}
if let saved = bKitchen(), let bSink = saved.items.first(where: { $0.kind == .sink }), let bSpace = saved.items.first(where: { $0.name == "Space" }) {
    expect("room: the saved kitchen has the fault", saved.issues().contains { $0.level == .error && $0.text.contains("needs a cabinet at least 90 cm wide, and this one is 81.3 cm") }, true)
    expectD("room: the worktop goes on into the corner on the sink's right", min(saved.landing(for: bSink).right, 698), 698)
    expect("room: and nothing says it does not", saved.issues().contains { $0.text.contains("0 cm on its right") }, false)
    let change = saved.widening(bSink.id)
    print("     \(change?.offer ?? "none")\n     \(change?.said ?? "none")")
    expectD("room: the sink's cabinet becomes 36 in", change?.cabinet.to ?? 0, 914.4)
    expect("room: 4 in come from the cabinet by the stove, 17 in are left", change?.others.map(\.id) == [bSpace.id] && abs((change?.others.first?.to ?? 0) - 431.6) < 0.01, true)
    expect("room: the plan itself is untouched until somebody says so", saved == bKitchen().map { p in var q = p; q.id = saved.id; q.createdAt = saved.createdAt; for i in q.items.indices { q.items[i].id = saved.items[i].id }; return q }, true)
    if var plan = change?.plan {
        expect("room: nothing overlaps and nothing is an error any more", plan.issues().contains { $0.level == .error }, false)
        let sink = plan.items.first { $0.kind == .sink }, space = plan.items.first { $0.id == bSpace.id }
        expectD("room: the sink's cabinet keeps its right edge", (sink?.offset ?? 0) + (sink?.width ?? 0), bSink.offset + bSink.width)
        expectD("room: the other one ends where it starts", (space?.offset ?? 0) + (space?.width ?? 0), sink?.offset ?? -1)
        expectD("room: and still starts at the stove", space?.offset ?? -1, bSpace.offset)
        expect("room: everything else is where it was", plan.items.filter { $0.id != bSink.id && $0.id != bSpace.id } == saved.items.filter { $0.id != bSink.id && $0.id != bSpace.id }, true)
        expect("room: once is enough", plan.widening(bSink.id) == nil, true)

        // Nothing has a size on the sheet that nobody gave.
        guard let corner = plan.items.first(where: { $0.corner != nil }), let whole = plan.cabinet(corner) else { print("FAIL room: no corner cabinet"); exit(1) }
        expect("room: the corner cabinet's height is a sum until it is measured", bCut(whole, "Costado").contains("H − 14 x"), true)
        expect("room: its curve too", whole.cutList.contains { $0.name == "Panel curvo fijo" && !$0.known && $0.width.contains("R") }, true)
        expect("room: what has to be measured is listed", plan.beforeCutting.contains { $0.es.contains("radio de la curva") } && plan.beforeCutting.contains { $0.es.contains("Pared 2") && $0.es.contains("escaneo") }
               && plan.beforeCutting.contains { $0.es.contains("valor usual sin confirmar") } && plan.beforeCutting.contains { $0.es.contains("plantilla") } && plan.beforeCutting.contains { $0.es.contains("Hueco de 3.3 cm en la pared 2") }, true)

        // G's sizes: 24 in deep, 90 cm high, and a radius. Every board gets its number.
        plan.setFloorCabinets(height: 900, depth: 24 * kInch)
        if let i = plan.items.firstIndex(where: { $0.corner != nil }) { plan.items[i].corner?.radius = 80; plan.items[i].settle(.curve) }
        for it in plan.items where it.kind.isCabinetry && it.product == nil {
            guard let c = plan.cabinet(it) else { expect("room: \(it.title) is built", false, true); continue }
            expect("room: \(it.title), no board out of place \(boardFaults(c))", boardFaults(c).isEmpty, true)
            expect("room: \(it.title), every number on its drawings is the length beside it \(drawingFaults(c, it))", drawingFaults(c, it).isEmpty, true)
            expect("room: \(it.title), every size is a number", c.cutList.allSatisfy(\.known), true)
            expect("room: \(it.title) has doors", c.doors.isEmpty, false)
            for door in c.doors { expectD("room: a door of \(it.title) opens all the way", plan.opens(door, of: c, it), 90) }
        }
        expect("room: no usual size is left to confirm", plan.items.allSatisfy { plan.usualSizes($0).isEmpty }, true)
        if let it = plan.items.first(where: { $0.corner != nil }), let c = plan.cabinet(it) {
            expect("room: the corner cabinet has two doors, both hung on the board between them, away from the fridge and the corner",
                   c.doors.count == 2 && Set(c.doors.compactMap { d -> Int? in if case .swing(let h, _, _)? = d.move { return Int((h.x / 10).rounded()) } else { return nil } }).count == 1, true)
            expect("room: and the sheet says to set them at two heights", c.notes.contains { $0.contains("3.2 cm más arriba") }, true)
            expect("room: its hinges are the ones that share a board", c.hardware.first?.name.contains("semicurva") == true && c.hardware.first?.count == 4, true)
            // Fronts along the long wall: the other part's depth, the curve, the doors with their gaps.
            expectD("room: its front adds up to its length", 609.6 + 80 + c.doors.map { $0.width.mm + 3 }.reduce(0, +), it.width)
        }
        if let it = plan.items.first(where: { $0.kind == .sink }), let c = plan.cabinet(it) {
            expect("room: the sink's cabinet has two doors and is open at the back", c.doors.count == 2 && !c.sharesDivision && boards(c, .back).isEmpty && boards(c, .shelf).isEmpty, true)
            expect("room: its bowls clear every board", it.sinkClash(KCabinetStyle()) == nil, true)
            let bowls = (it.setIntoParts(KCabinetStyle()) ?? []).filter { $0.skin == .inside }.map(\.reach)
            expect("room: looked at one by one", bowls.count == 4 && !bowls.contains { r in c.panels.contains { p in simd_reduce_min(simd_min(r.hi, p.hi) - simd_max(r.lo, p.lo)) > 0.5 } }, true)
        }
        if let it = plan.items.first(where: { $0.id == bSpace.id }), let c = plan.cabinet(it), let door = c.doors.first, case .swing(let hinge, _, _)? = door.move {
            expect("room: the narrow cabinet's door hangs away from the stove", hinge.x > it.width / 2, true)
        }
        expect("room: the worktop is drawn with the sink on it", plan.worktopDrawing.map { d in d.shapes.contains { $0.look == .sink } && d.dims.contains { $0.text == "84" } } ?? false, true)
        expect("room: it survives saving", (try? JSONDecoder().decode(KitchenPlan.self, from: (try? JSONEncoder().encode(plan)) ?? Data()))?.items == plan.items, true)
        // The scan's wall is not to be trusted for the odd centimetres; once it is typed they are used first.
        var typedWall = saved
        typedWall.typed = [nil, 2839, nil]
        let near = typedWall.widening(bSink.id)
        expect("room: on a measured wall the free 3 cm go first", abs((near?.others.first?.to ?? 0) - (431.6 + 33)) < 0.5, true)
        expect("room: still nothing overlaps", near?.plan?.issues().contains { $0.level == .error } ?? true, false)
        // A width somebody typed is not touched.
        var kept = saved
        if let i = kept.items.firstIndex(where: { $0.id == bSpace.id }) { kept.items[i].settle(.along) }
        expect("room: a width that was typed is left alone, and it says so",
               kept.widening(bSink.id).map { $0.plan == nil && $0.offer.contains("there is no room on wall 2") && $0.offer.contains("you gave Space its width") } ?? false, true)
        var appliance = saved
        if let i = appliance.items.firstIndex(where: { $0.id == bSpace.id }) { appliance.items[i].kind = .dishwasher }
        expect("room: nor is an appliance", appliance.widening(bSink.id).map { $0.plan == nil && $0.offer.contains("not made to measure") } ?? false, true)
    } else {
        expect("room: there is room", false, true)
    }
} else {
    expect("room: the saved kitchen is there", false, true)
}
// Against a wall's end and between two neighbours, in centimetres: 5 cm are free, the rest comes from the wider one.
do {
    var plan = KitchenPlan(name: "R", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
    plan.typed = [3000, 2400, 3000, 2400]
    var sink = kitem(.sink, wall: 0, at: 650, width: 800)
    sink.own = KOwnPiece(brand: "T", model: "Z", widthMM: 840, depthMM: 500, heightMM: 200, minBaseMM: 900)
    plan.items = [kitem(.base, wall: 0, at: 0, width: 600), sink, kitem(.base, wall: 0, at: 1450, width: 800)]
    let made = plan.widening(sink.id)
    expect("room: 5 cm free and 5 from the wider neighbour", made?.cabinet.to == 900 && made?.others.map(\.to) == [750] && made?.plan?.issues().contains { $0.level == .error } == false, true)
    plan.items[0].width = 310; plan.items[1].offset = 310; plan.items[2] = kitem(.fridge, wall: 0, at: 1110, width: 900)
    let none = plan.widening(sink.id)
    expect("room: between a narrow cabinet and a fridge there is none", none?.plan == nil && none?.offer.contains("Beside it there are 1 cm to give") == true, true)
    print("     \(none?.offer ?? "")")
}

// MARK: materials, hardware and looks

// Whatever is asked for together, what comes out can be made.
do {
    var wrong: [String] = [], tried = 0
    for material in [nil] + KMaterial.allCases.map(Optional.some) {
        for tone in [nil] + KTone.allCases.map(Optional.some) {
            for door in [nil] + KDoorStyle.allCases.map(Optional.some) {
                for handle in KHandleStyle.allCases {
                    for (mine, theirs) in [(true, true), (true, false), (false, true)] {
                        // What the person says and what a look says, each holding half of it.
                        var a = KChoices(), b = KChoices()
                        if mine { a.frontMaterial = material; a.hinge = .wide } else { b.frontMaterial = material; b.hinge = .push }
                        if theirs { a.frontTone = tone; a.door = door } else { b.frontTone = tone; b.door = door }
                        b.handle = handle
                        let f = KFinishing([(a, .chosen), (b, .suggested)], kind: .base)
                        tried += 1
                        let m = f.frontMaterial.value
                        if let t = f.frontTone.value, !m.tones.contains(t) { wrong.append("\(m) in \(t)") }
                        if !m.doors.contains(f.door.value) { wrong.append("\(m) \(f.door.value)") }
                        if (f.handle.value == .none) != (f.hinge.value == .push) { wrong.append("handle \(f.handle.value) with hinge \(f.hinge.value)") }
                        if (f.handle.value == .none) != (f.slide.value == .push) { wrong.append("handle \(f.handle.value) with slides \(f.slide.value)") }
                        // A person's own material, colour or door only gives way to another of their own.
                        if mine, let material, f.frontMaterial.by != .chosen, tone == nil, door == nil { wrong.append("\(material) was not kept") }
                        if !mine, theirs, let tone, door == nil, f.frontTone.value != tone { wrong.append("the person's \(tone) gave way to the look's \(material.map(\.rawValue) ?? "usual")") }
                    }
                }
            }
        }
    }
    expect("finishes: \(tried) mixes, every one can be made \(Array(Set(wrong)).prefix(6))", wrong.isEmpty && tried > 4000, true)
}

// A piece's own choice, then the room's, then the look's, and each says whose it is.
do {
    var plan = KitchenPlan(name: "F", corners: [kp(0, 0), kp(4000, 0), kp(4000, 3000), kp(0, 3000)], closed: true)
    plan.items = [kitem(.base, wall: 0, at: 0, width: 600), kitem(.base, wall: 0, at: 600, width: 600)]
    let bare = plan.finishing(plan.items[0])
    expect("finishes: nothing is decided until somebody decides it", bare.frontTone == KDecision(nil) && bare.top.value == nil && bare.hinge == KDecision(.soft) && !bare.hasSuggestions, true)
    expect("finishes: and the sheet says so", bare.rows(counters: true, style: plan.cabinetStyle).filter(\.open).map(\.what) == ["Color de puertas y frentes", "Color de las cajas", "Cubrecanto", "Acabado de las jaladeras", "Cubierta"], true)
    guard let sage = KLookIdea.all.first(where: { $0.id == "sage-brass" }) else { print("FAIL finishes: no look"); exit(1) }
    plan.put(KRoomLook(id: sage.id, name: sage.name, nombre: sage.nombre, why: "", choices: sage.choices))
    expect("finishes: a look is a suggestion", plan.finishing(plan.items[0]).frontTone == KDecision(.sage, .suggested) && plan.roomFinishing.hasSuggestions, true)
    expect("finishes: a stone worktop takes its own thickness", plan.cabinetStyle.worktop == 20 && plan.cabinetStyle(for: plan.items[0]).worktop == 20, true)
    expect("finishes: so the sides grow by what it lost", bCut(plan.cabinet(plan.items[0]), "Costado") == "2 of 78 x 57.4", true)
    plan.picks = KChoices(); plan.picks?.metal = .black
    plan.items[1].picks = KChoices(); plan.items[1].picks?.frontTone = .white; plan.items[1].picks?.handle = .bar
    expect("finishes: the room's own word goes over the look", plan.finishing(plan.items[0]).metal == KDecision(.black, .chosen) && plan.finishing(plan.items[0]).frontTone.by == .suggested, true)
    let own = plan.finishing(plan.items[1])
    expect("finishes: and the piece's over the room's", own.frontTone == KDecision(.white, .chosen) && own.handle == KDecision(.bar, .chosen) && own.metal == KDecision(.black, .chosen) && own.door == KDecision(.framed, .suggested), true)
    let apart = own.differences(from: plan.roomFinishing, counters: true, style: plan.cabinetStyle(for: plan.items[1]), room: plan.cabinetStyle)
    expect("finishes: its page names only what is different \(apart.map(\.what))", apart.map(\.what) == ["Color de puertas y frentes", "Jaladeras"], true)
    expect("finishes: what nobody confirmed is on the list before cutting", plan.beforeCutting.contains { $0.es.contains("Verde salvia y latón") && $0.es.contains("sugerido") }, true)
    let saved = try? JSONDecoder().decode(KitchenPlan.self, from: (try? JSONEncoder().encode(plan)) ?? Data())
    expect("finishes: it all survives saving", saved?.items == plan.items && saved?.picks == plan.picks && saved?.look == plan.look, true)
    plan.confirmLook()
    let sure = plan.finishing(plan.items[0])
    expect("finishes: confirmed, it is the person's choice", plan.look == nil && sure.frontTone == KDecision(.sage, .chosen) && sure.metal == KDecision(.black, .chosen) && !plan.beforeCutting.contains { $0.es.contains("sugerido") }, true)
    plan.put(KRoomLook(id: "x", name: "", nombre: "", why: "", choices: KLookIdea.all[0].choices))
    expect("finishes: another look replaces the room's, not the piece's own", plan.finishing(plan.items[0]).metal.value == .steel && plan.finishing(plan.items[1]).frontTone.value == .white, true)
    let odd = #"{"frontTone":"plaid","handle":"bar","metal":7}"#
    expect("finishes: a word it does not know loses only itself", (try? JSONDecoder().decode(KChoices.self, from: Data(odd.utf8)))?.handle == .bar, true)
}

// A framed door is five pieces that make the door it replaces.
do {
    var style = KCabinetStyle()
    var c = KChoices(); c.door = .framed; c.frontTone = .sage
    style.finish = KFinishing([(c, .chosen)], kind: .base)
    var it = KItem(kind: .base, wall: 0)
    it.build = KCabinetBuild(front: .drawerDoor)
    guard let made = KCabinet.plain(it, style: style), let door = made.doors.first, let drawer = made.panels.first(where: { $0.role == .drawerFront }) else { print("FAIL frames: none"); exit(1) }
    let cut = made.cuts(door)
    let stile = cut.first { $0.name.hasPrefix("Larguero") }, rail = cut.first { $0.name.hasPrefix("Cabezal") }, panel = cut.first { $0.name.hasPrefix("Tablero") }
    expect("frames: two stiles, two rails and a panel", cut.count == 5 && cut.filter { $0.name.hasPrefix("Larguero") }.count == 2, true)
    expectD("frames: the stiles are as high as the door", stile?.length.mm ?? 0, door.length.mm)
    expectD("frames: stiles and rails, less the tenons, are as wide", 2 * 65 + (rail?.length.mm ?? 0) - 18, door.width.mm)
    expectD("frames: the panel stops half a millimetre short of each groove's end", panel?.width.mm ?? 0, door.width.mm - 130 + 17)
    expect("frames: the hinge's cup stays inside the stile", KDoorStyle.rail > (KCabinet.cupCentre(half: false, style: style) ?? 99) + 17.5, true)
    expect("frames: a drawer's front of 14 cm stays one board", made.cuts(drawer).count == 1, true)
    expect("frames: with the height missing the pieces are sums", { var m = it; m.unmeasured = [.height]; return KCabinet.plain(m, style: style)?.cutList.first { $0.name == "Larguero de puerta" }?.length == "H − 28.6" }(), true)
    c.door = .glass
    style.finish = KFinishing([(c, .chosen)], kind: .base)
    let glass = KCabinet.plain(KItem(kind: .wallCabinet, wall: 0), style: style)
    expect("frames: glass instead of a panel", glass?.cutList.contains { $0.material.hasPrefix("Vidrio templado 0.4") } ?? false, true)
    expect("frames: lighter or heavier, its hinges go by what it weighs", (glass?.kilos(of: glass!.doors[0]) ?? 0) > 2, true)
}

// Hinges by weight and use.
expect("hinges: a door of 20 kg takes five", KCabinet.hinges(width: 550, height: 2000, kg: 20) == 5, true)
do {
    var style = KCabinetStyle(), c = KChoices()
    c.hinge = .plain
    style.finish = KFinishing([(c, .chosen)], kind: .base)
    expect("hinges: the one picked is the one on the list, drilled alike", KCabinet.plain(KItem(kind: .base, wall: 0), style: style)?.hardware.first?.name.contains("71T3550") == true && KCabinet.cupCentre(half: false, style: style) == 21, true)
    c.hinge = nil; c.handle = KHandleStyle.none
    style.finish = KFinishing([(c, .chosen)], kind: .base); style.handle = .none
    let push = KCabinet.plain(KItem(kind: .base, wall: 0), style: style)
    expect("hinges: push to open has no spring, a latch and no handle", push?.hardware.first?.name.contains("70T3550.TL") == true && push?.hardware.contains { $0.name.contains("Pulsador") } == true && push?.hardware.contains { $0.name.contains("aladera") } == false, true)
    expect("hinges: drilled like the sprung ones, as its page says", KCabinet.cupCentre(half: false, style: style) == 21, true)
    c = KChoices(); c.hinge = .wide
    style.finish = KFinishing([(c, .chosen)], kind: .base); style.handle = .bar
    expect("hinges: and no drilling is given for one whose sheet was not read", KCabinet.cupCentre(half: true, style: style) == nil && KCabinet.cupCentre(half: false, style: style) == 21, true)
}

/// What is wrong with a piece that is about to be proposed: boards, drawings, what cannot be made, doors without hinges or fronts without handles.
func makingFaults(_ c: KCabinet, _ it: KItem) -> [String] {
    var out = boardFaults(c) + drawingFaults(c, it) + c.buildFaults.map(\.en)
    let doors = c.doors.count, fronts = doors + c.panels.filter { $0.role == .drawerFront }.count
    let hinges = c.hardware.filter { $0.name.hasPrefix("Bisagra") }.map(\.count).reduce(0, +)
    if doors > 0, hinges < 2 * doors { out.append("\(doors) doors on \(hinges) hinges") }
    let handles = c.hardware.filter { $0.name.hasPrefix("Jaladera") || $0.name.hasPrefix("Perilla") || $0.name.hasPrefix("Perfil") }.map(\.count).reduce(0, +)
    if handles != (c.style.handle == .none ? 0 : fronts) { out.append("\(handles) handles for \(fronts) fronts") }
    if c.cutList.contains(where: { $0.length.hasPrefix("-") || $0.width.hasPrefix("-") || $0.length.hasPrefix("−") || $0.length == "0" || $0.width == "0" }) { out.append("a part of no size") }
    for p in c.parts(open: 0.9) { let r = p.reach; if !(r.lo.x.isFinite && r.hi.y.isFinite && r.hi.z.isFinite) { out.append("a part nowhere") } }
    return out
}

// Every look, on every kind of piece at usual and awkward sizes.
do {
    var wrong: [String] = [], made = 0
    for idea in KLookIdea.all {
        for kind in KItemKind.allCases where kind.isCabinetry {
            let usual = kind.defaults
            for width in [300.0, 450, 600, 914.4, 1200, 1800] {
                for front in [nil, KFront.drawerDoor, .drawers] as [KFront?] {
                    var plan = KitchenPlan(name: "L", corners: [kp(0, 0), kp(6000, 0), kp(6000, 5000), kp(0, 5000)], closed: true)
                    var it = kitem(kind, wall: 0, at: 1000, width: width)
                    (it.depth, it.height, it.mount) = (usual.depth, usual.height, usual.mount)
                    it.build = front.map { KCabinetBuild(front: $0) }
                    plan.items = [it]
                    plan.put(KRoomLook(id: idea.id, name: idea.name, nombre: idea.nombre, why: "", choices: idea.choices))
                    guard let c = plan.cabinet(it) else { continue }
                    made += 1
                    for f in makingFaults(c, it) where wrong.count < 10 && !(f.hasPrefix("empty it weighs") && c.kilos >= 70) { wrong.append("\(idea.id) \(kind.rawValue) \(width) \(front?.rawValue ?? ""): \(f)") }
                    for door in c.doors where plan.opens(door, of: c, it) < 90 && wrong.count < 10 { wrong.append("\(idea.id) \(kind.rawValue) \(width): a door stops") }
                }
            }
        }
    }
    expect("looks: \(KLookIdea.all.count) looks on \(made) pieces, every cut list can be built \(wrong)", wrong.isEmpty && made > 1000, true)
}

// G's own kitchen.
if let saved = bKitchen(), let sinkID = saved.items.first(where: { $0.kind == .sink })?.id, var room = saved.widening(sinkID)?.plan {
    let facts = KRoomFacts(room)
    expect("looks: the kitchen's appliances are steel", facts.metal == .steel && facts.appliances.count == 2, true)
    expect("looks: and it is small, about \(Int(facts.metres)) m²", facts.metres > 5 && facts.isSmall, true)
    let three = room.proposals()
    for p in three { print("     \(p.look.name): \(p.look.why) | \(p.look.choices.summary(counters: true))") }
    expect("looks: three, a light one, a wood and a colour", three.count == 3 && Set(three.map(\.family.rawValue)).count == 3, true)
    expect("looks: with different handles", Set(three.compactMap(\.look.choices.handle)).count >= 2, true)
    expect("looks: each says why", three.allSatisfy { $0.look.why.count > 20 && $0.look.why.count < 220 }, true)
    let more = room.proposals(skipping: Set(three.map(\.id)))
    expect("looks: asked again it shows others", more.count == 3 && Set(more.map(\.id)).isDisjoint(with: three.map(\.id)), true)
    expect("looks: and when they run out it starts over", room.proposals(skipping: Set(KLookIdea.all.map(\.id))).count == 3, true)
    room.setFloorCabinets(height: 900, depth: 24 * kInch)
    if let i = room.items.firstIndex(where: { $0.corner != nil }) { room.items[i].corner?.radius = 88.9; room.items[i].settle(.curve) }
    var wrong: [String] = []
    for idea in KLookIdea.all {
        var plan = room
        plan.put(KRoomLook(id: idea.id, name: idea.name, nombre: idea.nombre, why: "", choices: idea.choices))
        for it in plan.madePieces {
            guard let c = plan.cabinet(it) else { wrong.append("\(idea.id): \(it.title) is not built"); continue }
            wrong += makingFaults(c, it).map { "\(idea.id) \(it.title): \($0)" }
            if !c.cutList.allSatisfy(\.known) { wrong.append("\(idea.id) \(it.title): a size is missing") }
            for door in c.doors where plan.opens(door, of: c, it) < 90 { wrong.append("\(idea.id) \(it.title): a door stops") }
        }
        if let worse = plan.issues().first(where: { $0.level == .error }) { wrong.append("\(idea.id): \(worse.text)") }
    }
    expect("looks: all of them fit this kitchen \(wrong.prefix(5))", wrong.isEmpty, true)
}

// A cabinet in an alcove: its door opens against a wall or the fridge, so nothing may stand out of it.
do {
    var plan = KitchenPlan(name: "N", corners: [kp(0, 0), kp(3000, 0), kp(3000, 3000), kp(0, 3000)], closed: true)
    var fridge = kitem(.fridge, wall: 0, at: 300, width: 900); fridge.depth = 900
    plan.items = [kitem(.base, wall: 0, at: 0, width: 300), fridge]
    let it = plan.items[0]
    let stopped = plan.cabinet(it).map { c in c.doors.map { plan.opens($0, of: c, it) }.min() ?? 0 } ?? 0
    expect("looks: a bar stops this door at \(Int(stopped))°", stopped < 90, true)
    let all = plan.proposals()
    expect("looks: so what is proposed opens all the way", all.count == 3 && all.allSatisfy { p in
        var q = plan
        q.put(p.look)
        guard let c = q.cabinet(it) else { return false }
        return c.doors.allSatisfy { q.opens($0, of: c, it) >= 90 }
    }, true)
    expect("looks: and says why its handles changed", all.contains { $0.look.why.contains("would stop a door") }, true)
}

// In the person's own words, without a model.
do {
    let plan = bKitchen() ?? KitchenPlan(name: "W", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2500)], closed: false)
    let a = plan.proposal(fromWords: "Quiero la cocina verde salvia, con jaladeras doradas y granito negro")?.look.choices
    expect("words: in Spanish", a?.frontTone == .sage && a?.metal == .brass && a?.top == .blackGranite, true)
    let b = plan.proposal(fromWords: "Dark wood, no handles, concrete top")?.look.choices
    expect("words: in English", b?.frontTone == .walnut && b?.handle == KHandleStyle.none && b?.hinge == .push && b?.top == .concrete, true)
    expect("words: nothing it knows gives nothing", plan.proposal(fromWords: "something nice please") == nil, true)
    // Whatever a model answers, the room gets something that can be built, or nothing.
    var wrong: [String] = []
    for tone in KWishAnswer.tones + ["plaid", ""] {
        for door in KWishAnswer.doors + ["x"] {
            for handle in KWishAnswer.handles + [""] {
                let c = KWishAnswer(name: "N", tone: tone, door: door, handle: handle, metal: "brass", top: "blackGranite", hinge: "wide", reason: "r").choices
                let f = KFinishing([(c, .suggested)], kind: .base)
                if !f.fitted.isEmpty || (c.frontTone != nil && f.frontTone.value != c.frontTone) { wrong.append("\(tone) \(door) \(handle): \(f.fitted)") }
            }
        }
    }
    expect("words: any answer makes sense by itself \(wrong.prefix(3))", wrong.isEmpty, true)
    expect("words: a model's name is kept short and clean", KWishAnswer.tidy("\"Calm\ngreen\"", most: 40, or: "x") == "Calm green" && KWishAnswer.tidy(String(repeating: "a", count: 90), most: 40, or: "x") == "x" && KWishAnswer.tidy("see http://x", most: 40, or: "x") == "x", true)
}

// MARK: furniture

do {
    var wrong: [String] = [], made = 0
    for kind in [KItemKind.closet, .shelving, .media, .desk] {
        for width in [250.0, 520, 900, 1200, 1500, 1800, 2400, 3000, 4200] {
            for (depth, height) in [(kind.defaults.depth, kind.defaults.height), (400, 900), (600, 2400), (350, 450)] {
                for mount in [0.0, 300] {
                    var builds: [KCabinetBuild?] = [nil, KCabinetBuild(front: .open), KCabinetBuild(front: .drawers, shelves: 4, hinge: .left)]
                    for section in KSection.allCases { builds.append(KCabinetBuild(shelves: nil, sections: [section, section])) }
                    if kind == .desk { builds += [KCabinetBuild(support: .legs), KCabinetBuild(front: .drawers, drawers: 4, support: .legs), KCabinetBuild(front: .drawers, hinge: .left, support: .legs)] }
                    for build in builds {
                        for idea in [nil, KLookIdea.all[3], KLookIdea.all[5]] as [KLookIdea?] {
                            var plan = KitchenPlan(name: "M", corners: [kp(0, 0), kp(6000, 0), kp(6000, 5000), kp(0, 5000)], closed: true)
                            var it = kitem(kind, wall: 0, at: 500, width: width)
                            (it.depth, it.height, it.mount, it.build) = (depth, height, mount, build)
                            plan.items = [it]
                            if let idea { plan.put(KRoomLook(id: idea.id, name: "", nombre: "", why: "", choices: idea.choices)) }
                            guard let c = plan.cabinet(it) else { continue }
                            made += 1
                            for f in boardFaults(c) + drawingFaults(c, it) where wrong.count < 10 && !wrong.contains(where: { $0.hasSuffix(f) }) { wrong.append("\(kind.rawValue) \(width) x \(depth) x \(height) \(build?.sections?.first?.rawValue ?? build?.front?.rawValue ?? "usual") \(build?.support?.rawValue ?? "") \(idea?.id ?? ""): \(f)") }
                            for rod in c.rods where c.panels.contains(where: { p in p.lo.x < rod.b.x - 1 && p.hi.x > rod.a.x + 1 && p.lo.y < rod.a.y && p.hi.y > rod.a.y && p.lo.z < rod.a.z && p.hi.z > rod.a.z }) && wrong.count < 10 { wrong.append("\(kind.rawValue) \(width): a rod goes through a board") }
                            _ = c.parts(open: 1)
                        }
                    }
                }
            }
        }
    }
    expect("furniture: \(made) pieces with no board out of place \(wrong)", wrong.isEmpty && made > 2000, true)
}
do {
    let style = KCabinetStyle()
    var closet = KItem(kind: .closet, wall: 0)
    guard let c = KCabinet.furniture(closet, style: style) else { print("FAIL closet: none"); exit(1) }
    expect("closet: 180 cm is two boxes of 90", c.cutList.first { $0.name == "Costado" }?.count == 4 && bCut(c, "Piso") == "2 of 86.8 x 57.4", true)
    expect("closet: four doors, each box with its own", c.doors.count == 4 && c.doors.map { $0.width.mm + 3 }.reduce(0, +) == 1800, true)
    expect("closet: where drawers stand behind a door its hinges open to 155°", c.hardware.contains { $0.name.contains("71B7550") } && c.hardware.contains { $0.name.contains("71B3550") }, true)
    expect("closet: one rod, high enough for a long coat", c.rods.count == 1 && (c.rods.first?.a.y ?? 0) > 1700 && (c.rods.first?.a.y ?? 0) < 2000, true)
    expect("closet: it is fixed to the wall", c.hardware.contains { $0.name.contains("antivuelco") }, true)
    expect("closet: and can be made", c.buildFaults.isEmpty, true)
    closet.build = KCabinetBuild(sections: [.twoRods, .twoRods])
    expect("closet: two rods in each", KCabinet.furniture(closet, style: style)?.rods.count == 4, true)
    closet.depth = 400
    expect("closet: too shallow for hangers, and it says so", KCabinet.furniture(closet, style: style)?.buildFaults.contains { $0.en.contains("hangers") } ?? false, true)
    closet.height = 2700
    expect("closet: taller than a sheet, and it says so", KCabinet.furniture(closet, style: style)?.buildFaults.contains { $0.en.contains("2.44 m sheet") } ?? false, true)

    var unit = KItem(kind: .media, wall: 0)
    expect("TV unit: on legs in the open, no toe kick", { var p = KitchenPlan(name: "T", corners: [kp(0, 0), kp(4000, 0), kp(4000, 3000)], closed: false); p.items = [unit]; let c = p.cabinet(unit); return c?.legs.isEmpty == false && boards(c, .kick).isEmpty }(), true)
    unit.mount = 300
    expect("TV unit: hung, somebody has to look at the wall", KCabinet.furniture(unit, style: style)?.professional.first?.en.contains("kg empty") ?? false, true)
    expect("TV unit: and it has neither", KCabinet.furniture(unit, style: style).map { $0.legs.isEmpty && boards($0, .kick).isEmpty } ?? false, true)

    var desk = KItem(kind: .desk, wall: 0)
    desk.width = 2200
    expect("desk: a long top asks the carpenter", KCabinet.furniture(desk, style: style)?.professional.first?.es.contains("sin apoyo") ?? false, true)
    desk.width = 1500; desk.build = KCabinetBuild(front: .drawers)
    let d = KCabinet.furniture(desk, style: style)
    expect("desk: three drawers and one side panel", boards(d, .drawerFront).count == 3 && d?.panels.filter { $0.name == "Costado" }.count == 1, true)
    expect("desk: room for the legs is on the sheet", d?.notes.contains { $0.contains("Hueco para las piernas: 108.2 cm") } ?? false, true)
    // They are made by the workshop, and never count as worktop.
    var plan = KitchenPlan(name: "S", corners: [kp(0, 0), kp(5000, 0), kp(5000, 4000), kp(0, 4000)], closed: true)
    plan.roomType = .other
    plan.items = [kitem(.shelving, wall: 0, at: 0, width: 900), kitem(.desk, wall: 0, at: 930, width: 1200)]
    expect("furniture: on the workshop's list", plan.workshopPieces.map(\.what) == ["Librero", "Escritorio o mesa"], true)
    expect("furniture: a gap beside it is no filler, and there is no worktop", plan.gaps.isEmpty && plan.counterLength == 0 && plan.worktopDrawing == nil, true)
    expect("furniture: a bedroom has no work triangle", plan.issues().contains { $0.text.contains("triangle") }, false)
    expect("furniture: looks for it talk of no worktop", plan.proposals().count == 3 && !plan.proposals().contains { $0.look.why.contains("worktop") }, true)
    for kind in [KItemKind.closet, .shelving, .media, .desk] {
        for mm in [0.0, 1, 30, 120, 260, 420, 999, 2600, 7999, 9000] {
            for side in 0..<3 {
                var it = KItem(kind: kind, wall: 0)
                it.measure(side == 0 ? .width : side == 1 ? .depth : .height, mm)
                bTyped += KCabinet.furniture(it, style: bOdd)?.parts(open: 1).count ?? 0
                bTyped += KCabinet.furniture(it, style: KCabinetStyle())?.cutList.count ?? 0
            }
        }
    }
    expect("furniture: any size can be typed", bTyped > 0, true)
}

// MARK: hinges and handles as they are bought

do {
    let full = KGuide.hinge(.blum(.soft, half: false), board: 16, door: 18, gap: 3), half = KGuide.hinge(.blum(.soft, half: true), board: 16, door: 18, gap: 3)
    func says(_ g: KGuide, _ words: String) -> Bool { g.specs.contains { $0.value?.en.contains(words) == true } }
    expect("guide: the cup's place is the one the sheet drills", says(full, "21 mm") && says(half, "22.5 mm") && KCabinet.cupCentre(half: false, style: KCabinetStyle()) == 21 && KCabinet.cupCentre(half: true, style: KCabinetStyle()) == 22.5, true)
    expect("guide: it names the plate", says(full, "173H7100") && says(half, "173H7100"), true)
    for hinge in KHinge.allCases { for h in [false, true] {
        let g = KGuide.hinge(.blum(hinge, half: h), board: 16, door: 18, gap: 3)
        expect("guide: every drawing stays on its page (\(g.name.en))", g.art.allSatisfy { a in !a.shapes.isEmpty && a.shapes.allSatisfy { $0.points.allSatisfy { $0.x.isFinite && $0.y.isFinite } } && a.dims.allSatisfy { simd_distance($0.a, $0.b) > 0.5 } }, true)
        expect("guide: and says where its numbers were read (\(g.name.en))", !g.sources.isEmpty && g.steps.count >= 6, true)
    } }
    let shop = KGuide.hinge(.handyHome, board: 16, door: 18, gap: 3)
    expect("guide: a shop's hinge keeps open what its maker does not say", shop.specs.filter { $0.value == nil }.count == 6 && !shop.specs.contains { $0.value?.en.contains("35") == true || $0.value?.en.contains("45 mm") == true }
           && !shop.art.contains { a in a.dims.contains { ["21", "45", "37", "32", "9.5", "13"].contains($0.text.en) } }, true)
    expect("guide: a bar on sale is 190 long with 128 between its holes", KHandleStyle.barPast == 62 && KBarPart.sold(holes: 128, metal: .darkGrey)?.long == 190 && KBarPart.sold(holes: 160, metal: .black) == nil && KBarPart.sold(holes: 128, metal: .brass) == nil, true)

    // A change says what it does to the sheet, and a colour does nothing to it.
    var plan = KitchenPlan(name: "G", corners: [P2(0, 0), P2(4000, 0), P2(4000, 3000), P2(0, 3000)], closed: true)
    var base = KItem(kind: .base, wall: 0), sink = KItem(kind: .sink, wall: 0, offset: 700)
    base.width = 600; sink.width = 900
    plan.items = [base, sink]
    func change(_ edit: (inout KChoices) -> Void) -> [String] { var p = plan; var c = KChoices(); edit(&c); p.picks = c; return p.changes(since: plan) }
    expect("change: a colour cuts and drills nothing", change { $0.frontTone = .navy; $0.metal = .brass }.isEmpty, true)
    expect("change: a frame changes the cut list", change { $0.door = .framed }.contains { $0.contains("cut list") }, true)
    expect("change: a knob moves the handles' holes", change { $0.handle = .knob }.contains { $0.contains("handles' holes") }, true)
    expect("change: a 155° hinge has a shallower cup", change { $0.hinge = .wide }.contains { $0.contains("hinges' holes") }, true)
    expect("change: marble lowers nothing unsaid", change { $0.top = .whiteMarble }.contains { $0.contains("2 cm thinner") }, true)
    var p = plan; p.picks = KChoices(); p.picks?.use(KShopPart.known.first { $0.sku == "248645" }!)
    let list = p.cabinet(base)?.hardware.map(\.name) ?? []
    expect("maker: the shop's hinge is on the list, with no other maker's drilling", list.contains { $0.contains("Handy Home") && $0.contains("248645") } && !list.contains { $0.contains("Blum") } && KCabinet.cupCentre(half: false, style: p.cabinetStyle(for: base)) == nil, true)
    expect("maker: where it has none, Blum's stays", p.roomFinishing.hingePart(half: true).model == "Blum 71B3650", true)
    p.picks?.hinge = .wide
    expect("maker: and picking another kind of hinge puts it away", p.roomFinishing.hingePart(half: false).model == "Blum 71B7550", true)
    p.picks?.hinge = .soft
    p.picks?.hingePart?.measure(.centre, 22)
    expect("shop: a size taken from the part drills the door", KCabinet.cupCentre(half: false, style: p.cabinetStyle(for: base)) == 22 && p.picks?.hingePart?.missing.count == 5, true)
    expect("shop: a slip of the finger is not taken", p.picks?.hingePart?.measure(.centre, 220) == false && p.picks?.hingePart?.centre == 22, true)
    // Handles from a shop: found by number or in words, drawn at their own size and named on the list.
    expect("shop: by SKU, by model and in words, in both languages", KShopPart.find("137048", kind: .handle).count == 1 && KShopPart.find("Handy Home 3643", kind: .hinge).count == 1
           && KShopPart.find("jaladera negra", kind: .handle).count == 0 && KShopPart.find("black bar", kind: .handle).map(\.sku) == ["137039"] && KShopPart.find("barra gris oscuro", kind: .handle).map(\.sku) == ["137048"]
           && KShopPart.find("el 248645 por favor", kind: .hinge).count == 1 && KShopPart.find("para", kind: .hinge).isEmpty, true)
    var q = plan; q.picks = KChoices(); q.picks?.use(KShopPart.known[0])
    let hung = q.cabinet(base)
    expect("shop: the handle is on the list with its number and its day", hung?.hardware.contains { $0.name.contains("137048") && $0.name.contains("$88 el 31 dic 2026") && $0.name.contains("12.8 cm entre tornillos") } == true, true)
    var long = KShopPart(kind: .handle, name: "Jaladera barra dorada 224 mm"); long.sku = "1"; long.holes = 224; long.long = 280; long.out = 30
    long.readWords()
    q.picks?.use(long)
    expect("shop: an odd length is drawn as it is", q.cabinet(base)?.doors.first.flatMap { d in q.cabinet(base)?.grip(d) } == .bar(holes: 224, long: 280) && q.roomFinishing.metal.value == .brass, true)
    q.picks?.metal = .black
    expect("shop: another finish puts it away", q.roomFinishing.handlePart == nil && q.roomFinishing.barHoles.value == 128, true)
    var bare = KShopPart(kind: .handle, name: "Jaladera barra negra"); bare.sku = "2"; bare.readWords()
    q.picks = KChoices(); q.picks?.use(bare)
    expect("shop: with no size on the page the list says to measure", q.cabinet(base)?.hardware.contains { $0.name.contains("Medir en la pieza") } == true && bare.missing.map(\.rawValue) == ["holes", "long", "out"], true)
    expect("shop: what its page lacks is on the list before cutting", p.beforeCutting.contains { $0.es.contains("Medir en la pieza") && $0.es.contains("SKU 248645") && $0.es.contains("diámetro de la cazoleta") && !$0.es.contains("al centro de la cazoleta") } && !plan.beforeCutting.contains { $0.es.contains("Medir en la pieza") }, true)
    let saved = try? JSONDecoder().decode(KChoices.self, from: JSONEncoder().encode(p.picks))
    expect("shop: it is kept with the plan", saved == p.picks && saved?.hingePart?.measured == ["centre"], true)
    var slab = KShopPart(kind: .top, name: "Cubierta postformada mármol blanco 244 x 63 cm"); slab.sku = "3"; slab.readWords()
    q.picks = KChoices(); q.picks?.use(slab)
    expect("shop: a worktop is drawn like what it is and named on the sheet", q.roomFinishing.top.value == .whiteMarble && q.roomFinishing.rows(counters: true, style: q.cabinetStyle).contains { $0.what == "Cubierta" && $0.value.contains("SKU 3") }, true)
    expect("shop: prices and days read well", KShopPart.pesos(1234567) == "1,234,567" && KShopPart.pesos(88.5) == "88.50" && KShopPart.day("2027-01-02", spanish: false) == "Jan 2, 2027", true)

    // What a second pair of eyes found.
    var tops = KChoices(), thickSlab = slab
    thickSlab.measure(.thick, 40)
    tops.use(thickSlab)
    expect("review: a store's worktop brings its thickness", tops.topMM == 40 && tops.topPart != nil, true)
    tops.useTop(.blackGranite)
    expect("review: and takes it along when another is picked", tops.topMM == nil && tops.topPart == nil && tops.top == .blackGranite, true)
    tops.use(thickSlab); tops.use(slab)
    expect("review: also when the next one is from a store", tops.topMM == nil && tops.topPart == slab, true)

    var closet = KItem(kind: .closet, wall: 1, offset: 0)
    closet.width = 1800; closet.height = 2300; closet.depth = 600
    closet.build = KCabinetBuild(); closet.build?.sections = [.hanging, .drawers]
    func parts(_ it: KItem, _ p: KitchenPlan) -> [KHardware] { p.cabinet(it)?.hardware ?? [] }
    func sum(_ hw: [KHardware], _ start: String) -> Int { hw.filter { $0.name.hasPrefix(start) }.map(\.count).reduce(0, +) }
    var dressing = bRoom([closet])
    let hw = parts(closet, dressing), hinged = sum(hw, "Bisagra")
    expect("review: every hinge of a closet has its plate and screws", hinged >= 12 && sum(hw, "Placa") == hinged && sum(hw, "Tornillo para aglomerado") == 4 * hinged && hw.contains { $0.name.contains("71B7550") }, true)
    expect("review: and each of its boxes stands on its own feet", sum(hw, "Pata niveladora") == 8, true)
    expect("review: the sheet drills the doors over drawers for their own hinge", dressing.cabinetDefaults.contains { $0.contains("155°") && $0.contains("11.7 mm") } && !plan.cabinetDefaults.contains { $0.contains("155°") }, true)
    dressing.picks = KChoices(); dressing.picks?.handle = KHandleStyle.none
    let pushed = parts(closet, dressing)
    expect("review: with push to open the 155° one is left to choose", pushed.contains { $0.name.contains("155°") && $0.name.contains("70T7550.TL") } && sum(pushed, "Placa") == sum(pushed, "Bisagra"), true)
    var shallow = closet; shallow.depth = 290
    let flat = bRoom([shallow]).cabinet(shallow)
    expect("review: no room for drawers is said, not left as a hole", flat?.notes.contains { $0.hasPrefix("Sin cajones") } == true && flat?.panels.contains { $0.role == .innerFront } == false && flat?.doors.contains { $0.note.contains("155°") } == false
           && bRoom([shallow]).issues().contains { $0.text.contains("no room for drawers") }, true)
    var tv = KItem(kind: .media, wall: 1, offset: 0)
    tv.width = 900; tv.height = 450; tv.depth = 280; tv.build = KCabinetBuild(); tv.build?.sections = [.drawers]
    expect("review: nor in a shallow TV unit", bRoom([tv]).cabinet(tv).map { !$0.doors.isEmpty && $0.notes.contains { $0.hasPrefix("Sin cajones") } } ?? false, true)

    var maybe = KShopPart(kind: .hinge, name: "Bisagra de cazoleta"); maybe.sku = "9"; maybe.opens = 95
    q.picks = KChoices(); q.picks?.use(maybe)
    let words = q.cabinetDefaults.joined(separator: " ") + (q.roomFinishing.rows(counters: true, style: q.cabinetStyle).first { $0.what == "Bisagras" }?.value ?? "")
    expect("review: what a store does not say of its hinge is not said for it", words.contains("95°, cierre suave sin dato") && !words.contains("la recta, 110°") && KGuide.hinge(q.roomFinishing.hingePart(half: false), board: 16, door: 18, gap: 3).specs.contains { $0.what.en == "Closing" && $0.value == nil }, true)
    q.picks = KChoices(); q.picks?.use(bare)
    let unsure = KGuide.bar(q.roomFinishing.barPart, wide: 400, high: 700, door: 18)
    expect("review: a handle with no sizes is to be measured, not 12.8", unsure.specs[0].value == nil && unsure.specs[1].value == nil && unsure.steps[0].es.hasPrefix("Medir en la jaladera"), true)
    var huge = bare; huge.measure(.long, 900)
    q.picks = KChoices(); q.picks?.use(huge)
    expect("review: a front too small for it gets another handle on the list", q.cabinet(base)?.hardware.contains { $0.name.contains("SKU 2") } == false, true)
    var edited = bare, page = bare
    edited.metal = .brass; edited.measure(.out, 30); page.holes = 160
    let merged = page.keeping(edited, since: bare)
    expect("review: reading its page keeps what was set by hand", merged.metal == .brass && merged.out == 30 && merged.holes == 160 && merged.measured == ["out"], true)
    var typed = plan; typed.picks = KChoices(); typed.picks?.boxMM = 15; typed.picks?.metal = .black
    typed.put(typed.proposals()[0].look)
    expect("review: a look leaves the board typed for the workshop", typed.picks?.boxMM == 15 && typed.picks?.metal == nil, true)

    // The view of a look: nothing tall between the eye and what is made.
    var blocked = plan
    let front = blocked.footprint(base), mid = front.reduce(P2(0, 0), +) / Double(front.count), way = blocked.frame(base.wall ?? 0).normal
    let eye = mid + way * 2200
    expect("view: a clear one stays as it is", simd_distance(plan.clearView(of: mid, from: eye), eye) < 1 || plan.items.contains { $0.top > 1250 && $0.mount < 1500 }, true)
    var fridge = KItem(kind: .fridge, wall: nil, offset: 0)
    fridge.centre = mid + way * 1100
    fridge.width = 900; fridge.depth = 700; fridge.height = 1800
    blocked.items = [base, fridge]
    let round = blocked.clearView(of: mid, from: eye), ring = blocked.footprint(fridge)
    let seen = (1..<40).allSatisfy { !pointInside(round + (mid - round) * (Double($0) / 40), ring) }
    expect("view: it goes round a fridge in the way", simd_distance(round, eye) > 300 && abs(simd_distance(round, mid) - 2200) < 1 && seen, true)
    expect("drawers: as many as asked while they fit", KCabinet.drawerStack(KSize(700), gap: 3, count: 4)?.count == 4 && KCabinet.drawerStack(KSize(260), gap: 3, count: 4)?.count == 2 && KCabinet.drawerStack(KSize(260), gap: 3, count: nil) == nil, true)

    // What the store search answers, in the shape its server gives it.
    let said = Data("""
    {"items":[{"sku":"137039","match":"close","kind":"handle","name":"JALADERA BARRA METAL NEGRO MATE 128 MM PARA CAJON","brand":"RISH","model":"","priceMXN":91.5,"priceReadAt":"2027-01-01T02:10:00Z","lengthMM":190,"widthMM":12,"heightMM":190,"depthMM":32,"holeSpacingMM":128,"holeSpacingFrom":"page","loadKG":null,"openingDegrees":null,"softClose":null,"pieces":1,"colour":"Negro","material":"Metal","image":"https://cdn.homedepot.com.mx/productos/137039/137039-z.jpg","url":"https://www.homedepot.com.mx/p/x-137039","detailed":true},
    {"sku":"555","kind":"handle","name":"Jaladera 160 mm","brand":"","priceMXN":300,"priceReadAt":"2027-01-01T02:10:00Z","lengthMM":20,"heightMM":190,"holeSpacingMM":160,"holeSpacingFrom":"name","pieces":5,"colour":"Níquel","material":"Acero","image":"http://cdn.homedepot.com.mx/a.jpg","url":"https://homedepot.com.mx.evil.example/p/1","detailed":false},
    {"sku":"777","kind":"slide","name":"Corredera 45 cm"}],"exact":false,"note":""}
    """.utf8)
    let mexico = TimeZone(identifier: "America/Mexico_City")!
    let answer = KStoreAnswer(said, kind: .handle, zone: mexico)
    expect("store: only handles, with the day where the person is", answer?.parts.map(\.sku) == ["137039", "555"] && answer?.parts[0].readOn == "2026-12-31" && answer?.parts[0].metal == .black && answer?.parts[0].missing.isEmpty == true && answer?.parts[0].pieces == nil, true)
    let five = answer?.parts[1]
    expect("store: a length shorter than its holes is not taken, and a name is not a measurement", five?.long == 190 && five?.out == nil && five?.fromName == true && five?.pieces == 5 && five?.metal == .steel && five?.partial == true, true)
    expect("store: addresses that are not the store's are dropped", five?.url == "" && five?.image == "" && answer?.parts[0].url.isEmpty == false, true)
    let both = KShopPart.together(answer?.parts ?? [], KShopPart.find("barra", kind: .handle))
    expect("store: the same product comes once, with today's price and the app's own sizes", both.filter { $0.sku == "137039" }.count == 1 && both[0].price == 91.5 && both[0].name.contains("negro mate") && both.count == 4, true)
    expect("store: something else is said to be something else", KStoreAnswer(said, kind: .hinge)?.parts.isEmpty == true && KStoreAnswer(said, kind: .hinge)?.note.contains("not a hinge") == true && KStoreAnswer(Data("{}".utf8), kind: .hinge) == nil, true)
    if let five { q.picks = KChoices(); q.picks?.use(five) }
    expect("store: holes known from a name are to be confirmed", q.cabinet(base)?.hardware.contains { $0.name.contains("confirmar en la pieza") && $0.name.contains("paquete de 5") } == true, true)

    let open = plan.cabinet(base)?.parts(open: 0.94).count ?? 0, shut = plan.cabinet(base)?.parts(open: 0).count ?? 0
    expect("3D: an open door shows its two hinges", open - shut >= 8, true)
    expect("tops: stone and marble have notes for the joint and the sink", KTop.allCases.allSatisfy { $0.sheetNotes.count >= 2 && !$0.care.isEmpty } && KTop.whiteMarble.sheetNotes.contains { $0.contains("limón") }, true)
}

// MARK: measuring

for (text, mm) in [("283.9", 2839.0), ("283,9 cm", 2839), ("2.839m", 2839), (" 2839 mm", 2839), ("111 3/4 in", 2838.45), ("3/4\"", 19.05), ("12", 120)] {
    expectD("measure: \(text) is a length", KMeasureText.parse(text) ?? -1, mm)
}
expect("measure: words are not", ["", "abc", "1 2 3", "1/0", "-4", "12 5", "m"].allSatisfy { KMeasureText.parse($0) == nil }, true)

do {
    // A wall 2.84 m long, seen from 2 m in front of it and 1.5 m up.
    let eye = SIMD3(1.0, 1.5, 2.0), seen = KSeenWall(left: SIMD3(0, 0.01, 0), right: SIMD3(2.84, -0.01, 0))
    expectD("camera: the wall's length", seen?.length ?? 0, 2840)
    let spot = seen?.spot(from: eye, towards: SIMD3(1.5, 0.4, 0) - eye)
    expectD("camera: how far along a pipe is", spot?.along ?? 0, 1500)
    expectD("camera: and how far up", spot?.up ?? 0, 400)
    expect("camera: nothing behind the back or along the wall", seen?.spot(from: eye, towards: SIMD3(0, 0, 1)) == nil && seen?.spot(from: eye, towards: SIMD3(1, 0, 0)) == nil, true)
    expect("camera: from the side it says so", (seen?.spot(from: SIMD3(-2, 1, 0.5), towards: SIMD3(1.5, 0.4, 0) - SIMD3(-2, 1, 0.5))?.angle ?? 90) < KSeenWall.leastAngle, true)
    expect("camera: left and right the wrong way round are noticed", seen?.isSeenRightWay(from: eye) == true && KSeenWall(left: SIMD3(2.84, 0, 0), right: SIMD3(0, 0, 0))?.isSeenRightWay(from: eye) == false, true)
    expect("camera: two taps in one place are no wall", KSeenWall(left: SIMD3(0, 0, 0), right: SIMD3(0.1, 0, 0)) == nil, true)
    // A wall turned any way reads the same.
    let a = 0.7, turn = { (p: SIMD3<Double>) in SIMD3(p.x * cos(a) - p.z * sin(a) + 3, p.y - 1.2, p.x * sin(a) + p.z * cos(a) - 2) }
    let turned = KSeenWall(left: turn(SIMD3(0, 0, 0)), right: turn(SIMD3(2.84, 0, 0)))?.spot(from: turn(eye), towards: turn(SIMD3(2.2, 1.1, 0)) - turn(eye))
    expect("camera: whichever way the wall runs", abs((turned?.along ?? 0) - 2200) < 0.01 && abs((turned?.up ?? 0) - 1100) < 0.01, true)
    expectD("camera: stretched to the taped length", seen?.stretch(to: 2869) ?? 0, 2869.0 / 2840)
    expectD("camera: unless they can't be the same wall", seen?.stretch(to: 3500) ?? 0, 1)
    var hold = KSteady()
    for k in 0..<7 { hold.add(SIMD3(1, Double(k) * 0.001, 0)) }
    expect("camera: it waits until it has seen enough", hold.middle() == nil, true)
    hold.add(SIMD3(1, 0.007, 0))
    expectD("camera: then takes the middle", hold.middle()?.y ?? 0, 0.0035)
    hold.add(SIMD3(1.3, 0, 0))
    expect("camera: and not while the hand moves", hold.middle() == nil, true)
}

if let saved = bKitchen(), let sinkID = saved.items.first(where: { $0.kind == .sink })?.id, var plan = saved.widening(sinkID)?.plan,
   let corner = plan.items.first(where: { $0.corner != nil }) {
    func task(_ id: String) -> KMeasureTask? { plan.measureTasks.first { $0.id == id } }
    func left() -> [String] { plan.measureTasks.filter { $0.level == .cut && !$0.isDone }.map(\.id) }
    let all = ["wall-1", "wall-2", "square-2-1", "counter", "sizes-\(corner.id)", "service-water-\(sinkID)", "service-drain-\(sinkID)", "hole-\(sinkID)"]
    expect("guide: everything the sheet needs, and nothing done yet \(left())", left() == all, true)
    expect("guide: pipes and plugs of what was bought come after", plan.measureTasks.contains { $0.level == .place && $0.id.hasPrefix("service-gas") } && plan.measureTasks.contains { $0.level == .place && $0.id.hasPrefix("service-outlet") }, true)

    // The camera draws it and settles nothing.
    plan.record(.wall(1, .floor), 2900, by: .camera)
    expectD("guide: the wall is drawn as the camera saw it", plan.wallLength(1), 2900)
    expect("guide: and still has to be measured", !plan.isMeasured(wall: 1) && plan.typed[1] == nil && plan.beforeCutting.contains { $0.es.contains("Pared 2") && $0.es.contains("cámara") }, true)
    plan.record(.wall(1, .floor), 2841, by: .tape)
    expect("guide: one height is not enough", task("wall-1")?.isDone == false && plan.beforeCutting.contains { $0.es.contains("solo a una altura") }, true)
    plan.record(.wall(1, .counter), 2836, by: .laser)
    expectD("guide: the cabinets go by the shortest", plan.wallLength(1), 2836)
    expect("guide: now it is measured", task("wall-1")?.isDone == true && !plan.beforeCutting.contains { $0.es.hasPrefix("Pared 2") }, true)
    plan.record(.wall(1, .floor), 2900, by: .camera)
    expect("guide: the camera never takes the place of a tape", plan.measure(.wall(1, .floor))?.by == .tape && abs(plan.wallLength(1) - 2836) < 0.01, true)
    expect("guide: a few mm of lean are no news", plan.measuredProblems.isEmpty, true)
    plan.record(.wall(1, .floor), 2851, by: .tape)
    expect("guide: 1.5 cm are", plan.issues().contains { $0.text.contains("Wall 2 is 1.5 cm longer at one height") }, true)
    plan.record(.wall(1, .floor), 2841, by: .tape)
    plan.record(.wall(2, .floor), 2560, by: .tape); plan.record(.wall(2, .counter), 2560, by: .tape)

    plan.record(.square(2, 1), 1010, by: .tape)
    expectD("guide: the corner's angle from its diagonal", ((plan.measuredCorner(2, 1) ?? 0) * 10).rounded() / 10, 91.2)
    expect("guide: a corner out of square is told, with how much", plan.issues().contains { $0.text.contains("91.2°") && $0.text.contains("3.4 cm") } && plan.beforeCutting.contains { $0.es.contains("no está a escuadra") }, true)
    plan.record(.square(2, 1), 1001, by: .tape)
    expect("guide: 1 mm is square enough", plan.measuredProblems.isEmpty && !plan.beforeCutting.contains { $0.es.contains("scuadra") }, true)

    plan.record(.newService(.drain, sinkID, up: false), 1700, by: .camera)
    plan.record(.newService(.drain, sinkID, up: true), 150, by: .camera)
    expect("guide: one drain, where the camera saw it", plan.services.count == 1 && plan.services[0].offset == 1700 && plan.services[0].height == 150 && plan.services[0].serves == sinkID, true)
    expect("guide: it is behind the cabinet's rail, and it says so", plan.issues().contains { $0.text.contains("drain comes out 15 cm up") && $0.text.contains("rail") }, true)
    expect("guide: the sheet asks for a tape", plan.beforeCutting.contains { $0.es.contains("confirmar con cinta dónde sale el desagüe") }, true)
    if let d = plan.services.first?.id { plan.record(.service(d, up: false), 1712, by: .tape); plan.record(.service(d, up: true), 420, by: .tape) }
    plan.record(.newService(.water, sinkID, up: false), 1500, by: .tape); plan.record(.newService(.water, sinkID, up: true), 500, by: .tape)
    expect("guide: pipes in the open back are fine \(plan.measuredProblems.map(\.text))", plan.measuredProblems.isEmpty, true)
    plan.record(.newService(.water, sinkID, up: false), 1100, by: .tape)
    expect("guide: one beside the cabinet is not", plan.issues().contains { $0.text.contains("to the left of") && $0.text.contains("water") }, true)
    plan.record(.newService(.water, sinkID, up: false), 1500, by: .tape)

    plan.record(.counterHeight, 912, by: .hand); plan.record(.counterDepth, 610, by: .hand)
    expect("guide: one height for all of them", plan.items.filter { $0.kind.isCabinetry && $0.product == nil }.allSatisfy { $0.height == 912 && $0.depth == 610 }, true)
    plan.record(.size(corner.id, .curve), 80, by: .hand)
    plan.record(.hole(sinkID, across: true), 820, by: .tape)
    expect("guide: half a hole is not done", left() == ["hole-\(sinkID)"], true)
    plan.record(.hole(sinkID, across: false), 540, by: .tape)
    expect("guide: nothing is left \(left())", left().isEmpty, true)
    expect("guide: and the sheet only has the strip to cut on site, and the colors to choose \(plan.beforeCutting.map(\.es))", plan.beforeCutting.allSatisfy { $0.es.hasPrefix("Hueco de") || $0.es.hasPrefix("Por definir con el cliente") }, true)
    expect("guide: every board has its number", plan.items.compactMap { plan.cabinet($0) }.allSatisfy { $0.cutList.allSatisfy(\.known) }, true)
    expect("guide: the worktop has the hole's size", plan.worktopDrawing?.notes.contains { $0.text.contains("hueco 82 × 54 cm") && $0.known } ?? false, true)
    expect("guide: every origin is a tape, a laser or a hand", plan.origins.count >= 7 && plan.origins.allSatisfy { $0.by?.isExact == true }, true)
    let again = (try? JSONEncoder().encode(plan)).flatMap { try? JSONDecoder().decode(KitchenPlan.self, from: $0) }
    expect("guide: it survives saving", again?.measures?.map(\.what) == plan.measures?.map(\.what) && again?.services == plan.services && again?.measureTasks.allSatisfy { $0.level == .place || $0.isDone } == true, true)

    // A window with a cabinet under it.
    let window = KOpening(kind: .window, wall: 1, offset: 1300, width: 900, sill: 1000, height: 1000, scanned: true)
    plan.openings.append(window)
    expect("guide: a scanned window over a cabinet is measured too", left() == ["opening-\(window.id)"] && plan.beforeCutting.contains { $0.es.contains("la ventana") }, true)
    for (side, mm) in [(KOpeningSide.left, 1310.0), (.width, 905), (.sill, 1050), (.height, 1000)] { plan.record(.opening(window.id, side), mm, by: .tape) }
    expect("guide: then it is no scan any more", left().isEmpty && plan.openings[0].scanned == false && plan.openings[0].sill == 1050, true)

    // A wall typed as a whole, as before, counts as measured.
    var old = saved
    old.setLength(wall: 1, to: 2839)
    expect("guide: a length typed the old way counts", old.isMeasured(wall: 1), true)
} else {
    expect("guide: the saved kitchen is there", false, true)
}

// What can go wrong around a cabinet that grows, opens or is asked for something that does not fit.
func bRoom(_ items: [KItem], _ openings: [KOpening] = []) -> KitchenPlan {
    var plan = KitchenPlan(name: "R", corners: [kp(0, 0), kp(3000, 0), kp(3000, 2400), kp(0, 2400)], closed: true)
    plan.typed = [3000, 2400, 3000, 2400]
    plan.items = items
    plan.openings = openings
    return plan
}
func bWideSink(_ offset: Double, _ width: Double = 800, need: Double = 900) -> KItem {
    var sink = kitem(.sink, wall: 0, at: offset, width: width)
    sink.own = KOwnPiece(brand: "T", model: "Z", widthMM: 840, depthMM: 500, heightMM: 200, minBaseMM: need)
    return sink
}
do {
    // A cabinet, a doorway, the sink, a fridge: the cabinet past the doorway cannot give the sink its room.
    let sink = bWideSink(1200), donor = kitem(.base, wall: 0, at: 100, width: 500), fridge = kitem(.fridge, wall: 0, at: 2000, width: 1000)
    let door = KOpening(kind: .door, wall: 0, offset: 600, width: 600, sill: 0, height: 2000)
    let past = bRoom([donor, sink, fridge], [door]).widening(sink.id)
    expect("grow: never over a doorway: \(past?.offer ?? "none")", past != nil && past?.plan == nil && past?.offer.contains("is beside it") == true, true)
    // With 6 cm of wall before the doorway only those are free, which is not enough.
    var near = door; near.width = 540
    expect("grow: nor part of the way over one", bRoom([donor, sink, fridge], [near]).widening(sink.id)?.plan == nil, true)
    // A window over the worktop is no obstacle.
    let window = KOpening(kind: .window, wall: 0, offset: 600, width: 600, sill: 1000, height: 900)
    var beside = donor; beside.offset = 600; beside.width = 600
    expect("grow: a window above the worktop does not matter", bRoom([beside, sink, fridge], [window]).widening(sink.id)?.cabinet.to == 900, true)

    // A fridge on the next wall stands 65 cm out from it, over the end of this one.
    let atEnd = bWideSink(1500)
    var tall = kitem(.fridge, wall: 1, at: 0, width: 900); tall.depth = 650
    let left = kitem(.fridge, wall: 0, at: 700, width: 800)
    let round = bRoom([left, atEnd, tall]).widening(atEnd.id)
    expect("grow: not into a fridge on the next wall: \(round?.offer ?? "none")", round != nil && round?.plan == nil, true)
    // With room at its left it goes there, and nothing overlaps.
    let other = bRoom([atEnd, tall]).widening(atEnd.id)
    expect("grow: it goes the other way when it can", other?.cabinet.to == 900 && other?.plan.map { p in !p.overlap(p.items[0], p.items[1]) && p.items[0].offset + p.items[0].width <= 2350.01 } == true, true)
    // An island in front of the free wall.
    var island = KItem(kind: .island, wall: nil)
    island.width = 600; island.depth = 600; island.centre = kp(2700, 500)
    let blocked = bRoom([left, atEnd, island]).widening(atEnd.id)
    expect("grow: nor into an island", blocked?.plan.map { p in !p.overlap(p.items[1], p.items[2]) } ?? true, true)
}
do {
    // Three doors leave an upright board one bowl of 1 m would meet.
    var sink = kitem(.sink, wall: 0, at: 0, width: 1200)
    var piece = KOwnPiece(brand: "T", model: "Z", widthMM: 1100, depthMM: 500, heightMM: 200, minBaseMM: 0)
    var look = KLook(); look.bowls = [KBowl(x: 40, front: 60, width: 1020, depth: 360, deep: 200)]
    piece.look = look
    sink.own = piece
    sink.build = KCabinetBuild(front: nil, doors: 3, shelves: nil)
    let clash = sink.sinkClash(KCabinetStyle())
    expect("sink: a bowl that meets the board between the doors is said: \(clash?.en ?? "none")", clash?.en.contains("upright board") == true, true)
    expect("sink: on the sheet too", bRoom([sink]).beforeCutting.contains { $0.es.contains("división entre las puertas") }, true)
    sink.build = nil
    expect("sink: with two doors there is no such board \(sink.sinkClash(KCabinetStyle())?.en ?? "")", sink.sinkClash(KCabinetStyle()) == nil, true)
    // A worktop of no thickness does not take the sink away.
    var plan = bRoom([sink]); var flat = KCabinetStyle(); flat.worktop = 0; plan.cabinets = flat
    expect("sink: it is drawn with a worktop of no thickness", plan.cabinetParts(sink)?.contains { $0.skin == .steel } ?? false, true)
}
do {
    // Too shallow for any slide: doors, and a word about it. Never a front with nothing behind it.
    for front in [KFront.drawers, .drawerDoor] {
        var it = KItem(kind: .base, wall: 0)
        it.width = 600; it.depth = 270
        it.build = KCabinetBuild(front: front)
        let c = KCabinet.plain(it, style: KCabinetStyle())
        expect("drawers: \(front.rawValue) too shallow for a slide becomes doors", c.map { boards($0, .drawerFront).isEmpty && !$0.doors.isEmpty && boards($0, .shelf).count == 1 && boardFaults($0).isEmpty && $0.notes.contains { $0.contains("Sin cajones") } } ?? false, true)
        expect("drawers: and Checks says so", bRoom([it]).issues().contains { $0.text.contains("no room for drawers") }, true)
        it.depth = 600
        expect("drawers: \(front.rawValue) with room keeps them", bRoom([it]).cabinet(it).map { !boards($0, .drawerBox).isEmpty && !$0.notes.contains { $0.contains("Sin cajones") } } ?? false, true)
    }
    // Open means open, also round a corner.
    let open = KCabinet.cornered(bCorner(1200, 600, 1200, 600, radius: nil, curved: false, front: .open), style: KCabinetStyle())
    expect("corner cabinet: open has no front at all", open.map { c in !c.panels.contains { $0.role.isFront } && boards(c, .shelf).count == 1 } ?? false, true)
    let bent = KCabinet.cornered(bCorner(1200, 600, 1200, 600, radius: 200, front: .open), style: KCabinetStyle())
    expect("corner cabinet: nor with a curve", bent.map { c in !c.panels.contains { $0.role.isFront } && !c.notes.contains { $0.contains("panel curvo") } } ?? false, true)
    let shut = KCabinet.cornered(bCorner(700, 600, 700, 600, radius: nil, curved: false), style: KCabinetStyle())
    expect("corner cabinet: one too narrow for a door is still closed", shut.map { boards($0, .strip).count == 2 } ?? false, true)
}
do {
    // A curved door turns out into the room: past a fridge that stands far out it cannot.
    var corner = bCorner(900, 600, 900, 600, radius: 300)
    corner.offset = 0
    let alone = bRoom([corner])
    guard let c = alone.cabinet(corner), let door = c.doors.first else { print("FAIL curved door: none"); exit(1) }
    expectD("curved door: opens all the way with nothing beside it", alone.opens(door, of: c, corner), 90)
    var fridge = kitem(.fridge, wall: 3, at: 700, width: 800); fridge.depth = 1000
    let tight = bRoom([corner, fridge])
    let got = tight.opens(door, of: c, corner)
    expect("curved door: stops at a fridge beside it, at \(got)°", got < 80, true)
    expect("curved door: and Checks says what to do", tight.issues().contains { $0.text.contains("make the curve smaller") }, true)
}
do {
    // Split in two, each part keeps the sizes that were measured on it and no others.
    var it = bCorner(1600, 600, 900, 600, radius: nil)
    it.given = [.sideAlong, .height]
    let two = bRoom([it]).splitCorner(it)
    expect("split: a measured length stays with its own part", two.count == 2 && Set(two[0].given ?? []) == [.height] && Set(two[1].given ?? []) == [.along, .height], true)

    // Three centimetres between two cabinets that stand 10 cm off the wall.
    var a = kitem(.base, wall: 0, at: 0, width: 600), b = kitem(.base, wall: 0, at: 630, width: 600)
    a.gap = 100; b.gap = 100
    let gap = bRoom([a, b]).gaps.first
    expect("gap: its strip stands where the cabinets' fronts are", gap?.out == 100 && gap?.depth == a.depth && gap?.worktop == true, true)
    let high = [kitem(.tall, wall: 0, at: 0, width: 600), kitem(.tall, wall: 0, at: 630, width: 600)]
    expect("gap: between two tall ones there is no worktop", bRoom(high).gaps.first.map { !$0.worktop && $0.height == high[0].height } ?? false, true)
    expect("gap: and nothing says there is", bRoom(high).issues().contains { $0.text.contains("The worktop runs over it") }, false)
    expect("gap: the strip there is the whole height", bRoom(high).beforeCutting.contains { $0.es.contains("de \(tallerCm(high[0].height - 103)) cm de alto") }, true)

    // The worktop beside a sink reaches the sink, over the strip too.
    let sink = kitem(.sink, wall: 0, at: 630, width: 800)
    expectD("landing: counted to the sink's own edge", bRoom([kitem(.base, wall: 0, at: 0, width: 600), sink]).landing(for: sink).left, 630)
    expectD("landing: not over an open gap", bRoom([kitem(.base, wall: 0, at: 0, width: 500), sink]).landing(for: sink).left, 0)

    // One height for all, one depth for those on a wall.
    var island = KItem(kind: .island, wall: nil); island.depth = 900
    var all = bRoom([a, island])
    all.setFloorCabinets(height: 870, depth: 580)
    expect("floor cabinets: an island takes the height and keeps its depth", all.items.map(\.height) == [870, 870] && all.items.map(\.depth) == [580, 900], true)
    expect("floor cabinets: a room without any says so", bRoom(high).hasFloorCabinets, false)
    var past = KCabinetStyle(); past.kickHeight = 300
    expect("style: what is past the limit is said: \(past.limited)", past.limited == ["Toe kick height: the sheet uses 25 cm, not 30 cm. That is the most it can be."] && KCabinetStyle().limited.isEmpty, true)
}

// What was measured holds for what it was measured on, and for nothing else.
do {
    func has(_ p: KitchenPlan, _ id: String) -> KMeasureTask? { p.measureTasks.first { $0.id == id } }
    var sink = bWideSink(1200, 900)
    sink.own?.model = "A"
    var plan = bRoom([sink])
    plan.record(.hole(sink.id, across: true), 820, by: .tape); plan.record(.hole(sink.id, across: false), 480, by: .tape)
    expect("taken: a hole is that sink's", has(plan, "hole-\(sink.id)")?.isDone == true, true)
    var other = plan; other.items[0].own?.model = "B"; other.items[0].own?.widthMM = 780
    expect("taken: another sink in its place has none yet", has(other, "hole-\(sink.id)")?.isDone == false && other.beforeCutting.contains { $0.es.contains("plantilla") }
           && other.worktopDrawing?.notes.contains { $0.text.contains("POR MEDIR") } == true, true)

    // A tape is right where the wall is drawn too short.
    plan.record(.newService(.drain, sink.id, up: false), 3040, by: .tape); plan.record(.newService(.drain, sink.id, up: true), 400, by: .laser)
    expect("taken: a taped pipe is never cut down to the drawn wall", plan.services.first?.offset == 3040 && plan.origins.contains { $0.es.contains("Desagüe") && $0.value.hasPrefix("304 cm") && $0.by?.isExact == true }, true)
    plan.record(.newService(.drain, sink.id, up: false), 1600, by: .tape)
    guard let drain = plan.services.first?.id else { print("FAIL taken: no drain"); exit(1) }
    var turned = plan; turned.services[0].wall = 2
    expect("taken: on another wall nobody measured it", turned.measure(.service(drain, up: false)) == nil && turned.origins.contains { $0.es.contains("Desagüe") && $0.by == nil }, true)
    var moved = plan; moved.items[0].wall = 2
    expect("taken: a sink moved to another wall has to have its drain measured there", has(moved, "service-drain-\(sink.id)")?.isDone == false && moved.issues().contains { $0.text.contains("was measured on wall 1") }
           && moved.beforeCutting.contains { $0.es.contains("se midió en la pared 1") }, true)
    moved.record(.newService(.drain, sink.id, up: false), 900, by: .tape); moved.record(.newService(.drain, sink.id, up: true), 400, by: .tape)
    expect("taken: and then it has one drain, there", moved.services.count == 1 && moved.services[0].wall == 2 && has(moved, "service-drain-\(sink.id)")?.isDone == true, true)
    // Deleted and put back: its pipes are found again, not asked for twice.
    var back = plan; var fresh = sink; fresh.id = UUID(); back.items = [fresh]
    expect("taken: a new sink in the same place finds the pipes", back.service(.drain, for: fresh)?.id == drain, true)

    // One outlet for three: it is the nearest one's, and the others get their own.
    let stove = kitem(.stove, wall: 0, at: 0, width: 760), fridge = kitem(.fridge, wall: 0, at: 900, width: 900)
    var plugs = bRoom([stove, fridge])
    plugs.services = [KService(kind: .outlet, wall: 0, offset: 500, height: 300)]
    plugs.record(.newService(.outlet, fridge.id, up: false), 1400, by: .camera); plugs.record(.newService(.outlet, fridge.id, up: true), 1100, by: .camera)
    plugs.record(.newService(.outlet, stove.id, up: false), 420, by: .camera); plugs.record(.newService(.outlet, stove.id, up: true), 300, by: .camera)
    expect("taken: one outlet never stands for two things \(plugs.services.map(\.offset))", plugs.services.count == 2 && plugs.service(.outlet, for: stove)?.offset == 420 && plugs.service(.outlet, for: fridge)?.offset == 1400, true)

    // Usual sizes of a window, a door or a ceiling are nobody's measurements.
    var base = kitem(.base, wall: 0, at: 900, width: 900); base.settle(.along)
    let window = KOpening(kind: .window, wall: 0, offset: 1000, width: 1000, sill: 1000, height: 1000)
    var room = bRoom([base, kitem(.tall, wall: 0, at: 0, width: 600)], [window])
    expect("taken: a usual window is not a typed one", has(room, "opening-\(window.id)")?.isDone == false && room.beforeCutting.contains { $0.es.contains("la ventana") } && room.origins.contains { $0.es.hasPrefix("Ventana") && $0.by == nil }, true)
    for (side, mm) in [(KOpeningSide.left, 1000.0), (.width, 1000), (.sill, 1000), (.height, 1000)] { room.record(.opening(window.id, side), mm, by: .tape) }
    expect("taken: the same numbers from a tape are", has(room, "opening-\(window.id)")?.isDone == true && !room.beforeCutting.contains { $0.es.contains("la ventana") }, true)
    room.openings[0].offset = 1200
    expect("taken: until it is moved", has(room, "opening-\(window.id)")?.isDone == true, false)
    expect("taken: a ceiling nobody gave is asked for", has(room, "ceiling")?.isDone == false && room.beforeCutting.contains { $0.es.contains("techo") }, true)
    room.record(.ceiling, 2430, by: .laser)
    expect("taken: and then it is known", has(room, "ceiling")?.isDone == true && !room.beforeCutting.contains { $0.es.contains("techo") }, true)
    let tall = room.items[1]
    expect("taken: a tall cabinet's usual sizes are asked for", has(room, "sizes-\(tall.id)")?.parts.filter { !$0.isDone }.map(\.what) == [.size(tall.id, .depth), .size(tall.id, .height)], true)
    room.record(.size(tall.id, .depth), 580, by: .hand); room.record(.size(tall.id, .height), 2100, by: .hand)
    expect("taken: and stay on the list, done", has(room, "sizes-\(tall.id)")?.isDone == true && !room.beforeCutting.contains { $0.es.contains("usual sin confirmar") && $0.es.contains(tall.title) }, true)

    // The camera's length of a wall gives way to taped ones.
    var closed = bRoom([base]); closed.typed = [nil, 2400, 3000, 2400]
    closed.record(.wall(0, .floor), 3060, by: .camera)
    expect("taken: a camera length never bends taped walls, closed to \(closed.closureGap)", closed.closureGap < 1 && (closed.typed.first ?? nil) == nil, true)

    // A quarter of a degree is nothing on a short run, and 18 mm on a long one.
    plan.record(.square(0, 1), 1003, by: .tape)
    expect("taken: a corner is judged by what it does at the end", plan.outOfSquare(0, 1, over: 2839).map { $0.off > 15 && $0.off < 20 } == true && plan.outOfSquare(1, 0, over: 700) == nil, true)
    // One height taped says nothing about the other.
    plan.source = "scan"; plan.typed = [nil, nil, nil, nil]
    plan.record(.wall(0, .floor), 2990, by: .tape)
    expect("taken: one height's tape is not the other's scan", has(plan, "wall-0")?.parts.last.map { $0.now == nil && $0.by == nil } ?? false, true)
}

// Too low, too thin, off the floor, at the edge of the room.
do {
    var low = KItem(kind: .base, wall: 0); low.height = 400
    for front in [KFront.drawers, .drawerDoor] {
        low.build = KCabinetBuild(front: front)
        let c = KCabinet.plain(low, style: KCabinetStyle())
        expect("drawers: \(front.rawValue) too low for the stack becomes doors", c.map { boards($0, .drawerFront).isEmpty && !$0.doors.isEmpty && $0.notes.contains { $0.contains("Sin cajones") } } ?? false, true)
    }
    var turn = bCorner(2400, 600, 2000, 600, radius: 90, front: .drawers); turn.height = 400
    expect("corner cabinet: the same there", KCabinet.cornered(turn, style: KCabinetStyle()).map { boards($0, .drawerFront).isEmpty && !$0.doors.isEmpty && $0.notes.contains { $0.contains("Sin cajones") } } ?? false, true)
    for left in [true, false] {
        let it = bCorner(1200, 600, 1200, 600, radius: nil, curved: false, left: left, front: .open)
        guard let c = KCabinet.cornered(it, style: KCabinetStyle()) else { expect("corner cabinet: open is built", false, true); continue }
        for arm in 0..<2 {
            let reach = Set(c.sideDrawing(arm).shapes.filter { $0.look == .cut }.compactMap { $0.points.map(\.x).max() })
            expect("corner cabinet: open, its section goes as deep as its boards \(reach.sorted())", reach.contains(600) && reach.contains(580) && !reach.contains(518), true)
        }
    }

    var thin = KCabinetStyle(); thin.front = 12
    let door = KCabinet.plain(KItem(kind: .base, wall: 0), style: thin)
    expect("hinges: none is named for a door their cup would go through", door?.hardware.contains { $0.name.contains("Blum") } == false && door?.hardware.first?.name.contains("POR ELEGIR") == true && door?.hardware.first?.count == 2, true)
    var room = bRoom([kitem(.base, wall: 0, at: 0, width: 600)]); room.cabinets = thin
    expect("hinges: nor a hole", room.cabinetDefaults.contains { $0.contains("Barrenos") } == false && room.cabinetDefaults.contains { $0.contains("barrenar según su propia hoja") }, true)
    room.cabinets = nil
    expect("hinges: on a usual door both are", room.cabinetDefaults.contains { $0.contains("71B3550") } && room.cabinetDefaults.contains { $0.contains("21 mm") && $0.contains("22.5 mm") }, true)

    var a = kitem(.base, wall: 0, at: 0, width: 600), b = kitem(.base, wall: 0, at: 630, width: 600)
    a.mount = 100; b.mount = 100
    let gap = bRoom([a, b]).gaps.first
    expect("gap: off the floor as its neighbours are", gap?.bottom == 100 && gap?.height == a.height, true)

    var free = bWideSink(0, 800, need: 1200); free.wall = nil; free.centre = kp(2500, 1200)
    let out = bRoom([free]).widening(free.id)
    expect("grow: one that stands free stays in the room: \(out?.offer ?? "none")", out != nil && out?.plan == nil, true)
    free.centre = kp(1500, 1200)
    expect("grow: and grows where there is room", bRoom([free]).widening(free.id)?.plan?.items.first?.width == 1200, true)

    var long = kitem(.base, wall: 0, at: 0, width: 1600), short = kitem(.base, wall: 3, at: 1500, width: 900)
    long.settle(.depth); short.settle(.along)
    var joined = bRoom([long, short])
    let did = joined.joinCorner(long.id)
    let whole = joined.items.first
    expect("join: what was given on either part stays given \(whole?.given ?? [])", did && whole?.given.map(Set.init) == [.depth, .sideAlong], true)
    expect("join: and goes back with it", whole.map { joined.splitCorner($0).map { Set($0.given ?? []) } } == [[.depth], [.along]], true)

    var gone = bRoom([low]); gone.items[0].height = 300
    expect("style: its settings stay while nothing can be built", gone.cabinet(gone.items[0]) == nil && gone.hasMadeToMeasure, true)
}

// Every hinge has its plate and its screws, and a handle both its lengths.
if let plan = bKitchen().flatMap({ p in p.items.first { $0.kind == .sink }.flatMap { p.widening($0.id)?.plan } }) {
    let all = plan.items.compactMap { plan.cabinet($0) }.flatMap(\.hardware)
    func count(_ part: String) -> Int { all.filter { $0.name.contains(part) }.map(\.count).reduce(0, +) }
    let counted: [Int] = [count("71B3550"), count("71B3650"), count("173H7100"), count("3.5 × 15"), count("Jaladera")]
    expect("hardware: 6 and 4 hinges, 10 plates, 40 screws, 5 handles \(counted)", counted == [6, 4, 10, 40, 5], true)
    expect("hardware: the handle's holes and its length", all.contains { $0.name.contains("12.8 cm entre barrenos, 19 cm de largo") } && plan.cabinetDefaults.contains { $0.contains("barrenos a 9.1 y 21.9 cm") }, true)
    var wide = plan; var style = KCabinetStyle(); style.board = 18; wide.cabinets = style
    let other: [KHardware] = wide.items.compactMap { wide.cabinet($0) }.flatMap(\.hardware)
    let plates: Int = other.filter { $0.name.hasPrefix("Placa") }.map(\.count).reduce(0, +), hinges: Int = other.filter { $0.name.hasPrefix("Bisagra") }.map(\.count).reduce(0, +)
    expect("hardware: every hinge has a plate, or says one is to be chosen", plates == hinges && hinges == 10, true)
}

// MARK: wall cabinets placed and sized by finger

/// A 4 m wall with a 90.8 cm fridge on it, 1 m from its left end, in a closed room 2.4 m high.
func wRoom(_ items: [KItem] = [], ceiling: Double = 2400) -> KitchenPlan {
    var plan = KitchenPlan(name: "W", corners: [kp(0, 0), kp(4000, 0), kp(4000, 3000), kp(0, 3000)], closed: true)
    plan.ceiling = ceiling
    plan.items = items
    return plan
}
func wFridge(at offset: Double = 1000, gap: Double = 50) -> KItem {
    var it = KItem(owned: own("GM28LIP"), wall: 0)
    it.offset = offset
    it.gap = gap
    return it
}
func wHung(_ offset: Double, _ mount: Double, _ width: Double, _ height: Double, _ depth: Double = 350) -> KItem {
    var it = KItem(kind: .wallCabinet, wall: 0, offset: offset)
    it.mount = mount; it.width = width; it.height = height; it.depth = depth
    return it
}
func wWarns(_ plan: KitchenPlan, _ words: String) -> Bool { plan.issues().contains { $0.level != .note && $0.text.contains(words) } }
let wFree = KFeel(step: 10, reach: 0), wFeel = KFeel(step: 10, reach: 30)

do {
    let it = wHung(2500, 1500, 600, 700), plan = wRoom([it])
    // One finger.
    var got = plan.carried(it, by: kp(123, -234), feel: wFree).item
    expect("carry: goes with the finger, to whole centimetres", got.offset == 2620 && got.mount == 1270, true)
    expect("carry: its size stays", got.width == 600 && got.height == 700 && got.depth == 350, true)
    expect("carry: its place is by eye now, its size is not", got.drawnSpot == [.along, .up] && got.drawn == nil, true)
    got = plan.carried(it, by: kp(-490, 0), feel: wFree).item
    expect("carry: straight along leaves its height alone", got.mount == 1500 && got.drawnSpot == [.along], true)
    got = plan.carried(it, by: kp(900, 400), feel: wFree).item
    expect("carry: past the wall's end and the ceiling it is not stopped", got.offset == 3400 && got.mount == 1900, true)
    expect("carry: it is said instead", { var p = plan; p.items[0] = plan.carried(it, by: kp(1000, 400), feel: wFree).item; let i = p.issues().filter { $0.level == .error }.map(\.text); return i.contains { $0.contains("10 cm past the right end of wall 1") } && i.contains { $0.contains("20 cm taller than the ceiling") } }(), true)
    expectD("carry: never under the floor", plan.carried(it, by: kp(0, -5000), feel: wFeel).item.mount, 0)
    // Catching on lines.
    var held = plan.carried(it, by: kp(885, 0), feel: wFeel)
    expect("catch: its right edge on the wall's end", held.item.offset == 3400 && held.catches.map(\.what) == ["the right end of the wall"], true)
    held = plan.carried(it, by: kp(0, 220), feel: wFeel)
    expect("catch: its top on the ceiling", held.item.top == 2400 && held.catches == [KCatch(way: .level, at: 2400, what: "the ceiling")], true)
    expect("catch: nothing when the magnet is off", plan.carried(it, by: kp(885, 220), feel: wFree).catches.isEmpty, true)
    // What stands on the floor keeps to it.
    let low = kitem(.base, wall: 0, at: 100, width: 600)
    expect("carry: a floor cabinet does not lift off", wRoom([low]).carried(low, by: kp(50, 300), feel: wFree).item.mount == 0, true)
    let round = wRoom([low]).stretched(low, bottom: 100, top: 100, feel: wFree).item
    expect("stretch: and grows from the floor", round.mount == 0 && round.height == 1000, true)
}

do {
    let it = wHung(2000, 1500, 600, 600), plan = wRoom([it])
    /// Two fingers put down at `a` and `b` that end at `c` and `d`.
    func pinch(_ a: P2, _ b: P2, _ c: P2, _ d: P2, _ feel: KFeel = wFree) -> KItem { plan.pinched(it, from: (a, b), to: (c, d), feel: feel).item }
    var got = pinch(kp(2100, 1800), kp(2500, 1810), kp(1950, 1800), kp(2700, 1950))
    expect("pinch: side by side, each finger takes its own edge", got.offset == 1850 && got.width == 950, true)
    expect("pinch: and the height stays, though a finger slipped up", got.mount == 1500 && got.height == 600, true)
    expect("pinch: the same with the fingers the other way round", pinch(kp(2500, 1810), kp(2100, 1800), kp(2700, 1950), kp(1950, 1800)) == got, true)
    got = pinch(kp(2300, 1600), kp(2310, 2000), kp(2300, 1500), kp(2400, 2100))
    expect("pinch: one over the other changes the height alone", got.offset == 2000 && got.width == 600 && got.mount == 1400 && got.height == 800, true)
    got = pinch(kp(2100, 1600), kp(2500, 2000), kp(2000, 1500), kp(2650, 2150))
    expect("pinch: slanted changes both", got.offset == 1900 && got.width == 850 && got.mount == 1400 && got.height == 850, true)
    got = pinch(kp(2100, 1800), kp(2500, 1800), kp(2100, 1800), kp(2700, 1800))
    expect("pinch: a finger that stays keeps its edge", got.offset == 2000 && got.width == 800, true)
    got = pinch(kp(2000, 1800), kp(2600, 1800), kp(2200, 1800), kp(2400, 1800))
    expect("pinch: closing makes it smaller", got.offset == 2200 && got.width == 200, true)
    got = pinch(kp(2000, 1800), kp(2600, 1800), kp(2700, 1800), kp(1900, 1800))
    expect("pinch: fingers that cross leave the least, not a cabinet inside out", got.width == KitchenPlan.smallestDrawn && got.height == 600, true)
    expect("pinch: any size that is chosen is kept", pinch(kp(2100, 1800), kp(2500, 1800), kp(100, 1800), kp(4700, 1800)).width == 4800, true)
    expect("pinch: what was set by eye says so", got.drawn == [.along] && got.given == nil, true)
    let deep = plan.pinchedDepth(it, from: (kp(0, 0), kp(300, 400)), to: (kp(0, 0), kp(420, 560)), feel: wFree).item
    expect("pinch: for the depth, as far as the fingers opened", deep.depth == 550 && deep.width == 600 && deep.drawn == [.depth], true)
    // Handles.
    expect("handle: the left edge", { let g = plan.pulled(it, .left, by: kp(-104, 50), feel: wFree).item; return g.offset == 1900 && g.width == 700 && g.height == 600 }(), true)
    expect("handle: the underside", { let g = plan.pulled(it, .bottom, by: kp(7, 96), feel: wFree).item; return g.mount == 1600 && g.height == 500 && g.top == 2100 }(), true)
    expect("handle: the front, out into the room", plan.deepened(it, by: 148, feel: wFree).item.depth == 500, true)
    // A size of 90.8 cm cannot be reached by whole centimetres, and an edge that stays put keeps its place to the millimetre.
    var odd = it; odd.offset = 2000.4; odd.width = 611.3
    expect("handle: the other edge stays to the millimetre", { let g = wRoom([odd]).pulled(odd, .left, by: kp(-33, 0), feel: wFree).item; return abs(g.offset + g.width - 2611.7) < 1e-9 && g.width == 640 }(), true)
    var bought = it; bought.kind = .hood; bought.own = KOwnPiece()
    expect("handle: what was bought keeps its size", wRoom([bought]).pulled(bought, .right, by: kp(200, 0), feel: wFree).item == bought, true)
    let inches = KFeel(step: KLengthUnit.inches.step, reach: 0)
    expectD("handle: in inches it counts quarters", plan.pulled(it, .right, by: kp(50, 0), feel: inches).item.width, 102 * 6.35)
}

// Units: what is shown, and what may be typed.
do {
    let i = KLengthUnit.inches, c = KLengthUnit.cm
    let said: [String] = [i.text(908.05), i.text(600), i.text(609.6), i.text(12.7), i.text(0), i.text(605), c.text(908), c.text(600)]
    expect("units: as a tape has them \(said)", said == ["35 3/4 in", "23 5/8 in", "24 in", "1/2 in", "0 in", "≈ 23 7/8 in", "90.8 cm", "60 cm"], true)
    let typed: [Double?] = [i.parse("35 3/4"), i.parse("36"), i.parse("60 cm"), c.parse("60"), c.parse("23 5/8 in"), c.parse("90,8"), c.parse("600mm"), i.parse("36\""), c.parse("wide"), i.parse("")]
    let want: [Double?] = [908.05, 914.4, 600, 600, 600.075, 908, 600, 914.4, nil, nil]
    func same(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a - b) < 0.001
    }
    expect("units: typed \(typed)", zip(typed, want).allSatisfy { same($0.0, $0.1) }, true)
    for mm in [908.05, 600, 457.2, 1830, 33.3, 6.35, 571.5] {
        let again: Double = c.parse(c.field(mm)) ?? 0, inches: Double = i.parse(i.field(mm)) ?? 0
        expect("units: a size shown to be typed again is the same \(c.field(mm)) \(i.field(mm))", abs(again - mm) < 0.06 && abs(inches - mm) < 0.06, true)
    }
}

// Typed to the millimetre, and who stays where.
do {
    let fridge = wFridge(), it = { () -> KItem in var i = wHung(1000, 1822, 900, 500); i.draw([.along, .height]); i.drawSpot([.along, .up]); return i }()
    var plan = wRoom([fridge, it])
    plan.setExactly(.width, 908, on: it.id)
    expect("typed: exact, from its left edge", plan.items[1].width == 908 && plan.items[1].offset == 1000, true)
    expect("typed: and no longer by eye", plan.items[1].drawn == [.height] && plan.items[1].given == [.along], true)
    var right = wHung(3350, 1700, 650, 700)
    right.draw([.along]); right.drawSpot([.along, .up])
    plan = wRoom([right])
    plan.setExactly(.width, 437.5, on: right.id)
    expect("typed: against the wall's end it stays there", plan.items[0].offset + plan.items[0].width == 4000, true)
    expect("typed: and says so beforehand", plan.growsBack(plan.items[0], .width) && plan.growsBack(plan.items[0], .height), true)
    plan.setExactly(.height, 612.5, on: right.id)
    expect("typed: under the ceiling it stays under the ceiling", plan.items[0].top == 2400 && plan.items[0].height == 612.5, true)
    plan.putExactly(.up, 1501.5, on: right.id)
    expect("typed: how high it hangs", plan.items[0].mount == 1501.5, true)
    plan.setExactly(.width, 0, on: right.id)
    plan.setExactly(.width, Double.nan, on: right.id)
    expect("typed: nothing and no number change nothing", plan.items[0].width == 437.5, true)
    plan.items[0].draw([.depth]); plan.items[0].drawSpot([.along])
    plan.items[0].confirmDrawn()
    expect("typed: confirmed, nothing is by eye", plan.items[0].drawn == nil && plan.items[0].drawnSpot == nil && Set(plan.items[0].given ?? []) == [.along, .depth, .height], true)
}

// Faults a review found: what was typed moving by itself, and a finger that only slips.
do {
    var plan = wRoom([wFridge()])
    if let a = plan.cabinetAbove(plan.items[0]) { plan.items.append(a) }
    if let b = plan.cabinetBeside(plan.items[0], atLeft: true) { plan.items.append(b) }
    plan.setExactly(.height, 500, on: plan.items[1].id)
    expect("typed: over the fridge its underside stays, though its neighbour's top is as high", plan.items[1].mount == 1830 && plan.items[1].height == 500, true)
    let under = kitem(.base, wall: 0, at: 2000, width: 600)
    plan = wRoom([under, wHung(2000, 1500, 600, 700)])
    plan.items[1].drawSpot([.along])
    plan.setExactly(.width, 500, on: plan.items[1].id)
    expect("typed: what stands below is not beside it", plan.items[1].offset == 2000, true)
    plan = wRoom([wHung(3400, 1500, 600, 700)])
    plan.setExactly(.width, 500, on: plan.items[0].id)
    expect("typed: a place nobody set by finger stays", plan.items[0].offset == 3400, true)

    var it = wHung(1237, 1453, 908, 553)
    it.given = [.along, .height]
    let slips = KFeel(step: 10, reach: 30, still: 37)
    plan = wRoom([it])
    expect("slip: up, and a little to the side", { let g = plan.carried(it, by: kp(20, 237), feel: slips).item; return g.offset == 1237 && g.mount == 1650 && g.drawnSpot == [.up] }(), true)
    expect("slip: two fingers that only rest change nothing", plan.pinched(it, from: (kp(1300, 1500), kp(2000, 1900)), to: (kp(1290, 1510), kp(2020, 1880)), feel: slips).item == it, true)
    expect("slip: nor does a depth", plan.deepened(it, by: 30, feel: slips).item == it, true)
    expect("slip: past it, it starts from nothing", KFeel(step: 10, reach: 0, still: 37).moved(47) == 10 && KFeel(step: 10, reach: 0, still: 37).moved(-47) == -10, true)

    // Hung low it is still a hung cabinet.
    let high = KCabinet.plain(wHung(0, 300, 600, 700), style: KCabinetStyle()), low = KCabinet.plain(wHung(0, 280, 600, 700), style: KCabinetStyle())
    expect("low: the same boards 28 cm up as 30 cm up", high?.cutList == low?.cutList && low?.cutList.contains { $0.name == "Zoclo" } == false && high?.hardware == low?.hardware, true)
    expect("sheet: cut from the side it hangs on a wall, with no floor under it", {
        let on = wRoom([wHung(0, 1500, 600, 700), kitem(.base, wall: 0, at: 1000, width: 600)])
        return on.items.map { on.cabinet($0)?.sideDrawing().shapes.filter { $0.look == .wall }.count } == [1, 2]
    }(), true)
    // Too heavy for its hangers.
    plan = wRoom([wHung(0, 1500, 3000, 700)])
    expect("heavy: said as something to put right", wWarns(plan, "more than the 70 kg of a pair") && plan.cabinet(plan.items[0])?.hardware.contains { $0.name.contains("SAH") } == false, true)
    // One that turns a corner names no hanger, and asks about both of its walls.
    var bent = wHung(3000, 1500, 1000, 700)
    bent.corner = KCorner(atLeft: false, length: 800, depth: 350, toMeasure: [])
    plan = wRoom([bent])
    let care = plan.cabinet(plan.items[0])?.professional.map(\.es).joined() ?? "", all = plan.beforeCutting.map(\.es).joined()
    expect("corner: no hanger that does not fit", care.contains("cómo se cuelga esta pieza en L") && care.contains("kg vacío") && !care.contains("SAH"), true)
    expect("corner: both walls", care.contains("Pared 1:") && care.contains("Pared 2:") && all.contains("Pared 1: de qué es") && all.contains("Pared 2: de qué es"), true)
    plan.items[0].drawSpot([.up])
    expect("corner: a height set by eye is still asked for", plan.beforeCutting.contains { $0.es.contains("altura puesta a ojo en la pantalla: a 150 cm del piso") }, true)
    expect("sheet: the usual values say where the back goes in a wall cabinet", plan.cabinetDefaults.contains { $0.contains("sobrepuesto por atrás; en gabinetes de pared rectos va entre los costados, metido 1.6 cm") }, true)
    // Round the corner.
    var round = KItem(kind: .wallCabinet, wall: 1, offset: 0); round.width = 800
    plan = wRoom([round, wHung(0, 1450, 3000, 700)])
    let last = plan.cabinetOn(wall: 0)
    expect("new: it keeps clear of one on the next wall \(last.offset) \(last.width)", last.offset == 3000 && last.width == 600 && !plan.overlap(last, round), true)
    plan = wRoom([wHung(3000, 1450, 1000, 700)])
    expect("new: on the next wall too", { var p = plan; p.items.append(p.cabinetOn(wall: 1)); return !p.issues().contains { $0.text.contains("overlap") } }(), true)
    // A floor cabinet moved by finger says so on the sheet.
    var moved = kitem(.base, wall: 0, at: 500, width: 600); moved.drawSpot([.along])
    expect("sheet: a floor cabinet placed by eye", wRoom([moved]).beforeCutting.contains { $0.es.contains("lugar puesto a ojo en la pantalla: a 50 cm") && !$0.es.contains("barrenar") }, true)
}

// A fridge's air.
do {
    let fridge = wFridge()
    expect("air: this fridge's own manual, and LG's advice", fridge.air?.behind == 50 && fridge.air?.ownManual == true && fridge.air?.above == 50 && fridge.air?.es.contains("no da medida para arriba") == true, true)
    var other = KItem(kind: .fridge, wall: 0)
    expect("air: a fridge nobody has read has no figures", other.air?.above == nil && other.air?.behind == nil && other.air?.en.contains("manual") == true, true)
    other.own = KOwnPiece(brand: "LG", model: "GM28LIPX")
    expect("air: another LG gets only the general advice", other.air?.ownManual == false && other.air?.behind == 50, true)
    expect("air: nothing else has any", wHung(0, 0, 1, 1).air == nil, true)
    expect("air: tight against the wall, it says what the manual asks", wWarns(wRoom([wFridge(gap: 0)]), "Its manual asks for more than 5 cm behind it"), true)
    expect("air: its manual says more than 5 cm, so 5 is not enough", wWarns(wRoom([wFridge(gap: 50)]), "is drawn 5 cm from the wall. Its manual asks for more than 5 cm behind it"), true)
    expect("air: 5.5 cm behind is", wWarns(wRoom([wFridge(gap: 55)]), "behind it"), false)
    expect("air: for another LG 5 cm is enough, and 4 is not", { var o = other; o.gap = 50; let fine = !wWarns(wRoom([o]), "behind it"); o.gap = 40; return fine && wWarns(wRoom([o]), "LG recommends 5 cm behind it") }(), true)
    // A cabinet on the next wall, whose front comes near the fridge's side.
    var round = KItem(kind: .wallCabinet, wall: 3, offset: 2200); round.width = 800; round.depth = 350; round.mount = 1400; round.height = 700
    expect("air: a cabinet on the next wall counts too", wWarns(wRoom([wFridge(at: 380), round]), "3 cm between LG GM28LIP and Wall cabinet"), true)
    expect("air: not where it is far enough", wWarns(wRoom([wFridge(at: 410), round]), "between LG GM28LIP and Wall cabinet"), false)
    round.offset = 1100
    expect("air: nor where it hangs in front of the fridge's own depth", wWarns(wRoom([wFridge(at: 380), round]), "between LG GM28LIP and Wall cabinet"), false)
    expect("air: 3.8 cm above is too little", wWarns(wRoom([fridge, wHung(1000, 1810, 908, 500)]), "3.8 cm above LG GM28LIP. LG recommends 5 cm"), true)
    expect("air: 5 cm above is enough", wWarns(wRoom([fridge, wHung(1000, 1822, 908, 500)]), "of air above"), false)
    expect("air: 2 cm beside is too little", wWarns(wRoom([fridge, wHung(380, 1400, 600, 700)]), "2 cm between LG GM28LIP and Wall cabinet"), true)
    expect("air: beside it but all above it, there is nothing to say", wWarns(wRoom([fridge, wHung(390, 1830, 600, 500)]), "between LG GM28LIP"), false)
    expect("air: 5 cm beside is enough", wWarns(wRoom([fridge, wHung(350, 1400, 600, 700)]), "of air beside"), false)
    expect("air: the wall beside it counts", wWarns(wRoom([wFridge(at: 20)]), "2 cm between LG GM28LIP and the wall beside it"), true)
    var open = wRoom([wFridge(at: 20)]); open.corners = [kp(0, 0), kp(4000, 0), kp(4000, 3000)]; open.closed = false
    expect("air: open space beside it does not", wWarns(open, "the wall beside it"), false)
    // Catching on that air.
    let it = wHung(300, 1400, 600, 700), plan = wRoom([fridge, it])
    var held = plan.carried(it, by: kp(40, 0), feel: wFeel)
    expect("air: beside the fridge it catches 5 cm away", held.item.offset + held.item.width == 950 && held.catches.first?.what == "5 cm of air beside LG GM28LIP", true)
    let over = wHung(1000, 1900, 908, 400)
    held = wRoom([fridge, over]).carried(over, by: kp(0, -70), feel: wFeel)
    expect("air: over it, 5 cm up", held.item.mount == 1822 && held.catches.first?.what == "5 cm of air above LG GM28LIP", true)
}

// New ones, where the fridge leaves room.
do {
    var plan = wRoom([wFridge()])
    guard let over = plan.cabinetAbove(plan.items[0]) else { expect("new: there is room above the fridge", false, true); exit(1) }
    expect("new: above the fridge, as wide, 5 cm or a little more over it", over.offset == 1000 && over.width == 908 && over.mount == 1830, true)
    expect("new: with room under the ceiling to lift it onto its rail", over.height == 550, true)
    expect("new: every number of it is only a start", over.drawn == [.along, .depth, .height] && over.drawnSpot == [.along, .up], true)
    plan.items.append(over)
    let left = plan.cabinetBeside(plan.items[0], atLeft: true), right = plan.cabinetBeside(plan.items[0], atLeft: false)
    expect("new: at its left, 5 cm away, its top in line", left.map { $0.offset + $0.width } == 950 && left?.width == 600 && left?.top == 2380, true)
    expect("new: at its right", right?.offset == 1958 && right?.width == 600, true)
    if let left, let right { plan.items += [left, right] }
    let bad = plan.issues().filter { $0.level == .error || $0.text.contains("of air") }.map(\.text)
    expect("new: none of the three is in the way of anything \(bad)", bad.isEmpty, true)
    expect("new: no second one in the same place", plan.cabinetAbove(plan.items[0]) == nil, true)
    expect("new: a low ceiling leaves no room", wRoom([wFridge()], ceiling: 2000).cabinetAbove(wFridge()) == nil, true)
    expect("new: nor a fridge in the corner at its left", wRoom([wFridge(at: 100)]).cabinetBeside(wFridge(at: 100), atLeft: true) == nil, true)
    let narrow = wRoom([wFridge(at: 460)])
    expect("new: as wide as the place is", narrow.cabinetBeside(narrow.items[0], atLeft: true).map { [$0.offset, $0.width] } == [0, 410], true)
    let full = wRoom([wHung(0, 1400, 4000, 700)])
    expect("new: on a full wall it still comes, and the clash is said", { var p = full; p.items.append(p.cabinetOn(wall: 0)); return p.issues().contains { $0.level == .error && $0.text.contains("overlap") } }(), true)
    expect("new: on an empty wall it starts at the left", wRoom().cabinetOn(wall: 0).offset == 0, true)
}

// The boards follow whatever size the fingers leave.
do {
    var wrong: [String] = [], made = 0, none = 0
    var plan = wRoom([wFridge()])
    for look in [nil] + KLookIdea.all.map(Optional.some) {
        if let look { plan.look = KRoomLook(id: look.id, name: look.name, nombre: look.nombre, why: "", choices: look.choices) }
        for width in stride(from: 150.0, through: 2390, by: 97) {
            for (height, depth) in [(200.0, 200.0), (310, 350), (550, 330), (720, 600), (1111, 287)] {
                let it = wHung(1958, 400, width, height, depth)
                guard let c = plan.cabinet(it) else { none += 1; continue }
                made += 1
                let heavy = c.faults.contains { $0.en.hasPrefix("empty it weighs") }
                if heavy != (c.kilos >= 70) { wrong.append("\(width)x\(height)x\(depth): \(c.kilos) kg, said \(heavy)") }
                let bad = makingFaults(c, it).filter { !$0.contains("m sheet") && !$0.hasPrefix("empty it weighs") }
                if !bad.isEmpty { wrong.append("\(width)x\(height)x\(depth): \(bad.prefix(2))") }
                let back = boards(c, .back).first
                if back?.lo.z != 16 || boards(c, .side).contains(where: { $0.lo.z != 0 }) { wrong.append("\(width): no room for its hangers") }
            }
        }
    }
    expect("boards: \(made) sizes in every look, none wrong, none without a box \(none) \(wrong.prefix(4))", wrong.isEmpty && none == 0 && made > 900, true)
    let style = KCabinetStyle()
    let one = KCabinet.plain(wHung(0, 1830, 908, 550), style: style)
    expect("boards: 90.8 cm gets two doors of 45.1 by 54.7", bCut(one, "Puerta") == "2 of 54.7 x 45.1", true)
    expect("boards: its sides reach the wall, its back stays 1.6 cm off it", bCut(one, "Costado") == "2 of 55 x 33" && bCut(one, "Respaldo") == "1 of 87.6 x 55", true)
    expect("boards: a pair of hangers", one?.hardware.contains { $0.name.contains("SAH 130") && $0.count == 2 } == true, true)
    let wide = KCabinet.plain(wHung(0, 1830, 1500, 550), style: style)
    expect("boards: wider, it gets more doors and hinges", wide?.doors.count == 4 && (one?.doors.count, 2) == (2, 2), true)
    expect("boards: a door too wide is said", plan.cabinet({ var i = wHung(0, 1830, 900, 500); i.build = KCabinetBuild(doors: 1); return i }())?.buildFaults.contains { $0.en.contains("use two") } == true, true)
    for (w, h, d) in [(120.0, 500.0, 350.0), (600, 500, 180), (600, 150, 350)] {
        let p = wRoom([wHung(100, 1500, w, h, d)])
        expect("boards: \(Int(w)) x \(Int(h)) x \(Int(d)) is no box, and that is said", p.cabinet(p.items[0]) == nil && wWarns(p, "cannot be built as a cabinet"), true)
    }
}

// Hanging it, and what the sheet still asks for.
do {
    var plan = wRoom([wFridge()])
    if let over = plan.cabinetAbove(plan.items[0]) { plan.items.append(over) }
    func care() -> String { plan.cabinet(plan.items[1])?.professional.map(\.es).joined(separator: "\n") ?? "" }
    func settle() -> String { plan.beforeCutting.map(\.es).joined(separator: "\n") }
    expect("hang: what the wall is has to be looked at", care().contains("FALTA REVISAR") && settle().contains("de qué es (concreto"), true)
    let kilos = plan.cabinet(plan.items[1])?.kilos ?? 0
    expect("hang: its weight and what that leaves \(kilos)", kilos > 15 && kilos < 30 && care().contains("35 kg según Hettich: el par, 70"), true)
    for kind in KWallKind.allCases {
        plan.wallKinds = [0: kind]
        expect("hang: \(kind.rawValue) has its own fixing", care().contains(kind.fixing.es) && !care().contains("FALTA") && !settle().contains("de qué es"), true)
    }
    expect("hang: sizes by eye are on the sheet", settle().contains("Pieza 1, Cabinet above fridge: medidas puestas a ojo en la pantalla, sin confirmar: ancho 90.8, fondo 35, alto 55 cm"), true)
    expect("hang: and where it goes", settle().contains("a 100 cm del extremo izquierdo de la pared 1 y a 183 cm del piso"), true)
    expect("hang: pipes, the ceiling and the fridge's air too", settle().contains("buscar con detector") && settle().contains("Altura del techo") && settle().contains("El manual del GM28LIP pide más de 5 cm atrás"), true)
    expect("hang: the measuring guide asks for them", plan.measureTasks.contains { $0.id == "sizes-\(plan.items[1].id)" && $0.parts.count == 3 && !$0.isDone }, true)
    plan.items[1].confirmDrawn()
    expect("hang: once confirmed they are not", !settle().contains("a ojo"), true)
    expect("hang: and the guide has them ticked", plan.measureTasks.first { $0.id == "sizes-\(plan.items[1].id)" }?.isDone ?? true, true)
    plan.services = [KService(kind: .outlet, wall: 0, offset: 1400, height: 2000)]
    expect("hang: an outlet behind it is said", wWarns(plan, "outlet point on wall 1 is behind Cabinet above fridge"), true)
    // Saved and read again.
    let data = try? JSONEncoder().encode(plan), back = data.flatMap { try? JSONDecoder().decode(KitchenPlan.self, from: $0) }
    expect("save: the wall and what was set by eye come back", back?.wallKinds == [0: .drywall] && back?.items == plan.items, true)
    if let data, var old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], var items = old["items"] as? [[String: Any]] {
        old["wallKinds"] = nil
        for i in items.indices { items[i]["drawn"] = nil; items[i]["drawnSpot"] = nil }
        old["items"] = items
        let older = (try? JSONSerialization.data(withJSONObject: old)).flatMap { try? JSONDecoder().decode(KitchenPlan.self, from: $0) }
        expect("save: a room from before still loads", older?.items.count == 2 && older?.wallKinds == nil, true)
    }
}

// Two hung cabinets that meet in a corner keep what was set by eye.
do {
    var a = wHung(3000, 1500, 1000, 700), b = KItem(kind: .wallCabinet, wall: 1, offset: 0)
    b.mount = 1500; b.width = 800; b.height = 700
    a.draw([.along]); b.draw([.along, .depth])
    var plan = wRoom([a, b])
    let did = plan.joinCorner(a.id), whole = plan.items.first
    expect("corner: what was by eye stays by eye \(whole?.drawn ?? [])", did && whole?.drawn == [.along, .sideAlong, .sideDepth], true)
    expect("corner: and goes back with its own part", whole.map { plan.splitCorner($0).map { $0.drawn ?? [] } } == [[.along], [.along, .depth]], true)
}

// G's own kitchen: one over the fridge, one beside it, sized by two fingers.
if var plan = bKitchen(), let f = plan.items.firstIndex(where: { $0.kind == .fridge }), let w = plan.items[f].wall {
    plan.items[f].gap = 50
    let fridge = plan.items[f]
    let over = plan.cabinetAbove(fridge), beside = plan.cabinetBeside(fridge, atLeft: true) ?? plan.cabinetBeside(fridge, atLeft: false)
    expect("kitchen: one over the fridge, as wide as it", over?.width == 908 && over?.mount == 1830, true)
    expect("kitchen: one beside it", beside != nil, true)
    if let over, var side = beside {
        plan.items += [over, side]
        let wall = plan.wallLength(w), a = side.offset
        side = plan.pinched(side, from: (kp(a + 100, 1800), kp(a + 500, 1800)), to: (kp(a - 100, 1800), kp(a + 500, 1800)), feel: wFree).item
        expect("kitchen: two fingers open, and it grows to the side they go", side.width == 800 && abs(side.offset + side.width - a - 600) < 1e-6 && wall > 2000, true)
        plan.items[plan.items.count - 1] = side
        expect("kitchen: no error, and both can be built \(plan.issues().filter { $0.level == .error }.map(\.text))", plan.issues().filter { $0.level == .error && !$0.text.contains("needs a cabinet") }.isEmpty && plan.cabinet(side) != nil && plan.cabinet(over) != nil, true)
    }
}

if failures > 0 {
    print("\(failures) geometry check(s) failed")
    exit(1)
}
print("all geometry, point cloud and kitchen checks passed")
