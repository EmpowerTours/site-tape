import SwiftUI
import UIKit
import simd

/// How a top-down picture maps to the world: pixel (0, 0) is world
/// (originX, originZ); x grows right, z grows down.
struct MapFrame {
    let originX: Float
    let originZ: Float
    let metresPerPixel: Float
    let width: Int
    let height: Int

    func pixel(_ x: Float, _ z: Float) -> CGPoint {
        CGPoint(x: CGFloat((x - originX) / metresPerPixel), y: CGFloat((z - originZ) / metresPerPixel))
    }

    func pixel(_ p: SIMD3<Float>) -> CGPoint { pixel(p.x, p.z) }

    func world(_ p: CGPoint) -> SIMD2<Float> {
        SIMD2<Float>(originX + Float(p.x) * metresPerPixel, originZ + Float(p.y) * metresPerPixel)
    }

    /// Size unit for lines and text, so they read the same on any scan size.
    var unit: CGFloat { CGFloat(max(width, height)) / 600 }
}

/// The three top-down pictures of a scan, all the same size, plus its heights.
struct ScanMaps {
    let frame: MapFrame
    let photo: UIImage
    let slope: UIImage
    let contours: UIImage
    let grid: HeightGrid
    /// Height of the lowest scanned ground; map heights are given from here.
    let lowest: Float
    let contourStep: Float
    /// Solid ground rebuilt from the points (15 cm squares), coloured from the photo.
    let surface: ColouredMesh?

    static func make(_ cloud: PointCloud) -> ScanMaps? {
        guard let raster = TopDownRaster.make(cloud),
              let grid = HeightGrid.build(cloud),
              let range = grid.range,
              let photo = cgImage(raster.pixels, raster.width, raster.height) else { return nil }
        let frame = MapFrame(originX: raster.originX, originZ: raster.originZ,
                             metresPerPixel: raster.metresPerPixel, width: raster.width, height: raster.height)

        // Slope: colour by steepness over a faint copy of the photo.
        var slopePx = raster.pixels
        var darkPx = raster.pixels
        for py in 0..<raster.height {
            let z = raster.originZ + (Float(py) + 0.5) * raster.metresPerPixel
            for px in 0..<raster.width {
                let k = py * raster.width + px
                let base = rgb(raster.pixels[k])
                darkPx[k] = pack(base.0 * 0.45, base.1 * 0.45, base.2 * 0.45)
                let x = raster.originX + (Float(px) + 0.5) * raster.metresPerPixel
                if raster.pixels[k] != TopDownRaster.background, let s = grid.slope(x: x, z: z) {
                    let c = slopeColour(s)
                    slopePx[k] = pack(c.0 * 0.72 + base.0 * 0.28, c.1 * 0.72 + base.1 * 0.28, c.2 * 0.72 + base.2 * 0.28)
                } else {
                    slopePx[k] = darkPx[k]
                }
            }
        }
        guard let slopeImage = cgImage(slopePx, raster.width, raster.height),
              let darkImage = cgImage(darkPx, raster.width, raster.height) else { return nil }

        // Contours over a darkened photo, every `step`, labelled every 4th line.
        let step = contourInterval(rise: range.high - range.low)
        let size = CGSize(width: raster.width, height: raster.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let u = frame.unit
        let contourImage = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            UIImage(cgImage: darkImage).draw(in: CGRect(origin: .zero, size: size))
            var level = (range.low / step).rounded(.up) * step
            var n = Int((level - range.low) / step + 0.5)
            while level <= range.high {
                let major = n % 4 == 0
                let segments = grid.contour(level: level)
                cg.setStrokeColor(UIColor(red: 1, green: 0.94, blue: 0.78, alpha: major ? 0.95 : 0.5).cgColor)
                cg.setLineWidth((major ? 1.4 : 0.7) * u)
                for (a, b) in segments {
                    cg.move(to: frame.pixel(a.x, a.y))
                    cg.addLine(to: frame.pixel(b.x, b.y))
                }
                cg.strokePath()
                if major {
                    let first = min(40, segments.count / 2)
                    for (j, seg) in segments.enumerated() where j % 80 == first {
                        let mid = (seg.0 + seg.1) / 2
                        drawLabel(String(format: "+%.1f m", level - range.low), at: frame.pixel(mid.x, mid.y),
                                  size: 8 * u, color: .white)
                    }
                }
                level += step
                n += 1
            }
        }
        // Median height per square follows what the camera saw (grass, pad
        // tops, rocks) rather than the low ground estimate used for slopes.
        var surface: ColouredMesh?
        if let fine = HeightGrid.build(cloud, cell: 0.15, percentile: 0.5) ?? HeightGrid.build(cloud, cell: 0.3, percentile: 0.5) {
            let s = fine.surface()
            if s.vertices.count <= 2_000_000 {
                var mesh = ColouredMesh(vertices: s.vertices, colors: [], indices: s.indices)
                mesh.colors = s.vertices.map { v in
                    let px = min(raster.width - 1, max(0, Int((v.x - raster.originX) / raster.metresPerPixel)))
                    let pz = min(raster.height - 1, max(0, Int((v.z - raster.originZ) / raster.metresPerPixel)))
                    let c = raster.pixels[pz * raster.width + px]
                    return SIMD3<UInt8>(UInt8(c & 0xFF), UInt8((c >> 8) & 0xFF), UInt8((c >> 16) & 0xFF))
                }
                surface = mesh
            }
        }
        return ScanMaps(frame: frame, photo: UIImage(cgImage: photo), slope: UIImage(cgImage: slopeImage),
                        contours: contourImage, grid: grid, lowest: range.low, contourStep: step, surface: surface)
    }

