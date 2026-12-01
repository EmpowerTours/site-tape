import Foundation
import simd

// Point cloud storage, file format and top-down raster. Plain Foundation +
// simd so Tests/main.swift can compile and check it without a phone.

/// Coloured points in metres, in the AR world frame (x right, y up, z back).
struct PointCloud {
    var positions: [SIMD3<Float>] = []
    var colors: [SIMD3<UInt8>] = []

    var count: Int { positions.count }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard var lo = positions.first else { return nil }
        var hi = lo
        for p in positions {
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        return (lo, hi)
    }
}

/// Keeps at most one point per small cube (voxel), so walking over the same
/// ground twice does not pile up duplicates, and caps the total. When a cube
/// is seen again from clearly closer, the closer reading replaces the old one:
/// LiDAR depth and colour are sharpest up close.
final class VoxelCloudBuilder {
    let voxelSize: Float
    let maxPoints: Int
    /// Side of the ground squares used for the coverage mini-map, in metres.
    let coverageCell: Float = 0.5
    private(set) var cloud = PointCloud()
    private var index: [Int64: Int32] = [:]
    /// Distance from the phone when each kept point was seen.
    private var seenFrom: [Float] = []
    private var coverage = Set<Int64>()

    init(voxelSize: Float = 0.03, maxPoints: Int = 3_000_000) {
        self.voxelSize = voxelSize
        self.maxPoints = maxPoints
    }

    var isFull: Bool { cloud.count >= maxPoints }

    private static let offset: Int64 = 1 << 20
    private static let mask: Int64 = 0x1FFFFF

    static func key(_ i: Int64, _ j: Int64, _ k: Int64) -> Int64 {
        ((i + offset) & mask) << 42 | ((j + offset) & mask) << 21 | ((k + offset) & mask)
    }

    /// Adds the point unless its voxel already has one; replaces that one if
    /// this reading was taken from under 70% of its distance. Returns true if
    /// a new point was added.
    @discardableResult
    func add(_ p: SIMD3<Float>, _ c: SIMD3<UInt8>, distance: Float = .infinity) -> Bool {
        // Keeps the voxel indices well inside the 21 bits each one gets.
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite,
              abs(p.x) < 10_000, abs(p.y) < 10_000, abs(p.z) < 10_000 else { return false }
        let v = (p / voxelSize).rounded(.down)
        let key = Self.key(Int64(v.x), Int64(v.y), Int64(v.z))
        if let i = index[key] {
            let k = Int(i)
            if distance < seenFrom[k] * 0.7 {
                cloud.positions[k] = p
                cloud.colors[k] = c
                seenFrom[k] = distance
            }
            return false
        }
        guard !isFull else { return false }
        index[key] = Int32(cloud.count)
        cloud.positions.append(p)
        cloud.colors.append(c)
        seenFrom.append(distance)
        let g = (SIMD2<Float>(p.x, p.z) / coverageCell).rounded(.down)
        coverage.insert(Self.key(Int64(g.x), 0, Int64(g.y)))
        return true
    }

    /// Colour of the kept point nearest to `p`, searching up to two cubes away.
    func colour(near p: SIMD3<Float>) -> SIMD3<UInt8>? {
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite,
              abs(p.x) < 10_000, abs(p.y) < 10_000, abs(p.z) < 10_000 else { return nil }
        let v = (p / voxelSize).rounded(.down)
        let i0 = Int64(v.x), j0 = Int64(v.y), k0 = Int64(v.z)
        for r in 0...2 {
            var best: (Float, Int)?
            for di in -r...r {
                for dj in -r...r {
                    for dk in -r...r where max(abs(di), abs(dj), abs(dk)) == r {
                        guard let i = index[Self.key(i0 + Int64(di), j0 + Int64(dj), k0 + Int64(dk))] else { continue }
                        let d = simd_distance(cloud.positions[Int(i)], p)
                        if best == nil || d < best!.0 { best = (d, Int(i)) }
                    }
                }
            }
            if let best { return cloud.colors[best.1] }
        }
        return nil
    }

    /// Ground squares (x, z indices of `coverageCell`) that have any point.
    var coverageCells: [SIMD2<Int32>] {
        coverage.map { key in
            let i = Int32(truncatingIfNeeded: ((key >> 42) & Self.mask) - Self.offset)
            let k = Int32(truncatingIfNeeded: (key & Self.mask) - Self.offset)
            return SIMD2<Int32>(i, k)
        }
    }

    func reset() {
        cloud = PointCloud()
        index = [:]
        seenFrom = []
        coverage = []
    }
}

