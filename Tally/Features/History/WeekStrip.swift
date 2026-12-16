import SwiftUI
import SwiftData

/// The week of the day you're looking at: a ring per day for calories against the goal. Tap a day to see it,
/// swipe for the week before or after.
struct WeekStrip: View {
    @Binding var day: Date
    @State private var direction: Edge = .trailing

    var body: some View {
        let start = DiaryStats.weekStart(day)
        WeekRow(start: start, day: $day)
            .id(start)
            .transition(.asymmetric(insertion: .move(edge: direction), removal: .move(edge: direction.opposite))
                .combined(with: .opacity))
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { g in
                        guard abs(g.translation.width) > abs(g.translation.height), abs(g.translation.width) > 40
                        else { return }
                        shiftWeek(g.translation.width < 0 ? 1 : -1)
                    }
            )
            .accessibilityAction(named: "Previous week") { shiftWeek(-1) }
            .accessibilityAction(named: "Next week") { shiftWeek(1) }
    }

    private func shiftWeek(_ weeks: Int) {
        direction = weeks > 0 ? .trailing : .leading
        withAnimation(.snappy) {
            day = Calendar.current.date(byAdding: .day, value: 7 * weeks, to: day) ?? day
        }
    }
}

private extension Edge {
    var opposite: Edge {
        switch self {
        case .leading: .trailing
        case .trailing: .leading
        case .top: .bottom
        case .bottom: .top
        }
    }
}

/// One week's seven days; a separate view so its @Query follows the week.
private struct WeekRow: View {
    @Query private var entries: [LogEntry]
    let start: Date
    @Binding var day: Date
    private var goals = GoalSettings()
    /// Calories burned per day from Apple Health, for days whose goal follows them.
    @State private var burned: [Date: Burned] = [:]

    init(start: Date, day: Binding<Date>) {
        self.start = start
        _day = day
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start
        _entries = Query(filter: #Predicate<LogEntry> { $0.date >= start && $0.date < end })
    }

    var body: some View {
        let cal = Calendar.current
        let days = DiaryStats.days(from: start, count: 7, entries: entries)
        HStack(spacing: 0) {
            ForEach(days) { d in
                let selected = cal.isDate(d.date, inSameDayAs: day)
                let isToday = cal.isDateInToday(d.date)
                Button {
                    withAnimation(.snappy) { day = d.date }
                } label: {
                    VStack(spacing: 4) {
                        Circle()
                            .fill(isToday ? Theme.accent : .clear)
                            .frame(width: 4, height: 4)
                        Text(d.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(selected ? Color.white : Color(white: 0.55))
                        ZStack {
                            if selected { Circle().fill(Theme.raised) }
                            if isToday && !d.isLogged {
                                // Today, nothing logged yet.
                                Circle().stroke(Color(white: 0.5), style: StrokeStyle(lineWidth: 2, dash: [3, 3.5]))
                            } else {
                                DayRing(kcal: d.total.kcal, goal: goal(d.date), lineWidth: 3)
                            }
                            Text(d.date.formatted(.dateTime.day()))
                                .font(.caption2.weight(selected ? .bold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.white : Color(white: 0.5))
                        }
                        .frame(width: 34, height: 34)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.accessibilityLabel(d))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("weekDay.\(cal.component(.day, from: d.date))")
            }
        }
        .padding(.vertical, 4)
        .task(id: BurnedKey(start: start, health: goals.burnedKey)) {
            let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
            burned = await goals.burned(on: days)
        }
    }

    private func goal(_ date: Date) -> Double {
        goals.goal(burned[Calendar.current.startOfDay(for: date)])
    }

    private static func accessibilityLabel(_ d: DiaryStats.Day) -> String {
        let date = d.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return d.isLogged ? "\(date), \(Int(d.total.kcal.rounded())) kcal" : "\(date), nothing logged"
    }
}

/// Calories against the goal as a ring: empty with nothing logged, orange when over.
struct DayRing: View {
    let kcal: Double
    let goal: Double
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            if kcal > 0 {
                Circle()
                    .trim(from: 0, to: min(1, kcal / max(1, goal)))
                    .stroke(Self.color(kcal: kcal, goal: goal),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
    }

    /// Over the goal by more than 5% reads as over.
    static func color(kcal: Double, goal: Double) -> Color {
        kcal > goal * 1.05 ? Theme.over : Theme.accent
    }
}

/// A `.task` id for reading calories burned over a range starting at `start`.
struct BurnedKey: Equatable {
    let start: Date
    let health: GoalSettings.BurnedKey
}

/// Days in a row with food logged, as a flame with the count on it.
struct StreakFlame: View {
    @Query private var entries: [LogEntry]

    init() {
        // A year back is plenty; a longer streak just shows 365+.
        let start = Calendar.current.date(byAdding: .day, value: -366, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _entries = Query(filter: #Predicate<LogEntry> { $0.date >= start })
    }

    var body: some View {
        let cal = Calendar.current
        let n = DiaryStats.streak(loggedDays: Set(entries.map { cal.startOfDay(for: $0.date) }))
        ZStack(alignment: .bottom) {
            Image(systemName: "flame.fill")
                .font(.system(size: 34))
                .foregroundStyle(n > 0 ? Theme.over : Color(white: 0.3))
                .padding(.bottom, 8)
            Text(n > 365 ? "365+" : "\(n)")
                .font(.caption2.weight(.bold)).monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 20, minHeight: 20)
                .background(Color.black, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
        }
        .frame(width: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(n == 1 ? "1 day streak" : "\(n) day streak")
        .accessibilityIdentifier("streak")
    }
}
