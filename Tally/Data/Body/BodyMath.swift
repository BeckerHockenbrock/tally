import Foundation

/// Body composition, the energy in a kg of weight change, starting estimates of expenditure, the goal
/// outlook and the targets a check-in sets. Pure functions, so they can be tested.
enum BodyMath {
    /// How much of a day's gap between the scale and the trend the trend closes (Hacker's Diet uses 0.1).
    static let smoothing = 0.1
    /// Body fat readings older than this are left out.
    static let bodyFatMaxAge = 90
    /// Within this of the goal counts as there.
    static let atGoalKg = 0.5
    /// Energy in a kg of fat tissue and of lean tissue (Hall 2008: 39.5 and 7.6 MJ/kg).
    static let fatKcalPerKg = 9441.0
    static let leanKcalPerKg = 1816.0

    // MARK: Weight

    /// Average weight per day, oldest first.
    static func days(_ readings: [BodyReading], calendar: Calendar = .current) -> [DayValue] {
        var sums: [Date: (Double, Int)] = [:]
        for r in readings {
            guard let kg = r.weightKg, kg > 0 else { continue }
            let day = calendar.startOfDay(for: r.date)
            let s = sums[day] ?? (0, 0)
            sums[day] = (s.0 + kg, s.1 + 1)
        }
        return sums.map { DayValue(date: $0.key, value: $0.value.0 / Double($0.value.1)) }.sorted { $0.date < $1.date }
    }

    /// Smoothed weight for showing where you are: each day the trend moves `smoothing` of the way to the
    /// scale; a gap of n days counts as n days of moving. (Expenditure uses a regression instead,
    /// which doesn't lag.)
    static func trend(_ days: [DayValue], calendar: Calendar = .current) -> [DayValue] {
        guard let first = days.first else { return [] }
        var out = [first]
        var value = first.value
        var last = first.date
        for d in days.dropFirst() {
            let gap = Double(max(1, calendar.dateComponents([.day], from: last, to: d.date).day ?? 1))
            value += (1 - pow(1 - smoothing, gap)) * (d.value - value)
            out.append(DayValue(date: d.date, value: value))
            last = d.date
        }
        return out
    }

    /// Body fat: the average of the readings in the two weeks up to the newest one (scales are noisy),
    /// when the newest is no older than `bodyFatMaxAge` days.
    static func bodyFat(_ readings: [BodyReading], now: Date, calendar: Calendar = .current) -> (value: Double, date: Date)? {
        let withFat = readings.filter { ($0.bodyFat ?? 0) > 0 }.sorted { $0.date < $1.date }
        guard let newest = withFat.last,
              let cutoff = calendar.date(byAdding: .day, value: -bodyFatMaxAge, to: now), newest.date >= cutoff,
              let from = calendar.date(byAdding: .day, value: -14, to: newest.date)
        else { return nil }
        let recent = withFat.filter { $0.date >= from }.compactMap(\.bodyFat)
        return (recent.reduce(0, +) / Double(recent.count), newest.date)
    }

    static func status(_ readings: [BodyReading], profile: BodyProfile = BodyProfile(), now: Date = .now,
                       calendar: Calendar = .current) -> BodyStatus? {
        let days = days(readings, calendar: calendar)
        let trend = trend(days, calendar: calendar)
        guard let current = trend.last,
              let latest = readings.filter({ ($0.weightKg ?? 0) > 0 }).max(by: { $0.date < $1.date }),
              let latestKg = latest.weightKg
        else { return nil }
        let fat = bodyFat(readings, now: now, calendar: calendar)
        var change: Double?
        if let first = trend.first, let monthAgo = calendar.date(byAdding: .day, value: -30, to: current.date),
           calendar.dateComponents([.day], from: first.date, to: current.date).day ?? 0 >= 14 {
            let then = trend.last { $0.date <= monthAgo } ?? first
            change = current.value - then.value
        }
        let estimate = fat == nil ? estimatedBodyFat(weightKg: current.value, profile: profile, now: now, calendar: calendar) : nil
        return BodyStatus(days: days, trend: trend, weightKg: current.value, latestKg: latestKg, latestDate: latest.date,
                          bodyFat: fat?.value, bodyFatDate: fat?.date, estimatedBodyFat: estimate, change30: change)
    }

    // MARK: Composition

