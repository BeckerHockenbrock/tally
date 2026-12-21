import SwiftUI
import SwiftData
import Charts

/// The Plan tab: your weight against the goal, and this week's food against the targets. What you burn
/// has its own tab (`ExpenditureView`); the weekly check-in that turns it into targets runs here.
struct PlanView: View {
    /// When the plan was last saved (seconds since 2001), so a change checks in again.
    static let editedKey = "plan.edited"

    let bodyData: BodyData
    /// Goes up each time a widget asks for the week, to scroll to it.
    var weekRequests = 0
    /// Opens a day in Today.
    var onPickDay: (Date) -> Void

    @Environment(\.modelContext) private var context
    @Environment(AppleHealth.self) private var health
    @Query(sort: \BodyEntry.date) private var entries: [BodyEntry]
    @AppStorage(BodyPlan.key) private var stored = Stored<BodyPlan>()
    @AppStorage(BodyProfile.key) private var storedProfile = Stored<BodyProfile>()
    @AppStorage(Self.editedKey) private var edited = 0.0
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    @State private var diaryRevision = 0
    @State private var weighingIn = false
    @State private var editingEntry: BodyEntry?
    @State private var editingPlan = false
    @State private var section = PlanSection.overview

    private var readings: [BodyReading] { entries.map(BodyReading.init) + bodyData.healthReadings }
    private var profile: BodyProfile { storedProfile.value ?? BodyProfile() }

