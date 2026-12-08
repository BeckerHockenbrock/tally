import SwiftUI

/// Sets up or changes the plan: the goal, the pace, where maintenance comes from, and protein.
struct PlanEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppleHealth.self) private var health
    @AppStorage(BodyPlan.key) private var stored = BodyPlan.Stored()
    @AppStorage(AppleHealth.Keys.maintenance) private var healthMaintenance = false
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!
    let status: BodyStatus

    @State private var draft = BodyPlan()
    @State private var goalWeight: Double?
    @State private var confirmingDelete = false
    @State private var loaded = false

    private var isNew: Bool { stored.plan == nil }
    private var outlook: PlanOutlook { BodyMath.outlook(draft, status: status) }

    var body: some View {
        NavigationStack {
            Form {
                goalSection
                paceSection
                maintenanceSection
                proteinSection
                Section {
                    Toggle("Set my calorie and protein goals", isOn: $draft.setsGoals)
                        .accessibilityIdentifier("plan.setsGoals")
                } footer: {
                    Text("Today's goals follow the plan and update as your weight changes. The calories left after protein go to carbs and fat in your current split.")
                }
                if !isNew {
                    Section {
                        Button("Delete plan", role: .destructive) { confirmingDelete = true }
                    } footer: {
                        Text("Your goals stay as they are, and your weigh-ins are kept.")
                    }
                }
            }
            .navigationTitle(isNew ? "Set a goal" : "Edit plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!isValid)
                        .accessibilityIdentifier("plan.save")
                }
            }
            .confirmationDialog("Delete your plan?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete plan", role: .destructive) {
                    stored = BodyPlan.Stored()
                    dismiss()
                }
            }
            .onAppear(perform: load)
            .onChange(of: goalWeight) { _, new in draft.goalWeightKg = new.map(BodyUnit.kg) }
        }
    }

    // MARK: Sections

    private var goalSection: some View {
        Section {
            Picker("Goal", selection: $draft.target) {
                Text("Body fat").tag(BodyPlan.Target.bodyFat)
                Text("Weight").tag(BodyPlan.Target.weight)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("plan.target")
            switch draft.target {
            case .bodyFat:
                Stepper(value: bodyFatPercent, in: 3...50, step: 0.5) {
                    LabeledContent("Goal body fat") {
                        Text(BodyUnit.percent(draft.goalBodyFat ?? 0)).monospacedDigit()
                    }
                }
                .accessibilityIdentifier("plan.goalBodyFat")
            case .weight:
                HStack {
                    Text("Goal weight")
                    Spacer()
                    TextField(BodyUnit.number(status.weightKg, digits: 0), value: $goalWeight,
                              format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                        .accessibilityIdentifier("plan.goalWeight")
                    Text(BodyUnit.symbol).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Goal")
        } footer: {
            goalFooter
        }
    }

    @ViewBuilder private var goalFooter: some View {
        let o = outlook
        switch draft.target {
        case .bodyFat:
            if let lean = status.leanKg, let goal = o.goalWeightKg {
                Text("At \(BodyUnit.percent(draft.goalBodyFat ?? 0)) you'd weigh about \(BodyUnit.text(goal)), keeping your \(BodyUnit.text(lean)) of lean mass. You're at \(BodyUnit.percent(status.bodyFat ?? 0)) now.")
            } else {
                Text("Add a weigh-in with body fat to work out the weight for this goal. Until then the plan holds you at maintenance.")
                    .foregroundStyle(.orange)
            }
        case .weight:
            if let fat = o.goalBodyFat, let goal = o.goalWeightKg {
                Text("That's about \(BodyUnit.percent(fat)) body fat at \(BodyUnit.text(goal)) if you keep your lean mass.")
            } else {
                Text("You're at \(BodyUnit.text(status.weightKg)) now (trend weight).")
            }
        }
    }

    private var paceSection: some View {
        let direction = outlook.direction
        return Section {
            Picker("Pace", selection: $draft.pace) {
                ForEach(BodyPlan.paces, id: \.self) { pace in
                    paceRow(pace).tag(pace)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("plan.pace")
        } header: {
            Text(direction == .gain ? "Pace · gaining" : direction == .lose ? "Pace · losing" : "Pace")
        } footer: {
            switch direction {
            case .lose: Text("0.5–1% a week keeps most of your muscle. Faster than 1% is hard to keep up.")
            case .gain: Text("0.25% a week keeps a gain mostly lean.")
            case .maintain: Text("You're at your goal, so the plan keeps you at maintenance.")
            }
        }
    }

    private func paceRow(_ pace: Double) -> some View {
        var p = draft
        p.pace = pace
        let o = BodyMath.outlook(p, status: status)
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(pace.formatted(.number.precision(.fractionLength(0...2))))% a week")
            if o.direction != .maintain {
                Text("\(BodyUnit.text(abs(o.weeklyKg))) a week · \(Int(abs(o.dailyAdjust))) kcal a day")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    private var maintenanceSection: some View {
        Section {
            Picker("From", selection: $draft.maintenanceSource) {
                if health.isConnected { Text("Apple Health").tag(BodyPlan.MaintenanceSource.health) }
                Text("Estimate").tag(BodyPlan.MaintenanceSource.estimate)
                Text("My number").tag(BodyPlan.MaintenanceSource.custom)
            }
            .accessibilityIdentifier("plan.maintenanceSource")
            switch draft.maintenanceSource {
            case .health, .estimate:
                Picker("Activity", selection: $draft.activity) {
                    ForEach(BodyPlan.Activity.allCases, id: \.self) { a in
                        VStack(alignment: .leading) {
                            Text(a.title)
                            Text(a.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(a)
                    }
                }
                .pickerStyle(.navigationLink)
                LabeledContent(draft.maintenanceSource == .health ? "Estimate for days without data" : "Maintenance") {
                    Text("\(outlook.maintenance.kcalText) kcal").monospacedDigit()
                }
            case .custom:
                HStack {
                    Text("Maintenance")
                    Spacer()
                    TextField("2500", value: $draft.customMaintenance, format: .number.precision(.fractionLength(0)))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                    Text("kcal").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Maintenance")
        } footer: {
            switch draft.maintenanceSource {
            case .health:
                Text("Each day's goal is what Health says you burned, \(adjustText). Needs an Apple Watch for resting calories.")
            case .estimate:
                Text("From your \(status.leanKg == nil ? "weight" : "lean mass") and activity, \(adjustText). It's a starting point: if your trend doesn't move as planned after a few weeks, pick a different activity level or type your own number.")
            case .custom:
                Text("The calories that keep your weight steady, \(adjustText).")
            }
        }
    }

    private var adjustText: String {
        let a = outlook.dailyAdjust
        return a == 0 ? "with nothing taken off" : a < 0 ? "minus \(Int(-a)) kcal" : "plus \(Int(a)) kcal"
    }

    private var proteinSection: some View {
        Section {
            Stepper(value: $draft.proteinPerKgLean, in: BodyPlan.proteinRange, step: 0.1) {
                LabeledContent {
                    Text("\(Int(outlook.protein)) g").monospacedDigit()
                } label: {
                    Text("Protein")
                    Text(proteinDetail).monospacedDigit()
                }
            }
            .accessibilityIdentifier("plan.protein")
        } header: {
            Text("Protein")
        } footer: {
            Text(outlook.proteinFromLean
                 ? "2–2.4 g per kg of lean mass helps keep muscle while you lose and build it while you gain."
                 : "Without a body fat reading this assumes about 20% body fat. Add one for a lean-mass target.")
        }
    }

    private var proteinDetail: String {
        let perKg = draft.proteinPerKgLean.formatted(.number.precision(.fractionLength(1)))
        guard BodyUnit.mass == .pounds else { return "\(perKg) g per kg lean mass" }
        let perLb = (draft.proteinPerKgLean / 2.20462).formatted(.number.precision(.fractionLength(2)))
        return "\(perKg) g per kg (\(perLb) g per lb) lean mass"
    }

    // MARK: Actions

    private var bodyFatPercent: Binding<Double> {
        Binding(get: { (draft.goalBodyFat ?? 0.15) * 100 }, set: { draft.goalBodyFat = $0 / 100 })
    }

    private var isValid: Bool {
        switch draft.target {
        case .bodyFat: draft.goalBodyFat != nil
        case .weight: (draft.goalWeightKg ?? 0) >= 20
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let plan = stored.plan {
            draft = plan
        } else {
            // Start from where you are: a few points of body fat down, or 5% of weight.
            draft.target = status.bodyFat == nil ? .weight : .bodyFat
            draft.goalBodyFat = status.bodyFat.map { max(0.08, (($0 - 0.05) * 200).rounded() / 200) }
            draft.goalWeightKg = BodyUnit.kg((BodyUnit.display(status.weightKg * 0.95)).rounded())
            draft.maintenanceSource = health.isConnected && healthMaintenance ? .health : .estimate
        }
        if draft.maintenanceSource == .health && !health.isConnected { draft.maintenanceSource = .estimate }
        goalWeight = draft.goalWeightKg.map { (BodyUnit.display($0) * 10).rounded() / 10 }
    }

    private func save() {
        var plan = draft
        let old = stored.plan
        // A new goal starts the progress bar again.
        if old == nil || old?.target != plan.target || old?.goalWeightKg != plan.goalWeightKg
            || old?.goalBodyFat != plan.goalBodyFat {
            plan.started = .now
            plan.startWeightKg = status.weightKg
        }
        if plan.target == .bodyFat { plan.goalBodyFat = plan.goalBodyFat ?? 0.15 }
        if plan.carbShare == nil { plan.carbShare = BodyMath.carbShare(carbs: carbsGoal, fat: fatGoal) }
        stored = BodyPlan.Stored(plan)
        dismiss()
    }
}