    static func cgImage(_ pixels: [UInt32], _ w: Int, _ h: Int) -> CGImage? {
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func rgb(_ v: UInt32) -> (Float, Float, Float) {
        (Float(v & 0xFF), Float((v >> 8) & 0xFF), Float((v >> 16) & 0xFF))
    }

    private static func pack(_ r: Float, _ g: Float, _ b: Float) -> UInt32 {
        func c(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        return TopDownRaster.rgba(c(r), c(g), c(b))
    }
}

/// Slope bands, shared by the map and its legend.
let slopeBands: [(limit: Float, colour: (Float, Float, Float), label: String)] = [
    (10, (90, 160, 90), "Under 10%: flat enough to build on as is"),
    (25, (201, 214, 79), "10 to 25%: gentle"),
    (45, (240, 162, 58), "25 to 45%: steep, needs terraces"),
    (100, (224, 83, 61), "45 to 100%: very steep"),
    (.infinity, (154, 158, 166), "Steeper than 45°: rock faces"),
]

func slopeColour(_ percent: Float) -> (Float, Float, Float) {
    (slopeBands.first { percent < $0.limit } ?? slopeBands[slopeBands.count - 1]).colour
}

func drawLabel(_ text: String, at p: CGPoint, size: CGFloat, color: UIColor) {
    let str = NSAttributedString(string: text, attributes: [
        .font: UIFont.systemFont(ofSize: size, weight: .semibold),
        .foregroundColor: color,
        .strokeColor: UIColor.black,
        .strokeWidth: -3,
    ])
    let s = str.size()
    str.draw(at: CGPoint(x: p.x - s.width / 2, y: p.y - s.height / 2))
}

// MARK: overlays

/// A line or outline drawn on top of a map, in picture pixels.
struct MapShape {
    var points: [CGPoint]
    var closed = false
    var colour: UIColor = .systemYellow
    /// In map units (see MapFrame.unit).
    var width: CGFloat = 2
    var dashed = false
    var fill: UIColor?
    var dots = false
}

struct MapLabel {
    var text: String
    var at: CGPoint
    var colour: UIColor = .white
    var size: CGFloat = 9
}

/// Draws shapes and labels into the current graphics context (for export).
func bake(_ image: UIImage, shapes: [MapShape], labels: [MapLabel], unit u: CGFloat) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: image.size, format: format).image { ctx in
        let cg = ctx.cgContext
        image.draw(at: .zero)
        for s in shapes where !s.points.isEmpty {
            cg.setLineDash(phase: 0, lengths: s.dashed ? [5 * u, 4 * u] : [])
            cg.setLineWidth(s.width * u)
            cg.setLineJoin(.round)
            cg.beginPath()
            cg.addLines(between: s.points)
            if s.closed { cg.closePath() }
            cg.setStrokeColor(s.colour.cgColor)
            if let fill = s.fill {
                cg.setFillColor(fill.cgColor)
                cg.drawPath(using: .fillStroke)
            } else {
                cg.strokePath()
            }
            if s.dots {
                cg.setFillColor(s.colour.cgColor)
                for p in s.points { cg.fillEllipse(in: CGRect(x: p.x - 3 * u, y: p.y - 3 * u, width: 6 * u, height: 6 * u)) }
            }
        }
        cg.setLineDash(phase: 0, lengths: [])
        for l in labels { drawLabel(l.text, at: l.at, size: l.size * u, color: l.colour) }
    }
}

