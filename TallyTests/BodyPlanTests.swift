import Foundation
import Testing
@testable import Tally

/// The Plan tab's math: trend weight, body composition, energy density, the goal and the targets.
struct BodyPlanTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let profile = BodyProfile(sex: .male, birthYear: Self.cal.component(.year, from: now) - 35, heightCm: 180)

    static func reading(_ daysAgo: Int, kg: Double?, fat: Double? = nil, hour: Int = 7) -> BodyReading {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        return BodyReading(source: .tally(UUID()), date: day.addingTimeInterval(Double(hour) * 3600), weightKg: kg, bodyFat: fat)
    }

    static func status(kg: Double, fat: Double?, estimated: Double? = nil) -> BodyStatus {
        BodyStatus(days: [], trend: [], weightKg: kg, latestKg: kg, latestDate: now, bodyFat: fat,
                   bodyFatDate: fat.map { _ in now }, estimatedBodyFat: estimated, change30: nil)
    }

    // MARK: Weight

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

    @Test func statusEstimatesBodyFatWithoutAReading() throws {
        let readings = (0...40).map { Self.reading($0, kg: 80 + Double($0) * 0.1) }
        let status = try #require(BodyMath.status(readings, profile: Self.profile, now: Self.now, calendar: Self.cal))
        #expect(status.bodyFat == nil)
        #expect(status.estimatedBodyFat != nil)
        #expect(!status.isBodyFatMeasured)
        #expect(status.leanKg != nil)
        #expect(try #require(status.change30) < -2)
        // A measured reading wins over the estimate.
        let measured = try #require(BodyMath.status([Self.reading(0, kg: 80, fat: 0.2)], profile: Self.profile,
                                                    now: Self.now, calendar: Self.cal))
        #expect(measured.estimatedBodyFat == nil)
        #expect(abs(measured.leanKg! - 64) < 0.0001)
    }

    // MARK: Composition and energy

    @Test func deurenbergEstimate() {
        // BMI 24.69: 1.2 × 24.69 + 0.23 × 35 − 10.8 − 5.4 = 21.48%
        let bf = BodyMath.estimatedBodyFat(weightKg: 80, profile: Self.profile, now: Self.now, calendar: Self.cal)
        #expect(abs((bf ?? 0) - 0.2148) < 0.0005)
        #expect(BodyMath.estimatedBodyFat(weightKg: 80, profile: BodyProfile(), now: Self.now) == nil)
    }

    @Test func energyDensityFollowsBodyFat() {
        // 16 kg fat: 39% of a change is lean (Forbes), so 0.394 × 1,816 + 0.606 × 9,441 ≈ 6,438 kcal/kg.
        #expect(abs(BodyMath.energyDensity(fatKg: 16) - 6437.6) < 1)
        // More fat to lose: each kg is more fat, so more energy.
        #expect(BodyMath.energyDensity(fatKg: 40) > 7800)
        #expect(BodyMath.energyDensity(fatKg: 8) < 5500)
    }

    @Test func restingCaloriesPickTheFormula() {
        let measured = BodyMath.restingKcal(status: Self.status(kg: 80, fat: 0.2), profile: Self.profile, now: Self.now,
                                            calendar: Self.cal)
        #expect(abs(measured.kcal - 1752.4) < 0.01)
        #expect(measured.method == "Katch-McArdle")
        // 10 × 80 + 6.25 × 180 − 5 × 35 + 5 = 1,755
        let mifflin = BodyMath.restingKcal(status: Self.status(kg: 80, fat: nil), profile: Self.profile, now: Self.now,
                                           calendar: Self.cal)
        #expect(mifflin.kcal == 1755)
        var plan = BodyPlan()
        plan.activity = .light
        #expect(BodyMath.startingExpenditure(plan, status: Self.status(kg: 80, fat: nil), profile: Self.profile,
                                             now: Self.now, calendar: Self.cal) == 2410)
        plan.maintenanceSource = .custom
        plan.customMaintenance = 2750
        #expect(BodyMath.startingExpenditure(plan, status: Self.status(kg: 80, fat: nil), profile: Self.profile) == 2750)
    }

    // MARK: Goal

    @Test func bodyFatGoalKeepsLeanMassAndCompounds() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.startWeightKg = 82
        let o = BodyMath.outlook(plan, status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        #expect(abs(o.goalWeightKg! - 64 / 0.88) < 0.001)
        #expect(o.direction == .lose)
        #expect(abs(o.weeklyKg + 0.4) < 0.0001)
        // 0.4 kg a week at 6,438 kcal/kg ≈ 368 kcal a day.
        #expect(abs(o.dailyAdjust + 0.4 / 7 * 6437.6) < 0.5)
        // 80 × 0.995ⁿ = 72.73 → n = ln(0.909) / ln(0.995) ≈ 19.0 weeks.
        #expect(abs(o.weeks! - log((64 / 0.88) / 80) / log(0.995)) < 0.001)
        #expect(abs(o.progress! - 2 / (82 - 64 / 0.88)) < 0.001)
    }

    @Test func bodyFatGoalUsesTheEstimateWithoutAReading() {
        let o = BodyMath.outlook(BodyPlan(target: .bodyFat, goalBodyFat: 0.12),
                                 status: Self.status(kg: 80, fat: nil, estimated: 0.2), now: Self.now, calendar: Self.cal)
        #expect(abs(o.goalWeightKg! - 64 / 0.88) < 0.001)
        let none = BodyMath.outlook(BodyPlan(target: .bodyFat, goalBodyFat: 0.12), status: Self.status(kg: 80, fat: nil),
                                    now: Self.now, calendar: Self.cal)
        #expect(none.goalWeightKg == nil)
        #expect(none.direction == .maintain)
        #expect(none.weeks == nil)
    }

    @Test func weightGoalGainsAndAtGoalHolds() {
        let gain = BodyMath.outlook(BodyPlan(target: .weight, goalWeightKg: 85, pace: 0.25),
                                    status: Self.status(kg: 80, fat: 0.20), now: Self.now, calendar: Self.cal)
        #expect(gain.direction == .gain)
        #expect(gain.dailyAdjust > 0)
        #expect(abs(gain.goalBodyFat! - 21.0 / 85) < 0.0001)
        let at = BodyMath.outlook(BodyPlan(target: .weight, goalWeightKg: 80.3), status: Self.status(kg: 80, fat: nil),
                                  now: Self.now, calendar: Self.cal)
        #expect(at.direction == .maintain)
        #expect(at.dailyAdjust == 0)
        #expect(at.weeks == 0)
    }

    // MARK: Targets

    @Test func goalsFromExpenditure() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.carbShare = 0.5
        let status = Self.status(kg: 80, fat: 0.20)
        let o = BodyMath.outlook(plan, status: status, now: Self.now, calendar: Self.cal)
        let g = BodyMath.goals(plan, outlook: o, status: status, expenditure: 2410, carbs: 0, fat: 0)
        // 2,410 − 368 → 2,040
        #expect(g.kcal == 2040)
        // 64 kg lean × 2.2 = 140.8 → 140
        #expect(g.protein == 140)
        // 1,480 kcal left, half each: 82 g fat → 80, (1,480 − 740) / 4 = 185 g carbs.
        #expect(g.fat == 80)
        #expect(g.carbs == 185)
    }

    @Test func fatStaysAtLeastTwentyPercent() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.carbShare = 0.95
        let status = Self.status(kg: 80, fat: 0.20)
        let o = BodyMath.outlook(plan, status: status, now: Self.now, calendar: Self.cal)
        let g = BodyMath.goals(plan, outlook: o, status: status, expenditure: 2410, carbs: 0, fat: 0)
        // 20% of 2,040 kcal = 45 g fat.
        #expect(g.fat == 45)
        #expect(g.carbs == 270)
    }

    @Test func goalsHaveAFloor() {
        let plan = BodyPlan(target: .weight, goalWeightKg: 40, pace: 1.0)
        let status = Self.status(kg: 60, fat: nil)
        let o = BodyMath.outlook(plan, status: status, now: Self.now, calendar: Self.cal)
        #expect(BodyMath.goals(plan, outlook: o, status: status, expenditure: 1400, carbs: 100, fat: 50).kcal
                == BodyPlan.minimumKcal)
    }

    @Test func goalsAreStableWhenReapplied() {
        var plan = BodyPlan(target: .bodyFat, goalBodyFat: 0.12, pace: 0.5)
        plan.carbShare = BodyMath.carbShare(carbs: 230, fat: 75)
        let status = Self.status(kg: 80, fat: 0.20)
        let o = BodyMath.outlook(plan, status: status, now: Self.now, calendar: Self.cal)
        var carbs = 230.0, fat = 75.0
        for _ in 0..<5 {
            let g = BodyMath.goals(plan, outlook: o, status: status, expenditure: 2500, carbs: carbs, fat: fat)
            carbs = g.carbs; fat = g.fat
        }
        let first = BodyMath.goals(plan, outlook: o, status: status, expenditure: 2500, carbs: 230, fat: 75)
        #expect(carbs == first.carbs && fat == first.fat)
    }

    // MARK: Check-ins

    @Test func checkInsAreWeekly() {
        var plan = BodyPlan()
        #expect(BodyMath.isCheckInDue(plan, edited: nil, now: Self.now, calendar: Self.cal))
        let c = CheckIn(date: Self.now, expenditure: 2400, plusMinus: 200, trendKg: 80, kcal: 2000, protein: 150, carbs: 200, fat: 60)
        plan = BodyMath.adding(c, to: plan, calendar: Self.cal)
        let day = { (n: Int) in Self.now.addingTimeInterval(Double(n) * 86_400) }
        #expect(!BodyMath.isCheckInDue(plan, edited: nil, now: day(6), calendar: Self.cal))
        #expect(BodyMath.isCheckInDue(plan, edited: nil, now: day(7), calendar: Self.cal))
        #expect(BodyMath.isCheckInDue(plan, edited: day(1), now: day(2), calendar: Self.cal), "an edit checks in again")
        // Same day replaces; only 26 kept.
        plan = BodyMath.adding(c, to: plan, calendar: Self.cal)
        #expect(plan.checkIns?.count == 1)
        for i in 1...30 { plan = BodyMath.adding(CheckIn(date: day(i * 7), expenditure: 0, plusMinus: 0, trendKg: 0, kcal: 0,
                                                          protein: 0, carbs: 0, fat: 0), to: plan, calendar: Self.cal) }
        #expect(plan.checkIns?.count == 26)
    }

    @Test func storedRoundTripsAndReadsOlderPlans() {
        let plan = BodyPlan(target: .weight, goalWeightKg: 75, pace: 0.75, setsGoals: false)
        #expect(Stored(rawValue: Stored(plan).rawValue).value == plan)
        #expect(Stored<BodyPlan>(rawValue: "").value == nil)
        // A plan saved by the first version (no check-ins, "health" maintenance) still loads.
        let old = #"{"goalBodyFat":0.15,"pace":0.5,"target":"bodyFat","started":818403616.8,"proteinPerKgLean":2.2,"maintenanceSource":"health","customMaintenance":2500,"activity":"light","setsGoals":true,"startWeightKg":84.6}"#
        #expect(Stored<BodyPlan>(rawValue: old).value?.goalBodyFat == 0.15)
    }

    @Test func applyWritesAFixedGoal() throws {
        let defaults = try #require(UserDefaults(suiteName: "BodyPlanTests.apply"))
        defaults.removePersistentDomain(forName: "BodyPlanTests.apply")
        defaults.set(true, forKey: AppleHealth.Keys.maintenance)
        let goals = PlanGoals(kcal: 2000, protein: 150, carbs: 200, fat: 60)
        #expect(goals.apply(to: defaults))
        #expect(!goals.apply(to: defaults))
        #expect(!defaults.bool(forKey: AppleHealth.Keys.maintenance), "the plan's expenditure replaces Health's")
        #expect(defaults.double(forKey: Goals.kcalKey) == 2000)
    }
}

