import Foundation
import simd

// Ground heights, slopes, contours and pad placement. Plain Foundation + simd
// so Tests/main.swift can check it without a phone.

/// Ground height on a square grid, built from a scan's points.
struct HeightGrid {
    /// Side of each square in metres.
    let cell: Float
    /// World x and z of the corner of square (0, 0).
    let originX: Float
    let originZ: Float
    let nx: Int
    let nz: Int
    /// Height of each square (row by row along x), NaN where nothing was scanned.
    var heights: [Float]
    /// Steepness of each square in percent (rise / run * 100), NaN if unknown.
    var slopes: [Float]

    func value(_ i: Int, _ k: Int) -> Float? {
        guard i >= 0, k >= 0, i < nx, k < nz else { return nil }
        let v = heights[k * nx + i]
        return v.isNaN ? nil : v
    }

    func cellIndex(x: Float, z: Float) -> (Int, Int) {
        (Int(((x - originX) / cell).rounded(.down)), Int(((z - originZ) / cell).rounded(.down)))
    }

    func centre(_ i: Int, _ k: Int) -> SIMD2<Float> {
        SIMD2<Float>(originX + (Float(i) + 0.5) * cell, originZ + (Float(k) + 0.5) * cell)
    }

    var range: (low: Float, high: Float)? {
        var lo = Float.infinity, hi = -Float.infinity
        for h in heights where !h.isNaN {
            lo = min(lo, h)
            hi = max(hi, h)
        }
        return lo <= hi ? (lo, hi) : nil
    }

    /// Height at a point: smooth between the four nearest squares when all
    /// have data, otherwise the nearest square with data within one step.
    func height(x: Float, z: Float) -> Float? {
        let fx = (x - originX) / cell - 0.5, fz = (z - originZ) / cell - 0.5
        let i0 = Int(fx.rounded(.down)), k0 = Int(fz.rounded(.down))
        if let a = value(i0, k0), let b = value(i0 + 1, k0), let c = value(i0, k0 + 1), let d = value(i0 + 1, k0 + 1) {
            let tx = fx - Float(i0), tz = fz - Float(k0)
            return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz
        }
        let (i, k) = cellIndex(x: x, z: z)
        if let v = value(i, k) { return v }
        // Only borrow a neighbour's height within one square of it, so taps
        // beside the scanned ground are not treated as measured.
        var best: (Float, Float)?
        for dk in -1...1 {
            for di in -1...1 {
                guard let v = value(i + di, k + dk) else { continue }
                let d = simd_distance(centre(i + di, k + dk), SIMD2(x, z))
                if d <= cell, best == nil || d < best!.0 { best = (d, v) }
            }
        }
        return best?.1
    }

    func slope(x: Float, z: Float) -> Float? {
        let (i, k) = cellIndex(x: x, z: z)
        guard i >= 0, k >= 0, i < nx, k < nz else { return nil }
        let s = slopes[k * nx + i]
        return s.isNaN ? nil : s
    }

    /// Builds the grid. Each square takes a low percentile of its points'
    /// heights so grass tops and stray points count less than the ground;
    /// rocks still show because their tops are all a square has.
    static func build(_ cloud: PointCloud, cell: Float = 0.25, percentile: Float = 0.2) -> HeightGrid? {
        guard let b = cloud.bounds, cell > 0 else { return nil }
        let ox = b.min.x, oz = b.min.z
        let nx = Int(((b.max.x - ox) / cell).rounded(.down)) + 1
        let nz = Int(((b.max.z - oz) / cell).rounded(.down)) + 1
        guard nx > 0, nz > 0, nx * nz <= 6_000_000 else { return nil }
        let cells = nx * nz

        // Bucket the heights by square without one array per square.
        var counts = [Int](repeating: 0, count: cells)
        var cellOf = [Int](repeating: 0, count: cloud.count)
        for (n, p) in cloud.positions.enumerated() {
            let i = min(nx - 1, max(0, Int((p.x - ox) / cell)))
            let k = min(nz - 1, max(0, Int((p.z - oz) / cell)))
            cellOf[n] = k * nx + i
            counts[k * nx + i] += 1
        }
        var start = [Int](repeating: 0, count: cells + 1)
        for c in 0..<cells { start[c + 1] = start[c] + counts[c] }
        var next = start
        var ys = [Float](repeating: 0, count: cloud.count)
        for n in 0..<cloud.count {
            let c = cellOf[n]
            ys[next[c]] = cloud.positions[n].y
            next[c] += 1
        }
        var heights = [Float](repeating: .nan, count: cells)
        for c in 0..<cells where counts[c] > 0 {
            var slice = Array(ys[start[c]..<start[c + 1]])
            slice.sort()
            heights[c] = slice[min(slice.count - 1, Int(Float(slice.count - 1) * percentile))]
        }

        // Fill small holes from neighbours (two passes, needs 4 of 8 known).
        for _ in 0..<2 {
            var filled = heights
            for k in 0..<nz {
                for i in 0..<nx where heights[k * nx + i].isNaN {
                    var sum: Float = 0, n = 0
                    for dk in -1...1 {
                        for di in -1...1 where di != 0 || dk != 0 {
                            let ii = i + di, kk = k + dk
                            guard ii >= 0, kk >= 0, ii < nx, kk < nz else { continue }
                            let v = heights[kk * nx + ii]
                            if !v.isNaN { sum += v; n += 1 }
                        }
                    }
                    if n >= 4 { filled[k * nx + i] = sum / Float(n) }
                }
            }
            heights = filled
        }

        var grid = HeightGrid(cell: cell, originX: ox, originZ: oz, nx: nx, nz: nz, heights: heights,
                              slopes: [Float](repeating: .nan, count: cells))
        for k in 0..<nz {
            for i in 0..<nx {
                guard let c = grid.value(i, k) else { continue }
                let gx = Self.gradient(grid.value(i - 1, k), c, grid.value(i + 1, k), cell)
                let gz = Self.gradient(grid.value(i, k - 1), c, grid.value(i, k + 1), cell)
                // Both directions are needed; one alone could hide a steep cross-slope.
                guard let a = gx, let b = gz else { continue }
                grid.slopes[k * nx + i] = 100 * (a * a + b * b).squareRoot()
            }
        }
        return grid
    }

