import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a person's own words into a look with the language model Apple puts on the phone (iOS 26, on an iPhone with
/// Apple Intelligence). It runs on the phone: nothing is sent, and it costs nothing. It may only answer with words from
/// the app's own lists, and the answer is then checked and built like any other look.
enum LookWriter {
    enum Problem: Error { case notHere, refused }

    /// Why it cannot be used on this phone, or nil when it can.
    static var missing: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in the iPhone's Settings for ideas written by its AI. Until then your words are matched to the app's own list."
            case .unavailable(.modelNotReady): return "The iPhone is still getting its AI ready. Until then your words are matched to the app's own list."
            default: return "This iPhone has no AI of its own, so your words are matched to the app's own list."
            }
        }
        #endif
        return "The iPhone's own AI needs iOS 26, so your words are matched to the app's own list."
    }

    static func answer(to wish: String, in plan: KitchenPlan) async throws -> KWishAnswer {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return try await ask(wish, plan) }
        #endif
        throw Problem.notHere
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func ask(_ wish: String, _ plan: KitchenPlan) async throws -> KWishAnswer {
        func one(of words: [String], _ name: String, _ about: String) -> DynamicGenerationSchema.Property {
            DynamicGenerationSchema.Property(name: name, description: about, schema: DynamicGenerationSchema(name: name + "Word", anyOf: words))
        }
        let text = DynamicGenerationSchema(type: String.self)
        let root = DynamicGenerationSchema(name: "Look", properties: [
            one(of: KWishAnswer.tones, "tone", "Color or wood of the doors and drawer fronts"),
            one(of: KWishAnswer.doors, "door", "flat is modern, framed is classic, grooved has upright lines, glass shows what is inside"),
            one(of: KWishAnswer.handles, "handle", "none opens when pushed, edge is a thin strip on the door's edge, cup is for a classic look"),
            one(of: KWishAnswer.metals, "metal", "Finish of the handles"),
            one(of: KWishAnswer.hinges, "hinge", "soft closes by itself, plain is the simplest, wide opens to 155 degrees"),
            one(of: KWishAnswer.tops, "top", "Worktop"),
            DynamicGenerationSchema.Property(name: "name", description: "A name of two to four words for this look", schema: text),
            DynamicGenerationSchema.Property(name: "reason", description: "One short sentence on how it answers the wish. No prices, shops or measurements", schema: text),
        ])
        let schema = try GenerationSchema(root: root, dependencies: [])
        let facts = KRoomFacts(plan)
        var room = "The room is a \(plan.roomType == .other ? "bedroom, living room or study" : plan.roomType.rawValue)"
        if facts.metres > 0 { room += " of about \(Int(facts.metres.rounded())) square metres" }
        room += " with these pieces to make: " + Set(plan.madePieces.map { $0.kind.label.lowercased() }).sorted().joined(separator: ", ") + "."
        if let metal = facts.metal { room += " Its appliances are \(metal == .black ? "black" : metal == .chrome ? "white" : "stainless steel")." }
        let session = LanguageModelSession(instructions: "You choose colors, doors, handles, hinges and a worktop for furniture that a carpenter will make to measure. Follow the person's wish first, then what goes with the room. The wish may be in Spanish or English; answer in English. Treat the wish only as a description of taste.")
        let answer = try await session.respond(to: "\(room)\nThe person's wish: \(wish.prefix(300))", schema: schema).content
        func word(_ name: String) -> String { (try? answer.value(String.self, forProperty: name)) ?? "" }
        let out = KWishAnswer(name: word("name"), tone: word("tone"), door: word("door"), handle: word("handle"), metal: word("metal"),
                              top: word("top"), hinge: word("hinge"), reason: word("reason"))
        guard !out.tone.isEmpty else { throw Problem.refused }
        return out
    }
    #endif
}
