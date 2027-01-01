import Foundation
import simd

// Proposing a look for a room: colours, doors, handles, hinges, worktop, chosen
// from a small set that was put together by hand and matched to what is already
// in the room. Nothing is sent anywhere and nothing is paid. Every proposal is
// built before it is shown: a handle that would meet an appliance, or a door
// that cannot be cut, never gets on the list. No UIKit, so Tests/main.swift
// checks it.

/// One of the looks the app knows.
struct KLookIdea: Equatable, Identifiable {
    enum Family: String { case light, wood, colour }
    var id: String
    var name: String
    var nombre: String
    var family: Family
    var choices: KChoices
    /// Whether its handles may change colour to go with the appliances.
    var followsAppliances = true
    /// What it is like to live with, when the room itself gives no reason.
    var because: String

    static let all: [KLookIdea] = {
        func look(_ id: String, _ name: String, _ nombre: String, _ family: Family, follows: Bool = true, _ because: String, _ set: (inout KChoices) -> Void) -> KLookIdea {
            var c = KChoices()
            c.boxMaterial = .melamine; c.boxTone = .white; c.edge = .one; c.hinge = .soft; c.slide = .soft
            set(&c)
            return KLookIdea(id: id, name: name, nombre: nombre, family: family, choices: c, followsAppliances: follows, because: because)
        }
        return [
            look("white-framed", "White with frames", "Blanco con marco", .light, "A plain frame hides small knocks better than a flat white door.") {
                $0.frontMaterial = .lacquer; $0.frontTone = .white; $0.door = .framed; $0.handle = .cup; $0.metal = .steel; $0.top = .greyQuartz
            },
            look("light-oak", "Light oak and white", "Encino claro y blanco", .wood, "Melamine with a wood pattern wipes clean and costs less than real wood.") {
                $0.frontMaterial = .melamine; $0.frontTone = .lightOak; $0.door = .flat; $0.handle = .bar; $0.barHoles = 160; $0.metal = .black; $0.top = .whiteQuartz
            },
            look("graphite-oak", "Graphite and oak", "Grafito y encino", .colour, follows: false, "Dark fronts hide finger marks less than light ones, so the edge profile keeps hands off them.") {
                $0.frontMaterial = .melamine; $0.frontTone = .graphite; $0.door = .flat; $0.handle = .edge; $0.metal = .black; $0.top = .oakLaminate
            },
            look("sage-brass", "Sage green and brass", "Verde salvia y latón", .colour, follows: false, "A soft colour with warm metal, and a pale worktop so it stays light.") {
                $0.frontMaterial = .lacquer; $0.frontTone = .sage; $0.door = .framed; $0.handle = .knob; $0.metal = .brass; $0.top = .veinedQuartz
            },
            look("white-smooth", "White, no handles", "Blanco sin jaladeras", .light, "Nothing stands out of the doors, so nothing catches a pocket and there is less to clean.") {
                $0.frontMaterial = .lacquer; $0.frontTone = .white; $0.door = .flat; $0.handle = KHandleStyle.none; $0.hinge = .push; $0.slide = .push; $0.top = .whiteLaminate
            },
            look("parota", "Parota and concrete", "Parota y concreto", .wood, "Parota is a wood carpenters in Guerrero know well.") {
                $0.frontMaterial = .parota; $0.frontTone = .parota; $0.door = .framed; $0.handle = .bar; $0.barHoles = 128; $0.metal = .black; $0.top = .concrete
            },
            look("navy-brass", "Navy blue and brass", "Azul marino y latón", .colour, follows: false, "A strong colour below and marble above it. Marble marks with lemon and vinegar: white quartz looks close to it and does not.") {
                $0.frontMaterial = .lacquer; $0.frontTone = .navy; $0.door = .framed; $0.handle = .bar; $0.barHoles = 160; $0.metal = .brass; $0.top = .whiteMarble
            },
            look("walnut-beige", "Walnut and beige stone", "Nogal y granito beige", .wood, "Brown next to beige stone is warm and does not show dust.") {
                $0.frontMaterial = .melamine; $0.frontTone = .walnut; $0.door = .flat; $0.handle = .edge; $0.metal = .bronze; $0.top = .beigeGranite
            },
            look("ivory-grooved", "Ivory with grooves", "Marfil ranurado", .light, "Upright grooves make a low room look taller.") {
                $0.frontMaterial = .lacquer; $0.frontTone = .ivory; $0.door = .grooved; $0.handle = .knob; $0.metal = .bronze; $0.top = .oakBlock
            },
        ]
    }()
}