/// The expenditure filter, on made-up people whose real expenditure is known.
struct ExpenditureTests {
    static let cal = BodyPlanTests.cal
    static let end = BodyPlanTests.cal.startOfDay(for: BodyPlanTests.now)

    /// `days` days ending at `end`: eating `intake` a day while burning `burned`, weighed every
    /// `weighEvery` days with ± `noise` kg of scale noise.
    static func person(days: Int, intake: (Int) -> Double, burned: Double, density: Double, startKg: Double = 90,
                       weighEvery: Int = 1, noise: Double = 0.4, seed: UInt64 = 7) -> Expenditure.Data {
        var rng = SeededRandom(seed: seed)
        var food: [Date: Double] = [:]
        var weights: [DayValue] = []
        var kg = startKg
        for i in 0..<days {
            let day = cal.date(byAdding: .day, value: i - days + 1, to: end)!
            let eaten = intake(i)
            if eaten > 0 { food[day] = eaten }
            kg += (eaten - burned) / density
            if i % weighEvery == 0 { weights.append(DayValue(date: day, value: kg + rng.normal() * noise)) }
        }
        return Expenditure.Data(intake: food, weights: weights)
    }

    @Test func noDataStaysOnTheStart() {
        let e = Expenditure.estimate(Expenditure.Data(intake: [:], weights: []), through: Self.end, start: 2400,
                                     energyDensity: 7000, calendar: Self.cal)
        #expect(e.kcal == 2400)
        #expect(e.isLearning)
        #expect(e.plusMinus == Expenditure.startSigma)
    }

