import SwiftUI
import WidgetKit

/// The last 7 days: calories per day against each day's goal, and the average over the days logged.
struct ThisWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WeekSnapshot.kind, provider: WeekProvider()) { entry in
            WeekWidgetView(week: entry.week)
                .environment(\.colorScheme, .dark)
                .containerBackground(Palette.slate, for: .widget)
                .widgetURL(URL(string: "tally://week"))
        }
        .configurationDisplayName("This week")
        .description("Calories for the last 7 days against your goal, with the daily average.")
        .supportedFamilies([.systemMedium])
    }
}

struct WeekEntry: TimelineEntry {
    let date: Date
    let week: WeekSnapshot
}

struct WeekProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekEntry {
        WeekEntry(date: .now, week: .sample())
    }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        let saved = WeekSnapshot.load()
        completion(context.isPreview && saved == nil ? placeholder(in: context) : entry(at: .now, saved))
    }

    /// Now, and the next day at midnight. The app reloads it whenever the numbers change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        let saved = WeekSnapshot.load()
        let now = Date.now
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        completion(Timeline(entries: [entry(at: now, saved), entry(at: midnight, saved)], policy: .after(midnight)))
    }

    private func entry(at date: Date, _ saved: WeekSnapshot?) -> WeekEntry {
        let today = WidgetSnapshot.load()
        let base = saved ?? WeekSnapshot(days: [], nextGoal: today?.nextKcalGoal ?? WidgetSnapshot.empty().kcalGoal)
        return WeekEntry(date: date, week: base.on(date, today: today))
    }
}

struct WeekWidgetView: View {
    let week: WeekSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 7 days").font(.subheadline.weight(.semibold))
                Spacer()
                if let avg = week.average {
                    Text("avg \(avg.kcal.kcalText) of \(avg.goal.kcalText)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text("Nothing logged").font(.caption).foregroundStyle(.secondary)
                }
            }
            bars
        }
    }

    /// The tallest bar or goal fills the chart.
    private var scale: Double { max(1, week.days.map { max($0.kcal, $0.goal) }.max() ?? 1) * 1.05 }

    private var bars: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(week.days) { day in
                VStack(spacing: 4) {
                    GeometryReader { g in
                        let h = g.size.height
                        ZStack(alignment: .bottom) {
                            Capsule().fill(.quaternary.opacity(0.6))
                            if day.kcal > 0 {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(day.kcal > day.goal ? Palette.orange : Palette.white)
                                    .frame(height: max(4, h * day.kcal / scale))
                            }
                            // The day's goal.
                            Rectangle()
                                .fill(.primary.opacity(0.55))
                                .frame(height: 2)
                                .offset(y: -h * day.goal / scale + 1)
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(letter(day.day))
                        .font(.caption2.weight(isToday(day.day) ? .bold : .regular))
                        .foregroundStyle(isToday(day.day) ? .primary : .secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(day))
            }
        }
    }

    private func isToday(_ d: Date) -> Bool { Calendar.current.isDateInToday(d) }

    private func letter(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.narrow))
    }

    private func label(_ day: WeekSnapshot.Day) -> String {
        let name = day.day.formatted(.dateTime.weekday(.wide))
        return day.logged ? "\(name): \(day.kcal.kcalText) of \(day.goal.kcalText) kcal" : "\(name): nothing logged"
    }
}

#Preview("This week", as: .systemMedium) { ThisWeekWidget() } timeline: {
    WeekEntry(date: .now, week: .sample())
}