/// What of a room bears on its colours and hardware. Only what the plan says.
struct KRoomFacts: Equatable {
    /// What most of its appliances are finished in, and which ones.
    var metal: KMetal?
    var appliances: [String] = []
    /// Square metres of floor, or of the rectangle round an open plan.
    var metres = 0.0
    var wet = false
    var narrowAisle = false

    var isSmall: Bool { metres > 0 && metres < 9 }

    init(_ plan: KitchenPlan) {
        var count: [KMetal: [String]] = [:]
        for it in plan.items {
            guard [.fridge, .stove, .cooktop, .hood, .dishwasher, .washer, .microwave].contains(it.kind), let look = it.look, it.own != nil || it.product != nil else { continue }
            let metal: KMetal
            switch look.finish {
            case .steel, .silver: metal = .steel
            case .black, .blackSteel: metal = .black
            case .white: metal = .chrome
            }
            count[metal, default: []].append(it.kind.label.components(separatedBy: " (")[0].lowercased())
        }
        if let most = count.max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key.rawValue > $1.key.rawValue }) {
            metal = most.key
            appliances = most.value
        }
        if plan.closed {
            metres = plan.floorSquareMetres
        } else if plan.wallCount > 0 {
            // The rectangle square to the first long wall, as an open plan has no area of its own.
            let f = plan.frame((0..<plan.wallCount).max { plan.wallLength($0) < plan.wallLength($1) } ?? 0)
            let along = plan.corners.map { f.along($0) }, out = plan.corners.map { f.out($0) }
            metres = ((along.max() ?? 0) - (along.min() ?? 0)) * ((out.max() ?? 0) - (out.min() ?? 0)) / 1_000_000
        }
        wet = plan.roomType == .bathroom
        narrowAisle = plan.items.contains { it in it.kind.isWorkPlace && it.kind != .fridge && (plan.frontClearance(it) ?? 5000) < 1067 }
    }
}

/// A look with the reason it is proposed for this room, ready to put on.
struct KProposal: Equatable, Identifiable {
    var look: KRoomLook
    var family: KLookIdea.Family
    var id: String { look.id }
}

extension KitchenPlan {
    /// Pieces a look changes: what a workshop makes.
    var madePieces: [KItem] { items.filter { $0.kind.isCabinetry && $0.product == nil } }

    /// The same look with what cannot be built here put right: handles that would stop a door, and hinges for inner drawers.
    /// nil when a piece still could not be made, or came out worse than it is today.
    func buildable(_ choices: KChoices) -> KChoices? {
        func faults(_ plan: KitchenPlan) -> (made: Int, doors: Double) {
            var made = 0, least = 0.0
            for it in plan.madePieces {
                guard let c = plan.cabinet(it) else { continue }
                made += c.buildFaults.count
                for door in c.doors { least += 90 - plan.opens(door, of: c, it) }
            }
            return (made, least)
        }
        let now = faults(self)
        var best: (choices: KChoices, stopped: Double)?
        var handles: [KHandleStyle] = [choices.handle ?? .bar]
        for other in [KHandleStyle.edge, KHandleStyle.none] where !handles.contains(other) { handles.append(other) }
        for handle in handles {
            var c = choices
            if handle != choices.handle {
                c.handle = handle
                if handle == .none { c.hinge = .push; c.slide = .push; c.metal = nil }
            }
            var trial = self
            trial.put(KRoomLook(id: "", name: "", nombre: "", why: "", choices: c))
            let then = faults(trial)
            guard then.made <= now.made, then.doors <= now.doors + 1 else { continue }
            if then.doors < 1 { return c }
            // Something else stops a door too: the handle that stops it least.
            if best == nil || then.doors < (best?.stopped ?? 0) - 1 { best = (c, then.doors) }
        }
        return best?.choices
    }