    private static func gradient(_ before: Float?, _ here: Float, _ after: Float?, _ step: Float) -> Float? {
        if let a = after, let b = before { return (a - b) / (2 * step) }
        if let a = after { return (a - here) / step }
        if let b = before { return (here - b) / step }
        return nil
    }

    /// Pieces of the contour line at `level`, as world (x, z) pairs.
    func contour(level: Float) -> [(SIMD2<Float>, SIMD2<Float>)] {
        var out: [(SIMD2<Float>, SIMD2<Float>)] = []
        guard nx > 1, nz > 1 else { return out }
        for k in 0..<(nz - 1) {
            for i in 0..<(nx - 1) {
                guard let v0 = value(i, k), let v1 = value(i + 1, k),
                      let v2 = value(i + 1, k + 1), let v3 = value(i, k + 1) else { continue }
                let v = [v0, v1, v2, v3]
                let p = [centre(i, k), centre(i + 1, k), centre(i + 1, k + 1), centre(i, k + 1)]
                var pts: [SIMD2<Float>] = []
                for e in 0..<4 {
                    let a = v[e], b = v[(e + 1) % 4]
                    if (a < level) != (b < level) {
                        let t = (level - a) / (b - a)
                        pts.append(p[e] + (p[(e + 1) % 4] - p[e]) * t)
                    }
                }
                if pts.count == 4 {
                    // Saddle: the middle of the square decides which crossings join.
                    let mid = (v0 + v1 + v2 + v3) / 4
                    if (mid < level) == (v0 < level) {
                        out.append((pts[0], pts[3]))
                        out.append((pts[1], pts[2]))
                    } else {
                        out.append((pts[0], pts[1]))
                        out.append((pts[2], pts[3]))
                    }
                } else if pts.count == 2 {
                    out.append((pts[0], pts[1]))
                }
            }
        }
        return out
    }

    /// Heights along the straight line from a to b (x, z), `samples` + 1 points.
    func profile(from a: SIMD2<Float>, to b: SIMD2<Float>, samples: Int = 100) -> [(distance: Float, height: Float?)] {
        let length = simd_distance(a, b)
        let n = max(1, samples)
        return (0...n).map { s in
            let t = Float(s) / Float(n)
            let p = a + (b - a) * t
            return (length * t, height(x: p.x, z: p.y))
        }
    }
}

extension HeightGrid {
    /// A solid surface: a corner at the middle of every square with a height,
    /// two triangles for each block of four such squares (one where only three
    /// have heights). Triangles face up (+y).
    func surface() -> (vertices: [SIMD3<Float>], indices: [UInt32]) {
        var id = [Int32](repeating: -1, count: nx * nz)
        var vertices: [SIMD3<Float>] = []
        for k in 0..<nz {
            for i in 0..<nx {
                guard let h = value(i, k) else { continue }
                id[k * nx + i] = Int32(vertices.count)
                let c = centre(i, k)
                vertices.append(SIMD3<Float>(c.x, h, c.y))
            }
        }
        var indices: [UInt32] = []
        guard nx > 1, nz > 1 else { return (vertices, indices) }
        func add(_ t: [Int32]) { indices.append(contentsOf: t.map { UInt32($0) }) }
        for k in 0..<(nz - 1) {
            for i in 0..<(nx - 1) {
                let a = id[k * nx + i], b = id[k * nx + i + 1]
                let c = id[(k + 1) * nx + i + 1], d = id[(k + 1) * nx + i]
                if a >= 0 && b >= 0 && c >= 0 && d >= 0 {
                    add([a, d, b, b, d, c])
                } else if a >= 0 && d >= 0 && b >= 0 {
                    add([a, d, b])
                } else if b >= 0 && d >= 0 && c >= 0 {
                    add([b, d, c])
                } else if a >= 0 && d >= 0 && c >= 0 {
                    add([a, d, c])
                } else if a >= 0 && c >= 0 && b >= 0 {
                    add([a, c, b])
                }
            }
        }
        return (vertices, indices)
    }
}

