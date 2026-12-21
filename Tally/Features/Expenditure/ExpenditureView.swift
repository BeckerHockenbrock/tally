import SwiftUI
import SwiftData
import Charts

/// The Expenditure tab: how many calories you burn a day. Apple Health's record (today, the last 30
/// days, steps, workouts) sits next to the number Tally learns from your food and weigh-ins (see `Expenditure`).
struct ExpenditureView: View {
    let bodyData: BodyData

    @Environment(AppleHealth.self) private var health
    @Query(sort: \BodyEntry.date) private var entries: [BodyEntry]
    @AppStorage(BodyPlan.key) private var stored = Stored<BodyPlan>()
    @AppStorage(BodyProfile.key) private var storedProfile = Stored<BodyProfile>()
    @State private var weighingIn = false
    @State private var activity: [ActivityDay] = []
    @State private var workouts: [WorkoutRecord] = []
    @State private var needsActivityAccess = false

    /// Today and the 30 days before it.
    static let activityDays = ActivitySummary.windowDays + 1

    var body: some View {
        let snapshot = Snapshot(readings: entries.map(BodyReading.init) + bodyData.healthReadings,
                                profile: storedProfile.value ?? BodyProfile(), plan: stored.value, intake: bodyData.intake)
        let window = ActivitySummary.window(now: .now)
        let healthAverage = ActivitySummary.averageBurn(activity, in: window)
        let estimate = snapshot.status != nil ? snapshot.estimate : nil
        let learned = estimate.flatMap { $0.isLearning ? nil : $0.kcal }
        let today = activity.last.flatMap { $0.resting != nil || $0.active != nil ? $0 : nil }
        let past = activity.filter { window.contains($0.date) }
        let weekdays = ActivitySummary.weekdayActive(activity, in: window)
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text("Expenditure").font(.system(size: 34, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if health.isAvailable, !health.isConnected {
                        healthCard("See what you burn each day",
                                   "Connect Apple Health to bring in your calories burned and workouts.",
                                   button: "Connect Apple Health", id: "expenditure.connect")
                    } else if needsActivityAccess {
                        healthCard("Add steps and workouts",
                                   "Let Tally read your steps and workouts from Apple Health.",
                                   button: "Allow in Health", id: "expenditure.activityAccess")
                    }
                    if estimate != nil || today != nil {
                        HeroCard(estimate: estimate, healthAverage: healthAverage, today: today)
                    }
                    if estimate == nil { emptyCard }
                    if healthAverage != nil {
                        TrendCard(days: past, learned: learned, average: healthAverage)
                    }
                    if weekdays.filter({ $0.average != nil }).count >= 5 {
                        WeekdayCard(weekdays: weekdays)
                    }
                    if let steps = ActivitySummary.averageSteps(activity, in: window) {
                        StepsCard(days: activity, average: steps)
                    }
                    let recent = workouts.filter { $0.start >= window.lowerBound }
                    if !recent.isEmpty { WorkoutsCard(workouts: recent) }
                    if let estimate {
                        if let block = estimate.latest {
                            BalanceCard(block: block)
                        } else if let why = estimate.shortfall {
                            NeedsCard(shortfall: why, isLearning: estimate.isLearning)
                        }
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
        .task(id: ActivityKey(connected: health.isConnected, revision: health.activityRevision,
                              day: Calendar.current.startOfDay(for: .now))) { await loadActivity() }
        .sheet(isPresented: $weighingIn) { WeighInView(entry: nil) }
    }

    private struct ActivityKey: Hashable { let connected: Bool; let revision: Int; let day: Date }

    private func loadActivity() async {
        needsActivityAccess = await health.needsActivityAccess()
        let since = ActivitySummary.window(now: .now).lowerBound
        async let days = health.activityDays(count: Self.activityDays)
        async let recent = health.workouts(since: since)
        (activity, workouts) = await (days, recent)
    }

    private func healthCard(_ title: String, _ text: String, button: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "heart.fill").font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
            Button(button) { Task { await health.connect() } }
                .buttonStyle(.primary)
                .disabled(health.isRequestingAccess)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Learn what you really burn").font(.headline)
            Text("Log your food and weigh in a few times a week. Tally compares the two to learn how many calories you burn a day.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Weigh in") { weighingIn = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("expenditure.weighIn")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
    }
}

/// Resting calories: soft white. Active: Tally's orange.
private enum Burn {
    static let resting = Color(white: 0.82)
    static let active = Theme.active
    static let restingFill = LinearGradient(colors: [Color(white: 0.8).opacity(0.45), Color(white: 0.8).opacity(0.08)],
                                            startPoint: .top, endPoint: .bottom)
    static let activeFill = LinearGradient(colors: [Theme.active, Theme.active.opacity(0.35)],
                                           startPoint: .top, endPoint: .bottom)
}

// MARK: - Hero

/// Today's burn as a ring filling toward your usual day, next to the number Tally has learned.
private struct HeroCard: View {
    let estimate: ExpenditureEstimate?
    let healthAverage: Double?
    let today: ActivityDay?

    @State private var shown = false

    var body: some View {
        let resting = today?.resting ?? 0, active = today?.active ?? 0
        let usual = estimate?.kcal ?? healthAverage ?? max(resting + active, 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                BurnRing(resting: shown ? resting / usual : 0, active: shown ? active / usual : 0)
                    .overlay {
                        VStack(spacing: 0) {
                            Text(tens(resting + active).kcalText)
                                .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text("today").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 128, height: 128)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Today so far \(tens(resting + active).kcalText) kcal")
                    .accessibilityIdentifier("expenditure.today")
                VStack(alignment: .leading, spacing: 4) {
                    CardHeader(estimate == nil ? "A usual day" : "You burn about")
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(tens(usual).kcalText).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("kcal").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("expenditure.estimate")
                    Text(subline).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let estimate, let healthAverage {
                        Label(healthLine(healthAverage, estimate), systemImage: "heart.fill")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .padding(.top, 4)
                            .accessibilityIdentifier("expenditure.healthCompare")
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                chip(color: Burn.resting, "Resting", tens(resting).kcalText)
                chip(color: Burn.active, "Active", tens(active).kcalText)
                if let steps = today?.steps {
                    chip(symbol: "figure.walk", "Steps", Int(steps).formatted())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .onAppear { withAnimation(.spring(duration: 1.1, bounce: 0.15).delay(0.1)) { shown = true } }
    }

    private var subline: String {
        guard let estimate else { return "Apple Health's average" }
        return estimate.isLearning ? "A first guess for now" : "Learned from your food and weight"
    }

    private func chip(color: Color? = nil, symbol: String? = nil, _ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func healthLine(_ health: Double, _ estimate: ExpenditureEstimate) -> String {
        let says = "Health says \(tens(health).kcalText)"
        guard !estimate.isLearning else { return says }
        switch ActivitySummary.compare(health: health, learned: estimate.kcal) {
        case .matches: return "\(says), about the same"
        case .higher(let d): return "\(says), \(d.formatted(.percent.precision(.fractionLength(0)))) higher"
        case .lower(let d): return "\(says), \(d.formatted(.percent.precision(.fractionLength(0)))) lower"
        }
    }
}

/// Resting then active, as shares of a usual day, around one ring. Past a usual day the ring is full.
private struct BurnRing: View {
    let resting: Double
    let active: Double

    var body: some View {
        let r = min(max(resting, 0), 1), end = min(max(resting + active, 0), 1)
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 14)
            Circle().trim(from: 0, to: r)
                .stroke(Burn.resting, style: StrokeStyle(lineWidth: 14, lineCap: .round))
            Circle().trim(from: r, to: end)
                .stroke(AngularGradient(colors: [Theme.active.opacity(0.7), Theme.active], center: .center,
                                        startAngle: .degrees(360 * r), endAngle: .degrees(360 * end)),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .shadow(color: Theme.active.opacity(0.55), radius: 6)
        }
        .rotationEffect(.degrees(-90))
        .padding(7)
    }
}

// MARK: - Last 30 days

/// Each day's burn from Health as layered areas, resting under active. Tap a day to read it.
private struct TrendCard: View {
    let days: [ActivityDay]
    let learned: Double?
    let average: Double?

    @State private var selected: Date?

    var body: some View {
        let picked = selected.flatMap { d in days.first { Calendar.current.isDate($0.date, inSameDayAs: d) } }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Last 30 days")
                Spacer()
                Group {
                    if let picked {
                        Text("\(picked.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(tens(picked.total ?? 0).kcalText) kcal")
                    } else if let average {
                        Text("Avg \(tens(average).kcalText) kcal")
                    }
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                .contentTransition(.numericText())
            }
            chart
            HStack(spacing: 14) {
                legend(Burn.resting, "Resting")
                legend(Burn.active, "Active")
                if learned != nil {
                    HStack(spacing: 5) {
                        Rectangle().fill(.white).frame(width: 12, height: 1.5)
                        Text("Learned").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .accessibilityIdentifier("expenditure.daily")
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var chart: some View {
        let counted = days.filter { $0.resting != nil }
        let top = max(counted.compactMap(\.total).max() ?? 0, learned ?? 0) * 1.12
        return Chart {
            ForEach(counted, id: \.date) { day in
                let resting = day.resting ?? 0, total = day.total ?? 0
                AreaMark(x: .value("Day", day.date, unit: .day), yStart: .value("kcal", 0), yEnd: .value("kcal", resting))
                    .foregroundStyle(by: .value("Part", "Resting"))
                    .interpolationMethod(.catmullRom)
                AreaMark(x: .value("Day", day.date, unit: .day), yStart: .value("kcal", resting), yEnd: .value("kcal", total))
                    .foregroundStyle(by: .value("Part", "Active"))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Day", day.date, unit: .day), y: .value("kcal", total), series: .value("Line", "Total"))
                    .foregroundStyle(Theme.active)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
            if let learned {
                RuleMark(y: .value("Learned", learned))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let selected, let day = counted.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selected) }) {
                RuleMark(x: .value("Day", day.date, unit: .day))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Day", day.date, unit: .day), y: .value("kcal", day.total ?? 0))
                    .symbolSize(70)
                    .foregroundStyle(.white)
            }
        }
        .chartForegroundStyleScale(domain: ["Resting", "Active"], range: [Burn.restingFill, Burn.activeFill])
        .chartLegend(.hidden)
        .chartYScale(domain: 0...max(top, 1))
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plot = proxy.plotFrame,
                              let date: Date = proxy.value(atX: location.x - geo[plot].origin.x) else { return }
                        let cal = Calendar.current
                        withAnimation(.snappy) {
                            selected = selected.map { cal.isDate($0, inSameDayAs: date) } == true ? nil : date
                        }
                    }
            }
        }
        .tallyAxes()
        .frame(height: 150)
        .accessibilityLabel("Calories burned each day for the last 30 days, resting and active"
                            + (learned == nil ? "" : ", with the dashed line at your learned number"))
    }
}

// MARK: - Weekdays

/// Average active calories on each weekday, the most active one lit.
private struct WeekdayCard: View {
    let weekdays: [(weekday: Int, average: Double?)]

    @State private var shown = false

    var body: some View {
        let top = max(weekdays.compactMap(\.average).max() ?? 1, 1)
        let best = weekdays.max { ($0.average ?? 0) < ($1.average ?? 0) }
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let names = Calendar.current.weekdaySymbols
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Active by weekday")
                Spacer()
                if let best {
                    Text("Most on \(names[best.weekday - 1])s").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(weekdays, id: \.weekday) { w in
                    let isBest = w.weekday == best?.weekday
                    let value = w.average ?? 0
                    VStack(spacing: 6) {
                        Text(tens(value).kcalText)
                            .font(.caption2.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(isBest ? Color.white : Color(white: 0.5))
                            .lineLimit(1).minimumScaleFactor(0.6)
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Color.black.opacity(0.55))
                            Capsule()
                                .fill(isBest ? AnyShapeStyle(Burn.activeFill) : AnyShapeStyle(Theme.active.opacity(0.32)))
                                .frame(height: max(24, 90 * (shown ? value / top : 0)))
                                .shadow(color: isBest ? Theme.active.opacity(0.5) : .clear, radius: 6)
                        }
                        .frame(width: 24, height: 90)
                        Text(symbols[w.weekday - 1])
                            .font(.caption.weight(isBest ? .bold : .regular))
                            .foregroundStyle(isBest ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(names[w.weekday - 1])
                    .accessibilityValue(w.average.map { "\(tens($0).kcalText) active kcal on average" } ?? "No data")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.2).delay(0.15)) { shown = true } }
        .accessibilityIdentifier("expenditure.weekdays")
    }
}

// MARK: - Steps

/// The last month of steps as a calendar, each day brighter the more you walked. Tap a day to read it.
private struct StepsCard: View {
    let days: [ActivityDay]
    let average: Double

    @State private var selected: Date?

    var body: some View {
        let cal = Calendar.current
        let top = max(days.compactMap(\.steps).max() ?? 1, 1)
        let lead = days.first.map { (cal.component(.weekday, from: $0.date) - cal.firstWeekday + 7) % 7 } ?? 0
        let symbols = (0..<7).map { cal.veryShortWeekdaySymbols[(cal.firstWeekday - 1 + $0) % 7] }
        let picked = selected.flatMap { d in days.first { $0.date == d } }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Steps")
                Spacer()
                Group {
                    if let picked {
                        Text("\(picked.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(Int(picked.steps ?? 0).formatted())")
                    } else {
                        Text("Avg \(Int(average.rounded()).formatted()) a day")
                    }
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i]).font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 26) }
                ForEach(days, id: \.date) { d in
                    let share = (d.steps ?? 0) / top
                    let isToday = cal.isDateInToday(d.date)
                    let isPicked = selected == d.date
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(d.steps == nil ? 0.04 : 0.08 + 0.86 * share))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isPicked ? Theme.active : (isToday ? Color.white.opacity(0.7) : .clear),
                                              lineWidth: isPicked ? 2 : 1)
                        }
                        .frame(height: 26)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.snappy) { selected = selected == d.date ? nil : d.date }
                        }
                        .accessibilityElement()
                        .accessibilityLabel(d.date.formatted(.dateTime.weekday(.wide).month().day()))
                        .accessibilityValue(d.steps.map { "\(Int($0).formatted()) steps" } ?? "No steps")
                        .accessibilityAddTraits(.isButton)
                }
            }
            HStack(spacing: 4) {
                Spacer()
                Text("Less").font(.caption2).foregroundStyle(.secondary)
                ForEach([0.08, 0.3, 0.55, 0.94], id: \.self) { o in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white.opacity(o)).frame(width: 12, height: 12)
                }
                Text("More").font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .accessibilityIdentifier("expenditure.steps")
    }
}