    /// Body fat from BMI, age and sex (Deurenberg, Weststrate & Seidell 1991):
    /// BF% = 1.2 × BMI + 0.23 × age − 10.8 × (1 for men) − 5.4. About ±4 points for most adults.
    static func estimatedBodyFat(weightKg: Double, profile: BodyProfile, now: Date = .now,
                                 calendar: Calendar = .current) -> Double? {
        guard let sex = profile.sex, let age = profile.age(now: now, calendar: calendar),
              let cm = profile.heightCm, cm > 0 else { return nil }
        let bmi = weightKg / pow(cm / 100, 2)
        let percent = 1.2 * bmi + 0.23 * Double(age) - 10.8 * (sex == .male ? 1 : 0) - 5.4
        return min(0.6, max(0.04, percent / 100))
    }

    /// kcal per kg of weight lost or gained. How much of a change is lean tissue depends on how much fat
    /// you carry (Forbes 1987: ΔLean/ΔWeight = 10.4 / (10.4 + fat kg)); each part has its own energy
    /// (Hall 2008). About 6,500 kcal/kg at 20% body fat, nearer 8,000 with more fat to lose.
    static func energyDensity(fatKg: Double) -> Double {
        let leanShare = 10.4 / (10.4 + max(0, fatKg))
        return leanShare * leanKcalPerKg + (1 - leanShare) * fatKcalPerKg
    }

    static func energyDensity(_ status: BodyStatus) -> Double {
        energyDensity(fatKg: status.fatKg ?? status.weightKg * 0.25)
    }

    /// Resting calories: Katch-McArdle from measured lean mass when there's a body fat reading (it
    /// accounts for muscle), otherwise Mifflin-St Jeor from weight, height, age and sex. Without either,
    /// Katch-McArdle at an assumed 25% body fat.
    static func restingKcal(status: BodyStatus, profile: BodyProfile, now: Date = .now,
                            calendar: Calendar = .current) -> (kcal: Double, method: String) {
        if status.isBodyFatMeasured, let lean = status.leanKg {
            return (370 + 21.6 * lean, "Katch-McArdle")
        }
        if let sex = profile.sex, let age = profile.age(now: now, calendar: calendar), let cm = profile.heightCm, cm > 0 {
            return (10 * status.weightKg + 6.25 * cm - 5 * Double(age) + (sex == .male ? 5 : -161), "Mifflin-St Jeor")
        }
        return (370 + 21.6 * status.weightKg * 0.75, "Katch-McArdle at 25% body fat")
    }

    /// The starting estimate of expenditure, before your own data says otherwise.
    static func startingExpenditure(_ plan: BodyPlan, status: BodyStatus, profile: BodyProfile, now: Date = .now,
                                    calendar: Calendar = .current) -> Double {
        if plan.usesCustomStart { return plan.customMaintenance }
        let resting = restingKcal(status: status, profile: profile, now: now, calendar: calendar).kcal
        return (resting * plan.activity.factor / 10).rounded() * 10
    }

    // MARK: Goal

    static func outlook(_ plan: BodyPlan, status: BodyStatus, now: Date = .now, calendar: Calendar = .current) -> PlanOutlook {
        let current = status.weightKg
        let lean = status.leanKg
        let goalWeight: Double? = switch plan.target {
        case .weight: plan.goalWeightKg
        case .bodyFat: both(lean, plan.goalBodyFat).map { lean, fat in lean / (1 - min(0.6, fat)) }
        }
        let goalFat: Double? = switch plan.target {
        case .bodyFat: plan.goalBodyFat
        case .weight: both(lean, goalWeight).flatMap { lean, goal in goal > 0 ? max(0, (goal - lean) / goal) : nil }
        }

        let gap = (goalWeight ?? current) - current
        let direction: PlanOutlook.Direction = abs(gap) < atGoalKg ? .maintain : gap < 0 ? .lose : .gain
        let rate = plan.pace / 100
        let weeklyKg = direction == .maintain ? 0 : current * rate * (direction == .lose ? -1 : 1)
        let density = energyDensity(status)
        let adjust = weeklyKg / 7 * density

        // The pace is a share of each week's weight, so the weekly change shrinks as you lose:
        // weight after n weeks = now × (1 ∓ rate)ⁿ.
        var weeks: Double?
        if let goalWeight, goalWeight > 0 {
            switch direction {
            case .maintain: weeks = 0
            case .lose: weeks = log(goalWeight / current) / log(1 - rate)
            case .gain: weeks = log(goalWeight / current) / log(1 + rate)
            }
        }
        let goalDate = weeks.flatMap { calendar.date(byAdding: .day, value: Int(($0 * 7).rounded()), to: now) }

        var progress: Double?
        if let start = plan.startWeightKg, let goalWeight {
            let total = goalWeight - start
            progress = abs(total) < 0.01 ? 1 : min(1, max(0, (current - start) / total))
        }
        return PlanOutlook(goalWeightKg: goalWeight, goalBodyFat: goalFat, direction: direction, weeklyKg: weeklyKg,
                           energyDensity: density, dailyAdjust: adjust, toGoKg: direction == .maintain ? 0 : abs(gap),
                           weeks: weeks, goalDate: goalDate, progress: progress)
    }

