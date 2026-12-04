import SwiftUI
import SwiftData
import Charts

/// A week against your goals: calories per day, and average calories and macros over the days you logged.
struct WeekView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var onPick: (Date) -> Void

    @State private var start: Date
    @State private var days: [DiaryStats.Day] = []
    @AppStorage(Goals.kcalKey) private var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    init(week day: Date, onPick: @escaping (Date) -> Void) {
        self.onPick = onPick
        _start = State(initialValue: DiaryStats.weekStart(day))
    }

    private var cal: Calendar { .current }
    private var isThisWeek: Bool { cal.isDate(start, inSameDayAs: DiaryStats.weekStart(.now)) }

    var body: some View {
        let avg = DiaryStats.average(days)
        NavigationStack {
            List {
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
            .navigationTitle("Week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: start) { days = DiaryStats.days(from: start, count: 7, context: context) }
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

    private var chart: some View {
        Chart {
            ForEach(days) { d in
                BarMark(x: .value("Day", d.date, unit: .day), y: .value("kcal", d.total.kcal))
                    .foregroundStyle(DayRing.color(kcal: d.total.kcal, goal: kcalGoal))
                    .cornerRadius(4)
            }
            RuleMark(y: .value("Goal", kcalGoal))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .top, alignment: .leading) {
                    Text("Goal \(Int(kcalGoal))").font(.caption2).foregroundStyle(.secondary)
                }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
            }
        }
        .chartYScale(domain: 0...max(kcalGoal * 1.25, days.map(\.total.kcal).max() ?? 0))
        .frame(height: 180)
        .padding(.vertical, 6)
        .accessibilityLabel("Calories per day")
    }

    @ViewBuilder private func averages(_ avg: DiaryStats.Average) -> some View {
        if avg.loggedDays == 0 {
            Text("Nothing logged this week.").foregroundStyle(.secondary)
        } else {
            let kcal = avg.average.kcal
            let diff = kcal - kcalGoal
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Int(kcal.rounded())) kcal").font(.title2.bold()).monospacedDigit()
                        Text("Goal \(Int(kcalGoal)) kcal").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(abs(diff) < 1 ? "On goal" : diff < 0 ? "\(Int(-diff.rounded())) under" : "\(Int(diff.rounded())) over")
                        .font(.headline).monospacedDigit()
                        .foregroundStyle(diff > kcalGoal * 0.05 ? Color.orange : .primary)
                }
                HStack(spacing: 12) {
                    MacroBar(name: "Protein", value: avg.average.protein, goal: proteinGoal, color: .pink)
                    MacroBar(name: "Carbs", value: avg.average.carbs, goal: carbsGoal, color: .blue)
                    MacroBar(name: "Fat", value: avg.average.fat, goal: fatGoal, color: .yellow)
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
            dismiss()
        } label: {
            HStack {
                DayRing(kcal: d.total.kcal, goal: kcalGoal, lineWidth: 3).frame(width: 22, height: 22)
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
