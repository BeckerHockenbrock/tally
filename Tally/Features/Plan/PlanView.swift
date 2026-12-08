import SwiftUI
import SwiftData
import Charts

/// The Plan tab: where your body is now (trend weight, body fat, lean and fat mass), the goal, the
/// pace and finish date, and the calorie and protein goals the plan sets.
struct PlanView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppleHealth.self) private var health
    @Query(sort: \BodyEntry.date) private var entries: [BodyEntry]
    @AppStorage(BodyPlan.key) private var stored = BodyPlan.Stored()
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    /// Weigh-ins from other apps through Apple Health.
    @State private var healthReadings: [BodyReading] = []
    @State private var needsHealthAccess = false
    @State private var weighingIn = false
    @State private var editingEntry: BodyEntry?
    @State private var editingPlan = false

    /// A year of weigh-ins is plenty for the trend and the chart.
    static let historyDays = 365

    private var readings: [BodyReading] { entries.map(BodyReading.init) + healthReadings }

    var body: some View {
        let readings = readings
        let status = BodyMath.status(readings)
        let plan = stored.plan
        let outlook = zipStatus(plan, status).map { plan, status in BodyMath.outlook(plan, status: status) }
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    titleRow
                    if needsHealthAccess { healthAccessCard }
                    if let status {
                        NowCard(status: status)
                        if let plan, let outlook {
                            GoalCard(plan: plan, status: status, outlook: outlook) { editingPlan = true }
                            if status.days.count >= 2 { TrendCard(status: status, outlook: outlook, plan: plan) }
                            TargetsCard(plan: plan, outlook: outlook, goals: goals(plan, outlook),
                                        setsGoals: setsGoalsBinding)
                        } else {
                            setGoalCard
                            if status.days.count >= 2 { TrendCard(status: status, outlook: nil, plan: nil) }
                        }
                        WeighInsCard(readings: readings) { id in
                            editingEntry = entries.first { $0.id == id }
                        }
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
        .task(id: HealthKey(connected: health.isConnected, revision: health.bodyRevision)) {
            needsHealthAccess = await health.needsBodyAccess()
            let start = Calendar.current.date(byAdding: .day, value: -Self.historyDays, to: .now) ?? .distantPast
            healthReadings = await health.bodyReadings(since: start)
        }
        // Keeps the goals in step with the plan as the trend moves. Carbs and fat aren't part of the
        // id, so writing them doesn't run this again.
        .task(id: ApplyKey(plan: plan, adjust: outlook?.dailyAdjust, protein: outlook?.protein,
                           maintenance: outlook?.maintenance, connected: health.isConnected)) {
            guard var plan, plan.setsGoals, let outlook else { return }
            if plan.carbShare == nil {
                // Plans saved before the split was stored: take it from the goals once.
                plan.carbShare = BodyMath.carbShare(carbs: carbsGoal, fat: fatGoal)
                stored = BodyPlan.Stored(plan)
            }
            goals(plan, outlook).apply()
        }
        .sheet(isPresented: $weighingIn) { WeighInView(entry: nil, lastKg: status?.latestKg) }
        .sheet(item: $editingEntry) { entry in WeighInView(entry: entry) }
        .sheet(isPresented: $editingPlan) {
            if let status { PlanEditorView(status: status) }
        }
    }

    private struct HealthKey: Hashable { let connected: Bool; let revision: Int }
    /// What the goals depend on. Not the whole outlook: its finish date moves with the clock.
    private struct ApplyKey: Hashable {
        let plan: BodyPlan?
        let adjust, protein, maintenance: Double?
        let connected: Bool
    }

    private func zipStatus(_ plan: BodyPlan?, _ status: BodyStatus?) -> (BodyPlan, BodyStatus)? {
        guard let plan, let status else { return nil }
        return (plan, status)
    }

    private func goals(_ plan: BodyPlan, _ outlook: PlanOutlook) -> PlanGoals {
        BodyMath.goals(plan, outlook: outlook, healthConnected: health.isConnected, carbs: carbsGoal, fat: fatGoal)
    }

    private var setsGoalsBinding: Binding<Bool> {
        Binding(get: { stored.plan?.setsGoals ?? false },
                set: { on in
                    guard var plan = stored.plan else { return }
                    plan.setsGoals = on
                    stored = BodyPlan.Stored(plan)
                })
    }

    // MARK: Pieces

    private var titleRow: some View {
        HStack {
            Text("Plan").font(.system(size: 34, weight: .bold))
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
            Text("Let Tally read weight and body fat from Apple Health, and save the weigh-ins you log here.")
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
                .foregroundStyle(Color(white: 0.45))
                .padding(.top, 8)
            Text("Start with a weigh-in").font(.title3.bold())
            Text("Your weight, and body fat if your scale shows it. Then set a goal: a body fat % or a weight, and how fast to get there.")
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
            Text("Pick a body fat % or a weight and a pace. Tally works out the date you'd get there, and sets your calories and protein to match.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Set a goal") { editingPlan = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.setGoal")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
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
            HStack(spacing: 8) {
                Tile(title: "Body fat", value: status.bodyFat.map { BodyUnit.percent($0) } ?? "—")
                Tile(title: "Lean mass", value: status.leanKg.map { BodyUnit.text($0) } ?? "—")
                Tile(title: "Fat mass", value: status.fatKg.map { BodyUnit.text($0) } ?? "—")
            }
            if status.bodyFat == nil {
                Text("Add body fat to a weigh-in to see lean and fat mass.")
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
            Text(title).font(.caption).foregroundStyle(.secondary)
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
            if plan.target == .bodyFat && status.bodyFat == nil {
                Text("Add a weigh-in with body fat to work out your goal weight.")
                    .font(.footnote).foregroundStyle(.orange)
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
            return outlook.goalWeightKg == nil ? "Holding at maintenance for now." : "You're there. The plan keeps you at maintenance."
        case .lose, .gain:
            let verb = outlook.direction == .lose ? "Losing" : "Gaining"
            var line = "\(verb) \(BodyUnit.text(abs(outlook.weeklyKg))) a week"
            if let date = outlook.goalDate {
                let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
                let format: Date.FormatStyle = sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()
                line += " · there around \(date.formatted(format))"
            }
            return line
        }
    }
}

// MARK: - Trend chart

/// Daily weigh-ins as dots, the trend as a line, the goal, and where the pace takes you.
private struct TrendCard: View {
    let status: BodyStatus
    let outlook: PlanOutlook?
    let plan: BodyPlan?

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
            CardHeader("Trend")
            if points.count < 2 {
                Text("Weigh in on a few more days to see your trend.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            } else {
                Chart {
                    ForEach(points, id: \.date) { p in
                        PointMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)))
                            .symbolSize(18)
                            .foregroundStyle(Color(white: 0.45))
                    }
                    ForEach(trend, id: \.date) { p in
                        LineMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)),
                                 series: .value("Line", "Trend"))
                            .foregroundStyle(.white)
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
                    legend(Color(white: 0.45), "Weigh-ins", dot: true)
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

    /// From today's trend toward the goal at the plan's pace, up to `aheadDays` out or the goal.
    private var projectionLine: [DayValue] {
        guard let outlook, outlook.weeklyKg != 0, let goal = outlook.goalWeightKg, let weeks = outlook.weeks else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let days = min(Double(Self.aheadDays), weeks * 7)
        guard days >= 1, let end = cal.date(byAdding: .day, value: Int(days.rounded()), to: today) else { return [] }
        let endValue = days >= weeks * 7 ? goal : status.weightKg + outlook.weeklyKg * days / 7
        return [DayValue(date: today, value: status.weightKg), DayValue(date: end, value: endValue)]
    }
}

// MARK: - Targets

/// The calorie and protein goals the plan sets.
private struct TargetsCard: View {
    let plan: BodyPlan
    let outlook: PlanOutlook
    let goals: PlanGoals
    @Binding var setsGoals: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader("Daily targets")
            row("Calories", value: goals.useHealth ? "Burned \(sign)" : "\(goals.kcal.kcalText) kcal", detail: calorieDetail)
            Divider().overlay(Theme.hairline)
            row("Protein", value: "\(Int(goals.protein)) g", detail: proteinDetail, color: Theme.protein)
            Divider().overlay(Theme.hairline)
            Toggle(isOn: $setsGoals) {
                Text("Set my goals").font(.subheadline.weight(.semibold))
                Text(setsGoals ? "Today uses these, with \(Int(goals.carbs)) g carbs and \(Int(goals.fat)) g fat"
                     : "Off: your goals stay as you set them")
                    .font(.caption)
            }
            .tint(Theme.accent)
            .accessibilityIdentifier("plan.setsGoalsToggle")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var sign: String {
        goals.adjust == 0 ? "" : "\(goals.adjust < 0 ? "−" : "+") \(abs(goals.adjust).kcalText)"
    }

    private var calorieDetail: String {
        let adjust = outlook.dailyAdjust
        let change = adjust == 0 ? "" : " \(adjust < 0 ? "−" : "+") \(abs(adjust).kcalText)"
        if goals.useHealth {
            return "Calories burned each day, from Apple Health. Days without them use \(goals.kcal.kcalText)"
        }
        let base = plan.maintenanceSource == .custom ? "Your maintenance, \(plan.customMaintenance.kcalText)"
            : "Estimated maintenance \(outlook.maintenance.kcalText)"
        let floor = goals.kcal == BodyPlan.minimumKcal ? " (kept at \(BodyPlan.minimumKcal.kcalText) at least)" : ""
        return base + change + floor
    }

    private var proteinDetail: String {
        let perKg = plan.proteinPerKgLean.formatted(.number.precision(.fractionLength(1)))
        return outlook.proteinFromLean ? "\(perKg) g per kg of lean mass" : "\(perKg) g per kg of lean mass, assuming 20% body fat"
    }

    private func row(_ title: String, value: String, detail: String, color: Color = Theme.accent) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Text(value).font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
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
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(white: 0.4))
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
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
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
