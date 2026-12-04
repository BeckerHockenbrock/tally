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
            .gesture(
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
    @AppStorage(Goals.kcalKey) private var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(AppleHealth.Keys.addExercise) private var addExercise = false
    @AppStorage(AppleHealth.Keys.maintenance) private var maintenance = false
    @Environment(AppleHealth.self) private var health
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
                    VStack(spacing: 5) {
                        Text(d.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isToday ? Color.accentColor : .secondary)
                        ZStack {
                            DayRing(kcal: d.total.kcal, goal: goal(d.date), lineWidth: 3)
                            Text(d.date.formatted(.dateTime.day()))
                                .font(.subheadline.weight(selected ? .bold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.white : isToday ? Color.accentColor : .primary)
                                .frame(width: 26, height: 26)
                                .background(selected ? Color.accentColor : .clear, in: Circle())
                        }
                        .frame(width: 36, height: 36)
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
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .task(id: BurnedKey(start: start, revision: health.activityRevision, mode: mode)) {
            guard mode != .fixed else { burned = [:]; return }
            let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
            burned = await health.burned(on: days)
        }
    }

    private var mode: CalorieGoal.Mode {
        health.isConnected ? CalorieGoal.mode(maintenance: maintenance, addExercise: addExercise) : .fixed
    }

    private func goal(_ date: Date) -> Double {
        CalorieGoal.goal(fixed: kcalGoal, burned: burned[Calendar.current.startOfDay(for: date)], mode: mode)
    }

    private struct BurnedKey: Equatable {
        let start: Date
        let revision: Int
        let mode: CalorieGoal.Mode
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
            Circle().stroke(Color(.quaternarySystemFill), lineWidth: lineWidth)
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
        kcal > goal * 1.05 ? .orange : .accentColor
    }
}
