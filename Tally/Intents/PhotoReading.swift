import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import os

/// Names the foods in a photo with Apple Intelligence's on-device model.
///
/// Only the names: on 40 weighed plates it said about 150 g for nearly everything, so how much there was is asked for
/// (`CoachModel.Size`), never guessed.
enum PhotoReading {
    /// Looking at pictures needs iOS 27 and a model that can.
    static var isAvailable: Bool {
        guard #available(iOS 27.0, *), MealUnderstanding.isModelAvailable else { return false }
        return SystemLanguageModel.default.capabilities.contains(.vision)
    }

    private static let log = Logger(subsystem: "com.tally", category: "photo")

    /// The foods seen, main one first. Empty when there's no food in it; nil when it couldn't be looked at in time.
    @MainActor static func foods(in photo: CGImage, patience: Duration) async -> [String]? {
        guard #available(iOS 27.0, *), isAvailable else { return nil }
        let start = ContinuousClock.now
        defer { log.info("Looked at the photo in \(start.duration(to: .now))") }
        return await RestaurantLookup.first(within: patience) { () -> [String]? in
            do { return try await foods(in: photo) } catch {
                log.error("Couldn't look at the photo: \(String(reflecting: error))")
                return nil
            }
        } ?? nil
    }

    /// No example foods: the model says it sees whatever the examples name.
    static let instructions = """
        You look at a photo of a meal for a food diary and name the foods.
        Name only what you can see, each by its everyday name, as exactly as you can tell: which kind it is and how it is cooked.
        Look at the color, shape and texture before you decide. Name the main food first.
        A dish that is eaten as one thing is one food. Leave out plates, cutlery, tables and anything that isn't food. If there is no food, list nothing.
        """

    @available(iOS 27.0, macOS 27.0, *)
    @concurrent static func foods(in photo: CGImage) async throws -> [String] {
        let seen = try await LanguageModelSession(instructions: instructions)
            .respond(generating: SeenFoods.self, options: GenerationOptions(sampling: .greedy)) {
                "What foods are in this photo?"
                Attachment(photo)
            }
        return tidied(seen.content.foods)
    }

    /// "Cubed sweet potato" and "pineapple, fresh" as the food database names them, each once.
    static func tidied(_ names: [String]) -> [String] {
        let cuts: Set<String> = ["cubed", "cubes", "chopped", "sliced", "diced", "fresh"]
        let notFood: Set<String> = ["plate", "bowl", "fork", "knife", "spoon", "napkin", "table", "cup", "tray", "none", "nothing", "food"]
        var seen = Set<String>()
        return names.compactMap { name in
            let name = name.lowercased().split(separator: ",").first.map(String.init) ?? ""
            let words = name.split(separator: " ").map(String.init).filter { !cuts.contains($0) }
            guard !words.isEmpty, !(words.count == 1 && notFood.contains(words[0])) else { return nil }
            let food = words.joined(separator: " ")
            return seen.insert(words.map(FoodSearch.singular).joined(separator: " ")).inserted ? food : nil
        }
    }

    /// Words too general for the food database, which finds fish sauce for "fish".
    static let plainer: [String: String] = [
        "fish": "cod", "white fish": "cod", "grilled fish": "cod", "baked fish": "cod", "cooked fish": "cod",
        "meat": "beef steak", "grilled meat": "beef steak", "beef": "beef steak", "roast beef": "beef roast", "pork": "pork chop",
        "sausage": "pork sausage", "cheese": "cheddar cheese", "salad": "garden salad", "green salad": "garden salad",
        "vegetable": "mixed vegetables", "green vegetable": "mixed vegetables", "green leafy vegetable": "spinach", "greens": "spinach",
        "nut": "mixed nuts", "curry": "chicken curry", "syrup": "pancake syrup", "soup": "chicken noodle soup",
    ]
    private static let cooked: Set<String> = ["roasted", "grilled", "baked", "cooked", "crispy", "toasted", "steamed", "sauteed", "sautéed", "fried", "pan-fried", "boiled"]

    /// What to look a food in a photo up as. A packaged or restaurant food isn't what's on the plate when there's a plain one.
    static func searchName(_ name: String) async -> String {
        func general(_ name: String) -> String {
            plainer[name] ?? plainer[name.split(separator: " ").map { FoodSearch.singular(String($0)) }.joined(separator: " ")] ?? name
        }
        let known = general(name)
        guard known == name, let db = FoodDatabase.shared else { return known }
        let words = name.split(separator: " ").map(String.init)
        guard words.count > 1, cooked.contains(words[0]), let top = await db.search(name + " ", limit: 1).first, top.kind != "generic" else { return name }
        return general(words.dropFirst().joined(separator: " "))
    }

    /// The picture, upright and no bigger than the model needs.
    static func image(from data: Data, side: Int = 1024) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }
}

@Generable
struct SeenFoods {
    @Guide(description: "Each different food or drink in the photo, main food first, by its everyday name", .maximumCount(8))
    var foods: [String]
}
