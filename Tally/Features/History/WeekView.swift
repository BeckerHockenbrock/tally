import SwiftUI
import SwiftData
import Charts

/// A week against your goals: calories per day, and average calories and macros over the days you logged.
struct WeekView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var onPick: (Date) -> Void
    /// Shown as the Progress tab rather than a sheet: no Done button.
    var inTab = false

    @State private var start: Date
    @State private var days: [DiaryStats.Day] = []
    private var goals = GoalSettings()
    /// Calories burned per day from Apple Health, for days whose goal follows them.
    @State private var burned: [Date: Burned] = [:]
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    init(week day: Date, inTab: Bool = false, onPick: @escaping (Date) -> Void) {
        self.onPick = onPick
        self.inTab = inTab
        _start = State(initialValue: DiaryStats.weekStart(day))
    }

    private var cal: Calendar { .current }
    private var isThisWeek: Bool { cal.isDate(start, inSameDayAs: DiaryStats.weekStart(.now)) }

    var body: some View {
        let avg = DiaryStats.average(days)
        NavigationStack {
            FlatList {
                Section {
                    header
                    chart
                }
                Section {
                    averages(avg)
                } header: {
                    Text("Daily average")
                } footer: {
                    if avg.loggedDays > 0 && avg.loggedDays < avg.days {
                        Text("Over the \(avg.loggedDays) \(avg.loggedDays == 1 ? "day" : "days") with food logged. Empty days are left out.")
                    }
                }
                Section("Days") {
                    ForEach(days.reversed().filter { $0.date <= cal.startOfDay(for: .now) }) { d in dayRow(d) }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Room for the tab bar when this is the Progress tab.
                if inTab { Color.clear.frame(height: 76) }
            }
            .navigationTitle(inTab ? "Progress" : "Week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inTab {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .task(id: start) { days = DiaryStats.days(from: start, count: 7, context: context) }
            .task(id: BurnedKey(start: start, health: goals.burnedKey)) {
                burned = await goals.burned(on: (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) })
            }
        }
    }

    private var header: some View {
        HStack {
            Button("Previous week", systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly)
            Spacer()
            VStack(spacing: 2) {
                Text(isThisWeek ? "This week" : DiaryStats.rangeTitle(start)).font(.headline)
                if isThisWeek {
                    Text(DiaryStats.rangeTitle(start)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Next week", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly)
                .disabled(isThisWeek)
        }
        .buttonStyle(.borderless)
        .font(.title3)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("week.header")
    }

    private func goal(_ date: Date) -> Double { goals.goal(burned[date]) }

    /// Days up to today: the ones a goal can be judged on.
    private var pastDays: [DiaryStats.Day] { days.filter { $0.date <= cal.startOfDay(for: .now) } }

    /// The one goal every day shares, or nil when Health moves it day to day.
    private var sharedGoal: Double? {
        let values = Set((pastDays.isEmpty ? days : pastDays).map { goal($0.date).rounded() })
        return values.count <= 1 ? values.first ?? goals.kcalGoal : nil
    }

    private var chart: some View {
        let shared = sharedGoal
        let dash = StrokeStyle(lineWidth: 1.5, dash: [4, 3])
        return Chart {
            ForEach(days) { d in
                BarMark(x: .value("Day", d.date, unit: .day), y: .value("kcal", d.total.kcal))
                    .foregroundStyle(DayRing.color(kcal: d.total.kcal, goal: goal(d.date)))
                    .cornerRadius(4)
            }
            if let shared {
                RuleMark(y: .value("Goal", shared))
                    .foregroundStyle(.secondary)
                    .lineStyle(dash)
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal \(Int(shared))").font(.caption2).foregroundStyle(.secondary)
                    }
            } else {
                // A goal mark across each day's bar.
                ForEach(pastDays) { d in
                    RuleMark(xStart: .value("Day", d.date),
                             xEnd: .value("Day", cal.date(byAdding: .day, value: 1, to: d.date) ?? d.date),
                             y: .value("Goal", goal(d.date)))
                        .foregroundStyle(.secondary)
                        .lineStyle(dash)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
            }
        }
        .chartYScale(domain: 0...max((days.map { goal($0.date) }.max() ?? goals.kcalGoal) * 1.25,
                                     days.map(\.total.kcal).max() ?? 0))
        .frame(height: 180)
        .padding(.vertical, 6)
        .accessibilityLabel("Calories per day")
    }

    @ViewBuilder private func averages(_ avg: DiaryStats.Average) -> some View {
        if avg.loggedDays == 0 {
            Text("Nothing logged this week.").foregroundStyle(.secondary)
        } else {
            let kcal = avg.average.kcal
            // Compared with the goals of the same days the average covers.
            let logged = days.filter(\.isLogged)
            let avgGoal = logged.map { goal($0.date) }.reduce(0, +) / Double(max(1, logged.count))
            let diff = kcal - avgGoal
            let scale = goals.macroScale(goal: avgGoal)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Int(kcal.rounded())) kcal").font(.title2.bold()).monospacedDigit()
                        Text("\(sharedGoal == nil ? "Average goal" : "Goal") \(Int(avgGoal.rounded()).formatted()) kcal")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    Text(abs(diff) < 1 ? "On goal" : diff < 0 ? "\(Int(-diff.rounded())) under" : "\(Int(diff.rounded())) over")
                        .font(.headline).monospacedDigit()
                        .foregroundStyle(diff > avgGoal * 0.05 ? Theme.over : .primary)
                }
                HStack(spacing: 12) {
                    MacroBar(name: "Protein", value: avg.average.protein, goal: (proteinGoal * scale).rounded(), color: Theme.protein)
                    MacroBar(name: "Carbs", value: avg.average.carbs, goal: (carbsGoal * scale).rounded(), color: Theme.carbs)
                    MacroBar(name: "Fat", value: avg.average.fat, goal: (fatGoal * scale).rounded(), color: Theme.fat)
                }
                Text("Logged \(avg.loggedDays) of \(avg.days) days")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("week.average")
        }
    }

    private func dayRow(_ d: DiaryStats.Day) -> some View {
        Button {
            onPick(d.date)
            if !inTab { dismiss() }
        } label: {
            HStack {
                DayRing(kcal: d.total.kcal, goal: goal(d.date), lineWidth: 3).frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dayTitle(d.date))
                    if d.isLogged {
                        Text("P \(Int(d.total.protein.rounded()))g · C \(Int(d.total.carbs.rounded()))g · F \(Int(d.total.fat.rounded()))g")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                Text(d.isLogged ? "\(Int(d.total.kcal.rounded())) kcal" : "—")
                    .monospacedDigit()
                    .foregroundStyle(d.isLogged ? .primary : .secondary)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("week.day.\(cal.component(.day, from: d.date))")
    }

    private func dayTitle(_ date: Date) -> String {
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func shift(_ weeks: Int) {
        withAnimation(.snappy) { start = cal.date(byAdding: .day, value: 7 * weeks, to: start) ?? start }
    }
}
