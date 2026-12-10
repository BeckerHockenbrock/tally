import Foundation
import Testing
@testable import Tally

/// The label nutrients beyond the macros: saturated fat, cholesterol, vitamin D, calcium, iron and potassium.
struct CustomFoodLabelTests {
    /// One 40 g bar with every label field filled in.
    static func bar() -> CustomFood {
        var f = CustomFoodTests.bar()
        f.name = f.trimmedName
        f.saturatedFat = 2.5
        f.cholesterol = 10
        f.vitaminD = 2
        f.calcium = 130
        f.iron = 1.8
        f.potassium = 220
        return f
    }

    static var fields: [(Micronutrient, WritableKeyPath<CustomFood, Double?>, Double)] { [
        (.saturatedFat, \.saturatedFat, 2.5), (.cholesterol, \.cholesterol, 10), (.vitaminD, \.vitaminD, 2),
        (.calcium, \.calcium, 130), (.iron, \.iron, 1.8), (.potassium, \.potassium, 220),
    ] }

    @Test(arguments: fields.indices)
    func scalesWithTheServing(_ i: Int) throws {
        let (nutrient, _, perServing) = Self.fields[i]
        let d = try #require(Self.bar().detail(sourceID: "custom:test"))
        let per100g = try #require(d.micros[nutrient.rawValue], "\(nutrient.name) is saved")
        #expect(abs(per100g - perServing * 2.5) < 1e-9, "40 g serving → × 2.5 per 100 g")
        let logged = try #require(d.nutrition(grams: 40).amount(nutrient))
        #expect(abs(logged - perServing) < 1e-9, "one serving logs the label's number")
    }

    @Test(arguments: fields.indices)
    func roundTripsWhenEditing(_ i: Int) throws {
        let (nutrient, field, perServing) = Self.fields[i]
        let d = try #require(Self.bar().detail(sourceID: "custom:test"))
        let back = CustomFood(d)
        #expect(back[keyPath: field] == perServing, "\(nutrient.name)")
    }

    @Test func roundTripsWithoutAServingSize() throws {
        var f = Self.bar()
        f.servingAmount = nil
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(d.micros[Micronutrient.iron.rawValue] == 1.8, "serving-only: per 100 g is per serving")
        #expect(CustomFood(d) == f)
    }

    @Test func roundTripsInMilliliters() throws {
        var f = Self.bar()
        f.servingAmount = 240
        f.servingUnit = .ml
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(CustomFood(d) == f)
    }

    @Test func blanksProduceNoMicros() throws {
        let d = try #require(CustomFoodTests.bar().detail(sourceID: "custom:test"))
        #expect(d.micros.isEmpty, "blank stays unknown, not zero")
        let back = CustomFood(d)
        for (nutrient, field, _) in Self.fields {
            #expect(back[keyPath: field] == nil, "\(nutrient.name)")
        }
    }

    @Test func onlyTheFilledFieldsAreSaved() throws {
        var f = CustomFoodTests.bar()
        f.calcium = 0
        f.potassium = 300
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(Set(d.micros.keys) == [Micronutrient.calcium.rawValue, Micronutrient.potassium.rawValue],
                "a typed 0 is kept, blanks are not")
    }

    @Test func caffeineStillSavedAlongside() throws {
        var f = Self.bar()
        f.caffeine = 80
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(d.micros.count == 7)
        #expect(CustomFood(d).caffeine == 80)
    }
}
