import SwiftUI
import SwiftData
import Charts

/// The Plan tab's sections, picked from the row of tabs under the title.
enum PlanSection: String, CaseIterable, Identifiable {
    case overview, calories, macros, weight

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// A row of text tabs with a line under the one picked.
struct SectionTabs: View {
    @Binding var selection: PlanSection
    @Namespace private var line

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 24) {
                ForEach(PlanSection.allCases) { s in
                    let picked = s == selection
                    Button { withAnimation(.snappy) { selection = s } } label: {
                        VStack(spacing: 8) {
                            Text(s.title)
                                .font(.system(size: 17, weight: picked ? .semibold : .regular))
                                .foregroundStyle(picked ? Color.white : Color(white: 0.6))
                            ZStack {
                                if picked {
                                    Capsule().fill(.white).matchedGeometryEffect(id: "line", in: line)
                                }
                            }
                            .frame(height: 3)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                    .accessibilityIdentifier("plan.section.\(s.rawValue)")
                }
            }
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 2)
    }
}

// MARK: - Overview

/// A label over a value, like "Daily avg / 2,140 kcal".
private struct Stat: View {
    let label: String
    let value: String
    var unit: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                if let unit { Text(unit).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// This week's days from the diary, read again when it changes.
private struct WeekDays: ViewModifier {
    let revision: Int
    @Binding var days: [DiaryStats.Day]
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.task(id: revision) {
            days = DiaryStats.days(from: DiaryStats.weekStart(.now), count: 7, context: context)
        }
    }
}

/// One screen: your weight on a dial from start to goal, and this week's food under it.
struct PlanOverview: View {
    let status: BodyStatus?
    let plan: BodyPlan?
    let outlook: PlanOutlook?
    let diaryRevision: Int
    var open: (PlanSection) -> Void
    var weighIn: () -> Void
    var setGoal: () -> Void

    @State private var days: [DiaryStats.Day] = []

    var body: some View {
        VStack(spacing: 12) {
            if let status {
                WeightDial(status: status, plan: plan, outlook: outlook, setGoal: setGoal, open: { open(.weight) })
            } else {
                firstWeighIn
            }
            ThisWeek(days: days, open: open)
        }
        .modifier(WeekDays(revision: diaryRevision, days: $days))
    }

    private var firstWeighIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "scalemass").font(.system(size: 34, weight: .semibold))
            Text("Start with a weigh-in").font(.title2.weight(.bold))
            Text("Then set a goal, and Tally sets your calories and macros each week to keep you on pace.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Weigh in", action: weighIn)
                .buttonStyle(.primary)
                .accessibilityIdentifier("plan.firstWeighIn")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .heroBackground()
    }
}

// MARK: - Weight dial

/// Your weight in the middle of a dial that runs from where you started to your goal. Tap the middle
/// to see what's left, how far you've come and the goal; pick a stretch of time to see the change.
private struct WeightDial: View {
    let status: BodyStatus
    let plan: BodyPlan?
    let outlook: PlanOutlook?
    var setGoal: () -> Void
    var open: () -> Void

