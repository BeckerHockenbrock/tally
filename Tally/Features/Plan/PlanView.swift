import SwiftUI
import SwiftData
import Charts

/// The Plan tab: where your body is now, the goal, what you really burn (learned from your food and
/// weigh-ins, see `Expenditure`), and the targets set at each weekly check-in.
struct PlanView: View {
    /// When the plan was last saved (seconds since 2001), so a change checks in again.
    static let editedKey = "plan.edited"
    /// A year of weigh-ins and food covers the trend, the filter's blocks and the expenditure chart.
    static let historyDays = 365
    /// Weekly points on the expenditure chart.
    nonisolated static let chartWeeks = 12

    @Environment(\.modelContext) private var context
    @Environment(AppleHealth.self) private var health
    @Query(sort: \BodyEntry.date) private var entries: [BodyEntry]
    @AppStorage(BodyPlan.key) private var stored = Stored<BodyPlan>()
    @AppStorage(BodyProfile.key) private var storedProfile = Stored<BodyProfile>()
    @AppStorage(Self.editedKey) private var edited = 0.0
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    /// Weigh-ins from other apps through Apple Health.
    @State private var healthReadings: [BodyReading] = []
    @State private var healthLoaded = false
    @State private var needsHealthAccess = false
    /// kcal per logged day, up to yesterday.
    @State private var intake: [Date: Double] = [:]
    @State private var foodLoaded = false
    @State private var diaryRevision = 0
    @State private var weighingIn = false
    @State private var editingEntry: BodyEntry?
    @State private var editingPlan = false

    private var readings: [BodyReading] { entries.map(BodyReading.init) + healthReadings }
    private var profile: BodyProfile { storedProfile.value ?? BodyProfile() }

    var body: some View {
        let readings = readings
        let snapshot = Snapshot(readings: readings, profile: profile, plan: stored.value, intake: intake)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    titleRow
                    if needsHealthAccess { healthAccessCard }
                    if let status = snapshot.status {
                        NowCard(status: status)
                        if let plan = snapshot.plan, let outlook = snapshot.outlook {
                            GoalCard(plan: plan, status: status, outlook: outlook) { editingPlan = true }
                            TargetsCard(plan: plan, outlook: outlook, setsGoals: setsGoalsBinding) { checkIn(force: true) }
                        } else {
                            setGoalCard
                        }
                        ExpenditureCard(snapshot: snapshot)
                        if status.days.count >= 2 { TrendCard(status: status, outlook: snapshot.outlook) }
                        WeighInsCard(readings: readings) { id in editingEntry = entries.first { $0.id == id } }
                    } else {
                        emptyCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .tabBarSpace()
        }
        .task(id: HealthKey(connected: health.isConnected, revision: health.bodyRevision)) { await loadHealth() }
        .task(id: diaryRevision) { loadFood() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in diaryRevision += 1 }
        // The weekly check-in, once food and weigh-ins have loaded.
        .task(id: CheckInKey(ready: foodLoaded && healthLoaded, hasPlan: stored.value != nil, edited: edited,
                             day: Calendar.current.startOfDay(for: .now))) {
            guard foodLoaded && healthLoaded else { return }
            checkIn(force: false)
        }
        .sheet(isPresented: $weighingIn) {
            Group {
                WeighInView(entry: nil, lastKg: snapshot.status?.latestKg)
            }
            .presentationBackground(Theme.background)
        }
        .sheet(item: $editingEntry) { entry in
            Group {
                WeighInView(entry: entry)
            }
            .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $editingPlan) {
            Group {
                PlanEditorView(readings: readings)
            }
            .presentationBackground(Theme.background)
        }
    }

    private struct HealthKey: Hashable { let connected: Bool; let revision: Int }
    private struct CheckInKey: Hashable { let ready: Bool; let hasPlan: Bool; let edited: Double; let day: Date }

    // MARK: Data

