import Foundation
import simd

// Geometry check, run by CI:
//   swiftc Sources/Geometry.swift Sources/PointCloud.swift Tests/main.swift -o geocheck && ./geocheck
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

// Point cloud: one point per 5 cm voxel.
let builder = VoxelCloudBuilder(voxelSize: 0.05, maxPoints: 5)
let red = SIMD3<UInt8>(255, 0, 0), blue = SIMD3<UInt8>(0, 0, 255)
expect("voxel first point", builder.add(p(0.01, 0, 0.01), red), true)
expect("voxel same cube dropped", builder.add(p(0.02, 0.01, 0.02), red), false)
expect("voxel next cube kept", builder.add(p(0.10, 0, 0.01), blue), true)
expect("voxel negative side kept", builder.add(p(-0.01, 0, 0.01), blue), true)
expect("voxel rejects NaN", builder.add(p(.nan, 0, 0), red), false)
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

if failures > 0 {
    print("\(failures) geometry check(s) failed")
    exit(1)
}
print("all geometry and point cloud checks passed")
