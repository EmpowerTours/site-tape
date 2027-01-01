import SwiftUI
import UIKit
import simd

/// Puts one of the app's own drawings of a hinge or a handle on a page or on the screen.
enum ArtDrawer {
    private static func paint(_ ink: KArt.Ink) -> (fill: UIColor?, line: UIColor) {
        func c(_ hex: UInt32) -> UIColor { UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        switch ink {
        case .board: return (c(0xE9DCC3), c(0x7A6A4C))
        case .door: return (c(0xF7F3EA), c(0x6B6250))
        case .metal: return (c(0xC9CFD6), c(0x4A5560))
        case .dark: return (c(0x7C8792), c(0x323B44))
        case .hole: return (.white, c(0x323B44))
        case .ghost, .line: return (nil, c(0x98A1AB))
        case .move: return (nil, c(0x0B7A75))
        }
    }

    /// How high it comes out at this width.
    static func height(_ art: KArt, width: CGFloat, most: CGFloat) -> CGFloat {
        min(most, width * CGFloat((art.hi.y - art.lo.y) / (art.hi.x - art.lo.x)))
    }

    /// Drawn on white, as on paper, whatever the phone's appearance.
    static func draw(_ art: KArt, in rect: CGRect, size: CGFloat, spanish: Bool, _ g: CGContext) {
        let wide = art.hi.x - art.lo.x, high = art.hi.y - art.lo.y
        let k = min(Double(rect.width) / wide, Double(rect.height) / high)
        let left = Double(rect.midX) - wide * k / 2, top = Double(rect.minY)
        func at(_ p: P2) -> CGPoint { CGPoint(x: left + (p.x - art.lo.x) * k, y: top + (art.hi.y - p.y) * k) }
        func text(_ s: String, _ p: CGPoint, bold: Bool = false, _ colour: UIColor, side: KArt.Note.Side = .middle, back: Bool = false) {
            let t = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: colour])
            let box = t.size(), x = side == .left ? p.x : side == .right ? p.x - box.width : p.x - box.width / 2
            let r = CGRect(x: x, y: p.y - box.height / 2, width: box.width, height: box.height)
            if back { g.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor); g.fill(r.insetBy(dx: -1, dy: 1)) }
            t.draw(at: r.origin)
        }
        UIGraphicsPushContext(g)
        defer { UIGraphicsPopContext() }
        g.saveGState()
        g.clip(to: CGRect(x: left - 1, y: top - 1, width: wide * k + 2, height: high * k + 2))
        for s in art.shapes {
            guard let first = s.points.first else { continue }
            let (fill, line) = paint(s.ink)
            g.beginPath()
            g.move(to: at(first))
            for p in s.points.dropFirst() { g.addLine(to: at(p)) }
            if s.closed { g.closePath() }
            g.setStrokeColor(line.cgColor)
            g.setLineWidth(s.ink == .move ? 1.8 : s.ink == .line || s.ink == .ghost ? 0.6 : 0.9)
            g.setLineDash(phase: 0, lengths: s.ink == .ghost && s.closed ? [3, 2.4] : [])
            if s.closed, let fill { g.setFillColor(fill.cgColor); g.drawPath(using: .fillStroke) } else { g.strokePath() }
        }
        g.restoreGState()
        g.setLineDash(phase: 0, lengths: [])
        let red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1), ink = UIColor(white: 0.13, alpha: 1)
        for d in art.dims {
            let run: P2 = d.b - d.a
            let n: P2 = P2(-run.y, run.x) * (1 / max(simd_length(run), 0.001))
            let a0 = at(d.a), b0 = at(d.b), a = at(d.a + n * d.off), b = at(d.b + n * d.off)
            g.setStrokeColor(red.cgColor)
            g.setLineWidth(0.4)
            if d.off != 0 { g.strokeLineSegments(between: [a0, a, b0, b]) }
            g.setLineWidth(0.8)
            g.strokeLineSegments(between: [a, b])
            for end in [a, b] {
                let low = CGPoint(x: end.x - 2.2, y: end.y + 2.2), up = CGPoint(x: end.x + 2.2, y: end.y - 2.2)
                g.strokeLineSegments(between: [low, up])
            }
            let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), s = d.text.text(spanish)
            if abs(b.y - a.y) > abs(b.x - a.x) {
                text(s, CGPoint(x: m.x + (a.x >= a0.x ? 4 : -4), y: m.y), bold: true, red, side: a.x >= a0.x ? .left : .right, back: true)
            } else {
                text(s, CGPoint(x: m.x, y: m.y + (a.y <= a0.y ? -1 : 1) * (size * 0.6 + 2)), bold: true, red, back: true)
            }
        }
        for n in art.notes {
            let p = at(n.at), s = n.text.text(spanish)
            if n.badge {
                let r = size * 0.85
                g.setFillColor(UIColor(red: 0.04, green: 0.48, blue: 0.46, alpha: 1).cgColor)
                g.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                text(s, p, bold: true, .white)
            } else {
                text(s, p, ink, side: n.side)
            }
        }
    }
}

