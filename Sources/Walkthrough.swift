import SwiftUI
import simd

/// A small plan of the room with the spot stood on and the way looked.
/// Tap to stand somewhere else; drag from there to point the way you look.
struct StandMap: View {
    let plan: KitchenPlan
    @Binding var spot: P2
    @Binding var heading: Double
    /// Pictures already made in this room, marked where they were taken from.
    var pins: [KPicture] = []

    var body: some View {
        GeometryReader { geo in
            let fit = PlanFit(plan: plan, size: geo.size, zoom: 1, pan: .zero, margin: 12)
            Canvas { ctx, _ in
                var outline = Path()
                for (i, corner) in plan.corners.enumerated() {
                    if i == 0 {
                        outline.move(to: fit.pt(corner))
                    } else {
                        outline.addLine(to: fit.pt(corner))
                    }
                }
                if plan.closed, plan.corners.count >= 3 {
                    outline.closeSubpath()
                    ctx.fill(outline, with: .color(Color(white: 0.20)))
                }
                ctx.stroke(outline, with: .color(.white), lineWidth: 2)

                for item in plan.items {
                    let foot = plan.outline(of: item)
                    var shape = Path()
                    shape.move(to: fit.pt(foot[0]))
                    for corner in foot.dropFirst() { shape.addLine(to: fit.pt(corner)) }
                    shape.closeSubpath()
                    ctx.fill(shape, with: .color(KitchenPaint.fill(item.kind).opacity(0.85)))
                }

                for pin in pins {
                    guard let at = pin.at else { continue }
                    let p = fit.pt(at)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.yellow))
                }

                // The way looked, as a fan opening from the spot.
                let here = fit.pt(spot)
                var fan = Path()
                fan.move(to: here)
                for step in 0...8 {
                    let a = (heading - 34 + Double(step) * 8.5) * Double.pi / 180
                    fan.addLine(to: CGPoint(x: Double(here.x) + cos(a) * 30, y: Double(here.y) + sin(a) * 30))
                }
                fan.closeSubpath()
                ctx.fill(fan, with: .color(Color.orange.opacity(0.40)))
                ctx.fill(Path(ellipseIn: CGRect(x: here.x - 5, y: here.y - 5, width: 10, height: 10)), with: .color(.orange))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let start = fit.mm(drag.startLocation)
                        if plan.canStand(start) { spot = start }
                        let dx = Double(drag.translation.width), dy = Double(drag.translation.height)
                        if hypot(dx, dy) > 14 { heading = atan2(dy, dx) * 180 / Double.pi }
                    }
            )
        }
    }
}

/// Walk through the room as it will be: stand anywhere, look any way, and
/// have a real picture made from exactly that spot.
struct WalkScreen: View {
    let plan: KitchenPlan
    /// Keeps a picture with the room. nil when there is no saved room to keep it with.
    var onKeep: ((KPicture) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var spot: P2
    @State private var heading: Double
    @State private var rendering = false
    @State private var showing: KPicture?
    @State private var keptHere: [KPicture] = []

    init(plan: KitchenPlan, onKeep: ((KPicture) -> Void)? = nil) {
        self.plan = plan
        self.onKeep = onKeep
        // Start where the render does: just inside the first door, or failing that the middle.
        if let first = GuideView.all(for: plan).first {
            let way = first.target - first.eye
            _spot = State(initialValue: first.eye)
            _heading = State(initialValue: atan2(way.y, way.x) * 180 / Double.pi)
        } else {
            _spot = State(initialValue: GuideView.middle(of: plan))
            _heading = State(initialValue: 0)
        }
    }

    /// Pictures of this room that know where they were taken from.
    private var pictures: [KPicture] {
        let saved = plan.pictures ?? []
        return (saved + keptHere.filter { new in !saved.contains { $0.file == new.file } }).filter { $0.at != nil }
    }

    /// Keeps a picture made on this walk, and marks it on the small plan at once.
    private var keeper: ((KPicture) -> Void)? {
        guard let onKeep else { return nil }
        return { picture in
            keptHere.append(picture)
            onKeep(picture)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    WalkView(plan: plan, spot: $spot, heading: $heading)
                    StandMap(plan: plan, spot: $spot, heading: $heading, pins: pictures)
                        .frame(width: 150, height: 150)
                        .background(Color.black.opacity(0.60))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(10)
                }
                if !pictures.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(pictures) { picture in
                                Button {
                                    if let at = picture.at { spot = at }
                                    if let way = picture.heading { heading = way }
                                    showing = picture
                                } label: {
                                    if let image = RoomPictures.image(picture) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 84, height: 60)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                    } else {
                                        Image(systemName: "photo").frame(width: 84, height: 60)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)
                    }
                }
                HStack(spacing: 10) {
                    Button { heading -= 30 } label: { Image(systemName: "arrow.counterclockwise") }
                    Button { walk(-400) } label: { Image(systemName: "arrow.down") }
                    Button { walk(400) } label: { Image(systemName: "arrow.up") }
                    Button { heading += 30 } label: { Image(systemName: "arrow.clockwise") }
                    Spacer()
                    Button { rendering = true } label: { Label("Real picture from here", systemImage: "photo.artframe") }
                        .buttonStyle(.borderedProminent)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal)
                .padding(.top, 8)
                Text("Drag the view to look round. Tap the floor, or the small plan, to stand there. The arrows walk and turn. Everything is at its real size; the yellow dots are pictures already made.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
            .navigationTitle("Walk through")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .sheet(isPresented: $rendering) {
                RenderScreen(plan: plan, start: GuideView.at(spot, heading: heading, in: plan), onKeep: keeper)
            }
            .sheet(item: $showing) { picture in
                NavigationStack {
                    ScrollView {
                        if let image = RoomPictures.image(picture) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                        Text("Made by \(picture.by) from the orange spot on the plan.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                    .navigationTitle("Picture from here")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = nil } }
                    }
                }
            }
        }
    }

    private func walk(_ by: Double) {
        let a = heading * Double.pi / 180
        let next = spot + P2(cos(a), sin(a)) * by
        if plan.canStand(next) { spot = next }
    }
}
