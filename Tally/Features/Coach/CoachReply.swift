import Foundation
import FoundationModels
import os

/// Answers a question in the Coach ("how much protein is that?", "what's left today?") with Apple Intelligence, from
/// Tally's own numbers. The model writes the sentence; a number it wasn't given is never shown.
enum CoachReply {
    /// What the answer may use.
    struct Facts: Sendable {
        struct Food: Sendable {
            var name: String
            var kcal: Double, protein: Double, carbs: Double, fat: Double
            /// "the restaurant's own nutrition guide"
            var source: String
        }
        /// The meal being talked about.
        var foods: [Food] = []
        var isLogged = false
        /// Today against its goals: "You have 1,380 calories left today and 115 g of protein to go."
        var day: String?
        /// Lighter dishes at the same restaurant, from its nutrition guide.
        var lighter: [(name: String, kcal: Double)] = []
        var restaurant: String?
    }

    /// What a question is about. The model only says which; Tally's numbers answer it.
    @Generable enum Topic: Sendable {
        case calories, protein, carbs, fat
        /// What's left of today's goals.
        case today
        /// Where the numbers come from.
        case source
        /// Something lighter or healthier on the menu there.
        case lighter
        /// What to eat next.
        case suggestion
        /// What the coach can do.
        case help
        /// Anything else about food.
        case general
    }

    @Generable struct Reading: Sendable {
        @Guide(description: "calories, protein, carbs, fat: how much of that is in the meal they told you about. today: what's left of today's calories or goals. source: where the numbers come from or how sure they are. lighter: a lighter or healthier choice at that restaurant. suggestion: what to eat next or later. help: what you can do. general: any other food question")
        var topic: Topic
    }

    static let instructions = """
        You are the coach in Tally, a calorie diary app. Answer in one or two short, friendly, complete sentences that name the food.
        Don't use any numbers.
        Tally looks up what people eat, at any restaurant, when they say what they had and where, and they can correct it by telling you.
        For general food questions give plain, sensible advice without numbers. Don't give medical advice.

        Examples:
        "is a salad healthier than a sandwich" → Usually, if the dressing is light, since bread and mayo add up fast.
        "is that a lot of fat" → It depends on the rest of your day; asking for sauce on the side is an easy way to cut it.
        """

    private static let log = Logger(subsystem: "com.tally", category: "coach")

    static func answer(_ question: String, facts: Facts) async -> String {
        guard MealUnderstanding.isModelAvailable else { return plain(.calories, facts) ?? help }
        do {
            let topic = try await LanguageModelSession(instructions: topics).respond(to: "Question about a meal: \(question)", generating: Reading.self,
                                                                   options: GenerationOptions(sampling: .greedy)).content.topic
            if let answer = plain(topic, facts) { return answer }
            // Advice in words; Tally's numbers aren't given, so none can be misused.
            let session = LanguageModelSession(instructions: instructions)
            let reply = try await session.respond(to: question, options: GenerationOptions(sampling: .greedy)).content
            return checked(reply, facts: question) ?? help
        } catch {
            log.error("Couldn't answer: \(error)")
            return plain(.calories, facts) ?? help
        }
    }

    static let topics = """
        Say what a question to a food diary coach is about.
        "how much protein is in it" → protein. "calories?" → calories.
        "how much do I have left" → today. "did I hit my protein goal" → today. "am I over for the day" → today.
        "where's that from" → source. "are you sure" → source. "how accurate is that" → source.
        "what's lower calorie there" → lighter. "anything healthier on their menu" → lighter.
        "what should I eat tonight" → suggestion. "what's a good snack" → suggestion.
        "what can you do" → help. "how does this work" → help.
        "how do I lose weight" → general. "is rice or pasta better" → general. "is that a lot of fat" → general.
        """

    static let help = "Tell me what you ate and where, even a small local place, and I'll look it up. Then ask me about it, or correct anything I got wrong."

    /// The answer from Tally's own numbers. nil when it takes words, not numbers.
    static func plain(_ topic: Topic, _ facts: Facts) -> String? {
        let meal = facts.foods.count == 1 ? facts.foods[0].name : "That meal"
        func sum(_ value: (Facts.Food) -> Double) -> Int { Int(facts.foods.reduce(0) { $0 + value($1) }.rounded()) }
        func amount(_ value: (Facts.Food) -> Double, _ unit: String) -> String {
            let each = facts.foods.count > 1 ? " (" + facts.foods.map { "\($0.name) \(Int(value($0).rounded()))" }.joined(separator: ", ") + ")" : ""
            return "\(meal) has \(sum(value).formatted()) \(unit)\(each)."
        }
        switch topic {
        case .calories, .protein, .carbs, .fat:
            guard !facts.foods.isEmpty else { return topic == .calories ? facts.day : "Tell me what you ate first, and I'll look it up." }
            return switch topic {
            case .protein: amount(\.protein, "g of protein")
            case .carbs: amount(\.carbs, "g of carbs")
            case .fat: amount(\.fat, "g of fat")
            default: amount(\.kcal, "calories") + (facts.isLogged ? "" : " It's not in your diary until you tap Add.")
            }
        case .today:
            return facts.day
        case .source:
            guard !facts.foods.isEmpty else { return help }
            let sources = Set(facts.foods.map(\.source))
            return sources.count == 1 ? "These numbers come from \(sources.first!)." : facts.foods.map { "\($0.name): \($0.source)." }.joined(separator: " ")
        case .lighter:
            guard !facts.lighter.isEmpty else { return nil }
            let list = facts.lighter.prefix(3).map { "\($0.name) (\(Int($0.kcal)) kcal)" }.formatted(.list(type: .or))
            return "Lighter picks\(facts.restaurant.map { " at \($0)" } ?? "") include \(list)."
        case .suggestion:
            guard let day = facts.day else { return nil }
            return day + " Something with lean protein and vegetables, like grilled chicken or fish with a salad, would fit well."
        case .help:
            return help
        case .general:
            return nil
        }
    }

    /// The reply without any sentence that has a number it wasn't given. nil when nothing is left.
    static func checked(_ reply: String, facts: String) -> String? {
        let known = Set(numbers(facts))
        var kept = ""
        reply.enumerateSubstrings(in: reply.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence, numbers(sentence).allSatisfy(known.contains) else { return }
            kept += sentence
        }
        let text = kept.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func numbers(_ text: String) -> [Double] {
        text.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
            .matches(of: /\d+(?:\.\d+)?/).compactMap { Double($0.output) }
    }
}