/// Moves pads measured in another session onto a scan: a turn about the
/// vertical, then a shift. Both sessions keep "up" along gravity, so no tilt
/// is needed and areas keep their exact size.
struct PadAlignment: Codable, Equatable {
    /// The session (frameID) of the pads it moves; nil for pads saved before
    /// sessions were recorded with them.
    var group: UUID?
    var yaw: Float
    var tx: Float
    var ty: Float
    var tz: Float
    /// Which pads of the group it moves. nil: all of them. Otherwise the pad
    /// it was fitted on, alone (`onlyThis`) or with every pad measured after it.
    var anchorArea: UUID?
    var anchorDate: Date?
    var onlyThis: Bool?

    enum Scope: String, CaseIterable, Identifiable {
        case all = "All older pads", fromHere = "This and later ones", only = "Only this pad"
        var id: String { rawValue }
    }

    var scope: Scope {
        guard anchorArea != nil else { return .all }
        return onlyThis == true ? .only : .fromHere
    }

    func scoped(_ scope: Scope, anchor: UUID?, date: Date?) -> PadAlignment {
        var a = self
        a.anchorArea = scope == .all ? nil : anchor
        a.anchorDate = scope == .all ? nil : date
        a.onlyThis = scope == .only ? true : nil
        return a
    }

    /// Whether this placement covers a pad of its group.
    func covers(id: UUID, createdAt: Date) -> Bool {
        switch scope {
        case .all: return true
        case .only: return anchorArea == id
        case .fromHere: return createdAt >= (anchorDate ?? .distantPast)
        }
    }

    func apply(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let c = cos(yaw), s = sin(yaw)
        return SIMD3<Float>(c * p.x - s * p.z + tx, p.y + ty, s * p.x + c * p.z + tz)
    }

    /// The reverse of `apply`: a point on the scan back into the pad's own session.
    func unapply(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let c = cos(yaw), s = sin(yaw)
        let u = p.x - tx, w = p.z - tz
        return SIMD3<Float>(c * u + s * w, p.y - ty, -s * u + c * w)
    }

    /// The move that takes old corners a, b onto the points tapped for them.
    static func from(oldA: SIMD3<Float>, oldB: SIMD3<Float>, newA: SIMD3<Float>, newB: SIMD3<Float>,
                     group: UUID?) -> PadAlignment? {
        fit(old: [oldA, oldB], new: [newA, newB], group: group)?.alignment
    }

    /// Best turn and shift taking each old corner onto the point tapped for
    /// it (least squares, so extra corners average out tapping errors).
    /// `rms` is the typical distance left between a moved corner and its tap.
    static func fit(old: [SIMD3<Float>], new: [SIMD3<Float>], group: UUID?) -> (alignment: PadAlignment, rms: Float)? {
        let n = min(old.count, new.count)
        guard n >= 2 else { return nil }
        let o = old.prefix(n).map { SIMD2<Float>($0.x, $0.z) }, w = new.prefix(n).map { SIMD2<Float>($0.x, $0.z) }
        let co = o.reduce(SIMD2<Float>(0, 0), +) / Float(n), cw = w.reduce(SIMD2<Float>(0, 0), +) / Float(n)
        guard o.contains(where: { simd_distance($0, co) > 0.03 }),
              w.contains(where: { simd_distance($0, cw) > 0.03 }) else { return nil }
        var dotSum: Float = 0, crossSum: Float = 0
        for i in 0..<n {
            let a = o[i] - co, b = w[i] - cw
            dotSum += a.x * b.x + a.y * b.y
            crossSum += a.x * b.y - a.y * b.x
        }
        let yaw = atan2(crossSum, dotSum)
        let c = cos(yaw), s = sin(yaw)
        let turned = SIMD2<Float>(c * co.x - s * co.y, s * co.x + c * co.y)
        let dy = (0..<n).reduce(Float(0)) { $0 + new[$1].y - old[$1].y } / Float(n)
        let a = PadAlignment(group: group, yaw: yaw, tx: cw.x - turned.x, ty: dy, tz: cw.y - turned.y)
        let sq = (0..<n).reduce(Float(0)) { acc, i in
            let m = a.apply(old[i])
            return acc + simd_length_squared(SIMD2<Float>(m.x - new[i].x, m.z - new[i].z))
        }
        return (a, (sq / Float(n)).squareRoot())
    }
}

/// A contour spacing that gives roughly 10 to 30 lines over `rise` metres.
func contourInterval(rise: Float) -> Float {
    for step: Float in [0.1, 0.25, 0.5, 1, 2] where rise / step <= 30 { return step }
    return 5
}
