import Foundation
import Testing
@testable import Tally

/// The Plan tab's math: trend weight, body composition, the goal and the goals it sets.
struct BodyPlanTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func reading(_ daysAgo: Int, kg: Double?, fat: Double? = nil, hour: Int = 7) -> BodyReading {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        return BodyReading(source: .tally(UUID()), date: day.addingTimeInterval(Double(hour) * 3600), weightKg: kg, bodyFat: fat)
    }

    @Test func daysAverageSeveralWeighIns() {
        let days = BodyMath.days([Self.reading(0, kg: 80, hour: 7), Self.reading(0, kg: 81, hour: 20),
                                  Self.reading(1, kg: 79), Self.reading(1, kg: nil, fat: 0.2)], calendar: Self.cal)
        #expect(days.map(\.value) == [79, 80.5])
    }

    @Test func trendSmoothsAndCountsGaps() {
        let d0 = Self.cal.startOfDay(for: Self.now)
        let day = { (n: Int) in Self.cal.date(byAdding: .day, value: n, to: d0)! }
        let one = BodyMath.trend([DayValue(date: day(0), value: 80), DayValue(date: day(1), value: 90)], calendar: Self.cal)
        #expect(abs(one[1].value - 81) < 0.0001)
        // Ten days apart moves 1 - 0.9^10 ≈ 65% of the way.
        let gap = BodyMath.trend([DayValue(date: day(0), value: 80), DayValue(date: day(10), value: 90)], calendar: Self.cal)
        #expect(abs(gap[1].value - (80 + 10 * (1 - pow(0.9, 10)))) < 0.0001)
    }

    @Test func bodyFatAveragesTwoWeeksAndExpires() {
        let readings = [Self.reading(30, kg: 80, fat: 0.30), Self.reading(10, kg: 80, fat: 0.21),
                        Self.reading(2, kg: 80, fat: 0.19)]
        let fat = BodyMath.bodyFat(readings, now: Self.now, calendar: Self.cal)
        #expect(abs((fat?.value ?? 0) - 0.20) < 0.0001, "the 30-day-old reading is outside the two weeks")
        #expect(BodyMath.bodyFat([Self.reading(120, kg: 80, fat: 0.2)], now: Self.now, calendar: Self.cal) == nil)
    }

    @Test func statusHasCompositionAndMonthChange() throws {
        let readings = (0...40).map { Self.reading($0, kg: 80 + Double($0) * 0.1, fat: 0.2) }
        let status = try #require(BodyMath.status(readings, now: Self.now, calendar: Self.cal))
        #expect(status.latestKg == 80)
        #expect(status.weightKg > 80 && status.weightKg < 81, "the trend lags a falling scale")
        #expect(abs(status.leanKg! - status.weightKg * 0.8) < 0.0001)
        #expect(try #require(status.change30) < -2)
        // Under two weeks of weigh-ins: no monthly change yet.
        let short = try #require(BodyMath.status((0...5).map { Self.reading($0, kg: 80) }, now: Self.now, calendar: Self.cal))
        #expect(short.change30 == nil)
    }

    static func status(kg: Double, fat: Double?) -> BodyStatus {
        BodyStatus(days: [], trend: [], weightKg: kg, latestKg: kg, latestDate: now, bodyFat: fat, bodyFatDate: fat.map { _ in now },
                   change30: nil)
    }

    @Test func bodyFatGoalKeepsLeanMass() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.startWeightKg = 82
        let o = BodyMath.outlook(plan, status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        // 64 kg lean at 12% is 72.7 kg.
        #expect(abs(o.goalWeightKg! - 64 / 0.88) < 0.001)
        #expect(o.direction == .lose)
        // 0.5% of 80 kg = 0.4 kg a week = 440 kcal a day, rounded to 450.
        #expect(o.dailyAdjust == -450)
        #expect(abs(o.weeklyKg - (-450 * 7 / 7700)) < 0.0001)
        #expect(abs(o.weeks! - (80 - 64 / 0.88) / (450 * 7 / 7700)) < 0.001)
        #expect(o.goalDate != nil)
        #expect(abs(o.progress! - 2 / (82 - 64 / 0.88)) < 0.001)
        // 64 kg lean × 2.2 = 140.8, to the nearest 5.
        #expect(o.protein == 140)
        #expect(o.proteinFromLean)
    }

    @Test func bodyFatGoalNeedsAReading() {
        let o = BodyMath.outlook(BodyPlan(target: .bodyFat, goalBodyFat: 0.12), status: Self.status(kg: 80, fat: nil),
                                 now: Self.now, calendar: Self.cal)
        #expect(o.goalWeightKg == nil)
        #expect(o.direction == .maintain)
        #expect(o.dailyAdjust == 0)
        #expect(o.weeks == nil)
        // Protein falls back to body weight: 80 × 2.2 × 0.8 = 140.8.
        #expect(o.protein == 140)
        #expect(!o.proteinFromLean)
    }

    @Test func weightGoalEstimatesBodyFatAndGains() {
        let o = BodyMath.outlook(BodyPlan(target: .weight, goalWeightKg: 85, pace: 0.25),
                                 status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        #expect(o.direction == .gain)
        #expect(o.dailyAdjust == 200, "0.2 kg a week ≈ 220 kcal, to the nearest 50")
        #expect(abs(o.goalBodyFat! - 21.0 / 85) < 0.0001)
    }

    @Test func atGoalMeansMaintenance() {
        let o = BodyMath.outlook(BodyPlan(target: .weight, goalWeightKg: 80.3), status: Self.status(kg: 80, fat: nil),
                                 now: Self.now, calendar: Self.cal)
        #expect(o.direction == .maintain)
        #expect(o.dailyAdjust == 0)
        #expect(o.weeks == 0)
    }

    @Test func fastPaceIsCapped() {
        let o = BodyMath.outlook(BodyPlan(target: .weight, goalWeightKg: 100, pace: 1.0), status: Self.status(kg: 150, fat: nil),
                                 now: Self.now, calendar: Self.cal)
        #expect(o.dailyAdjust == CalorieGoal.adjustRange.lowerBound)
    }

    @Test func maintenanceFromLeanMass() {
        // (370 + 21.6 × 64) × 1.375 = 2,409.6
        #expect(BodyMath.maintenance(status: Self.status(kg: 80, fat: 0.2), activity: .light) == 2410)
        // No body fat: lean taken as 75% of weight, 60 kg.
        #expect(BodyMath.maintenance(status: Self.status(kg: 80, fat: nil), activity: .sedentary) == 2000)
    }

    @Test func goalsKeepTheCarbFatSplit() {
        let plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        let o = BodyMath.outlook(plan, status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        let g = BodyMath.goals(plan, outlook: o, healthConnected: false, carbs: 200, fat: 800.0 / 9)
        #expect(!g.useHealth)
        #expect(g.kcal == 2410 - 450)
        #expect(g.protein == 140)
        // 1,960 − 560 = 1,400 kcal left, split 50/50 like 800 kcal of carbs and 800 of fat.
        #expect(g.carbs == 175)
        #expect(g.fat == 80)
    }

    @Test func savedSplitDoesNotDrift() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.carbShare = BodyMath.carbShare(carbs: 230, fat: 75)
        let o = BodyMath.outlook(plan, status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        var carbs = 230.0, fat = 75.0
        for _ in 0..<5 {
            let g = BodyMath.goals(plan, outlook: o, healthConnected: false, carbs: carbs, fat: fat)
            carbs = g.carbs; fat = g.fat
        }
        let first = BodyMath.goals(plan, outlook: o, healthConnected: false, carbs: 230, fat: 75)
        #expect(carbs == first.carbs && fat == first.fat, "applying again keeps the same grams")
    }

    @Test func goalsUseHealthOnlyWhenConnected() {
        var plan = BodyPlan(target: .weight, goalWeightKg: 75, pace: 0.5)
        plan.maintenanceSource = .health
        let o = BodyMath.outlook(plan, status: Self.status(kg: 80, fat: nil), now: Self.now, calendar: Self.cal)
        #expect(BodyMath.goals(plan, outlook: o, healthConnected: true, carbs: 200, fat: 70).useHealth)
        #expect(BodyMath.goals(plan, outlook: o, healthConnected: true, carbs: 200, fat: 70).adjust == -450)
        #expect(!BodyMath.goals(plan, outlook: o, healthConnected: false, carbs: 200, fat: 70).useHealth)
    }

    @Test func goalsHaveAFloorAndCustomMaintenance() {
        var plan = BodyPlan(target: .weight, goalWeightKg: 40, pace: 1.0)
        plan.maintenanceSource = .custom
        plan.customMaintenance = 1500
        let o = BodyMath.outlook(plan, status: Self.status(kg: 60, fat: nil), now: Self.now, calendar: Self.cal)
        #expect(BodyMath.goals(plan, outlook: o, healthConnected: false, carbs: 100, fat: 50).kcal == BodyPlan.minimumKcal)
    }

    @Test func storedPlanRoundTrips() {
        let plan = BodyPlan(target: .weight, goalWeightKg: 75, pace: 0.75, setsGoals: false)
        #expect(BodyPlan.Stored(rawValue: BodyPlan.Stored(plan).rawValue).plan == plan)
        #expect(BodyPlan.Stored(rawValue: "").plan == nil)
        #expect(BodyPlan.Stored().rawValue == "")
    }

    @Test func applyWritesOnlyChanges() throws {
        let defaults = try #require(UserDefaults(suiteName: "BodyPlanTests.apply"))
        defaults.removePersistentDomain(forName: "BodyPlanTests.apply")
        let goals = PlanGoals(useHealth: true, adjust: -450, kcal: 2000, protein: 150, carbs: 200, fat: 60)
        #expect(goals.apply(to: defaults))
        #expect(!goals.apply(to: defaults))
        #expect(defaults.double(forKey: AppleHealth.Keys.maintenanceAdjust) == -450)
        #expect(defaults.bool(forKey: AppleHealth.Keys.maintenance))
        #expect(defaults.double(forKey: Goals.proteinKey) == 150)
    }
}