    enum Face: CaseIterable { case now, toGo, change, goal }
    enum Period: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, quarter = 90
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .week: "Week"
            case .month: "Month"
            case .quarter: "3 months"
            }
        }
    }

    @State private var face = Face.now
    @State private var period = Period.month
    @State private var shown = false

    /// The dial is three quarters of a circle, open at the bottom.
    static let sweep = 0.75
    static let size: CGFloat = 236
    static let line: CGFloat = 16

    private var hasGoal: Bool { outlook?.goalWeightKg != nil && plan != nil }
    private var faces: [Face] { hasGoal ? Face.allCases : [.now, .change] }
    private var start: Double { plan?.startWeightKg ?? status.trend.first?.value ?? status.weightKg }
    private var progress: Double { hasGoal ? min(max(outlook?.progress ?? 0, 0), 1) : 0 }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Weight").font(.title3.weight(.bold))
                Spacer()
                Button(action: open) {
                    HStack(spacing: 4) {
                        Text("Details")
                        Image(systemName: "chevron.right")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("plan.openWeight")
            }
            dial
            if !hasGoal {
                Button("Set a goal", action: setGoal)
                    .buttonStyle(.primary)
                    .accessibilityIdentifier("plan.setGoal")
            }
            Divider().overlay(Theme.hairline)
            changeRow
        }
        .padding(18)
        .heroBackground()
        .onAppear { withAnimation(.spring(duration: 1.2, bounce: 0.15).delay(0.15)) { shown = true } }
    }

    // MARK: Dial

    private var dial: some View {
        let p = shown ? progress : 0
        return ZStack {
            // Ticks around the track.
            ForEach(0...30, id: \.self) { i in
                let t = Double(i) / 30
                Capsule()
                    .fill(Color.white.opacity(t <= p ? 0.5 : 0.12))
                    .frame(width: 2, height: i % 5 == 0 ? 8 : 4)
                    .offset(y: -(Self.size / 2 - Self.line - 12))
                    .rotationEffect(.degrees(-135 + 270 * t))
            }
            Circle().trim(from: 0, to: Self.sweep)
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: Self.sweep * p)
                .stroke(AngularGradient(colors: [Color.white.opacity(0.35), .white], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * Self.sweep * max(p, 0.01))),
                        style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: .white.opacity(0.35), radius: 8)
            if hasGoal { knob(p) }
            center
            ends
        }
        .frame(width: Self.size, height: Self.size)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
        .contentShape(Circle())
        .onTapGesture { advance() }
        .sensoryFeedback(.selection, trigger: face)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the next number")
        .accessibilityIdentifier("plan.dial")
    }

    private func knob(_ p: Double) -> some View {
        let angle = Angle.degrees(135 + 270 * p).radians
        let r = Self.size / 2
        return ZStack {
            Circle().fill(Color.white.opacity(0.18)).frame(width: 34, height: 34)
            Circle().fill(.white).frame(width: 22, height: 22)
                .shadow(color: .white.opacity(0.7), radius: 6)
        }
        .offset(x: r * cos(angle), y: r * sin(angle))
        .accessibilityHidden(true)
    }

    private var center: some View {
        let v = value(face)
        return VStack(spacing: 2) {
            Text(v.label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(BodyUnit.number(v.kg))
                    .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(BodyUnit.symbol).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(v.detail).font(.footnote.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                .contentTransition(.opacity)
            HStack(spacing: 5) {
                ForEach(faces, id: \.self) { f in
                    Capsule().fill(f == face ? Color.white : Color.white.opacity(0.25))
                        .frame(width: f == face ? 14 : 5, height: 5)
                }
            }
            .padding(.top, 8)
            .accessibilityHidden(true)
        }
        .animation(.snappy, value: face)
    }

    /// Start under the left end of the dial, goal under the right.
    @ViewBuilder private var ends: some View {
        if hasGoal, let goal = outlook?.goalWeightKg {
            HStack {
                endLabel("Start", start)
                Spacer()
                endLabel("Goal", goal)
            }
            .frame(width: Self.size + 40)
            .offset(y: Self.size / 2 - 6)
        }
    }

    private func endLabel(_ title: String, _ kg: Double) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(BodyUnit.number(kg)).font(.caption.weight(.semibold)).monospacedDigit()
        }
    }

    private func advance() {
        let i = faces.firstIndex(of: face) ?? 0
        face = faces[(i + 1) % faces.count]
    }

    private func value(_ face: Face) -> (label: String, kg: Double, detail: String) {
        let change = status.weightKg - start
        switch face {
        case .now:
            return ("Today", status.weightKg, hasGoal ? "\(Int((progress * 100).rounded()))% of the way" : "Trend weight")
        case .toGo:
            var detail = outlook?.direction == .maintain ? "You're there" : "to \(outlook?.direction == .gain ? "gain" : "lose")"
            if let date = outlook?.goalDate { detail += " · by \(date.formatted(dateStyle(date)))" }
            return ("To go", outlook?.toGoKg ?? 0, detail)
        case .change:
            let since = plan?.started ?? status.trend.first?.date ?? .now
            return (change <= 0 ? "Lost" : "Gained", abs(change), "since \(since.formatted(dateStyle(since)))")
        case .goal:
            let pace = abs(outlook?.weeklyKg ?? 0)
            return ("Goal", outlook?.goalWeightKg ?? 0, pace > 0 ? "\(BodyUnit.text(pace)) a week" : "Holding steady")
        }
    }

    private func dateStyle(_ date: Date) -> Date.FormatStyle {
        Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).year()
    }

    // MARK: Change

    /// The trend's change over the picked stretch, and what that is a week.
    private var changeRow: some View {
        let change = BodyMath.trendChange(status.trend, days: period.rawValue)
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Period.allCases) { p in
                    Button { withAnimation(.snappy) { period = p } } label: {
                        Text(p.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p == period ? Color.black : Color.white.opacity(0.7))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                if p == period { Capsule().fill(.white).matchedGeometryEffect(id: "period", in: periodSpace) }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(p == period ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.08), in: Capsule())
            .sensoryFeedback(.selection, trigger: period)
            HStack(alignment: .firstTextBaseline) {
                if let change {
                    Label(BodyUnit.text(abs(change)), systemImage: change < -0.04 ? "arrow.down.right" : change > 0.04 ? "arrow.up.right" : "arrow.right")
                        .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    Text("\(change < 0 ? "−" : "+")\(BodyUnit.text(abs(change) * 7 / Double(period.rawValue))) a week")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text("Not enough weigh-ins yet").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan.change")
        }
    }

    @Namespace private var periodSpace
}