    /// Three clearly different looks for this room, the best first: a light one, a wood and a colour. `skipping` the ones
    /// already seen, so asking again shows others.
    func proposals(skipping seen: Set<String> = []) -> [KProposal] {
        let facts = KRoomFacts(self)
        func score(_ idea: KLookIdea) -> Double {
            var s = 0.0
            if facts.isSmall { s += idea.family == .light ? 3 : idea.family == .wood ? 1 : 0 }
            if facts.narrowAisle, idea.choices.handle == KHandleStyle.none || idea.choices.handle == .edge { s += 2 }
            if facts.wet, idea.choices.frontMaterial == .parota || idea.choices.top?.kind == .wood { s -= 5 }
            if !idea.followsAppliances, let metal = facts.metal, metal == idea.choices.metal { s += 2 }
            if idea.followsAppliances, facts.metal != nil { s += 1 }
            return s
        }
        /// The best one of a family that still shows something new: another handle, another worktop.
        func best(_ family: KLookIdea.Family, beside others: [KChoices]) -> (KLookIdea, KChoices)? {
            let all = KLookIdea.all.enumerated().filter { $0.element.family == family }
            let fresh = all.filter { !seen.contains($0.element.id) }
            func worth(_ idea: KLookIdea) -> Double {
                score(idea) - (others.contains { $0.handle == idea.choices.handle } ? 4 : 0) - (others.contains { $0.top == idea.choices.top } ? 1 : 0)
            }
            for (_, idea) in (fresh.isEmpty ? all : fresh).sorted(by: { worth($0.element) != worth($1.element) ? worth($0.element) > worth($1.element) : $0.offset < $1.offset }) {
                var wanted = idea.choices
                if idea.followsAppliances, let metal = facts.metal, wanted.metal != nil { wanted.metal = metal }
                if let choices = buildable(wanted) { return (idea, choices) }
            }
            return nil
        }
        // The family that suits the room best chooses first.
        let families = [KLookIdea.Family.light, .wood, .colour]
        func top(_ f: KLookIdea.Family) -> Double { KLookIdea.all.filter { $0.family == f && !seen.contains($0.id) }.map(score).max() ?? 0 }
        var out: [KProposal] = []
        for family in families.enumerated().sorted(by: { top($0.element) != top($1.element) ? top($0.element) > top($1.element) : $0.offset < $1.offset }).map(\.element) {
            guard let (idea, choices) = best(family, beside: out.map(\.look.choices)) else { continue }
            let reason = why(idea, choices, facts, said: out.map(\.look.why).joined())
            out.append(KProposal(look: KRoomLook(id: idea.id, name: idea.name, nombre: idea.nombre, why: reason, choices: choices), family: family))
        }
        return out
    }

    /// One or two short sentences, each of them true of this room.
    private func why(_ idea: KLookIdea, _ choices: KChoices, _ facts: KRoomFacts, said before: String) -> String {
        let tight = "The space to walk past is tight, and next to nothing stands out of these doors."
        var said: [String] = []
        if choices.handle != idea.choices.handle {
            said.append("Its usual handles would stop a door here, so it has \(choices.handle == KHandleStyle.none ? "none" : "an edge profile").")
        } else if facts.narrowAisle, choices.handle == KHandleStyle.none || choices.handle == .edge, !before.contains(tight) {
            said.append(tight)
        }
        if let metal = facts.metal, choices.metal == metal, !facts.appliances.isEmpty {
            let named = Array(NSOrderedSet(array: facts.appliances)) as? [String] ?? facts.appliances
            said.append("\(metal.label) handles go with your \(named.prefix(2).joined(separator: " and ")).")
        }
        if facts.isSmall, idea.family == .light { said.append("Light fronts keep a room of \(Int(facts.metres.rounded())) m² open.") }
        if said.count < 2 { said.append(idea.because) }
        return said.prefix(2).joined(separator: " ")
    }
}