/// Binary PLY, the usual point cloud file. Opens in CloudCompare, MeshLab,
/// Blender and most 3D tools.
enum PLY {
    enum PLYError: LocalizedError {
        case badHeader, truncated
        var errorDescription: String? {
            switch self {
            case .badHeader: return "The scan file has no valid header."
            case .truncated: return "The scan file is shorter than its header says."
            }
        }
    }

    static let bytesPerPoint = 15

    static func encode(_ cloud: PointCloud) -> Data {
        let header = """
        ply
        format binary_little_endian 1.0
        comment Site Tape scan. Metres, y up, ARKit world frame.
        element vertex \(cloud.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        end_header

        """
        var bytes = [UInt8](header.utf8)
        bytes.reserveCapacity(bytes.count + cloud.count * bytesPerPoint)
        func put(_ f: Float) {
            let b = f.bitPattern.littleEndian
            bytes.append(UInt8(truncatingIfNeeded: b))
            bytes.append(UInt8(truncatingIfNeeded: b >> 8))
            bytes.append(UInt8(truncatingIfNeeded: b >> 16))
            bytes.append(UInt8(truncatingIfNeeded: b >> 24))
        }
        for i in 0..<cloud.count {
            let p = cloud.positions[i], c = cloud.colors[i]
            put(p.x); put(p.y); put(p.z)
            bytes.append(c.x); bytes.append(c.y); bytes.append(c.z)
        }
        return Data(bytes)
    }

    static func write(_ cloud: PointCloud, to url: URL) throws {
        try encode(cloud).write(to: url, options: .atomic)
    }

    /// Reads files written by `encode` (x y z float, red green blue uchar).
    static func decode(_ data: Data) throws -> PointCloud {
        guard let end = data.range(of: Data("end_header\n".utf8)) else { throw PLYError.badHeader }
        let header = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        let prefix = "element vertex "
        guard let line = header.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
              let n = Int(line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)),
              n >= 0 else { throw PLYError.badHeader }
        let start = end.upperBound - data.startIndex
        guard data.count - start >= n * bytesPerPoint else { throw PLYError.truncated }
        var cloud = PointCloud()
        cloud.positions.reserveCapacity(n)
        cloud.colors.reserveCapacity(n)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            func f(_ o: Int) -> Float {
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)))
            }
            for i in 0..<n {
                let o = start + i * bytesPerPoint
                cloud.positions.append(SIMD3<Float>(f(o), f(o + 4), f(o + 8)))
                cloud.colors.append(SIMD3<UInt8>(raw[o + 12], raw[o + 13], raw[o + 14]))
            }
        }
        return cloud
    }

    static func read(_ url: URL) throws -> PointCloud {
        try decode(Data(contentsOf: url))
    }
}

/// The cloud seen from straight above: x to the right, z down the picture.
/// Where several points share a pixel, the highest one shows, as a camera
/// above the site would see it.
struct TopDownRaster {
    let width: Int
    let height: Int
    let metresPerPixel: Float
    /// World x and z at the top-left corner of the picture.
    let originX: Float
    let originZ: Float
    /// RGBA, one UInt32 per pixel with red in the lowest byte.
    var pixels: [UInt32]

    static let background = rgba(26, 26, 26)