    @Test func learnsTheRealExpenditure() throws {
        // Formula says 2,200; this person really burns 2,700 and eats 2,200 (losing ~0.5 kg a week).
        let data = Self.person(days: 224, intake: { _ in 2200 }, burned: 2700, density: 7000)
        let e = Expenditure.estimate(data, through: Self.end, start: 2200, energyDensity: 7000, calendar: Self.cal)
        #expect(abs(e.kcal - 2700) < 80, "got \(e.kcal)")
        #expect(e.plusMinus < 120)
        #expect(e.countedBlocks == Expenditure.maxBlocks)
        let latest = try #require(e.latest)
        #expect(abs(latest.slopeKgPerDay * 7 + 0.5) < 0.15)
    }

    @Test func oneBlockMovesPartWay() {
        // A single month of data shouldn't throw the estimate all the way: it lands between the
        // formula and the data, and less sure than after months.
        let data = Self.person(days: 28, intake: { _ in 2200 }, burned: 2700, density: 7000)
        let e = Expenditure.estimate(data, through: Self.end, start: 2200, energyDensity: 7000, calendar: Self.cal)
        #expect(e.kcal > 2300 && e.kcal < 2700, "got \(e.kcal)")
        #expect(e.countedBlocks == 1)
    }

    @Test func partlyLoggedDaysAreLeftOut() {
        // Every fifth day only breakfast was logged (500 kcal); those days would drag intake down.
        let data = Self.person(days: 112, intake: { $0 % 5 == 0 ? 500 : 2500 }, burned: 2500, density: 7000)
        // Their real intake on those days was 2,500 too: rebuild the weights as if so.
        let truth = Self.person(days: 112, intake: { _ in 2500 }, burned: 2500, density: 7000)
        let e = Expenditure.estimate(Expenditure.Data(intake: data.intake, weights: truth.weights), through: Self.end,
                                     start: 2400, energyDensity: 7000, calendar: Self.cal)
        #expect(abs(e.kcal - 2500) < 100, "got \(e.kcal)")
        #expect((e.latest?.partialDays ?? 0) >= 5)
    }

    @Test func tooFewWeighInsDoNotCount() {
        let data = Self.person(days: 28, intake: { _ in 2200 }, burned: 2700, density: 7000, weighEvery: 10)
        let e = Expenditure.estimate(data, through: Self.end, start: 2200, energyDensity: 7000, calendar: Self.cal)
        #expect(e.isLearning)
        #expect(e.kcal == 2200)
        if case .weighIns = e.shortfall {} else { Issue.record("expected a weigh-in shortfall, got \(String(describing: e.shortfall))") }
    }

    @Test func regressionSlope() {
        let fit = Expenditure.regression(x: [0, 1, 2, 3, 4], y: [80, 79.9, 79.8, 79.7, 79.6])
        #expect(abs(fit.slope + 0.1) < 1e-9)
        #expect(fit.slopeError > 0, "a minimum noise is assumed")
    }
}

/// Repeatable randomness for the made-up weigh-ins.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }

    /// Standard normal (Box-Muller).
    mutating func normal() -> Double {
        let u = max(next(), 1e-12), v = next()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}