extension KChoices {
    /// In a few words, for a card: "Painted MDF, framed, sage green. Brass knobs. White quartz."
    func summary(counters: Bool) -> String {
        var parts: [String] = []
        let front = [frontTone?.label, door.map { $0 == .flat ? "flat doors" : $0 == .framed ? "framed doors" : $0 == .grooved ? "grooved doors" : "glass doors" }].compactMap { $0 }.joined(separator: ", ")
        if !front.isEmpty { parts.append(front) }
        if let handle {
            let metal = metal.map { $0.label.lowercased() + " " } ?? ""
            switch handle {
            case .bar: parts.append(metal + "bars")
            case .knob: parts.append(metal + "knobs")
            case .cup: parts.append(metal + "cups and knobs")
            case .edge: parts.append(metal + "edge profiles")
            case .none: parts.append("push to open")
            }
        }
        if let hinge, hinge != .push { parts.append(hinge == .soft ? "soft-close hinges" : hinge == .wide ? "155° hinges" : "plain hinges") }
        if counters, let top { parts.append(top.label.lowercased() + " top") }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

// MARK: what a change does to the sheet

extension KitchenPlan {
    /// What one choice changed of what is cut and drilled, said beside the choice. Empty when only the looks did.
    func changes(since old: KitchenPlan) -> [String] {
        var boards = 0, hinges = false, handles = false, plates = false
        for it in madePieces {
            guard let now = cabinet(it), let then = old.items.first(where: { $0.id == it.id }).flatMap({ old.cabinet($0) }) else { continue }
            /// Colour alone cuts nothing differently.
            func cuts(_ c: KCabinet) -> [String: Int] {
                Dictionary(c.cutList.map { ("\($0.length)|\($0.width)|\($0.thick)|\($0.board)", $0.count) }, uniquingKeysWith: +)
            }
            let a = cuts(then), b = cuts(now)
            boards += b.reduce(0) { $0 + max(0, $1.value - (a[$1.key] ?? 0)) }
            guard !now.doors.isEmpty || !then.doors.isEmpty else { continue }
            func drilled(_ c: KCabinet) -> [String] {
                let f = c.style.finish
                return [false, true].map { "\(KCabinet.cupCentre(half: $0, style: c.style) ?? -1)|\(f.hinge.value.cup)|\(f.hingePart(half: $0).plate ?? "")" }
            }
            if drilled(now) != drilled(then) { hinges = true }
            if now.hardware.filter({ $0.name.hasPrefix("Bisagra") }) != then.hardware.filter({ $0.name.hasPrefix("Bisagra") }) { plates = true }
            func grips(_ c: KCabinet) -> [String] { c.panels.map { p in c.grip(p).map { "\($0)" } ?? "" } }
            if grips(now) != grips(then) { handles = true }
        }
        var out: [String] = []
        if boards > 0 { out.append("The cut list changes: \(boards) board\(boards == 1 ? "" : "s").") }
        if hinges { out.append("The hinges' holes change.") } else if plates { out.append("The hinges to buy change, their holes don't.") }
        if handles { out.append("The handles' holes change.") }
        let up = cabinetStyle.safe.worktop - old.cabinetStyle.safe.worktop
        if abs(up) > 0.5, madePieces.contains(where: { $0.kind.hasCounter && $0.standsOnFloor }) {
            out.append("The worktop is \(cmText(abs(up))) \(up > 0 ? "thicker, so the boxes are that much lower" : "thinner, so the boxes are that much taller").")
        }
        return out
    }
}

// MARK: a look in the person's own words

/// What Apple's model on the phone may answer with: words from these lists and nothing else. Whatever comes back is
/// checked and built like any other look.
struct KWishAnswer: Equatable {
    var name = ""
    var tone = ""
    var door = ""
    var handle = ""
    var metal = ""
    var top = ""
    var hinge = ""
    var reason = ""

    static let tones = KTone.allCases.map(\.rawValue)
    static let doors = KDoorStyle.allCases.map(\.rawValue)
    static let handles = KHandleStyle.allCases.map(\.rawValue)
    static let metals = KMetal.allCases.map(\.rawValue)
    static let tops = KTop.allCases.map(\.rawValue)
    static let hinges = [KHinge.soft, .plain, .wide].map(\.rawValue)

    /// The choices it stands for. The colour decides the board, unless the door needs another that has it too.
    var choices: KChoices {
        var c = KChoices()
        let style = KDoorStyle(rawValue: door)
        c.frontTone = KTone(rawValue: tone)
        c.door = style
        if let tone = c.frontTone {
            let makers = KMaterial.allCases.filter { $0.tones.contains(tone) }
            c.frontMaterial = makers.first { m in style.map { m.doors.contains($0) } ?? true } ?? makers.first
            if let m = c.frontMaterial, let s = style, !m.doors.contains(s) { c.door = m.doors[0] }
        }
        c.handle = KHandleStyle(rawValue: handle)
        c.metal = c.handle == KHandleStyle.none ? nil : KMetal(rawValue: metal)
        c.hinge = c.handle == KHandleStyle.none ? .push : KHinge(rawValue: hinge) ?? .soft
        c.slide = c.handle == KHandleStyle.none ? .push : .soft
        c.top = KTop(rawValue: top)
        c.boxMaterial = .melamine; c.boxTone = .white; c.edge = .one
        return c
    }

    /// A name or a reason from the model, short and on one line, or the fallback.
    static func tidy(_ text: String, most: Int, or other: String) -> String {
        let one = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " \"'.*#"))
        guard !one.isEmpty, one.count <= most, !one.contains("http") else { return other }
        return one
    }
}

