import Foundation
import Testing
@testable import Tally

/// The Plan overview's change over a week, a month or three months.
struct TrendChangeTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func trend(_ values: [(Int, Double)]) -> [DayValue] {
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 20))!
        return values.map { DayValue(date: cal.date(byAdding: .day, value: $0.0, to: base)!, value: $0.1) }
    }

    @Test func fromTheDayOnOrBefore() {
        let t = trend([(-40, 90), (-30, 88), (-8, 85), (-7, 84.5), (0, 84)])
        #expect(BodyMath.trendChange(t, days: 7, calendar: cal) == -0.5)
        #expect(BodyMath.trendChange(t, days: 30, calendar: cal) == -4)
    }

    @Test func fromTheStartWhenItIsCloseEnough() {
        let t = trend([(-25, 88), (0, 86)])
        #expect(BodyMath.trendChange(t, days: 30, calendar: cal) == -2)
        #expect(BodyMath.trendChange(t, days: 90, calendar: cal) == nil)
        #expect(BodyMath.trendChange(trend([(0, 86)]), days: 7, calendar: cal) == nil)
    }
}
