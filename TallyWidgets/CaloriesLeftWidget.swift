import AppIntents
import SwiftUI
import WidgetKit

/// Today's calories left against the goal, with macros on the medium size. Reads what the app last saved.
struct CaloriesLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: Provider()) { entry in
            CaloriesLeftView(snapshot: entry.snapshot)
                .environment(\.colorScheme, .dark)
                .containerBackground(Palette.slate, for: .widget)
                .widgetURL(URL(string: "tally://today"))
        }
        .configurationDisplayName("Calories left")
        .description("How much of today's calorie goal is left, with protein, carbs and fat.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// Small square: the calories ring with protein, carbs and fat under it.
struct CaloriesMacrosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.macrosKind, provider: Provider()) { entry in
            CaloriesLeftView(snapshot: entry.snapshot, showsMacros: true)
                .environment(\.colorScheme, .dark)
                .containerBackground(Palette.slate, for: .widget)
                .widgetURL(URL(string: "tally://today"))
        }
        .configurationDisplayName("Calories & macros")
        .description("Today's calories left, with protein, carbs and fat, in a small square.")
        .supportedFamilies([.systemSmall])
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let saved = WidgetSnapshot.load()
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview && saved == nil ? .sample : current(saved)))
    }

    /// Now, and a fresh day at midnight. The app reloads the timeline whenever the numbers change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let saved = WidgetSnapshot.load()
        let now = Date.now
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let entries = [SnapshotEntry(date: now, snapshot: current(saved, at: now)),
                       SnapshotEntry(date: midnight, snapshot: current(saved, at: midnight))]
        completion(Timeline(entries: entries, policy: .after(midnight)))
    }

    private func current(_ saved: WidgetSnapshot?, at date: Date = .now) -> WidgetSnapshot {
        (saved ?? .empty(on: date)).on(date)
    }
}

struct CaloriesLeftView: View {
    let snapshot: WidgetSnapshot
    /// The small size with macros under the ring (Calories & macros).
    var showsMacros = false
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall where showsMacros: smallWithMacros
        case .systemMedium: medium
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default: small
        }
    }

    private var ringColor: Color { snapshot.isOver ? Palette.orange : Palette.white }
    private var leftText: String { abs(snapshot.left).kcalText }
    private var leftLabel: String { snapshot.isOver ? "over" : "left" }

    private var small: some View {
        VStack(spacing: 8) {
            ring(lineWidth: 11)
            Text("\(snapshot.kcal.kcalText) of \(snapshot.kcalGoal.kcalText)")
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// Ring at the top left, Add food at the top right, and a row per macro under them.
    private var smallWithMacros: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ring(lineWidth: 7, font: .headline)
                    .frame(width: 64, height: 64)
                Spacer(minLength: 4)
                Button(intent: OpenTallyIntent(.addFood)) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(.fill.tertiary, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.white)
                .accessibilityLabel("Add food")
            }
            Spacer(minLength: 6)
            VStack(spacing: 5) {
                macroRow("Protein", snapshot.eaten.protein, snapshot.macroGoals.protein, .pink)
                macroRow("Carbs", snapshot.eaten.carbs, snapshot.macroGoals.carbs, .blue)
                macroRow("Fat", snapshot.eaten.fat, snapshot.macroGoals.fat, .yellow)
            }
        }
    }

    /// A small ring filling toward the goal, the macro, and grams eaten of the goal.
    private func macroRow(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: goal > 0 ? min(1, value / goal) : 0)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 11, height: 11)
            Text(name).font(.caption.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Text("\(Int(value.rounded()))/\(Int(goal.rounded()))g")
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(Int(value.rounded())) of \(Int(goal.rounded())) grams")
    }

    private var medium: some View {
        HStack(spacing: 18) {
            ring(lineWidth: 12)
            VStack(alignment: .leading, spacing: 9) {
                Text("\(snapshot.kcal.kcalText) of \(snapshot.kcalGoal.kcalText) kcal")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
                macro("Protein", snapshot.eaten.protein, snapshot.macroGoals.protein, .pink)
                macro("Carbs", snapshot.eaten.carbs, snapshot.macroGoals.carbs, .blue)
                macro("Fat", snapshot.eaten.fat, snapshot.macroGoals.fat, .yellow)
            }
        }
    }

    /// Calories left in the middle of a ring that fills as you eat.
    private func ring(lineWidth: CGFloat, font: Font = .title2) -> some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: snapshot.progress)
                .stroke(ringColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text(leftText)
                    .font(font.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                    .foregroundStyle(snapshot.isOver ? Palette.orange : .primary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(leftLabel).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, lineWidth + 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(leftText) kcal \(leftLabel), \(snapshot.kcal.kcalText) of \(snapshot.kcalGoal.kcalText) eaten")
    }

    private func macro(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).font(.caption2.weight(.semibold))
                Spacer()
                Text("\(Int(value.rounded()))/\(Int(goal.rounded()))g")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
            bar(value, goal, color, height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(Int(value.rounded())) of \(Int(goal.rounded())) grams")
    }

    /// How much of a macro goal is eaten.
    private func bar(_ value: Double, _ goal: Double, _ color: Color, height: CGFloat) -> some View {
        Capsule().fill(.quaternary)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(color)
                        .frame(width: g.size.width * (goal > 0 ? min(1, value / goal) : 0))
                }
            }
    }

    // MARK: Lock Screen

    private var circular: some View {
        Gauge(value: snapshot.progress) {
            Text("kcal")
        } currentValueLabel: {
            Text((snapshot.isOver ? "+" : "") + compact(abs(snapshot.left)))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel("\(leftText) kcal \(leftLabel)")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(leftText) kcal \(leftLabel)")
                .font(.headline).widgetAccentable()
                .lineLimit(1).minimumScaleFactor(0.8)
            Gauge(value: snapshot.progress) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
            Text("P \(grams(snapshot.eaten.protein)) · C \(grams(snapshot.eaten.carbs)) · F \(grams(snapshot.eaten.fat))")
                .font(.caption).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Text("\(leftText) kcal \(leftLabel)")
    }

    private func grams(_ g: Double) -> String { "\(Int(g.rounded()))g" }

    /// "650", "1.2k": the circular gauge only fits about four characters.
    private func compact(_ kcal: Double) -> String {
        kcal < 1000 ? "\(Int(kcal.rounded()))" : (kcal / 1000).formatted(.number.precision(.fractionLength(1))) + "k"
    }
}

#Preview("Small", as: .systemSmall) { CaloriesLeftWidget() } timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Small with macros", as: .systemSmall) { CaloriesMacrosWidget() } timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Medium", as: .systemMedium) { CaloriesLeftWidget() } timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Circular", as: .accessoryCircular) { CaloriesLeftWidget() } timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Rectangular", as: .accessoryRectangular) { CaloriesLeftWidget() } timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}
