import SwiftUI
import SwiftData

/// Vitamins, minerals and limits (saturated fat, cholesterol, caffeine) against their targets: FDA Daily Values,
/// and the caffeine limit you set. For the day, or averaged over the 7 days ending on it.
struct NutrientsSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// The 7 days ending on `day`.
    @Query private var week: [LogEntry]
    let day: Date
    @State private var span = Span.day

    @AppStorage(Micronutrient.caffeineLimitKey) private var caffeineLimit = Micronutrient.defaultCaffeineLimit

    enum Span: Hashable { case day, week }

    init(day: Date) {
        self.day = Calendar.current.startOfDay(for: day)
        _week = Query(NutrientSummary.days(7, endingOn: day))
    }

    var body: some View {
        let entries = span == .day ? week.filter { Calendar.current.isDate($0.date, inSameDayAs: day) } : week
        let (total, days) = span == .day
            ? (entries.reduce(Nutrition.zero) { $0 + $1.nutrition }, entries.isEmpty ? 0 : 1)
            : NutrientSummary.dailyAverage(entries)
        let coverage = MicronutrientCoverage(entries.map(\.micros))
        let whose = span == .day ? (Calendar.current.isDateInToday(day) ? "today's" : "the day's") : "this week's"
        // The coverage most nutrients share is said once, under the picker; rows only note a different one.
        let common = Self.mostCommon(Micronutrient.allCases.map { coverage.label($0, whose: whose) })
        NavigationStack {
            FlatList {
                Section {
                    Picker("Period", selection: $span) {
                        Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.month(.abbreviated).day()))
                            .tag(Span.day)
                        Text("7-day average").tag(Span.week)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("nutrients.span")
                } footer: {
                    let notes = [span == .week ? (days == 0 ? "Nothing logged in the last 7 days."
                                                  : "Average of the \(days == 1 ? "1 day" : "\(days) days") with food logged.")
                                               : nil,
                                 common.map { "Most nutrients: \($0.prefix(1).lowercased() + $0.dropFirst())." }]
                    let text = notes.compactMap { $0 }.joined(separator: " ")
                    if !text.isEmpty { Text(text) }
                }
                ForEach([Micronutrient.Group.vitamins, .minerals], id: \.self) { group in
                    Section(group.rawValue) {
                        ForEach(Micronutrient.allCases.filter { $0.group == group }) { m in
                            row(m, total, coverage, whose, common)
                        }
                    }
                }
                Section {
                    row(.saturatedFat, total, coverage, whose, common)
                    row(.cholesterol, total, coverage, whose, common)
                    row(.caffeine, total, coverage, whose, common)
                    Stepper(value: $caffeineLimit, in: 50...1000, step: 25) {
                        LabeledContent("Caffeine limit", value: "\(Int(caffeineLimit)) mg")
                    }
                    .accessibilityIdentifier("nutrients.caffeineLimit")
                } header: {
                    Text("Limits")
                } footer: {
                    Text("Limits are amounts to stay under. The FDA puts 400 mg of caffeine a day as an amount not generally linked to negative effects in healthy adults.")
                }
                Section {
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Targets are the Daily Values on US nutrition labels.")
                        if Micronutrient.allCases.contains(where: { !coverage.isComplete($0) }) {
                            Text("\"Data for 2 of 5 foods\": the other foods have no number for that nutrient, so its total may be low. Restaurant items only have caffeine. Grocery products have what their label lists, rounded the way labels are. Drinks without a published caffeine number use USDA's average for that kind of drink, so treat them as estimates. Custom foods have what you enter; quick adds have none.")
                                .accessibilityIdentifier("nutrients.missingData")
                        }
                    }
                }
            }
            .listSectionSpacing(16)
            .navigationTitle("Nutrients")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ m: Micronutrient, _ total: Nutrition, _ coverage: MicronutrientCoverage,
                     _ whose: String, _ common: String?) -> some View {
        let label = coverage.label(m, whose: whose)
        return NutrientRow(nutrient: m, amount: total.amount(m) ?? 0,
                           target: m == .caffeine ? caffeineLimit : m.dailyValue,
                           coverage: label == common ? nil : label)
    }

    /// The label most nutrients have, if it isn't "complete" (nil).
    static func mostCommon(_ labels: [String?]) -> String? {
        let counts = Dictionary(labels.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { $0.value != $1.value ? $0.value < $1.value : ($0.key ?? "") > ($1.key ?? "") }?.key ?? nil
    }
}

/// "Vitamin C  45 / 90 mg  50%" over a bar.
private struct NutrientRow: View {
    let nutrient: Micronutrient
    let amount: Double
    let target: Double?
    /// "Data for 2 of 5 foods" when some of the foods have no number for this nutrient.
    var coverage: String?

    var body: some View {
        let fraction = target.map { $0 > 0 ? amount / $0 : 0 } ?? 0
        let over = nutrient.isLimit && fraction > 1
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(nutrient.name).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(target.map { "\(nutrient.format(amount)) / \(nutrient.format($0))" } ?? nutrient.format(amount))
                    .font(.subheadline).foregroundStyle(.secondary)
                if target != nil {
                    Text(fraction > 0 && fraction < 0.005 ? "<1%" : "\(Int((fraction * 100).rounded()))%")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(over ? Theme.over : .primary)
                        .frame(minWidth: 44, alignment: .trailing)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .monospacedDigit()
            if target != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(over ? Theme.over : Theme.accent)
                            .frame(width: fraction > 0 ? max(6, geo.size.width * min(1, fraction)) : 0)
                    }
                }
                .frame(height: 6)
            }
            if let coverage {
                Text(coverage)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((target.map { "\(nutrient.name), \(nutrient.format(amount)) of \(nutrient.format($0)), \(Int((fraction * 100).rounded())) percent" }
                             ?? "\(nutrient.name), \(nutrient.format(amount))") + (coverage.map { ". \($0)" } ?? ""))
    }
}
