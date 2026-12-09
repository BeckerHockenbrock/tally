import SwiftUI

/// The top of Today: energy rings (consumed, expenditure or target, remaining), macro rings,
/// then a bar for each target.
struct RingSummary: View {
    let total: Nutrition
    /// The fixed goal from Goals, and the day's goal (which may come from Health).
    let kcalGoal, goal: Double
    /// Already scaled to the day's goal when set as % of calories.
    let proteinGoal, carbsGoal, fatGoal: Double
    /// Calories burned from Apple Health; nil when not connected or no data.
    var burned: Burned?
    var mode = CalorieGoal.Mode.fixed
    /// Which of the day's foods have vitamin, mineral and caffeine numbers, for the Nutrients sheet.
    var microCoverage = MicronutrientCoverage()

    @State private var page = 0
    @State private var showingEnergy = false
    @State private var showingNutrients = false
    /// The middle energy ring shows the target instead of what Health says you burned.
    @AppStorage("today.showTarget") private var showTarget = false

    private enum Page: Int, CaseIterable {
        case energy, macros, targets
        var title: String {
            switch self {
            case .energy: "Energy summary"
            case .macros: "Macros"
            case .targets: "Targets"
            }
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            header
            // The tallest page, hidden, sets the height, so every page fits at any text size.
            ZStack { energyPage; targetsPage }
                .hidden()
                .accessibilityHidden(true)
                .overlay {
                    TabView(selection: $page) {
                        energyPage.tag(Page.energy.rawValue)
                        macroPage.tag(Page.macros.rawValue)
                        targetsPage.tag(Page.targets.rawValue)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            pager
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
        .padding(.horizontal, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .sheet(isPresented: $showingEnergy) {
            EnergySummarySheet(total: total, kcalGoal: kcalGoal, goal: goal, burned: burned, mode: mode)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingNutrients) {
            NutrientsSheet(total: total, coverage: microCoverage)
                .presentationDetents([.large])
        }
    }

    private var current: Page { Page(rawValue: page) ?? .energy }
    private var expenditure: Double? { burned?.total.flatMap { $0 > 0 ? $0 : nil } }

    // MARK: Header and pager

    private var header: some View {
        HStack {
            if current == .energy || current == .targets {
                Button { if current == .energy { showingEnergy = true } else { showingNutrients = true } } label: {
                    HStack(spacing: 6) {
                        title(current.title)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(current == .energy ? "rings.energyDetails" : "rings.nutrients")
            } else {
                title(current.title)
            }
            Spacer()
            if current == .energy, expenditure != nil {
                Button {
                    withAnimation(.snappy) { showTarget.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        title(showTarget ? "Burned" : "Target")
                        Image(systemName: "arrow.left.arrow.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showTarget ? "Show calories burned" : "Show calorie target")
                .accessibilityIdentifier("rings.toggleTarget")
            }
        }
        .padding(.horizontal, 8)
        .animation(nil, value: page)
    }

    private func title(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.subheadline.weight(.bold))
            .tracking(0.6)
            .foregroundStyle(.white)
    }

    private var pager: some View {
        HStack(spacing: 22) {
            Button { withAnimation(.snappy) { page = max(0, page - 1) } } label: {
                Image(systemName: "chevron.left").frame(width: 32, height: 28).contentShape(Rectangle())
            }
            .disabled(page == 0)
            .accessibilityLabel("Previous page")
            HStack(spacing: 12) {
                ForEach(Page.allCases, id: \.self) { p in
                    Circle()
                        .fill(p.rawValue == page ? Color.white : Theme.raised)
                        .frame(width: 8, height: 8)
                }
            }
            .accessibilityHidden(true)
            Button { withAnimation(.snappy) { page = min(Page.allCases.count - 1, page + 1) } } label: {
                Image(systemName: "chevron.right").frame(width: 32, height: 28).contentShape(Rectangle())
            }
            .disabled(page == Page.allCases.count - 1)
            .accessibilityLabel("Next page")
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    // MARK: Pages

    private var energyPage: some View {
        let eaten = total.kcal
        let isOver = eaten > goal
        return HStack(spacing: 0) {
            StatRing(segments: [.init(eaten / max(1, goal), isOver ? Theme.over : Theme.accent)],
                     value: eaten.kcalText, unit: "kcal", label: "Consumed")
                .accessibilityIdentifier("rings.consumed")
            if let burned = expenditure, !showTarget {
                let resting = self.burned?.resting ?? 0
                StatRing(segments: [.init(resting / burned, Theme.neutral),
                                    .init((burned - resting) / burned, Theme.active)],
                         value: burned.kcalText, unit: "kcal", label: "Expenditure")
                    .accessibilityLabel("Expenditure, \(burned.kcalText) kcal burned, \(self.burned?.active?.kcalText ?? "0") active, from Apple Health")
                    .accessibilityIdentifier("rings.expenditure")
            } else {
                StatRing(segments: [.init(1, Theme.neutral)], value: goal.kcalText, unit: "kcal", label: "Target")
                    .accessibilityIdentifier("rings.target")
            }
            StatRing(segments: [.init(isOver ? 1 : 1 - eaten / max(1, goal), isOver ? Theme.over : Theme.neutral)],
                     value: abs(goal - eaten).kcalText, unit: "kcal", label: isOver ? "Over" : "Remaining",
                     valueColor: isOver ? Theme.over : .white)
                .accessibilityIdentifier("today.goal")
        }
    }

    private var macroPage: some View {
        HStack(spacing: 0) {
            macroRing("Protein", total.protein, proteinGoal, Theme.protein)
            macroRing("Carbs", total.carbs, carbsGoal, Theme.carbs)
            macroRing("Fat", total.fat, fatGoal, Theme.fat)
        }
    }

    private func macroRing(_ name: String, _ grams: Double, _ goal: Double, _ color: Color) -> some View {
        StatRing(segments: [.init(grams / max(1, goal), color)],
                 value: "\(Int(grams.rounded()))", unit: "of \(Int(goal)) g", label: name, dot: color)
            .accessibilityIdentifier("rings.\(name.lowercased())")
    }

    private var targetsPage: some View {
        VStack(spacing: 12) {
            TargetBar(name: "Energy", value: total.kcal, goal: goal, unit: "kcal",
                      color: total.kcal > goal ? Theme.over : Theme.accent)
            TargetBar(name: "Protein", value: total.protein, goal: proteinGoal, unit: "g", color: Theme.protein)
            TargetBar(name: "Carbs", value: total.carbs, goal: carbsGoal, unit: "g", color: Theme.carbs)
            TargetBar(name: "Fat", value: total.fat, goal: fatGoal, unit: "g", color: Theme.fat)
        }
        .padding(.horizontal, 8)
    }
}

/// "Protein – 82 / 150 g" with the percent, over a bar.
private struct TargetBar: View {
    let name: String
    let value: Double
    let goal: Double
    let unit: String
    let color: Color

    var body: some View {
        let fraction = goal > 0 ? value / goal : 0
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                (Text(name).font(.subheadline.weight(.bold))
                 + Text("  \(Int(value.rounded()).formatted()) / \(Int(goal.rounded()).formatted()) \(unit)")
                    .font(.subheadline).foregroundStyle(.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(fraction > 1 ? Theme.over : .white)
            }
            .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(color)
                        .frame(width: fraction > 0 ? max(8, geo.size.width * min(1, fraction)) : 0)
                }
            }
            .frame(height: 8)
            .animation(.smooth, value: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(Int(value.rounded())) of \(Int(goal.rounded())) \(unit), \(Int((fraction * 100).rounded())) percent")
        .accessibilityIdentifier("rings.target.\(name.lowercased())")
    }
}

/// A ring with a number in the middle and a label under it. Segments are drawn one after another from the top,
/// clockwise; their fractions are of a full ring.
struct StatRing: View {
    struct Segment {
        var fraction: Double
        var color: Color
        init(_ fraction: Double, _ color: Color) {
            self.fraction = fraction.isFinite ? max(0, fraction) : 0
            self.color = color
        }
    }

    var segments: [Segment]
    var value: String
    var unit: String
    var label: String
    var dot: Color?
    var valueColor: Color = .white
    var size: CGFloat = 96
    var lineWidth: CGFloat = 9

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // Inset so the stroke stays inside the frame (the pager clips anything outside it).
                Circle().inset(by: lineWidth / 2).stroke(Theme.track, lineWidth: lineWidth)
                ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                    Circle()
                        .inset(by: lineWidth / 2)
                        .trim(from: arc.from, to: arc.to)
                        .stroke(arc.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: segments.count > 1 ? .butt : .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 1) {
                    Text(value)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(valueColor)
                        .contentTransition(.numericText())
                    Text(unit).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, lineWidth + 6)
            }
            .frame(width: size, height: size)
            .animation(.smooth, value: segments.map(\.fraction))
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value) \(unit)")
    }

    /// Where each segment starts and ends, with a small gap between segments.
    private var arcs: [(from: Double, to: Double, color: Color)] {
        let gap = segments.count > 1 ? 0.006 : 0
        var start = 0.0
        var out: [(Double, Double, Color)] = []
        for s in segments where s.fraction > 0 {
            let end = min(1, start + s.fraction)
            if end - start > gap * 2 { out.append((start + gap, end - gap, s.color)) }
            start = end
        }
        return out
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
            List {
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
