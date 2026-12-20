import SwiftUI
import SwiftData

/// What the Plan and Expenditure tabs both work from: weigh-ins from Apple Health and calories per day.
/// The Plan tab loads it (every tab stays alive, so it's always there to do it).
@MainActor @Observable
final class BodyData {
    /// A year of weigh-ins covers the trend, the filter's blocks and the expenditure chart.
    static let historyDays = 365

    /// Weigh-ins from other apps through Apple Health.
    private(set) var healthReadings: [BodyReading] = []
    private(set) var healthLoaded = false
    private(set) var needsHealthAccess = false
    /// kcal per logged day, up to yesterday.
    private(set) var intake: [Date: Double] = [:]
    private(set) var foodLoaded = false

    func loadHealth(_ health: AppleHealth) async {
        needsHealthAccess = await health.needsBodyAccess()
        let start = Calendar.current.date(byAdding: .day, value: -Self.historyDays, to: .now) ?? .distantPast
        healthReadings = await health.bodyReadings(since: start)
    }

    func healthFinished() { healthLoaded = true }

    /// Food per day up to yesterday (today isn't over, so it would look like a low day).
    func loadFood(_ context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let count = Expenditure.blockDays * Expenditure.maxBlocks + 7 * Snapshot.chartWeeks
        guard let start = cal.date(byAdding: .day, value: -count, to: today) else { return }
        let days = DiaryStats.days(from: start, count: count, context: context)
        intake = Dictionary(days.filter(\.isLogged).map { ($0.date, $0.total.kcal) }, uniquingKeysWith: +)
        foodLoaded = true
    }
}

/// Everything the Plan and Expenditure tabs work out from the data, in one place.
struct Snapshot {
    /// Weekly points on the expenditure chart.
    static let chartWeeks = 12

    let status: BodyStatus?
    let plan: BodyPlan?
    let outlook: PlanOutlook?
    let profile: BodyProfile
    /// Expenditure through yesterday.
    let estimate: ExpenditureEstimate
    /// Weekly estimates for the chart, oldest first, once the filter has data.
    let history: [(date: Date, kcal: Double, plusMinus: Double)]

    init(readings: [BodyReading], profile: BodyProfile, plan: BodyPlan?, intake: [Date: Double], now: Date = .now,
         calendar: Calendar = .current) {
        let status = BodyMath.status(readings, profile: profile, now: now, calendar: calendar)
        self.status = status
        self.plan = plan
        self.profile = profile
        outlook = both(plan, status).map { BodyMath.outlook($0, status: $1, now: now, calendar: calendar) }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        guard let status else {
            estimate = ExpenditureEstimate(kcal: 0, plusMinus: 0, start: 0, countedBlocks: 0)
            history = []
            return
        }
        let start = BodyMath.startingExpenditure(plan ?? BodyPlan(), status: status, profile: profile, now: now, calendar: calendar)
        let data = Expenditure.Data(intake: intake, weights: status.days)
        let density = BodyMath.energyDensity(status)
        let current = Expenditure.estimate(data, through: yesterday, start: start, energyDensity: density, calendar: calendar)
        estimate = current
        history = (0..<Self.chartWeeks).reversed().compactMap { week in
            guard let end = calendar.date(byAdding: .day, value: -7 * week, to: yesterday) else { return nil }
            let e = week == 0 ? current
                : Expenditure.estimate(data, through: end, start: start, energyDensity: density, calendar: calendar)
            return e.isLearning ? nil : (end, e.kcal, e.plusMinus)
        }
    }
}
