import ARKit
import simd

/// Turns one ARFrame's LiDAR depth into coloured world points.
enum DepthSampler {
    /// Adds the frame's high-confidence depth pixels (every `step`-th pixel
    /// in each direction, nearer than `maxDepth` metres) to `builder`.
    /// Returns how many new points were kept.
    @discardableResult
    static func sample(_ frame: ARFrame, step: Int = 2, maxDepth: Float = 5,
                       into builder: VoxelCloudBuilder) -> Int {
        guard let depthData = frame.sceneDepth, let confMap = depthData.confidenceMap else { return 0 }
        let depthMap = depthData.depthMap
        let image = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(image) >= 2 else { return 0 }

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(confMap, .readOnly)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(confMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }

        guard let dBase = CVPixelBufferGetBaseAddress(depthMap),
              let cBase = CVPixelBufferGetBaseAddress(confMap),
              let yBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return 0 }

        let dw = CVPixelBufferGetWidth(depthMap), dh = CVPixelBufferGetHeight(depthMap)
        let dRow = CVPixelBufferGetBytesPerRow(depthMap), cRow = CVPixelBufferGetBytesPerRow(confMap)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0), uvRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let iw = CVPixelBufferGetWidthOfPlane(image, 0), ih = CVPixelBufferGetHeightOfPlane(image, 0)
        guard dw > 0, dh > 0, iw > 0, ih > 0 else { return 0 }

        // Intrinsics are for the full camera image; the depth map is smaller.
        let k = frame.camera.intrinsics
        let res = frame.camera.imageResolution
        let fx = k[0][0], fy = k[1][1], cx = k[2][0], cy = k[2][1]
        let sx = Float(res.width) / Float(dw), sy = Float(res.height) / Float(dh)
        let ix = Float(iw) / Float(res.width), iy = Float(ih) / Float(res.height)
        let toWorld = frame.camera.transform
        let high = UInt8(ARConfidenceLevel.high.rawValue)

        var added = 0
        for v in stride(from: step / 2, to: dh, by: step) {
            let depthRow = dBase.advanced(by: v * dRow).assumingMemoryBound(to: Float32.self)
            let confRow = cBase.advanced(by: v * cRow).assumingMemoryBound(to: UInt8.self)
            for u in stride(from: step / 2, to: dw, by: step) {
                guard confRow[u] >= high else { continue }
                let d = depthRow[u]
                guard d > 0.2, d < maxDepth else { continue }
                // Pixel in camera-image units, then into the camera's frame
                // (x right, y up, looking down -z), then into the world.
                let px = (Float(u) + 0.5) * sx, py = (Float(v) + 0.5) * sy
                let local = SIMD4<Float>((px - cx) * d / fx, -(py - cy) * d / fy, -d, 1)
                let w = toWorld * local

                let cxImg = min(iw - 1, max(0, Int(px * ix))), cyImg = min(ih - 1, max(0, Int(py * iy)))
                let luma = Float(yBase.advanced(by: cyImg * yRow + cxImg).assumingMemoryBound(to: UInt8.self).pointee)
                let uv = uvBase.advanced(by: (cyImg / 2) * uvRow + (cxImg / 2) * 2).assumingMemoryBound(to: UInt8.self)
                let cb = Float(uv[0]) - 128, cr = Float(uv[1]) - 128
                let color = SIMD3<UInt8>(byte(luma + 1.402 * cr),
                                         byte(luma - 0.344136 * cb - 0.714136 * cr),
                                         byte(luma + 1.772 * cb))
                if builder.add(SIMD3<Float>(w.x, w.y, w.z), color, distance: d) { added += 1 }
            }
        }
        return added
    }

    private static func byte(_ v: Float) -> UInt8 {
        UInt8(max(0, min(255, v.rounded())))
    }
}

/// ARKit's live LiDAR mesh (the one shown while scanning), in world metres.
/// Colours are left empty; the save fills them in from the scan's points.
enum LiveMesh {
    static func capture(_ frame: ARFrame?) -> ColouredMesh? {
        guard let anchors = frame?.anchors.compactMap({ $0 as? ARMeshAnchor }), !anchors.isEmpty else { return nil }
        var mesh = ColouredMesh()
        for anchor in anchors {
            let geometry = anchor.geometry
            let toWorld = anchor.transform
            let vs = geometry.vertices
            let fs = geometry.faces
            guard fs.indexCountPerPrimitive == 3, fs.bytesPerIndex == 4 || fs.bytesPerIndex == 2 else { continue }
            let base = UInt32(mesh.vertices.count)
            let vData = vs.buffer.contents()
            for i in 0..<vs.count {
                let f = vData.advanced(by: vs.offset + vs.stride * i)
                let local = SIMD4<Float>(f.loadUnaligned(as: Float.self),
                                         f.loadUnaligned(fromByteOffset: 4, as: Float.self),
                                         f.loadUnaligned(fromByteOffset: 8, as: Float.self), 1)
                let w = toWorld * local
                mesh.vertices.append(SIMD3<Float>(w.x, w.y, w.z))
            }
            let fData = fs.buffer.contents()
            for n in 0..<(fs.count * 3) {
                let o = n * fs.bytesPerIndex
                let v = fs.bytesPerIndex == 4
                    ? fData.loadUnaligned(fromByteOffset: o, as: UInt32.self)
                    : UInt32(fData.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                mesh.indices.append(base + v)
            }
        }
        return mesh.vertices.isEmpty ? nil : mesh
    }
}

extension SurveyStore {
    /// Called from the AR session for frames picked while scanning.
    func ingest(_ frame: ARFrame) {
        guard isScanning else { return }
        DepthSampler.sample(frame, into: scanBuilder)
        let t = frame.camera.transform.columns.3
        noteCameraPosition(SIMD3<Float>(t.x, t.y, t.z))
    }
}
