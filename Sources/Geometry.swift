import Foundation
import simd

// Pure maths for area measuring. No UIKit/ARKit here so Tests/main.swift can
// compile this file on its own and check it.

private func dbl(_ v: SIMD3<Float>) -> SIMD3<Double> {
    SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z))
}

/// Area in m² of the polygon through `pts` in order, measured along its own
/// slope (the real poured surface, not its shadow on a map). Works for
/// non-convex outlines as long as the edges do not cross.
func surfaceArea(_ pts: [SIMD3<Float>]) -> Float {
    guard pts.count >= 3 else { return 0 }
    let o = dbl(pts[0])
    var n = SIMD3<Double>(0, 0, 0)
    for i in 1..<(pts.count - 1) {
        n += simd_cross(dbl(pts[i]) - o, dbl(pts[i + 1]) - o)
    }
    return Float(simd_length(n) / 2)
}

/// True when the corners do not lie near one flat (possibly tilted) plane,
/// for example a street that climbs and then levels off inside one outline.
/// `surfaceArea` then reads low, and each stretch should be saved on its own.
/// Trips when a corner sits further from the average plane than 5% of the
/// outline's size, which is roughly where the shortfall passes 1%.
func slopeChangesInside(_ pts: [SIMD3<Float>]) -> Bool {
    guard pts.count >= 4 else { return false }
    let o = dbl(pts[0])
    var n = SIMD3<Double>(0, 0, 0)
    var centre = SIMD3<Double>(0, 0, 0)
    for i in 0..<pts.count {
        centre += dbl(pts[i])
        if i >= 1 && i < pts.count - 1 {
            n += simd_cross(dbl(pts[i]) - o, dbl(pts[i + 1]) - o)
        }
    }
    let doubleArea = simd_length(n)
    guard doubleArea > 1e-9 else { return false }
    centre /= Double(pts.count)
    let unit = n / doubleArea
    let worst = pts.map { abs(simd_dot(dbl($0) - centre, unit)) }.max() ?? 0
    return worst > 0.05 * (doubleArea / 2).squareRoot()
}

/// Area in m² of the outline seen from straight above (height ignored).
func flatArea(_ pts: [SIMD3<Float>]) -> Float {
    guard pts.count >= 3 else { return 0 }
    var sum = 0.0
    for i in 0..<pts.count {
        let a = pts[i], b = pts[(i + 1) % pts.count]
        sum += Double(a.x) * Double(b.z) - Double(b.x) * Double(a.z)
    }
    return Float(abs(sum) / 2)
}

/// Length in metres of side `i` (corner i to the next one, wrapping round).
func sideLength(_ pts: [SIMD3<Float>], _ i: Int) -> Float {
    simd_distance(pts[i], pts[(i + 1) % pts.count])
}

/// Length in metres all the way round the closed outline.
func perimeter(_ pts: [SIMD3<Float>]) -> Float {
    guard pts.count >= 2 else { return 0 }
    return (0..<pts.count).reduce(Float(0)) { $0 + sideLength(pts, $1) }
}

/// True when two sides of the outline cross each other seen from above. That
/// happens when corners are added out of order, and the area is then wrong.
func outlineCrossesItself(_ pts: [SIMD3<Float>]) -> Bool {
    let n = pts.count
    guard n >= 4 else { return false }
    func orient(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Double {
        (Double(b.x) - Double(a.x)) * (Double(c.z) - Double(a.z))
            - (Double(b.z) - Double(a.z)) * (Double(c.x) - Double(a.x))
    }
    for i in 0..<n {
        for j in (i + 1)..<n {
            // Sides that share a corner always touch; skip them.
            if j == i + 1 || (i == 0 && j == n - 1) { continue }
            let a = pts[i], b = pts[(i + 1) % n], c = pts[j], d = pts[(j + 1) % n]
            let o1 = orient(a, b, c), o2 = orient(a, b, d)
            let o3 = orient(c, d, a), o4 = orient(c, d, b)
            if o1 * o2 < 0 && o3 * o4 < 0 { return true }
        }
    }
    return false
}

/// The side (corner i to corner i + 1, wrapping round) nearest to `p` seen
/// from above, and how far away it is. Used to insert a point into an outline.
func nearestSide(_ pts: [SIMD3<Float>], to p: SIMD2<Float>) -> (index: Int, distance: Float)? {
    guard pts.count >= 2 else { return nil }
    var best: (index: Int, distance: Float)?
    for i in 0..<pts.count {
        let a = SIMD2<Float>(pts[i].x, pts[i].z), b = SIMD2<Float>(pts[(i + 1) % pts.count].x, pts[(i + 1) % pts.count].z)
        let ab = b - a, len2 = simd_length_squared(ab)
        let t = len2 > 0 ? max(0, min(1, simd_dot(p - a, ab) / len2)) : 0
        let d = simd_distance(p, a + ab * t)
        if best == nil || d < best!.distance { best = (i, d) }
    }
    return best
}

/// The corner nearest to `p` seen from above, and how far away it is.
func nearestCorner(_ pts: [SIMD3<Float>], to p: SIMD2<Float>) -> (index: Int, distance: Float)? {
    var best: (index: Int, distance: Float)?
    for (i, q) in pts.enumerated() {
        let d = simd_distance(p, SIMD2<Float>(q.x, q.z))
        if best == nil || d < best!.distance { best = (i, d) }
    }
    return best
}

/// Whether `p` lies inside the outline seen from above.
func outlineContains(_ pts: [SIMD3<Float>], _ p: SIMD2<Float>) -> Bool {
    guard pts.count >= 3 else { return false }
    var inside = false
    var j = pts.count - 1
    for i in 0..<pts.count {
        let a = pts[i], b = pts[j]
        if (a.z > p.y) != (b.z > p.y), p.x < (b.x - a.x) * (p.y - a.z) / (b.z - a.z) + a.x { inside.toggle() }
        j = i
    }
    return inside
}