struct ArtView: View {
    let art: KArt
    var most: CGFloat = 300
    var size: CGFloat = 12
    @State private var wide: CGFloat = 320

    var body: some View {
        Canvas { context, area in
            context.withCGContext { g in
                ArtDrawer.draw(art, in: CGRect(x: 8, y: 8, width: area.width - 16, height: area.height - 16), size: size, spanish: false, g)
            }
        }
        .frame(height: ArtDrawer.height(art, width: wide - 16, most: most) + 16)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
        .background(GeometryReader { box in
            Color.clear.onAppear { wide = box.size.width }.onChange(of: box.size.width) { _, new in wide = new }
        })
        .accessibilityElement()
        .accessibilityLabel(art.title.en)
    }
}

/// A hinge or a handle: what it looks like, its sizes, and how it goes on.
struct GuideScreen: View {
    let guides: [KGuide]
    @Environment(\.dismiss) private var dismiss
    @State private var shown = 0

    var body: some View {
        NavigationStack {
            List {
                if guides.count > 1 {
                    Picker("Which one", selection: $shown) {
                        ForEach(guides.indices, id: \.self) { Text(guides[$0].name.en).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if guides.indices.contains(shown) { page(guides[shown]) }
            }
            .navigationTitle("How it looks and goes on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func page(_ g: KGuide) -> some View {
        Section {
            if guides.count == 1 { Text(g.name.en).font(.headline) }
            Text(g.about.en).font(.subheadline)
        }
        ForEach(Array(g.art.enumerated()), id: \.offset) { _, art in
            Section(art.title.en) {
                ArtView(art: art).listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                ForEach(art.key, id: \.self) { Text($0.en).font(.footnote) }
            }
        }
        Section("Sizes") {
            ForEach(Array(g.specs.enumerated()), id: \.offset) { _, s in
                LabeledContent(s.what.en) {
                    Text(s.value?.en ?? "measure it on the part").foregroundStyle(s.value == nil ? Color.orange : Color.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
        Section("Install it") {
            ForEach(Array(g.steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(.teal).frame(width: 16)
                    Text(s.en).font(.subheadline)
                }
            }
            ForEach(g.notes, id: \.self) { Label($0.en, systemImage: "info.circle").font(.footnote) }
        }
        Section {
            ForEach(g.sources, id: \.self) { Text($0.en).font(.footnote).foregroundStyle(.secondary) }
            Text("Drawn by this app, not by the maker.").font(.footnote).foregroundStyle(.secondary)
        } header: {
            Text("Where the numbers come from")
        }
    }
}

extension KitchenPlan {
    /// The hinges these pieces carry, explained for their own boards.
    func hingeGuides(_ pieces: [KItem]) -> [KGuide] {
        var out: [KGuide] = []
        for it in pieces {
            guard let c = cabinet(it) else { continue }
            let s = c.style
            for d in c.doors where d.outline.isEmpty && KCabinet.hingesFit(s) {
                // Over drawers the door has a 155° hinge of its own. Without a spring, that one's sheet was not read.
                let wide = d.note.contains("155°") && s.finish.hinge.value != .wide
                if wide, s.finish.hinge.value == .push { continue }
                let g = KGuide.hinge(wide ? .blum(.wide, half: false) : s.finish.hingePart(half: d.note.contains("media")), board: s.board, door: d.thick, gap: s.gap)
                if !out.contains(where: { $0.name == g.name }) { out.append(g) }
            }
        }
        return out
    }

    /// The bar handle on these pieces' first door, where it has one.
    func barGuides(_ pieces: [KItem]) -> [KGuide] {
        var out: [KGuide] = []
        for it in pieces {
            guard let c = cabinet(it), let d = c.doors.first(where: { $0.outline.isEmpty }), case .bar(let holes, _)? = c.grip(d) else { continue }
            let part = holes == c.style.finish.barHoles.value ? c.style.finish.barPart : KBarPart.sold(holes: holes, metal: c.style.finish.metal.value) ?? c.style.finish.barPart
            let g = KGuide.bar(part, wide: d.width.mm, high: d.length.mm, door: d.thick, inset: c.handleInset(d))
            if !out.contains(where: { $0.name == g.name }) { out.append(g) }
        }
        return out
    }
}
