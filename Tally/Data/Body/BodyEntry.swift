import Foundation
import SwiftData

/// A weigh-in logged in Tally: weight, and body fat when the scale gives it. Sent to Apple Health
/// when it's connected, tagged with `id` so it can be found again (see `AppleHealth.saveBody`).
@Model
final class BodyEntry {
    var id = UUID()
    var date = Date.now
    var weightKg = 0.0
    /// Body fat as a fraction (0.18 for 18%), or nil.
    var bodyFat: Double?

    init(date: Date = .now, weightKg: Double, bodyFat: Double? = nil) {
        self.date = date
        self.weightKg = weightKg
        self.bodyFat = bodyFat
    }
}

/// One weigh-in from Tally or from another app through Apple Health. Health keeps weight and body
/// fat as separate samples, so a reading may have only one of them.
struct BodyReading: Hashable, Sendable, Identifiable {
    enum Source: Hashable, Sendable {
        case tally(UUID)
        case health(UUID)
    }

    var source: Source
    var date: Date
    var weightKg: Double?
    var bodyFat: Double?

    var id: Source { source }
    var tallyID: UUID? { if case .tally(let id) = source { id } else { nil } }

    init(source: Source, date: Date, weightKg: Double?, bodyFat: Double?) {
        self.source = source
        self.date = date
        self.weightKg = weightKg
        self.bodyFat = bodyFat
    }

    init(_ entry: BodyEntry) {
        self.init(source: .tally(entry.id), date: entry.date, weightKg: entry.weightKg, bodyFat: entry.bodyFat)
    }
}

/// Weight shown in the person's unit: pounds in the US, kilograms elsewhere. Always stored in kg.
enum BodyUnit {
    static var mass: UnitMass { Locale.current.measurementSystem == .us ? .pounds : .kilograms }
    static var symbol: String { mass == .pounds ? "lb" : "kg" }

    static func display(_ kg: Double) -> Double {
        Measurement(value: kg, unit: UnitMass.kilograms).converted(to: mass).value
    }

    static func kg(_ display: Double) -> Double {
        Measurement(value: display, unit: mass).converted(to: .kilograms).value
    }

    /// "182.4 lb"
    static func text(_ kg: Double, digits: Int = 1) -> String {
        "\(number(kg, digits: digits)) \(symbol)"
    }

    /// "182.4"
    static func number(_ kg: Double, digits: Int = 1) -> String {
        display(kg).formatted(.number.precision(.fractionLength(0...digits)))
    }

    /// "18.5%" from a fraction.
    static func percent(_ fraction: Double, digits: Int = 1) -> String {
        "\((fraction * 100).formatted(.number.precision(.fractionLength(0...digits))))%"
    }
}