    /// Protein from lean mass (measured or estimated), or 80% of weight as lean mass without either.
    static func protein(_ plan: BodyPlan, status: BodyStatus) -> Double {
        let lean = status.leanKg ?? status.weightKg * 0.8
        return (lean * plan.proteinPerKgLean / 5).rounded() * 5
    }

    /// The week's targets: expenditure plus the pace's surplus or deficit; protein from lean mass; the
    /// calories left split between carbs and fat in the plan's split, with fat kept at 20% or more.
    static func goals(_ plan: BodyPlan, outlook: PlanOutlook, status: BodyStatus, expenditure: Double,
                      carbs: Double, fat: Double) -> PlanGoals {
        func five(_ g: Double) -> Double { (g / 5).rounded() * 5 }
        let kcal = max(BodyPlan.minimumKcal, ((expenditure + outlook.dailyAdjust) / 10).rounded() * 10)
        let protein = min(protein(plan, status: status), kcal * 0.4 / 4)
        let rest = max(0, kcal - protein * 4)
        let carbShare = plan.carbShare ?? carbShare(carbs: carbs, fat: fat)
        let fatGrams = max(rest * (1 - carbShare) / 9, kcal * BodyPlan.minimumFatShare / 9)
        let carbGrams = max(0, (rest - fatGrams * 9) / 4)
        return PlanGoals(kcal: kcal, protein: five(protein), carbs: five(carbGrams), fat: five(fatGrams))
    }

    /// Carbs' share of the calories in `carbs` and `fat`.
    static func carbShare(carbs: Double, fat: Double) -> Double {
        let carbKcal = carbs * 4, fatKcal = fat * 9
        return carbKcal + fatKcal > 0 ? carbKcal / (carbKcal + fatKcal) : 0.5
    }

    // MARK: Check-ins

    /// A check-in is due a week after the last one, or after the plan was changed.
    static func isCheckInDue(_ plan: BodyPlan, edited: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let last = plan.lastCheckIn else { return true }
        if let edited, edited > last.date { return true }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last.date), to: calendar.startOfDay(for: now)).day ?? 0
        return days >= 7
    }

    static func checkIn(_ plan: BodyPlan, status: BodyStatus, estimate: ExpenditureEstimate, carbs: Double, fat: Double,
                        now: Date = .now, calendar: Calendar = .current) -> CheckIn {
        let outlook = outlook(plan, status: status, now: now, calendar: calendar)
        let g = goals(plan, outlook: outlook, status: status, expenditure: estimate.kcal, carbs: carbs, fat: fat)
        return CheckIn(date: now, expenditure: estimate.kcal, plusMinus: estimate.plusMinus, trendKg: status.weightKg,
                       kcal: g.kcal, protein: g.protein, carbs: g.carbs, fat: g.fat)
    }

    /// Adds a check-in, replacing one from the same day, keeping the last 26.
    static func adding(_ checkIn: CheckIn, to plan: BodyPlan, calendar: Calendar = .current) -> BodyPlan {
        var p = plan
        var list = (p.checkIns ?? []).filter { !calendar.isDate($0.date, inSameDayAs: checkIn.date) }
        list.append(checkIn)
        p.checkIns = Array(list.suffix(26))
        return p
    }
}

func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

extension BodyMath {
    /// How much the trend moved over the last `days`: from the trend on or before that day to the latest.
    /// When the trend starts a little later than that (within a third of the stretch), from its start. Nil when it
    /// doesn't reach back that far.
    static func trendChange(_ trend: [DayValue], days: Int, calendar: Calendar = .current) -> Double? {
        guard let last = trend.last, let first = trend.first,
              let from = calendar.date(byAdding: .day, value: -days, to: last.date),
              let slack = calendar.date(byAdding: .day, value: days / 3, to: from) else { return nil }
        if let past = trend.last(where: { $0.date <= from }) { return last.value - past.value }
        return first.date <= slack && first.date < last.date ? last.value - first.value : nil
    }
}
