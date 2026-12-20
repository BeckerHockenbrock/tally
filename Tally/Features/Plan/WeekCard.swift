import SwiftUI
import SwiftData

/// A week against your goals: the daily average, a bar per day (tap one to open it), and average macros.
struct WeekCard<Footer: View>: View {
    /// Goes up when the diary changes, to read the days again.
    let diaryRevision: Int
    var onPick: (Date) -> Void
    @ViewBuilder var footer: Footer

    @Environment(\.modelContext) private var context
    /// Weeks back from this one.
    @State private var weeksBack = 0
    @State private var days: [DiaryStats.Day] = []
    private var goals = GoalSettings()
    /// Calories burned per day from Apple Health, for days whose goal follows them.
    @State private var burned: [Date: Burned] = [:]
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    init(diaryRevision: Int, onPick: @escaping (Date) -> Void, @ViewBuilder footer: () -> Footer) {
        self.diaryRevision = diaryRevision
        self.onPick = onPick
        self.footer = footer()
    }

    private static var barHeight: CGFloat { 110 }

    private var cal: Calendar { .current }
    private var start: Date {
        let thisWeek = DiaryStats.weekStart(.now)
        return cal.date(byAdding: .day, value: -7 * weeksBack, to: thisWeek) ?? thisWeek
    }

    private struct DaysKey: Hashable { let start: Date; let revision: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            summary
            bars
            macros
            if weeksBack == 0 { footer }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task(id: DaysKey(start: start, revision: diaryRevision)) {
            days = DiaryStats.days(from: start, count: 7, context: context)
        }
        .task(id: BurnedKey(start: start, health: goals.burnedKey)) {
            burned = await goals.burned(on: (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) })
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            CardHeader(weeksBack == 0 ? "This week" : DiaryStats.rangeTitle(start))
            Spacer()
            arrow("Previous week", "chevron.left") { weeksBack += 1 }
            arrow("Next week", "chevron.right") { weeksBack -= 1 }
                .disabled(weeksBack == 0)
                .opacity(weeksBack == 0 ? 0.3 : 1)
        }
        .accessibilityIdentifier("week.header")
    }

    private func arrow(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: icon).font(.subheadline.weight(.semibold))
                .frame(width: 36, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: Average

    private func goal(_ date: Date) -> Double { goals.goal(burned[date]) }

    /// The average goal over the same days the average covers.
    private var averageGoal: Double {
        let logged = days.filter(\.isLogged)
        return logged.isEmpty ? goals.kcalGoal : logged.map { goal($0.date) }.reduce(0, +) / Double(logged.count)
    }

    @ViewBuilder private var summary: some View {
        let avg = DiaryStats.average(days)
        if avg.loggedDays == 0 {
            Text("Nothing logged this week.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            let diff = (avg.average.kcal - averageGoal).rounded()
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(avg.average.kcal.kcalText).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("kcal a day").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text("Average of \(avg.loggedDays) logged \(avg.loggedDays == 1 ? "day" : "days")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(diff == 0 ? "On goal" : "\(abs(diff).kcalText) \(diff < 0 ? "under" : "over")")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(diff > averageGoal * 0.05 ? Theme.over : .primary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("week.average")
        }
    }

    @ViewBuilder private var macros: some View {
        let avg = DiaryStats.average(days)
        if avg.loggedDays > 0 {
            let scale = goals.macroScale(goal: averageGoal)
            HStack(spacing: 12) {
                MacroBar(name: "Protein", value: avg.average.protein, goal: (proteinGoal * scale).rounded(), color: Theme.protein)
                MacroBar(name: "Carbs", value: avg.average.carbs, goal: (carbsGoal * scale).rounded(), color: Theme.carbs)
                MacroBar(name: "Fat", value: avg.average.fat, goal: (fatGoal * scale).rounded(), color: Theme.fat)
            }
        }
    }

    // MARK: Days

    /// A bar per day with a mark at that day's goal.
    private var bars: some View {
        let today = cal.startOfDay(for: .now)
        let top = max((days.map { goal($0.date) }.max() ?? 1) * 1.15, days.map(\.total.kcal).max() ?? 1, 1)
        return HStack(spacing: 8) {
            ForEach(days) { d in
                let dayGoal = goal(d.date)
                Button { onPick(d.date) } label: {
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Theme.raised.opacity(0.5))
                            if d.total.kcal > 0 {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(DayRing.color(kcal: d.total.kcal, goal: dayGoal))
                                    .frame(height: max(4, Self.barHeight * d.total.kcal / top))
                            }
                            Rectangle().fill(Color(white: 0.5)).frame(height: 1.5)
                                .offset(y: -Self.barHeight * dayGoal / top)
                        }
                        .frame(height: Self.barHeight)
                        Text(d.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption.weight(d.date == today ? .bold : .regular))
                            .foregroundStyle(d.date == today ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.card)
                .disabled(d.date > today)
                .accessibilityLabel(d.date.formatted(.dateTime.weekday(.wide).month().day()))
                .accessibilityValue(d.isLogged ? "\(d.total.kcal.kcalText) of \(dayGoal.kcalText) kcal" : "Nothing logged")
                .accessibilityIdentifier("week.day.\(cal.component(.day, from: d.date))")
            }
        }
        .frame(minHeight: Self.barHeight)
    }
}