    private func loadHealth() async {
        needsHealthAccess = await health.needsBodyAccess()
        let start = Calendar.current.date(byAdding: .day, value: -Self.historyDays, to: .now) ?? .distantPast
        healthReadings = await health.bodyReadings(since: start)
        // Fill in the profile from Health where it's missing.
        if !profile.isComplete, health.isConnected {
            let h = await health.profile()
            var p = profile
            p.sex = p.sex ?? h.sex
            p.birthYear = p.birthYear ?? h.birthYear
            p.heightCm = p.heightCm ?? h.heightCm
            if p != profile { storedProfile = Stored(p) }
        }
        healthLoaded = true
    }

    /// Food per day up to yesterday (today isn't over, so it would look like a low day).
    private func loadFood() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let count = Expenditure.blockDays * Expenditure.maxBlocks + 7 * Self.chartWeeks
        guard let start = cal.date(byAdding: .day, value: -count, to: today) else { return }
        let days = DiaryStats.days(from: start, count: count, context: context)
        intake = Dictionary(days.filter(\.isLogged).map { ($0.date, $0.total.kcal) }, uniquingKeysWith: +)
        foodLoaded = true
    }

    /// Runs the weekly check-in when it's due (or now, when asked): estimates expenditure, sets the
    /// week's targets, and writes them to the goals if the plan sets them.
    private func checkIn(force: Bool) {
        guard var plan = stored.value else { return }
        let snapshot = Snapshot(readings: readings, profile: profile, plan: plan, intake: intake)
        guard let status = snapshot.status,
              force || BodyMath.isCheckInDue(plan, edited: edited > 0 ? Date(timeIntervalSinceReferenceDate: edited) : nil)
        else { return }
        if plan.carbShare == nil { plan.carbShare = BodyMath.carbShare(carbs: carbsGoal, fat: fatGoal) }
        let c = BodyMath.checkIn(plan, status: status, estimate: snapshot.estimate, carbs: carbsGoal, fat: fatGoal)
        plan = BodyMath.adding(c, to: plan)
        stored = Stored(plan)
        if plan.setsGoals { PlanGoals(c).apply() }
    }

    private var setsGoalsBinding: Binding<Bool> {
        Binding(get: { stored.value?.setsGoals ?? false },
                set: { on in
                    guard var plan = stored.value else { return }
                    plan.setsGoals = on
                    stored = Stored(plan)
                    if on, let c = plan.lastCheckIn { PlanGoals(c).apply() }
                })
    }

    // MARK: Pieces

    private var titleRow: some View {
        HStack {
            Text("Plan").font(.largeTitle.bold())
            Spacer()
            Button { weighingIn = true } label: {
                Label("Weigh in", systemImage: "scalemass.fill")
            }
            .buttonStyle(.pill)
            .accessibilityIdentifier("plan.weighIn")
        }
    }

    private var healthAccessCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Use your scale's weigh-ins", systemImage: "heart.fill")
                .font(.headline)
                .symbolRenderingMode(.multicolor)
            Text("Let Tally read weight, body fat, height, age and sex from Apple Health, and save the weigh-ins you log here.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Allow in Health") { Task { await health.connect() } }
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.healthAccess")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "scalemass")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Palette.gray)
                .padding(.top, 8)
            Text("Start with a weigh-in").font(.title3.bold())
            Text("Your weight, and body fat if your scale shows it. Then set a goal, and Tally learns what you really burn from your food and weigh-ins.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Weigh in") { weighingIn = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.firstWeighIn")
            if !health.isConnected {
                Text("Using a smart scale? Connect Apple Health under Goals to bring its weigh-ins in.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .card()
    }

    private var setGoalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Set a goal").font(.headline)
            Text("Pick a body fat % or a weight and a pace. Each week Tally checks how your weight moved against what you ate, and sets your calories and macros to keep you on pace.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Set a goal") { editingPlan = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.setGoal")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Everything the Plan tab works out from the data, in one place.
struct Snapshot {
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
        history = (0..<PlanView.chartWeeks).reversed().compactMap { week in
            guard let end = calendar.date(byAdding: .day, value: -7 * week, to: yesterday) else { return nil }
            let e = week == 0 ? current
                : Expenditure.estimate(data, through: end, start: start, energyDensity: density, calendar: calendar)
            return e.isLearning ? nil : (end, e.kcal, e.plusMinus)
        }
    }
}

// MARK: - Now

/// Trend weight, the last weigh-in, and body composition.
private struct NowCard: View {
    let status: BodyStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Now")
                Spacer()
                if let change = status.change30 {
                    Text("\(change < 0 ? "−" : "+")\(BodyUnit.text(abs(change))) in 30 days")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(BodyUnit.number(status.weightKg))
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(BodyUnit.symbol).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text("Trend weight · last weigh-in \(BodyUnit.text(status.latestKg)) \(relative(status.latestDate))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.trendWeight")
            let est = status.isBodyFatMeasured ? "" : " (est.)"
            HStack(spacing: 8) {
                Tile(title: "Body fat\(est)", value: status.bodyFatForMath.map { BodyUnit.percent($0) } ?? "—")
                Tile(title: "Lean mass", value: status.leanKg.map { BodyUnit.text($0) } ?? "—")
                Tile(title: "Fat mass", value: status.fatKg.map { BodyUnit.text($0) } ?? "—")
            }
            if status.bodyFatForMath == nil {
                Text("Add body fat to a weigh-in, or your height, age and sex in the plan, to see lean and fat mass.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if !status.isBodyFatMeasured {
                Text("Body fat estimated from your BMI, age and sex. A reading from your scale is more accurate.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct Tile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Goal

/// The goal, progress since the plan started, the pace and the finish date.
private struct GoalCard: View {
    let plan: BodyPlan
    let status: BodyStatus
    let outlook: PlanOutlook
    var edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Goal")
                Spacer()
                Button("Edit", action: edit)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("plan.edit")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.title2.bold())
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.goal")
            if let progress = outlook.progress, let start = plan.startWeightKg {
                VStack(spacing: 6) {
                    ProgressView(value: progress).tint(Theme.accent)
                    HStack {
                        Text("Started at \(BodyUnit.text(start))")
                        Spacer()
                        Text(outlook.direction == .maintain ? "At your goal" : "\(BodyUnit.text(outlook.toGoKg)) to go")
                    }
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Text(paceLine)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("plan.pace")
            if plan.target == .bodyFat && status.bodyFatForMath == nil {
                Text("Add a weigh-in with body fat, or your height, age and sex, to work out your goal weight.")
                    .font(.footnote).foregroundStyle(Theme.over)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var title: String {
        switch plan.target {
        case .bodyFat: "\(BodyUnit.percent(plan.goalBodyFat ?? 0)) body fat"
        case .weight: BodyUnit.text(plan.goalWeightKg ?? 0)
        }
    }

    private var subtitle: String? {
        switch plan.target {
        case .bodyFat: outlook.goalWeightKg.map { "about \(BodyUnit.text($0))" }
        case .weight: outlook.goalBodyFat.map { "about \(BodyUnit.percent($0)) body fat" }
        }
    }

    private var paceLine: String {
        switch outlook.direction {
        case .maintain:
            return outlook.goalWeightKg == nil ? "Holding at maintenance for now." : "You're there. The plan holds you at your expenditure."
        case .lose, .gain:
            let verb = outlook.direction == .lose ? "Losing" : "Gaining"
            let pace = plan.pace.formatted(.number.precision(.fractionLength(0...2)))
            var line = "\(verb) \(pace)% a week, \(BodyUnit.text(abs(outlook.weeklyKg))) now"
            if let date = outlook.goalDate {
                let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
                let format: Date.FormatStyle = sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()
                line += " · there around \(date.formatted(format))"
            }
            return line
        }
    }
}

// MARK: - Targets

/// This week's targets from the last check-in.
private struct TargetsCard: View {
    let plan: BodyPlan
    let outlook: PlanOutlook
    @Binding var setsGoals: Bool
    var checkInNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("This week")
                Spacer()
                if let c = plan.lastCheckIn {
                    Text("Checked in \(c.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let c = plan.lastCheckIn {
                row("Calories", value: "\(c.kcal.kcalText) kcal", detail: calorieDetail(c), color: Theme.accent)
                Divider().overlay(Theme.hairline)
                row("Protein", value: "\(Int(c.protein)) g",
                    detail: "\(plan.proteinPerKgLean.formatted(.number.precision(.fractionLength(1)))) g per kg of lean mass",
                    color: Theme.protein)
                Divider().overlay(Theme.hairline)
                HStack(spacing: 8) {
                    macro("Carbs", c.carbs, Theme.carbs)
                    macro("Fat", c.fat, Theme.fat)
                }
                HStack {
                    Text("Next check-in \(nextCheckIn(c).formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check in now", action: checkInNow)
                        .buttonStyle(.pill)
                        .accessibilityIdentifier("plan.checkIn")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            Divider().overlay(Theme.hairline)
            Toggle(isOn: $setsGoals) {
                Text("Set my goals").font(.subheadline.weight(.semibold))
                Text(setsGoals ? "Today uses these until the next check-in" : "Off: your goals stay as you set them")
                    .font(.caption)
            }
            .tint(Theme.accent)
            .accessibilityIdentifier("plan.setsGoalsToggle")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func calorieDetail(_ c: CheckIn) -> String {
        let gap = c.kcal - c.expenditure
        guard abs(gap) >= 5 else { return "Your expenditure: holding steady" }
        let sign = gap < 0 ? "−" : "+"
        let verb = outlook.direction == .gain ? "gain" : "lose"
        var text = "Expenditure \(c.expenditure.kcalText) \(sign) \(abs(gap).kcalText) to \(verb) \(BodyUnit.text(abs(outlook.weeklyKg))) a week"
        if c.kcal == BodyPlan.minimumKcal { text += " (kept at \(BodyPlan.minimumKcal.kcalText) at least)" }
        return text
    }

    private func nextCheckIn(_ c: CheckIn) -> Date {
        Calendar.current.date(byAdding: .day, value: 7, to: c.date) ?? c.date
    }

    private func row(_ title: String, value: String, detail: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(value).font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func macro(_ title: String, _ grams: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Text("\(Int(grams)) g").font(.headline).monospacedDigit()
        }
        .padding(12)
        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Expenditure

/// What you burn: the estimate, how sure it is, how it moved, and the numbers behind it.
private struct ExpenditureCard: View {
    let snapshot: Snapshot

    private var e: ExpenditureEstimate { snapshot.estimate }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Expenditure")
                Spacer()
                Text(e.isLearning ? "Starting estimate" : "Learned from your data")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(e.isLearning ? Color.secondary : Theme.accent)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(e.kcal.kcalText).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                Text("kcal a day").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text("± \(Int((e.plusMinus / 10).rounded() * 10))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.expenditure")
            if snapshot.history.count >= 2 { chart }
            if let b = e.latest {
                VStack(spacing: 8) {
                    fact("Average intake", "\(((b.intake / 10).rounded() * 10).kcalText) kcal",
                         detail: "\(b.loggedDays) of \(Expenditure.blockDays) days" + (b.partialDays > 0 ? ", \(b.partialDays) partly logged left out" : ""))
                    fact("Weight change", "\(signed(BodyUnit.display(b.slopeKgPerDay * 7), digits: 2)) \(BodyUnit.symbol)/wk",
                         detail: "fit to \(b.weighInDays) weigh-in days")
                    fact(b.storedKcalPerDay < 0 ? "From body stores" : "Into body stores",
                         "\(abs(b.storedKcalPerDay).kcalText) kcal", detail: "per day")
                }
            } else if let why = e.shortfall {
                Text(shortfallText(why)).font(.footnote).foregroundStyle(Theme.over)
            }
            Text(footnote).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var chart: some View {
        Chart {
            ForEach(snapshot.history, id: \.date) { p in
                AreaMark(x: .value("Week", p.date), yStart: .value("Low", p.kcal - p.plusMinus),
                         yEnd: .value("High", p.kcal + p.plusMinus))
                    .foregroundStyle(Theme.accent.opacity(0.15))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Week", p.date), y: .value("kcal", p.kcal))
                    .foregroundStyle(Theme.accent)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel()
            }
        }
        .frame(height: 130)
        .accessibilityLabel("Expenditure over the last \(snapshot.history.count) weeks")
    }

    private var footnote: String {
        let start = e.start.kcalText
        let source: String
        if snapshot.plan?.usesCustomStart == true {
            source = "your number"
        } else if let status = snapshot.status {
            source = "\(BodyMath.restingKcal(status: status, profile: snapshot.profile).method) × \((snapshot.plan ?? BodyPlan()).activity.factor.formatted()) activity"
        } else {
            source = "a formula"
        }
        if e.isLearning {
            return "Started at \(start) kcal from \(source). Tally learns your real number from 4-week stretches of food and weigh-ins: calories eaten minus the energy your weight change stored or released."
        }
        return "Started at \(start) kcal from \(source). Each 4-week stretch of food and weigh-ins moves the estimate toward what you really burn, weighted by how steady the data is."
    }

    private func shortfallText(_ why: Expenditure.Shortfall) -> String {
        switch why {
        case .food(let logged):
            "To learn from your data: log food on at least \(Expenditure.minLoggedDays) of the last \(Expenditure.blockDays) days (\(logged) so far)."
        case .weighIns(let days, let span):
            "To learn from your data: weigh in on at least \(Expenditure.minWeighInDays) days spread over \(Expenditure.minWeighInSpan)+ days (\(days) over \(span) so far)."
        }
    }

    private func signed(_ value: Double, digits: Int) -> String {
        let text = abs(value).formatted(.number.precision(.fractionLength(digits)))
        return value < 0 ? "−\(text)" : "+\(text)"
    }

    private func fact(_ title: String, _ value: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Trend chart

/// Daily weigh-ins as dots, the trend as a line, the goal, and where the pace takes you.
private struct TrendCard: View {
    let status: BodyStatus
    let outlook: PlanOutlook?

    /// How far back the chart goes.
    static let days = 90
    /// How far ahead the projection is drawn.
    static let aheadDays = 60

    var body: some View {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -Self.days, to: cal.startOfDay(for: .now)) ?? .now
        let points = status.days.filter { $0.date >= start }
        let trend = status.trend.filter { $0.date >= start }
        let projection = projectionLine
        let values = points.map(\.value) + trend.map(\.value) + projection.map(\.value) + [outlook?.goalWeightKg].compactMap { $0 }
        let low = (values.min() ?? status.weightKg) - 1, high = (values.max() ?? status.weightKg) + 1

        VStack(alignment: .leading, spacing: 10) {
            CardHeader("Weight")
            if points.count < 2 {
                Text("Weigh in on a few more days to see your trend.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            } else {
                Chart {
                    ForEach(points, id: \.date) { p in
                        PointMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)))
                            .symbolSize(18)
                            .foregroundStyle(Palette.gray)
                    }
                    ForEach(trend, id: \.date) { p in
                        LineMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)),
                                 series: .value("Line", "Trend"))
                            .foregroundStyle(Palette.white)
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                    ForEach(projection, id: \.date) { p in
                        LineMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)),
                                 series: .value("Line", "Plan"))
                            .foregroundStyle(Theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
                    }
                    if let goal = outlook?.goalWeightKg {
                        RuleMark(y: .value("Goal", BodyUnit.display(goal)))
                            .foregroundStyle(Theme.accent.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("Goal \(BodyUnit.text(goal, digits: 0))").font(.caption2).foregroundStyle(Theme.accent)
                            }
                    }
                }
                .chartYScale(domain: BodyUnit.display(low)...BodyUnit.display(high))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel()
                    }
                }
                .frame(height: 190)
                .accessibilityLabel("Weight trend over the last \(Self.days) days")
                HStack(spacing: 14) {
                    legend(Palette.gray, "Weigh-ins", dot: true)
                    legend(.white, "Trend")
                    if !projection.isEmpty { legend(Theme.accent, "Plan") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func legend(_ color: Color, _ text: String, dot: Bool = false) -> some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) } else { Capsule().fill(color).frame(width: 14, height: 3) }
            Text(text)
        }
    }

    /// From today's trend toward the goal at the plan's pace (a share of body weight each week, so it
    /// curves gently), up to `aheadDays` out or the goal.
    private var projectionLine: [DayValue] {
        guard let outlook, outlook.weeklyKg != 0, let goal = outlook.goalWeightKg, let weeks = outlook.weeks else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let rate = outlook.weeklyKg / status.weightKg
        let lastDay = Int(min(Double(Self.aheadDays), weeks * 7).rounded())
        guard lastDay >= 1 else { return [] }
        return stride(from: 0, through: lastDay, by: 7).map { $0 } .appendingIfNeeded(lastDay).compactMap { d in
            guard let date = cal.date(byAdding: .day, value: d, to: today) else { return nil }
            let value = d == lastDay && Double(d) >= weeks * 7 ? goal : status.weightKg * pow(1 + rate, Double(d) / 7)
            return DayValue(date: date, value: value)
        }
    }
}

private extension Array where Element == Int {
    func appendingIfNeeded(_ value: Int) -> [Int] { last == value ? self : self + [value] }
}

// MARK: - Weigh-ins

/// The latest weigh-ins, with the rest a tap away. Tally's own can be edited; Health's come from other apps.
private struct WeighInsCard: View {
    let readings: [BodyReading]
    var edit: (UUID) -> Void

    var body: some View {
        let sorted = readings.sorted { $0.date > $1.date }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                CardHeader("Weigh-ins")
                Spacer()
                if sorted.count > 5 {
                    NavigationLink("All \(sorted.count)") { WeighInList(readings: sorted, edit: edit) }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("plan.allWeighIns")
                }
            }
            .padding(.bottom, 4)
            ForEach(sorted.prefix(5)) { r in
                WeighInRow(reading: r, edit: edit)
                if r.id != sorted.prefix(5).last?.id { Divider().overlay(Theme.hairline) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct WeighInRow: View {
    let reading: BodyReading
    var edit: (UUID) -> Void

    var body: some View {
        Button {
            if let id = reading.tallyID { edit(id) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.subheadline)
                    Text(reading.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let fat = reading.bodyFat {
                    Text(BodyUnit.percent(fat)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(reading.weightKg.map { BodyUnit.text($0) } ?? "—")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .frame(minWidth: 72, alignment: .trailing)
                if reading.tallyID == nil {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
                        .accessibilityLabel("From Apple Health")
                } else {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reading.tallyID == nil)
    }
}

/// Every weigh-in in the last year.
private struct WeighInList: View {
    let readings: [BodyReading]
    var edit: (UUID) -> Void

    var body: some View {
        List(readings) { r in
            WeighInRow(reading: r, edit: edit)
        }
        .navigationTitle("Weigh-ins")
        .navigationBarTitleDisplayMode(.inline)
        .tabBarSpace()
    }
}

private struct CardHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.title3.bold()).foregroundStyle(Palette.white)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "today", "yesterday" or "on Dec 3".
private func relative(_ date: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(date) { return "today" }
    if cal.isDateInYesterday(date) { return "yesterday" }
    return "on \(date.formatted(.dateTime.month(.abbreviated).day()))"
}
