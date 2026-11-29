import Foundation
import simd

// Geometry check, run by CI:
//   swiftc Sources/Geometry.swift Tests/main.swift -o geocheck && ./geocheck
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

if failures > 0 {
    print("\(failures) geometry check(s) failed")
    exit(1)
}
print("all geometry checks passed")