// MARK: - Workouts

/// The last 30 days of workouts: a ring of time by kind, then the workouts themselves.
private struct WorkoutsCard: View {
    let workouts: [WorkoutRecord]
    @State private var showsAll = false

    static let shown = 3
    static let colors: [Color] = [Theme.active, Theme.active.opacity(0.55), Color(white: 0.8), Color(white: 0.45)]

    var body: some View {
        let mix = ActivitySummary.workoutMix(workouts)
        let total = workouts.map(\.duration).reduce(0, +)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader("Workouts")
                Spacer()
                Text("Last 30 days").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                Chart(Array(mix.enumerated()), id: \.element.id) { i, slice in
                    SectorMark(angle: .value("Time", slice.duration), innerRadius: .ratio(0.7), angularInset: 2.5)
                        .cornerRadius(4)
                        .foregroundStyle(Self.colors[i % Self.colors.count])
                }
                .chartLegend(.hidden)
                .frame(width: 118, height: 118)
                .overlay {
                    VStack(spacing: 0) {
                        Text("\(workouts.count)").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(workouts.count == 1 ? "workout" : "workouts").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(workouts.count) workouts, \(ActivitySummary.durationText(total)) in all")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(mix.enumerated()), id: \.element.id) { i, slice in
                        HStack(spacing: 8) {
                            Circle().fill(Self.colors[i % Self.colors.count]).frame(width: 8, height: 8)
                            Text(slice.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(ActivitySummary.durationText(slice.duration))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Divider().overlay(Theme.hairline)
            ForEach(showsAll ? workouts : Array(workouts.prefix(Self.shown))) { w in
                row(w)
            }
            if workouts.count > Self.shown {
                Button(showsAll ? "Show less" : "Show all \(workouts.count)") {
                    withAnimation(.snappy) { showsAll.toggle() }
                }
                .buttonStyle(.pill)
                .accessibilityIdentifier("expenditure.allWorkouts")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .accessibilityIdentifier("expenditure.workouts")
    }

    private func row(_ w: WorkoutRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: w.kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.active)
                .frame(width: 30, height: 30)
                .background(Theme.active.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(w.kind.name).font(.subheadline.weight(.semibold))
                Text("\(w.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(ActivitySummary.durationText(w.duration))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let kcal = w.kcal {
                Text("\(kcal.kcalText) kcal").font(.subheadline.weight(.semibold)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last four weeks as a sum: what you ate, plus or minus what your body stored, is what you burned.
private struct BalanceCard: View {
    let block: Expenditure.Block

    var body: some View {
        // Rounded so the rows add up.
        let ate = tens(block.intake), burned = tens(block.observed)
        let fromBody = burned - ate
        let weekly = BodyUnit.display(block.slopeKgPerDay * 7)
        VStack(alignment: .leading, spacing: 8) {
            CardHeader("Last 4 weeks, per day")
            row("You ate", ate.kcalText, "\(block.loggedDays) of \(Expenditure.blockDays) days logged"
                + (block.partialDays > 0 ? ", \(block.partialDays) partial left out" : ""))
            row(fromBody < 0 ? "Stored by your body" : "From your body", "\(fromBody < 0 ? "−" : "+") \(abs(fromBody).kcalText)",
                "\(weekly < 0 ? "−" : "+")\(abs(weekly).formatted(.number.precision(.fractionLength(2)))) \(BodyUnit.symbol) a week over \(block.weighInDays) weigh-ins")
            Divider().overlay(Theme.hairline)
            row("You burned", "\(burned.kcalText) kcal", "Blended with earlier weeks for the estimate above")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .accessibilityIdentifier("expenditure.balance")
    }

    private func row(_ title: String, _ value: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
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

/// What's missing before the last four weeks can count.
private struct NeedsCard: View {
    let shortfall: Expenditure.Shortfall
    let isLearning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(isLearning ? "To learn your real number" : "To keep learning")
            switch shortfall {
            case .food(let logged):
                need("Log your food", logged, of: Expenditure.minLoggedDays, "days in the last 4 weeks")
            case .weighIns(let days, let span):
                if days < Expenditure.minWeighInDays {
                    need("Weigh in", days, of: Expenditure.minWeighInDays, "days in the last 4 weeks")
                } else {
                    need("Keep weighing in", span, of: Expenditure.minWeighInSpan, "days from first to last")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16, radius: 22)
        .accessibilityIdentifier("expenditure.needs")
    }

    private func need(_ title: String, _ value: Int, of total: Int, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ProgressView(value: Double(min(value, total)), total: Double(total)).tint(Theme.accent)
            Text("\(value) of \(total) \(detail)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rounded to the nearest 10 kcal.
private func tens(_ kcal: Double) -> Double { (kcal / 10).rounded() * 10 }