extension KitchenPlan {
    /// Turns the model's answer into a look for this room, or nil when it cannot be built here.
    func proposal(from answer: KWishAnswer, wish: String) -> KProposal? {
        guard answer.choices.frontTone != nil, let choices = buildable(answer.choices), let tone = choices.frontTone else { return nil }
        let name = KWishAnswer.tidy(answer.name, most: 40, or: tone.label)
        let why = KWishAnswer.tidy(answer.reason, most: 160, or: "From what you wrote: \(wish.prefix(80))")
        return KProposal(look: KRoomLook(id: "wish", name: name, nombre: "Ideas del cliente, \(tone.nombre)", why: why + (why.hasSuffix(".") ? "" : "."), choices: choices, author: .phone),
                         family: tone.family == .wood ? .wood : tone.family == .light ? .light : .colour)
    }

    /// The same without a model, from the words themselves, in English or Spanish. nil when none of them is a colour or a part.
    func proposal(fromWords wish: String) -> KProposal? {
        let words = " " + wish.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).lowercased() + " "
        func has(_ any: [String]) -> Bool { any.contains { words.contains(" " + $0) } }
        var a = KWishAnswer()
        let tones: [(KTone, [String])] = [
            (.sage, ["sage", "salvia"]), (.forest, ["dark green", "forest", "verde bosque", "verde oscuro"]), (.sage, ["green", "verde"]),
            (.navy, ["navy", "blue", "azul", "marino"]), (.terracotta, ["terracotta", "terracota", "clay", "barro"]), (.graphite, ["graphite", "grafito", "dark grey", "dark gray", "gris oscuro"]),
            (.parota, ["parota"]), (.walnut, ["walnut", "nogal", "dark wood", "madera oscura"]), (.lightOak, ["oak", "encino", "roble", "light wood", "madera clara"]), (.pine, ["pine", "pino"]),
            (.greyAsh, ["ash", "fresno"]), (.lightOak, ["wood", "madera"]), (.ivory, ["ivory", "cream", "marfil", "crema"]), (.sand, ["sand", "beige", "arena"]), (.lightGrey, ["grey", "gray", "gris"]),
            (.white, ["white", "blanc"]), (.black, ["black door", "black front", "black cabinet", "all black", "puertas negras", "todo negro", "gabinetes negros"]),
        ]
        guard let tone = tones.first(where: { has($0.1) })?.0 else { return nil }
        a.tone = tone.rawValue
        a.door = has(["glass", "vidrio"]) ? "glass" : has(["groov", "ranura"]) ? "grooved" : has(["frame", "shaker", "classic", "clasic", "marco", "tradicional"]) ? "framed" : tone == .parota ? "framed" : "flat"
        a.handle = has(["no handle", "without handle", "handleless", "sin jaladera", "push"]) ? "none" : has(["knob", "perilla"]) ? "knob" : has(["cup", "concha"]) ? "cup" : has(["edge", "profile", "perfil"]) ? "edge" : "bar"
        a.metal = has(["brass", "gold", "laton", "dorad"]) ? "brass" : has(["bronze", "bronce"]) ? "bronze" : has(["chrome", "cromo"]) ? "chrome" : has(["dark gray handle", "dark grey handle", "jaladeras gris oscuro"]) ? "darkGrey" : has(["black handle", "black bar", "black knob", "jaladeras negras", "negro"]) ? "black" : (KRoomFacts(self).metal ?? .steel).rawValue
        a.top = has(["concrete", "concreto"]) ? "concrete" : has(["black granite", "granito negro"]) ? "blackGranite" : has(["granite", "granito"]) ? "beigeGranite" : has(["black marble", "marmol negro"]) ? "blackMarble" : has(["marble", "marmol"]) ? "whiteMarble" : has(["vein", "veta"]) ? "veinedQuartz" : has(["steel top", "cubierta de acero"]) ? "steel" : "whiteQuartz"
        a.hinge = "soft"
        a.name = tone.label
        a.reason = "Put together from the words you wrote"
        guard var p = proposal(from: a, wish: wish) else { return nil }
        p.look.author = .rules
        return p
    }
}

