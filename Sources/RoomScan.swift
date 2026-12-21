import RoomPlan
import SwiftUI
import simd

/// Scans a room with Apple's RoomPlan (LiDAR) and hands back its walls,
/// doors, windows and the kitchen and bathroom things it recognised.
/// A scan is good to a few cm: enough for the shape of the room, not for
/// cabinets. Wall lengths are typed in afterwards from a tape.
struct RoomScanResult {
    var walls: [RawWall] = []
    var openings: [RawOpening] = []
    var objects: [RawObject] = []
    var ceiling: Double = 0
}

enum RoomScan {
    static var isSupported: Bool { RoomCaptureSession.isSupported }

    /// ARKit world (metres, y up) to plan millimetres: x stays, z becomes y.
    private static func plan(_ v: simd_float4) -> P2 { P2(Double(v.x) * 1000, Double(v.z) * 1000) }

    static func convert(_ room: CapturedRoom) -> RoomScanResult {
        var out = RoomScanResult()
        var floorY = Float.infinity
        var topY = -Float.infinity
        for w in room.walls {
            let centre = w.transform.columns.3
            let right = w.transform.columns.0
            let half = w.dimensions.x / 2
            let a = centre - right * half, b = centre + right * half
            // Skip a wall with nothing in it (RoomPlan emits these for half-seen walls).
            if !w.dimensions.x.isFinite || w.dimensions.x < 0.05 || !centre.x.isFinite || !centre.z.isFinite { continue }
            out.walls.append(RawWall(a: plan(a), b: plan(b)))
            floorY = min(floorY, centre.y - w.dimensions.y / 2)
            topY = max(topY, centre.y + w.dimensions.y / 2)
        }
        if floorY.isFinite && topY.isFinite { out.ceiling = Double(topY - floorY) * 1000 }
        let floor = floorY.isFinite ? floorY : 0

        func opening(_ s: CapturedRoom.Surface, _ kind: KOpeningKind) -> RawOpening? {
            let c = s.transform.columns.3
            guard s.dimensions.x.isFinite, s.dimensions.x > 0.05, c.x.isFinite, c.z.isFinite else { return nil }
            let sill = kind == .window ? Double(c.y - s.dimensions.y / 2 - floor) * 1000 : 0
            return RawOpening(kind: kind, centre: plan(c), width: Double(s.dimensions.x) * 1000,
                              sill: sill, height: Double(s.dimensions.y) * 1000)
        }
        for d in room.doors { if let o = opening(d, .door) { out.openings.append(o) } }
        for w in room.windows { if let o = opening(w, .window) { out.openings.append(o) } }
        for p in room.openings { if let o = opening(p, .passage) { out.openings.append(o) } }

        for obj in room.objects {
            // The category's own name ("refrigerator", "stove", …) picks the kind,
            // so a category added by a later iOS is simply left out.
            let kind: KItemKind
            switch String(describing: obj.category) {
            case "refrigerator": kind = .fridge
            case "stove": kind = .stove
            case "sink": kind = .sink
            case "dishwasher": kind = .dishwasher
            case "toilet": kind = .toilet
            case "bathtub": kind = .tub
            case "washerDryer": kind = .washer
            default: continue
            }
            let c = obj.transform.columns.3
            let right = obj.transform.columns.0
            guard obj.dimensions.x.isFinite, obj.dimensions.x > 0.05, c.x.isFinite, c.z.isFinite else { continue }
            var axis = P2(Double(right.x), Double(right.z))
            let len = simd_length(axis)
            axis = len > 1e-6 ? axis / len : P2(1, 0)
            out.objects.append(RawObject(kind: kind, centre: plan(c), widthAxis: axis,
                                         width: Double(obj.dimensions.x) * 1000,
                                         depth: Double(obj.dimensions.z) * 1000,
                                         height: Double(obj.dimensions.y) * 1000,
                                         mount: Double(c.y - obj.dimensions.y / 2 - floor) * 1000))
        }
        return out
    }
}

/// Full-screen room scanner. Calls `onFinish` with the result, or nil when
/// the scan was cancelled or failed (`failure` then says why).
struct RoomScanScreen: View {
    let onFinish: (RoomScanResult?) -> Void
    @State private var stopRequested = false
    @State private var failure: String?

    var body: some View {
        ZStack {
            RoomCaptureContainer(stopRequested: stopRequested) { result, error in
                if let result {
                    onFinish(result)
                } else {
                    failure = error ?? "The room could not be built from this scan."
                }
            }
            .ignoresSafeArea()

            VStack {
                HStack {
                    Button("Cancel") { onFinish(nil) }
                        .buttonStyle(.bordered)
                    Spacer()
                    if stopRequested {
                        ProgressView("Building the room…")
                            .padding(8)
                            .background(.ultraThinMaterial, in: Capsule())
                    } else {
                        Button("Done") { stopRequested = true }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)
                    }
                }
                .padding()
                Spacer()
                if !stopRequested {
                    Text("Walk slowly round the room. Point at every wall from floor to ceiling, and at each door and window. Tap Done when the outline is complete.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                }
            }
        }
        .alert("Room scan", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { onFinish(nil) }
        } message: {
            Text(failure ?? "")
        }
    }
}

private struct RoomCaptureContainer: UIViewRepresentable {
    let stopRequested: Bool
    let onResult: (RoomScanResult?, String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResult: onResult) }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = context.coordinator
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        if stopRequested && !context.coordinator.stopped {
            context.coordinator.stopped = true
            view.captureSession.stop()
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: Coordinator) {
        if !coordinator.stopped {
            coordinator.stopped = true
            coordinator.cancelled = true
            view.captureSession.stop()
        }
    }

    // The fixed Objective-C name is what NSCoding conformance asks of a nested class.
    @objc(SiteTapeRoomCaptureCoordinator)
    final class Coordinator: NSObject, RoomCaptureViewDelegate {
        let onResult: (RoomScanResult?, String?) -> Void
        var stopped = false
        var cancelled = false

        init(onResult: @escaping (RoomScanResult?, String?) -> Void) {
            self.onResult = onResult
        }

        // RoomCaptureViewDelegate asks for NSCoding; this object is never archived.
        required init?(coder: NSCoder) { return nil }
        func encode(with coder: NSCoder) {}

        func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool {
            if cancelled { return false }
            if let error {
                let text = error.localizedDescription
                DispatchQueue.main.async { self.onResult(nil, text) }
                return false
            }
            return true
        }

        func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
            if cancelled { return }
            let text = error?.localizedDescription
            let result = error == nil ? RoomScan.convert(processedResult) : nil
            DispatchQueue.main.async {
                if let result, !result.walls.isEmpty {
                    self.onResult(result, nil)
                } else {
                    self.onResult(nil, text ?? "No walls were found. Scan again, pointing at each wall from floor to ceiling.")
                }
            }
        }
    }
}
