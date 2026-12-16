import SwiftUI

/// The top of Today: one ring for calories (left to eat, and eaten of the goal) beside a bar for protein,
/// carbs and fat. Tap for the energy summary (what you burned, from Apple Health, and how the goal was set).
struct RingSummary: View {
    let total: Nutrition
    /// The fixed goal from Goals, and the day's goal (which may come from Health).
    let kcalGoal, goal: Double
    /// Already scaled to the day's goal when set as % of calories.
    let proteinGoal, carbsGoal, fatGoal: Double
    /// Calories burned from Apple Health; nil when not connected or no data.
    var burned: Burned?
    var mode = CalorieGoal.Mode.fixed

    @State private var showingEnergy = false

    var body: some View {
        Button { showingEnergy = true } label: {
            HStack(spacing: 20) {
                calories
                VStack(spacing: 12) {
                    MacroLine(name: "Protein", value: total.protein, goal: proteinGoal, color: Theme.protein)
                    MacroLine(name: "Carbs", value: total.carbs, goal: carbsGoal, color: Theme.carbs)
                    MacroLine(name: "Fat", value: total.fat, goal: fatGoal, color: Theme.fat)
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("rings.energyDetails")
        .accessibilityHint("Shows calories burned and how your goal is set")
        .sheet(isPresented: $showingEnergy) {
            Group {
                EnergySummarySheet(total: total, kcalGoal: kcalGoal, goal: goal, burned: burned, mode: mode)
                    .presentationDetents([.medium, .large])
            }
            .presentationBackground(Theme.background)
        }
    }

    /// The ring: kcal left (or over) in the middle, "437 of 2,240" under it.
    private var calories: some View {
        let eaten = total.kcal
        let isOver = eaten > goal
        let fraction = goal > 0 ? eaten / goal : 0
        return VStack(spacing: 8) {
            ZStack {
                Circle().inset(by: 4.5).stroke(Theme.track, lineWidth: 9)
                // A round cap would draw a dot at 0, so nothing is drawn until something is eaten.
                if fraction > 0 {
                    Circle()
                        .inset(by: 4.5)
                        .trim(from: 0, to: min(1, fraction))
                        .stroke(isOver ? Theme.over : Theme.accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(abs(goal - eaten).kcalText)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(isOver ? Theme.over : Palette.white)
                        .contentTransition(.numericText())
                    Text(isOver ? "kcal over" : "kcal left").font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 14)
            }
            .frame(width: 104, height: 104)
            .animation(.smooth, value: fraction)
            Text("\(eaten.kcalText) of \(goal.kcalText)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: eaten)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 104)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(abs(goal - eaten).kcalText) calories \(isOver ? "over" : "left"), \(eaten.kcalText) eaten of \(goal.kcalText)")
        .accessibilityIdentifier("today.goal")
    }
}

/// "● Protein   39 / 150 g" over a thin bar.
private struct MacroLine: View {
    let name: String
    let value: Double
    let goal: Double
    let color: Color

    var body: some View {
        let fraction = goal > 0 ? value / goal : 0
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(name).font(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                (Text("\(Int(value.rounded()))").foregroundStyle(Palette.white)
                 + Text(" / \(Int(goal.rounded())) g").foregroundStyle(.secondary))
                    .font(.subheadline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(color)
                        .frame(width: fraction > 0 ? max(5, geo.size.width * min(1, fraction)) : 0)
                }
            }
            .frame(height: 5)
            .animation(.smooth, value: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(Int(value.rounded())) of \(Int(goal.rounded())) grams")
        .accessibilityIdentifier("rings.\(name.lowercased())")
    }
}

/// "Energy summary ›": the day's calories, and how Apple Health set the goal.
private struct EnergySummarySheet: View {
    @Environment(\.dismiss) private var dismiss
    let total: Nutrition
    let kcalGoal, goal: Double
    var burned: Burned?
    var mode: CalorieGoal.Mode

    var body: some View {
        NavigationStack {
            FlatList {
                Section {
                    row("Eaten", total.kcal)
                    row("Goal", goal)
                    row(total.kcal > goal ? "Over" : "Remaining", abs(goal - total.kcal), color: total.kcal > goal ? Theme.over : nil)
                }
                if let burned, burned.total != nil || burned.active != nil {
                    Section("Burned, from Apple Health") {
                        if let resting = burned.resting { row("Resting", resting) }
                        if let active = burned.active { row("Active", active, color: Theme.active) }
                        if let total = burned.total { row("Total", total) }
                    }
                }
                Section("Today's goal") {
                    breakdown
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .navigationTitle("Energy summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ label: String, _ kcal: Double, color: Color? = nil) -> some View {
        LabeledContent(label) {
            Text("\(kcal.kcalText) kcal").monospacedDigit().foregroundStyle(color ?? .primary)
        }
    }

    /// How the goal was made: "Resting + Active − Deficit = Goal", "Base goal + Exercise = Goal", or a fixed goal.
    @ViewBuilder private var breakdown: some View {
        switch mode {
        case .maintenance(let adjust):
            if let resting = burned?.resting, resting > 0 {
                equation(maintenanceTerms(resting: resting, adjust: adjust),
                         result: Term(adjust == 0 ? "Maintenance" : "Goal", goal))
            } else {
                note("No resting calories in Health today, so Tally uses your \(kcalGoal.kcalText) kcal goal.")
                    .accessibilityIdentifier("today.noResting")
            }
        case .plusExercise:
            if let active = burned?.active, active > 0 {
                equation([Term("Base goal", kcalGoal), Term("Exercise", active, op: "+")], result: Term("Goal", goal))
            } else {
                note("Your \(kcalGoal.kcalText) kcal goal goes up by the active calories Health records today.")
            }
        case .fixed:
            note("A fixed \(kcalGoal.kcalText) kcal a day. Connect Apple Health in Goals to set it from the calories you burn.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
    }

    private func maintenanceTerms(resting: Double, adjust: Double) -> [Term] {
        var terms = [Term("Resting", resting), Term("Active", burned?.active ?? 0, op: "+")]
        if adjust != 0 {
            terms.append(Term(adjust < 0 ? "Deficit" : "Surplus", abs(adjust), op: adjust < 0 ? "−" : "+"))
        }
        return terms
    }

    private struct Term {
        let label: String
        let value: Double
        var op: String?
        init(_ label: String, _ value: Double, op: String? = nil) {
            self.label = label
            self.value = value
            self.op = op
        }
    }

    private func equation(_ terms: [Term], result: Term) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(terms.enumerated()), id: \.offset) { _, t in
                if let op = t.op { symbol(op) }
                column(t, isResult: false)
            }
            symbol("=")
            column(result, isResult: true)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([terms.first.map { "\($0.value.kcalText) \($0.label.lowercased())" } ?? ""]
            + terms.dropFirst().map { "\($0.op == "+" ? "plus" : "minus") \($0.value.kcalText) \($0.label.lowercased())" }
            + ["equals a \(result.label.lowercased()) of \(result.value.kcalText) kcal, from Apple Health"])
            .joined(separator: " "))
        .accessibilityIdentifier("today.burned")
    }

    private func column(_ t: Term, isResult: Bool) -> some View {
        VStack(spacing: 2) {
            Text(t.value.kcalText)
                .font(.subheadline.weight(isResult ? .bold : .semibold)).monospacedDigit()
                .foregroundStyle(t.label == "Active" || t.label == "Exercise" ? Theme.active : .primary)
            Text(t.label).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
    }

    private func symbol(_ op: String) -> some View {
        Text(op).font(.subheadline).foregroundStyle(.tertiary)
    }
}