    static func rgba(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> UInt32 {
        UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | 0xFF00_0000
    }

    func pixel(x: Float, z: Float) -> (Int, Int) {
        (Int(((x - originX) / metresPerPixel).rounded(.down)), Int(((z - originZ) / metresPerPixel).rounded(.down)))
    }

    static func make(_ cloud: PointCloud, maxSide: Int = 2048, margin: Float = 1,
                     voxelSize: Float = 0.05) -> TopDownRaster? {
        guard let b = cloud.bounds else { return nil }
        var ox = b.min.x - margin, oz = b.min.z - margin
        var ex = b.max.x - b.min.x + 2 * margin, ez = b.max.z - b.min.z + 2 * margin
        // Keep very long thin scans no thinner than 1:3 so the caption and
        // scale bar fit; the extra strip is centred and left as background.
        if ex < ez / 3 { ox -= (ez / 3 - ex) / 2; ex = ez / 3 }
        if ez < ex / 3 { oz -= (ex / 3 - ez) / 2; ez = ex / 3 }
        let mpp = max(max(ex, ez) / Float(maxSide), 0.01)
        let w = max(1, Int((ex / mpp).rounded(.up))), h = max(1, Int((ez / mpp).rounded(.up)))
        var pixels = [UInt32](repeating: background, count: w * h)
        var top = [Float](repeating: -.infinity, count: w * h)
        let dot = max(1, Int((voxelSize / mpp).rounded(.up)))
        for i in 0..<cloud.count {
            let p = cloud.positions[i], c = cloud.colors[i]
            // Points on the far edge land one past the last pixel; pull them in.
            let px = min(w - 1, Int(((p.x - ox) / mpp).rounded(.down)))
            let pz = min(h - 1, Int(((p.z - oz) / mpp).rounded(.down)))
            let col = rgba(c.x, c.y, c.z)
            for dz in 0..<dot {
                let yy = pz + dz
                if yy < 0 || yy >= h { continue }
                for dx in 0..<dot {
                    let xx = px + dx
                    if xx < 0 || xx >= w { continue }
                    let k = yy * w + xx
                    if p.y > top[k] {
                        top[k] = p.y
                        pixels[k] = col
                    }
                }
            }
        }
        return TopDownRaster(width: w, height: h, metresPerPixel: mpp, originX: ox, originZ: oz, pixels: pixels)
    }
}

/// Triangles with a colour per corner, in metres.
struct ColouredMesh {
    var vertices: [SIMD3<Float>] = []
    var colors: [SIMD3<UInt8>] = []
    /// Three per triangle, counter-clockwise seen from outside.
    var indices: [UInt32] = []

    var triangleCount: Int { indices.count / 3 }
}

/// Binary PLY with faces, for meshes. Opens in MeshLab, Blender, CloudCompare.
enum MeshPLY {
    static func encode(_ m: ColouredMesh) -> Data {
        let header = """
        ply
        format binary_little_endian 1.0
        comment Site Tape surface. Metres, y up, ARKit world frame.
        element vertex \(m.vertices.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        element face \(m.triangleCount)
        property list uchar uint vertex_indices
        end_header

        """
        var bytes = [UInt8](header.utf8)
        bytes.reserveCapacity(bytes.count + m.vertices.count * 15 + m.triangleCount * 13)
        func put32(_ b: UInt32) {
            bytes.append(UInt8(truncatingIfNeeded: b))
            bytes.append(UInt8(truncatingIfNeeded: b >> 8))
            bytes.append(UInt8(truncatingIfNeeded: b >> 16))
            bytes.append(UInt8(truncatingIfNeeded: b >> 24))
        }
        for i in 0..<m.vertices.count {
            let p = m.vertices[i]
            let c = i < m.colors.count ? m.colors[i] : SIMD3<UInt8>(140, 140, 140)
            put32(p.x.bitPattern); put32(p.y.bitPattern); put32(p.z.bitPattern)
            bytes.append(c.x); bytes.append(c.y); bytes.append(c.z)
        }
        for t in 0..<m.triangleCount {
            bytes.append(3)
            put32(m.indices[t * 3]); put32(m.indices[t * 3 + 1]); put32(m.indices[t * 3 + 2])
        }
        return Data(bytes)
    }

    static func decode(_ data: Data) throws -> ColouredMesh {
        guard let end = data.range(of: Data("end_header\n".utf8)) else { throw PLY.PLYError.badHeader }
        let header = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        func count(_ name: String) -> Int? {
            let prefix = "element \(name) "
            guard let line = header.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }) else { return nil }
            return Int(line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces))
        }
        guard let nv = count("vertex"), let nf = count("face"), nv >= 0, nf >= 0 else { throw PLY.PLYError.badHeader }
        let start = end.upperBound - data.startIndex
        guard data.count - start >= nv * 15 + nf * 13 else { throw PLY.PLYError.truncated }
        var m = ColouredMesh()
        m.vertices.reserveCapacity(nv)
        m.colors.reserveCapacity(nv)
        m.indices.reserveCapacity(nf * 3)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            func u32(_ o: Int) -> UInt32 { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
            for i in 0..<nv {
                let o = start + i * 15
                m.vertices.append(SIMD3<Float>(Float(bitPattern: u32(o)), Float(bitPattern: u32(o + 4)), Float(bitPattern: u32(o + 8))))
                m.colors.append(SIMD3<UInt8>(raw[o + 12], raw[o + 13], raw[o + 14]))
            }
            let fStart = start + nv * 15
            for t in 0..<nf {
                let o = fStart + t * 13
                guard raw[o] == 3 else { continue }
                m.indices.append(u32(o + 1)); m.indices.append(u32(o + 5)); m.indices.append(u32(o + 9))
            }
        }
        return m
    }
}
