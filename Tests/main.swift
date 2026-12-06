import Foundation
import simd

// Geometry check, run by CI:
//   swiftc Sources/Geometry.swift Sources/PointCloud.swift Sources/Terrain.swift Tests/main.swift -o geocheck && ./geocheck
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

if failures > 0 {
    print("\(failures) geometry check(s) failed")
    exit(1)
}
print("all geometry and point cloud checks passed")