    var body: some View {
        let readings = readings
        let status = BodyMath.status(readings, profile: profile)
        let outlook = both(stored.value, status).map { BodyMath.outlook($0, status: $1) }
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        titleRow
                        SectionTabs(selection: $section)
                        if bodyData.needsHealthAccess && (section == .overview || section == .weight) { healthAccessCard }
                        switch section {
                        case .overview:
                            OverviewCalories(diaryRevision: diaryRevision) { show(.calories) }
                            if let status {
                                OverviewWeight(status: status, plan: stored.value, outlook: outlook) { show(.weight) }
                            } else {
                                emptyCard
                            }
                            OverviewMacros(diaryRevision: diaryRevision) { show(.macros) }
                        case .calories:
                            WeekCard(diaryRevision: diaryRevision, onPick: onPickDay) {
                                if let plan = stored.value, let outlook, let c = plan.lastCheckIn {
                                    CheckInFooter(plan: plan, checkIn: c, outlook: outlook,
                                                  checkInNow: { checkIn(force: true) }, useTargets: useTargets)
                                }
                            }
                            .id("week")
                        case .macros:
                            MacroWeek(diaryRevision: diaryRevision)
                        case .weight:
                            if let status {
                                WeightCard(status: status, plan: stored.value, outlook: outlook, readings: readings,
                                           editPlan: { editingPlan = true },
                                           editEntry: { id in editingEntry = entries.first { $0.id == id } })
                            } else {
                                emptyCard
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                .scrollIndicators(.hidden)
                .onChange(of: weekRequests) {
                    section = .calories
                    Task { withAnimation { scroll.scrollTo("week", anchor: .bottom) } }
                }
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .tabBarSpace()
        }
        .task(id: HealthKey(connected: health.isConnected, revision: health.bodyRevision)) { await loadHealth() }
        .task(id: diaryRevision) { bodyData.loadFood(context) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in diaryRevision += 1 }
        // The weekly check-in, once food and weigh-ins have loaded.
        .task(id: CheckInKey(ready: bodyData.foodLoaded && bodyData.healthLoaded, hasPlan: stored.value != nil, edited: edited,
                             day: Calendar.current.startOfDay(for: .now))) {
            guard bodyData.foodLoaded && bodyData.healthLoaded else { return }
            checkIn(force: false)
        }
        .sheet(isPresented: $weighingIn) { WeighInView(entry: nil, lastKg: status?.latestKg) }
        .sheet(item: $editingEntry) { entry in WeighInView(entry: entry) }
        .sheet(isPresented: $editingPlan) { PlanEditorView(readings: readings) }
    }

    private struct HealthKey: Hashable { let connected: Bool; let revision: Int }
    private struct CheckInKey: Hashable { let ready: Bool; let hasPlan: Bool; let edited: Double; let day: Date }

    // MARK: Data

    private func loadHealth() async {
        await bodyData.loadHealth(health)
        // Fill in the profile from Health where it's missing.
        if !profile.isComplete, health.isConnected {
            let h = await health.profile()
            var p = profile
            p.sex = p.sex ?? h.sex
            p.birthYear = p.birthYear ?? h.birthYear
            p.heightCm = p.heightCm ?? h.heightCm
            if p != profile { storedProfile = Stored(p) }
        }
        bodyData.healthFinished()
    }

    /// Runs the weekly check-in when it's due (or now, when asked): estimates expenditure, sets the
    /// week's targets, and writes them to the goals if the plan sets them.
    private func checkIn(force: Bool) {
        guard var plan = stored.value else { return }
        let snapshot = Snapshot(readings: readings, profile: profile, plan: plan, intake: bodyData.intake)
        guard let status = snapshot.status,
              force || BodyMath.isCheckInDue(plan, edited: edited > 0 ? Date(timeIntervalSinceReferenceDate: edited) : nil)
        else { return }
        if plan.carbShare == nil { plan.carbShare = BodyMath.carbShare(carbs: carbsGoal, fat: fatGoal) }
        let c = BodyMath.checkIn(plan, status: status, estimate: snapshot.estimate, carbs: carbsGoal, fat: fatGoal)
        plan = BodyMath.adding(c, to: plan)
        stored = Stored(plan)
        if plan.setsGoals { PlanGoals(c).apply() }
    }

    /// Lets the plan set the goals, starting with the last check-in's targets.
    private func useTargets() {
        guard var plan = stored.value else { return }
        plan.setsGoals = true
        stored = Stored(plan)
        if let c = plan.lastCheckIn { PlanGoals(c).apply() }
    }

    // MARK: Pieces

    private func show(_ s: PlanSection) {
        withAnimation(.snappy) { section = s }
    }

    private var titleRow: some View {
        HStack {
            Text("Plan").font(.system(size: 34, weight: .bold))
            Spacer()
            Button { weighingIn = true } label: {
                Image(systemName: "scalemass")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
            }
            .buttonStyle(.card)
            .accessibilityLabel("Weigh in")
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Start with a weigh-in").font(.headline)
            Text("Then set a goal, and Tally sets your calories and macros each week to keep you on pace.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Weigh in") { weighingIn = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.firstWeighIn")
            if !health.isConnected {
                Text("Using a smart scale? Connect Apple Health under Goals to bring its weigh-ins in.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

// MARK: - Weight

/// Trend weight, the chart toward the goal, and how far along you are.
private struct WeightCard: View {
    let status: BodyStatus
    let plan: BodyPlan?
    let outlook: PlanOutlook?
    let readings: [BodyReading]
    var editPlan: () -> Void
    var editEntry: (UUID) -> Void

    /// How far back the chart goes.
    static let days = 90
    /// How far ahead the projection is drawn.
    static let aheadDays = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Weight")
                Spacer()
                if let change = status.change30 {
                    Text("\(change < 0 ? "−" : "+")\(BodyUnit.text(abs(change))) in 30 days")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(BodyUnit.number(status.weightKg))
                    .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                Text(BodyUnit.symbol).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Trend weight \(BodyUnit.text(status.weightKg))")
            .accessibilityIdentifier("plan.trendWeight")
            if recent(status.days).count >= 2 { chart }
            if let plan, let outlook {
                goal(plan, outlook)
            } else {
                Button("Set a goal", action: editPlan)
                    .buttonStyle(.primary)
                    .accessibilityIdentifier("plan.setGoal")
            }
            Divider().overlay(Theme.hairline)
            NavigationLink {
                WeighInList(status: status, readings: readings.sorted { $0.date > $1.date }, edit: editEntry)
            } label: {
                HStack {
                    Text("Weigh-ins and body fat").font(.subheadline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(white: 0.4))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("plan.allWeighIns")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Goal

    @ViewBuilder private func goal(_ plan: BodyPlan, _ outlook: PlanOutlook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(goalTitle(plan, outlook)).font(.headline)
                    .accessibilityIdentifier("plan.goal")
                Spacer()
                Button("Edit", action: editPlan)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("plan.edit")
            }
            if let progress = outlook.progress { ProgressView(value: progress).tint(Theme.accent) }
            Text(paceLine(plan, outlook))
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("plan.pace")
            if plan.target == .bodyFat && status.bodyFatForMath == nil {
                Text("Add a weigh-in with body fat, or your height, age and sex, to work out your goal weight.")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func goalTitle(_ plan: BodyPlan, _ outlook: PlanOutlook) -> String {
        switch plan.target {
        case .bodyFat:
            "Goal \(BodyUnit.percent(plan.goalBodyFat ?? 0)) body fat"
                + (outlook.goalWeightKg.map { " · \(BodyUnit.text($0))" } ?? "")
        case .weight:
            "Goal \(BodyUnit.text(plan.goalWeightKg ?? 0))"
        }
    }

    private func paceLine(_ plan: BodyPlan, _ outlook: PlanOutlook) -> String {
        guard outlook.direction != .maintain else {
            return outlook.goalWeightKg == nil ? "Holding steady for now." : "You're there. The plan holds you steady."
        }
        var line = "\(BodyUnit.text(outlook.toGoKg)) to go · \(BodyUnit.text(abs(outlook.weeklyKg))) a week"
        if let date = outlook.goalDate {
            let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            let format: Date.FormatStyle = sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()
            line += " · \(date.formatted(format))"
        }
        return line
    }

    // MARK: Chart

    private func recent(_ values: [DayValue]) -> [DayValue] {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -Self.days, to: cal.startOfDay(for: .now)) ?? .now
        return values.filter { $0.date >= start }
    }

    /// Weigh-ins as dots, the trend as a line, the goal, and where the pace takes you (dashed).
    private var chart: some View {
        let points = recent(status.days), trend = recent(status.trend), projection = projectionLine
        let values = points.map(\.value) + trend.map(\.value) + projection.map(\.value) + [outlook?.goalWeightKg].compactMap { $0 }
        let low = (values.min() ?? status.weightKg) - 1, high = (values.max() ?? status.weightKg) + 1
        return Chart {
            ForEach(points, id: \.date) { p in
                PointMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)))
                    .symbolSize(14)
                    .foregroundStyle(Color(white: 0.4))
            }
            ForEach(trend, id: \.date) { p in
                LineMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)),
                         series: .value("Line", "Trend"))
                    .foregroundStyle(Theme.accent)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            ForEach(projection, id: \.date) { p in
                LineMark(x: .value("Day", p.date, unit: .day), y: .value("Weight", BodyUnit.display(p.value)),
                         series: .value("Line", "Plan"))
                    .foregroundStyle(Theme.accent.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4]))
            }
            if let goal = outlook?.goalWeightKg {
                RuleMark(y: .value("Goal", BodyUnit.display(goal)))
                    .foregroundStyle(Theme.accent.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal").font(.caption2).foregroundStyle(.secondary)
                    }
            }
        }
        .chartYScale(domain: BodyUnit.display(low)...BodyUnit.display(high))
        .tallyAxes()
        .frame(height: 170)
        .accessibilityLabel("Weight trend over the last \(Self.days) days")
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

/// Body composition, and every weigh-in in the last year. Tally's own can be edited; Health's come from other apps.
private struct WeighInList: View {
    let status: BodyStatus
    let readings: [BodyReading]
    var edit: (UUID) -> Void

    var body: some View {
        List {
            Section {
                let est = status.isBodyFatMeasured ? "" : " (est.)"
                HStack(spacing: 8) {
                    Tile(title: "Body fat\(est)", value: status.bodyFatForMath.map { BodyUnit.percent($0) } ?? "—")
                    Tile(title: "Lean mass", value: status.leanKg.map { BodyUnit.text($0) } ?? "—")
                    Tile(title: "Fat mass", value: status.fatKg.map { BodyUnit.text($0) } ?? "—")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                if status.bodyFatForMath == nil {
                    Text("Add body fat to a weigh-in, or your height, age and sex in the plan, to see lean and fat mass.")
                } else if !status.isBodyFatMeasured {
                    Text("Body fat estimated from your BMI, age and sex. A reading from your scale is more accurate.")
                }
            }
            Section {
                ForEach(readings) { r in WeighInRow(reading: r, edit: edit) }
            } header: {
                Text("Last weigh-in \(BodyUnit.text(status.latestKg)) \(relative(status.latestDate))")
            }
        }
        .navigationTitle("Weigh-ins")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tabBarSpace()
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

// MARK: - Check-in

/// Where the week's calorie target comes from, and the next check-in.
private struct CheckInFooter: View {
    let plan: BodyPlan
    let checkIn: CheckIn
    let outlook: PlanOutlook
    var checkInNow: () -> Void
    var useTargets: () -> Void

    var body: some View {
        Divider().overlay(Theme.hairline)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if plan.setsGoals {
                    Text("Target \(checkIn.kcal.kcalText) kcal").font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Text("Next check-in \(next.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("The plan suggests \(checkIn.kcal.kcalText) kcal").font(.subheadline.weight(.semibold)).monospacedDigit()
                    Text("\(Int(checkIn.protein)) g protein · \(Int(checkIn.carbs)) g carbs · \(Int(checkIn.fat)) g fat")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.target")
            Spacer(minLength: 0)
            if plan.setsGoals {
                Button("Update", action: checkInNow)
                    .buttonStyle(.pill)
                    .accessibilityLabel("Check in now")
                    .accessibilityIdentifier("plan.checkIn")
            } else {
                Button("Use", action: useTargets)
                    .buttonStyle(.pill)
                    .accessibilityLabel("Use the plan's targets")
                    .accessibilityIdentifier("plan.useTargets")
            }
        }
    }

    private var next: Date { Calendar.current.date(byAdding: .day, value: 7, to: checkIn.date) ?? checkIn.date }

    private var detail: String {
        let gap = checkIn.kcal - checkIn.expenditure
        guard abs(gap) >= 5 else { return "What you burn, to hold steady" }
        var text = "\(checkIn.expenditure.kcalText) burned \(gap < 0 ? "−" : "+") \(abs(gap).kcalText) to \(gap < 0 ? "lose" : "gain")"
        if checkIn.kcal == BodyPlan.minimumKcal { text += " (the lowest Tally sets)" }
        return text
    }
}

/// "today", "yesterday" or "on Dec 3".
private func relative(_ date: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(date) { return "today" }
    if cal.isDateInYesterday(date) { return "yesterday" }
    return "on \(date.formatted(.dateTime.month(.abbreviated).day()))"
}
