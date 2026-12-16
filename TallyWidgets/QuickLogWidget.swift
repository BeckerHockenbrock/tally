import AppIntents
import SwiftUI
import WidgetKit

/// Foods and saved meals you usually have at this meal, each logged with one tap, plus Search and Scan.
struct QuickLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: QuickLists.kind, provider: QuickLogProvider()) { entry in
            QuickLogView(entry: entry)
                .environment(\.colorScheme, .dark)
                .containerBackground(Palette.slate, for: .widget)
        }
        .configurationDisplayName("Quick log")
        .description("Log what you usually have at this meal in one tap, or jump to search or the barcode scanner.")
        .supportedFamilies([.systemMedium])
    }
}

struct QuickLogEntry: TimelineEntry {
    let date: Date
    let meal: Meal
    let items: [QuickItem]
    let today: WidgetSnapshot
    /// "Added Banana · Undo", while the last tap can still be taken back.
    let lastAdded: LastAdded?
}

struct QuickLogProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickLogEntry {
        entry(at: .now, lists: .sample, today: .sample, lastAdded: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickLogEntry) -> Void) {
        let lists = QuickLists.load()
        let empty = lists.byMeal.values.allSatisfy(\.isEmpty)
        completion(context.isPreview && empty
                   ? placeholder(in: context)
                   : entry(at: .now, lists: lists, today: WidgetSnapshot.load(), lastAdded: QuickLog.undoable()))
    }

    /// Now, then each change of meal over the next day, and when "Added …" stops being shown.
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickLogEntry>) -> Void) {
        let lists = QuickLists.load()
        let today = WidgetSnapshot.load()
        let lastAdded = QuickLog.undoable()
        let now = Date.now
        var dates = [now]
        while dates.count < 5 { dates.append(Meal.nextChange(after: dates.last!)) }
        if let lastAdded { dates.append(lastAdded.date.addingTimeInterval(LastAdded.shownFor)) }
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        dates.append(midnight)
        let entries = Set(dates).sorted().map { date in
            entry(at: date, lists: lists, today: today,
                  lastAdded: lastAdded.flatMap { date.timeIntervalSince($0.date) < LastAdded.shownFor ? $0 : nil })
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date, lists: QuickLists, today: WidgetSnapshot?, lastAdded: LastAdded?) -> QuickLogEntry {
        let meal = Meal.current(at: date)
        return QuickLogEntry(date: date, meal: meal, items: lists.items(for: meal),
                             today: (today ?? .empty(on: date)).on(date), lastAdded: lastAdded)
    }
}

struct QuickLogView: View {
    let entry: QuickLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if entry.items.isEmpty {
                Text("Foods you log at \(entry.meal.title.lowercased()) show up here, ready to log again in one tap.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(rows, id: \.first!.id) { row in
                        GridRow {
                            ForEach(row) { item in itemButton(item) }
                            if row.count == 1 { Color.clear }
                        }
                    }
                }
            }
        }
    }

    private var rows: [[QuickItem]] {
        let items = Array(entry.items.prefix(QuickLists.perMeal))
        return stride(from: 0, to: items.count, by: 2).map { Array(items[$0..<min($0 + 2, items.count)]) }
    }

    @ViewBuilder private var header: some View {
        HStack(spacing: 6) {
            if let last = entry.lastAdded {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.white)
                Text("Added \(last.name)")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Button(intent: UndoQuickLogIntent(batch: last.batch)) {
                    Text("Undo").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.white)
            } else {
                Label(entry.meal.title, systemImage: entry.meal.icon)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(leftText)
                    .font(.caption).foregroundStyle(entry.today.isOver ? Palette.orange : .secondary)
                    .monospacedDigit().lineLimit(1)
                Spacer(minLength: 4)
                openButton(.search, "magnifyingglass", "Search foods")
                openButton(.scan, "barcode.viewfinder", "Scan barcode")
            }
        }
    }

    private var leftText: String {
        "· \(abs(entry.today.left).kcalText) \(entry.today.isOver ? "over" : "left")"
    }

    private func openButton(_ screen: TallyScreen, _ icon: String, _ label: String) -> some View {
        Button(intent: OpenTallyIntent(screen)) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .frame(width: 30, height: 26)
                .background(.fill.tertiary, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.white)
        .accessibilityLabel(label)
    }

    private func itemButton(_ item: QuickItem) -> some View {
        Button(intent: LogQuickItemIntent(itemID: item.id)) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Text("\(item.kcal.kcalText) kcal · \(item.detail)")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Palette.white)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Log \(item.name), \(item.detail), \(item.kcal.kcalText) kcal")
    }
}

#Preview("Quick log", as: .systemMedium) { QuickLogWidget() } timeline: {
    QuickLogEntry(date: .now, meal: .lunch, items: QuickLists.sample.items(for: .lunch), today: .sample, lastAdded: nil)
    QuickLogEntry(date: .now, meal: .lunch, items: QuickLists.sample.items(for: .lunch), today: .sample,
                  lastAdded: LastAdded(batch: UUID(), name: "Greek yogurt", date: .now))
}