// MARK: - This week

/// This week's food: calories against the goal, and each macro, as simple bars. Each opens its section.
private struct ThisWeek: View {
    let days: [DiaryStats.Day]
    var open: (PlanSection) -> Void

    @AppStorage(Goals.kcalKey) private var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.proteinKey) private var protein = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbs = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fat = Goals.defaults[Goals.fatKey]!

    var body: some View {
        let avg = DiaryStats.average(days)
        let logged = avg.loggedDays > 0
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.title3.weight(.bold))
                Spacer()
                Text(logged ? "Average of \(avg.loggedDays) \(avg.loggedDays == 1 ? "day" : "days")" : "Nothing logged yet")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Button { open(.calories) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Calories").font(.subheadline.weight(.semibold))
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(logged ? avg.average.kcal.kcalText : "0").font(.subheadline.weight(.bold))
                            Text(" / \(kcalGoal.kcalText)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(white: 0.45))
                    }
                    Meter(value: avg.average.kcal, goal: kcalGoal, color: DayRing.color(kcal: avg.average.kcal, goal: kcalGoal))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.card)
            .accessibilityIdentifier("plan.overview.calories")
            Button { open(.macros) } label: {
                HStack(spacing: 14) {
                    macro("Protein", avg.average.protein, protein, Theme.protein)
                    macro("Carbs", avg.average.carbs, carbs, Theme.carbs)
                    macro("Fat", avg.average.fat, fat, Theme.fat)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.card)
            .accessibilityIdentifier("plan.overview.macros")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18, radius: 28)
    }

    private func macro(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(Int(value.rounded()))g").font(.caption.weight(.semibold)).monospacedDigit()
            }
            Meter(value: value, goal: goal, color: color, height: 6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int(value.rounded())) of \(Int(goal)) grams a day")
    }
}

/// A rounded bar filling toward a goal; it grows in when it first shows.
private struct Meter: View {
    let value: Double
    let goal: Double
    let color: Color
    var height: CGFloat = 10

    @State private var shown = false

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                if value > 0 {
                    Capsule().fill(color.gradient)
                        .frame(width: max(height, g.size.width * (shown ? min(value / max(goal, 1), 1) : 0)))
                }
            }
        }
        .frame(height: height)
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.15).delay(0.2)) { shown = true } }
        .accessibilityHidden(true)
    }
}