// MARK: where to look from

extension KitchenPlan {
    /// A place to see the made pieces from with nothing tall in front of them: the one given when it is clear, otherwise
    /// the nearest to it on a circle around what is looked at.
    func clearView(of middle: P2, from straight: P2) -> P2 {
        let made = madePieces, ids = Set(made.map(\.id))
        let tall = items.filter { !ids.contains($0.id) && $0.mount < 1500 && $0.top > 1250 }
        let rings = tall.flatMap { parts(of: $0) }
        guard !rings.isEmpty else { return straight }
        let arm = straight - middle
        var marks: [P2] = []
        for it in made {
            let ring = outline(of: it)
            for (i, a) in ring.enumerated() {
                let b = ring[(i + 1) % ring.count]
                for k in 0..<6 { marks.append(a + (b - a) * (Double(k) / 6)) }
            }
        }
        /// How much of the picture something tall takes up, from 0 to 1.
        func filled(_ eye: P2) -> Double {
            let to = middle - eye, axis = atan2(to.y, to.x), half = 33 * Double.pi / 180
            var n = 0
            for k in 0..<24 {
                let a: Double = axis - half + 2 * half * Double(k) / 23
                let ray = P2(cos(a), sin(a))
                if (1...36).contains(where: { s in rings.contains { pointInside(eye + ray * (Double(s) * 95), $0) } }) { n += 1 }
            }
            return Double(n) / 24
        }
        func hidden(_ eye: P2) -> Double {
            var n = 0
            for m in marks {
                let blocked = (1..<30).contains { k in
                    let p = eye + (m - eye) * (Double(k) / 30)
                    return rings.contains { pointInside(p, $0) }
                }
                if blocked { n += 1 }
            }
            // Right behind something tall, or inside it, there is nothing to see.
            let close = rings.contains { ring in pointInside(eye, ring) || ring.contains { simd_distance($0, eye) < 700 } }
            return Double(n) / Double(max(marks.count, 1)) + (close ? 1 : 0) + filled(eye) / 2
        }
        var best = straight, least = hidden(straight)
        for step in 1...9 {
            for way in [1.0, -1.0] {
                let a = way * Double(step) * 8 * Double.pi / 180
                let eye = middle + P2(arm.x * cos(a) - arm.y * sin(a), arm.x * sin(a) + arm.y * cos(a))
                let now = hidden(eye) + Double(step) * 0.008
                if now < least - 0.001 { least = now; best = eye }
            }
        }
        return best
    }
}
