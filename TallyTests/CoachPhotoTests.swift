import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import Tally

/// A photo in the Coach: the model names the foods (stubbed here), and the amounts are tapped.
@MainActor
@Suite(.serialized)
final class CoachPhotoTests {
    let context: ModelContext
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let photo: CGImage

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        photo = Self.picture(8, 8)
        IntentEnvironment.visitRestaurant = { _ in nil }
        IntentEnvironment.read = { _, _ in nil }
    }

    static func picture(_ w: Int, _ h: Int) -> CGImage {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    func answer(_ seen: [String]?, _ text: String = "", read: MealReading? = nil) async -> CoachModel.Message.Content {
        await CoachModel.answer(photo, said: text, context: context, now: now, see: { _ in seen }, read: { _, _ in read })
    }

    func found(_ seen: [String]?, _ text: String = "", read: MealReading? = nil) async throws -> CoachModel.Lookup {
        guard case .found(let lookup) = await answer(seen, text, read: read) else { throw Missing() }
        return lookup
    }
    struct Missing: Error {}

    func said(_ lookup: CoachModel.Lookup) -> [String] { lookup.items.map(\.spoken.name) }

    /// Sends the photo through the conversation, as the screen does.
    func sent(_ seen: [String], _ text: String = "") async throws -> (CoachModel, UUID) {
        IntentEnvironment.see = { _ in seen }
        let model = CoachModel()
        model.send(photo, text, context: context, now: now)
        for _ in 0..<500 where model.isThinking { try await Task.sleep(for: .milliseconds(20)) }
        return (model, try #require(model.messages.last?.id))
    }

    @Test func everyAmountIsTappedBeforeAdding() async throws {
        try #require(FoodDatabase.shared != nil)
        let (model, id) = try await sent(["scrambled eggs", "bacon"])
        let actions = DiaryActions(context: context, now: { self.now })
        var lookup = try #require(model.lookup(id))
        #expect(lookup.items.count == 2)
        #expect(!lookup.isReady)
        model.add(id, actions: actions)
        #expect(model.lookup(id)?.logged == nil)

        let usual = lookup.items.map(\.food.kcal)
        model.setSize(.double, item: lookup.items[0].id, in: id)
        #expect(model.lookup(id)?.isReady == false)
        model.setSize(.half, item: lookup.items[1].id, in: id)
        lookup = try #require(model.lookup(id))
        #expect(lookup.isReady)
        #expect(abs(lookup.items[0].food.kcal - usual[0] * 2) < 0.01)
        #expect(abs(lookup.items[1].food.kcal - usual[1] / 2) < 0.01)

        model.add(id, actions: actions)
        #expect(model.lookup(id)?.logged != nil)
        #expect(try context.fetch(FetchDescriptor<LogEntry>()).count == 2)
    }

    @Test func normalIsAUsualServingNotLastTimes() async throws {
        try #require(FoodDatabase.shared != nil)
        let (model, id) = try await sent(["bacon"])
        let item = try #require(model.lookup(id)?.items.first)
        model.setSize(.triple, item: item.id, in: id)
        model.add(id, actions: DiaryActions(context: context, now: { self.now }))
        let again = try await found(["bacon"])
        #expect(again.items[0].food.quantity == item.food.quantity)
    }

    @Test func wordsSayWhereAndWhatWasLeft() async throws {
        try #require(FoodDatabase.shared != nil)
        let there = try await found(["cheeseburger", "french fries"], "from McDonald's")
        #expect(there.items.allSatisfy { $0.spoken.place?.name == "McDonald's" })
        // A restaurant's own serving is what you got, unless you say otherwise.
        #expect(there.isReady)
        #expect(try await said(found(["cheeseburger", "french fries"], "from McDonald's, no fries")) == ["cheeseburger"])
        #expect(try await said(found(["scrambled eggs", "bacon"], "also a banana")) == ["scrambled eggs", "bacon", "banana"])
    }

    @Test func foodsYouNameBeatThePhotos() async throws {
        try #require(FoodDatabase.shared != nil)
        let reading = MealReading(kind: .newMeal, mentions: [.init(name: "hash browns", amount: 2)])
        let lookup = try await found(["white rice", "bacon"], "two hash browns", read: reading)
        #expect(said(lookup) == ["hash browns"])
        #expect(lookup.alsoSeen == ["white rice", "bacon"])
        // The amount was said.
        #expect(lookup.isReady)
        #expect(lookup.items[0].sizing == nil)
    }

    @Test func aWrongFoodIsRenamedKeepingItsSize() async throws {
        try #require(FoodDatabase.shared != nil)
        let (model, id) = try await sent(["white rice", "bacon"])
        let rice = try #require(model.lookup(id)?.items.first)
        model.setSize(.large, item: rice.id, in: id)
        await model.rename(try #require(model.lookup(id)?.items.first), to: "hash browns", in: id, context: context, now: now)
        let lookup = try #require(model.lookup(id))
        #expect(said(lookup) == ["hash browns", "bacon"])
        #expect(lookup.items[0].sizing?.size == .large)
        #expect(lookup.items[1].needsSize)
    }

    @Test func saysSoWithNoFood() async throws {
        guard case .asking(let none) = await answer([]) else { throw Missing() }
        #expect(none.contains("don't see any food"))
        guard case .asking(let unread) = await answer(nil) else { throw Missing() }
        #expect(unread.contains("couldn't make out"))
        // What was said still counts.
        try #require(FoodDatabase.shared != nil)
        #expect(try await said(found(nil, "a banana")) == ["banana"])
    }

    @Test func namesAreTidied() {
        #expect(PhotoReading.tidied(["Pineapple, fresh", "cubed sweet potato", "plate", "Almonds", "almond"]) == ["pineapple", "sweet potato", "almonds"])
    }

    @Test func generalWordsFindPlainFoods() async throws {
        try #require(FoodDatabase.shared != nil)
        for (seen, name) in [("fish", "Cod"), ("sausages", "sausage, cooked"), ("roasted mushrooms", "Mushrooms"), ("cheese", "Cheddar"), ("crispy bacon", "Bacon, cooked")] {
            let lookup = try await found([seen])
            #expect(lookup.items.first?.food.name.contains(name) == true, "\(seen): \(lookup.items.first?.food.name ?? "-")")
        }
        #expect(await PhotoReading.searchName("cheese pizza") == "cheese pizza")
    }

    @Test func picturesAreMadeSmaller() throws {
        let data = NSMutableData()
        let out = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        // Taken upright: stored sideways, with a turn.
        CGImageDestinationAddImage(out, Self.picture(4000, 3000), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(out))
        let image = try #require(PhotoReading.image(from: data as Data))
        #expect((image.width, image.height) == (768, 1024))
        #expect(PhotoReading.image(from: Data([1, 2, 3])) == nil)
    }
}
