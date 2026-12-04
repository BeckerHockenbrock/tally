import SwiftUI
import SwiftData

/// A month at a glance: a ring for each logged day. Tap a day to open it.
struct MonthCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let selected: Date
    var onPick: (Date) -> Void

    @State private var month: Date
    @State private var days: [DiaryStats.Day] = []
    private var goals = GoalSettings()
    /// Calories burned per day from Apple Health, for days whose goal follows them.
    @State private var burned: [Date: Burned] = [:]

    init(selected: Date, onPick: @escaping (Date) -> Void) {
        self.selected = selected
        self.onPick = onPick
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: selected)?.start ?? selected)
    }

    private var cal: Calendar { .current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    grid
                    footer
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Today") { pick(cal.startOfDay(for: .now)) }
                        .accessibilityIdentifier("calendar.today")
                }
            }
            .task(id: month) { load() }
            .task(id: BurnedKey(start: month, health: goals.burnedKey)) {
                burned = await goals.burned(on: dates)
            }
        }
        .presentationDetents([.fraction(0.75), .large])
    }

    private var header: some View {
        HStack {
            Button("Previous month", systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly)
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
            Spacer()
            Button("Next month", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly)
        }
        .font(.title3)
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        let ordered = Array(symbols[first...] + symbols[..<first])
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, s in
                Text(s).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 40) }
            ForEach(days) { d in dayCell(d) }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { g in
                guard abs(g.translation.width) > abs(g.translation.height), abs(g.translation.width) > 40 else { return }
                shift(g.translation.width < 0 ? 1 : -1)
            }
        )
    }

    private func dayCell(_ d: DiaryStats.Day) -> some View {
        let isSelected = cal.isDate(d.date, inSameDayAs: selected)
        let isToday = cal.isDateInToday(d.date)
        let future = d.date > cal.startOfDay(for: .now)
        return Button { pick(d.date) } label: {
            ZStack {
                DayRing(kcal: d.total.kcal, goal: goal(d.date), lineWidth: 3)
                Text(d.date.formatted(.dateTime.day()))
                    .font(.subheadline.weight(isSelected || isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.white : isToday ? Color.accentColor : future ? .secondary : .primary)
                    .frame(width: 30, height: 30)
                    .background(isSelected ? Color.accentColor : .clear, in: Circle())
            }
            .frame(width: 40, height: 40)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.isLogged
            ? "\(d.date.formatted(date: .complete, time: .omitted)), \(Int(d.total.kcal.rounded())) kcal"
            : d.date.formatted(date: .complete, time: .omitted))
        .accessibilityIdentifier("calendarDay.\(cal.component(.day, from: d.date))")
    }

    @ViewBuilder private var footer: some View {
        // Days still to come this month don't count yet.
        let today = cal.startOfDay(for: .now)
        let avg = DiaryStats.average(days.filter { $0.date <= today })
        if avg.loggedDays > 0 {
            let goalDays = days.filter { $0.isLogged && $0.total.kcal <= goal($0.date) * 1.05 }.count
            VStack(alignment: .leading, spacing: 4) {
                Text("Logged \(avg.loggedDays) of \(avg.days) days · averaged \(Int(avg.average.kcal.rounded())) kcal")
                Text("\(goalDays) \(goalDays == 1 ? "day" : "days") at or under your goal")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Nothing logged this month.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func shift(_ months: Int) {
        withAnimation(.snappy) {
            month = cal.date(byAdding: .month, value: months, to: month) ?? month
        }
    }

    private var dates: [Date] {
        let count = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: month) }
    }

    private func load() {
        days = DiaryStats.days(from: month, count: dates.count, context: context)
    }

    private func goal(_ date: Date) -> Double { goals.goal(burned[date]) }

    private func pick(_ date: Date) {
        onPick(cal.startOfDay(for: date))
        dismiss()
    }
}