/// A top-down map you can pinch, drag and tap. Taps report picture pixels.
struct MapView: UIViewRepresentable {
    let image: UIImage
    let unit: CGFloat
    let shapes: [MapShape]
    let labels: [MapLabel]
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> MapScrollView { MapScrollView(frame: .zero) }

    func updateUIView(_ view: MapScrollView, context: Context) {
        view.setImage(image)
        view.onTap = onTap
        view.setOverlay(shapes: shapes, labels: labels, unit: unit)
    }
}

final class MapScrollView: UIScrollView, UIScrollViewDelegate {
    private let content = UIView()
    private let imageView = UIImageView()
    private let overlay = CALayer()
    var onTap: ((CGPoint) -> Void)?
    private var fitted = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .black
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        addSubview(content)
        content.addSubview(imageView)
        content.layer.addSublayer(overlay)
        content.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        let size = image.size
        let sameSize = imageView.image?.size == size
        imageView.image = image
        guard !sameSize else { return }
        zoomScale = 1
        content.frame = CGRect(origin: .zero, size: size)
        imageView.frame = content.bounds
        overlay.frame = content.bounds
        contentSize = size
        fitted = false
        setNeedsLayout()
    }

    func setOverlay(shapes: [MapShape], labels: [MapLabel], unit u: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.sublayers?.forEach { $0.removeFromSuperlayer() }
        for s in shapes where !s.points.isEmpty {
            let path = UIBezierPath()
            path.move(to: s.points[0])
            for p in s.points.dropFirst() { path.addLine(to: p) }
            if s.closed { path.close() }
            let layer = CAShapeLayer()
            layer.path = path.cgPath
            layer.strokeColor = s.colour.cgColor
            layer.fillColor = s.fill?.cgColor
            layer.lineWidth = s.width * u
            layer.lineJoin = .round
            layer.lineCap = .round
            if s.dashed { layer.lineDashPattern = [NSNumber(value: Double(5 * u)), NSNumber(value: Double(4 * u))] }
            overlay.addSublayer(layer)
            if s.dots {
                let dots = UIBezierPath()
                for p in s.points { dots.append(UIBezierPath(ovalIn: CGRect(x: p.x - 3.5 * u, y: p.y - 3.5 * u, width: 7 * u, height: 7 * u))) }
                let dl = CAShapeLayer()
                dl.path = dots.cgPath
                dl.fillColor = s.colour.cgColor
                overlay.addSublayer(dl)
            }
        }
        let scale = max(2, traitCollection.displayScale) * 2
        for l in labels {
            let str = NSAttributedString(string: l.text, attributes: [
                .font: UIFont.systemFont(ofSize: l.size * u, weight: .semibold),
                .foregroundColor: l.colour,
            ])
            let size = str.size()
            let pad = 2 * u
            let t = CATextLayer()
            t.string = str
            t.alignmentMode = .center
            t.contentsScale = scale
            t.backgroundColor = UIColor.black.withAlphaComponent(0.6).cgColor
            t.cornerRadius = 3 * u
            t.frame = CGRect(x: l.at.x - size.width / 2 - pad, y: l.at.y - size.height / 2 - pad / 2,
                             width: size.width + 2 * pad, height: size.height + pad)
            overlay.addSublayer(t)
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image, bounds.width > 0, bounds.height > 0 else { return }
        let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
        minimumZoomScale = fit
        maximumZoomScale = fit * 12
        if !fitted {
            fitted = true
            zoomScale = fit
        } else if zoomScale < fit {
            zoomScale = fit
        }
        centre()
    }

    private func centre() {
        let inset = UIEdgeInsets(top: max(0, (bounds.height - content.frame.height) / 2),
                                 left: max(0, (bounds.width - content.frame.width) / 2), bottom: 0, right: 0)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        onTap?(g.location(in: content))
    }
}
