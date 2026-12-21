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

// MARK: - Overview cards

/// A big card title with a chevron: the whole card opens its section.
private struct OverviewCard<Content: View>: View {
    let title: String
    var open: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(.title3.weight(.bold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color(white: 0.5))
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("plan.overview.\(title.lowercased())")
    }
}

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

/// This week's calories: the daily average and a bar per day.
struct OverviewCalories: View {
    let diaryRevision: Int
    var open: () -> Void

    @State private var days: [DiaryStats.Day] = []
    @AppStorage(Goals.kcalKey) private var goal = Goals.defaults[Goals.kcalKey]!

    var body: some View {
        let avg = DiaryStats.average(days)
        OverviewCard(title: "Calories", open: open) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    Stat(label: "Daily avg", value: avg.loggedDays == 0 ? "0" : avg.average.kcal.kcalText, unit: "kcal")
                    Stat(label: "Goal", value: goal.kcalText, unit: "kcal")
                }
                Spacer(minLength: 0)
                CapsuleBars(bars: days.map { d in
                    .init(date: d.date, value: d.total.kcal, color: DayRing.color(kcal: d.total.kcal, goal: goal))
                }, goal: goal)
            }
        }
        .modifier(WeekDays(revision: diaryRevision, days: $days))
    }
}

/// This week's average macros against the goals, as rings.
struct OverviewMacros: View {
    let diaryRevision: Int
    var open: () -> Void

    @State private var days: [DiaryStats.Day] = []
    @AppStorage(Goals.proteinKey) private var protein = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbs = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fat = Goals.defaults[Goals.fatKey]!

    var body: some View {
        let avg = DiaryStats.average(days).average
        OverviewCard(title: "Macros", open: open) {
            HStack(spacing: 0) {
                MacroRing(name: "Protein", value: avg.protein, goal: protein, color: Theme.protein)
                MacroRing(name: "Carbs", value: avg.carbs, goal: carbs, color: Theme.carbs)
                MacroRing(name: "Fat", value: avg.fat, goal: fat, color: Theme.fat)
            }
        }
        .modifier(WeekDays(revision: diaryRevision, days: $days))
    }
}

/// A daily average in grams as a ring around the number.
private struct MacroRing: View {
    let name: String
    let value: Double
    let goal: Double
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Theme.track, lineWidth: 7)
                Circle().trim(from: 0, to: min(value / max(goal, 1), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(value.rounded()))").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("of \(Int(goal)) g").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .frame(width: 76, height: 76)
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) \(Int(value.rounded())) of \(Int(goal)) grams a day")
    }
}

/// Where you started, where your trend is now, and the line between.
struct OverviewWeight: View {
    let status: BodyStatus
    let plan: BodyPlan?
    let outlook: PlanOutlook?
    var open: () -> Void

    var body: some View {
        let start = status.days.first?.value ?? status.weightKg
        let change = status.weightKg - start
        OverviewCard(title: "Weight", open: open) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    Stat(label: "Start", value: BodyUnit.number(start), unit: BodyUnit.symbol)
                    Stat(label: "Current", value: BodyUnit.number(status.weightKg), unit: BodyUnit.symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Change").font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Image(systemName: change < 0 ? "arrow.down.right" : "arrow.up.right")
                                .font(.subheadline.weight(.bold))
                            Text(BodyUnit.text(abs(change)))
                                .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                if status.trend.count >= 2 { sparkline.frame(width: 170, height: 150) }
            }
        }
    }

    /// The trend since the first weigh-in, with the goal when there is one.
    private var sparkline: some View {
        let values = status.trend.map(\.value) + [outlook?.goalWeightKg].compactMap { $0 }
        let low = (values.min() ?? status.weightKg) - 0.5, high = (values.max() ?? status.weightKg) + 0.5
        let fill = LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)
        return Chart {
            ForEach(status.trend, id: \.date) { p in
                AreaMark(x: .value("Day", p.date), yStart: .value("Low", BodyUnit.display(low)),
                         yEnd: .value("Weight", BodyUnit.display(p.value)))
                    .foregroundStyle(fill)
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Day", p.date), y: .value("Weight", BodyUnit.display(p.value)))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let last = status.trend.last {
                PointMark(x: .value("Day", last.date), y: .value("Weight", BodyUnit.display(last.value)))
                    .symbolSize(50).foregroundStyle(.white)
            }
            if let goal = outlook?.goalWeightKg {
                RuleMark(y: .value("Goal", BodyUnit.display(goal)))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Goal").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
            }
        }
        .chartYScale(domain: BodyUnit.display(low)...BodyUnit.display(high))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityLabel("Weight trend since your first weigh-in")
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