private extension View {
    /// The weight card's surface: the card gray, lit softly from the top.
    func heroBackground() -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return background {
            ZStack {
                Theme.card
                RadialGradient(colors: [Color.white.opacity(0.11), .clear], center: .topTrailing, startRadius: 0, endRadius: 380)
                LinearGradient(colors: [.clear, Color.black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            }
            .clipShape(shape)
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
    }
}


/// From today's trend toward the goal at the plan's pace (a share of body weight each week, so it
/// curves gently), up to `aheadDays` out or the goal.
func planProjection(_ status: BodyStatus, _ outlook: PlanOutlook?, aheadDays: Int) -> [DayValue] {
    guard let outlook, outlook.weeklyKg != 0, let goal = outlook.goalWeightKg, let weeks = outlook.weeks else { return [] }
    let cal = Calendar.current
    let today = cal.startOfDay(for: .now)
    let rate = outlook.weeklyKg / status.weightKg
    let lastDay = Int(min(Double(aheadDays), weeks * 7).rounded())
    guard lastDay >= 1 else { return [] }
    var offsets = Array(stride(from: 0, through: lastDay, by: 7))
    if offsets.last != lastDay { offsets.append(lastDay) }
    return offsets.compactMap { d in
        guard let date = cal.date(byAdding: .day, value: d, to: today) else { return nil }
        let value = d == lastDay && Double(d) >= weeks * 7 ? goal : status.weightKg * pow(1 + rate, Double(d) / 7)
        return DayValue(date: date, value: value)
    }
}

// MARK: - Macros section

/// Each macro this week: the average against the goal, and a bar per day.
struct MacroWeek: View {
    let diaryRevision: Int

    @State private var days: [DiaryStats.Day] = []
    @AppStorage(Goals.proteinKey) private var protein = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbs = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fat = Goals.defaults[Goals.fatKey]!

    var body: some View {
        VStack(spacing: 14) {
            card("Protein", goal: protein, color: Theme.protein, \.protein)
            card("Carbs", goal: carbs, color: Theme.carbs, \.carbs)
            card("Fat", goal: fat, color: Theme.fat, \.fat)
        }
        .modifier(WeekDays(revision: diaryRevision, days: $days))
    }

    private func card(_ name: String, goal: Double, color: Color, _ key: KeyPath<Nutrition, Double>) -> some View {
        let avg = DiaryStats.average(days)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(name).font(.title3.weight(.bold))
                Spacer()
                Text("This week").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    Stat(label: "Daily avg", value: avg.loggedDays == 0 ? "0" : "\(Int(avg.average[keyPath: key].rounded()))", unit: "g")
                    Stat(label: "Goal", value: "\(Int(goal))", unit: "g")
                }
                Spacer(minLength: 0)
                CapsuleBars(bars: days.map { .init(date: $0.date, value: $0.total[keyPath: key], color: color) }, goal: goal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityIdentifier("plan.macros.\(name.lowercased())")
    }
}

// MARK: - Bars

/// A week as tall rounded bars on dark tracks, with the weekday under each and a faint line at the goal.
struct CapsuleBars: View {
    struct Bar: Identifiable {
        let date: Date
        let value: Double
        let color: Color
        var id: Date { date }
    }

    let bars: [Bar]
    var goal: Double? = nil
    var height: CGFloat = 120
    var width: CGFloat = 18

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let top = max(bars.map(\.value).max() ?? 0, (goal ?? 0) * 1.15, 1)
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(bars) { b in
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.black.opacity(0.55))
                        if b.value > 0 {
                            Capsule().fill(b.color.gradient)
                                .frame(height: max(width, height * b.value / top))
                        }
                    }
                    .frame(width: width, height: height)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(b.date.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue("\(Int(b.value.rounded()))")
                }
            }
            .overlay(alignment: .bottom) {
                if let goal, goal > 0 {
                    Rectangle().fill(Color.white.opacity(0.35)).frame(height: 1)
                        .offset(y: -height * goal / top)
                        .accessibilityHidden(true)
                }
            }
            HStack(spacing: 8) {
                ForEach(bars) { b in
                    Text(b.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption.weight(b.date == today ? .bold : .regular))
                        .foregroundStyle(b.date == today ? .primary : .secondary)
                        .frame(width: width)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
