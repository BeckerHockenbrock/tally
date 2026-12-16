import SwiftUI

/// Sets up or changes the plan: you (for the starting estimate), the goal, the pace, the starting
/// estimate of expenditure, and protein.
struct PlanEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppleHealth.self) private var health
    @AppStorage(BodyPlan.key) private var stored = Stored<BodyPlan>()
    @AppStorage(BodyProfile.key) private var storedProfile = Stored<BodyProfile>()
    @AppStorage(PlanView.editedKey) private var edited = 0.0
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!
    /// The weigh-ins; status is worked out here because the profile being edited can change it.
    let readings: [BodyReading]

    @State private var draft = BodyPlan()
    @State private var profile = BodyProfile()
    @State private var goalWeight: Double?
    @State private var confirmingDelete = false
    @State private var loaded = false

    private var isNew: Bool { stored.value == nil }
    private var status: BodyStatus? { BodyMath.status(readings, profile: profile) }

    var body: some View {
        NavigationStack {
            FlatForm {
                if let status {
                    youSection
                    goalSection(status)
                    paceSection(status)
                    startSection(status)
                    proteinSection(status)
                    Section {
                        Toggle("Set my calorie and macro goals", isOn: $draft.setsGoals)
                            .accessibilityIdentifier("plan.setsGoals")
                    } footer: {
                        Text("Each weekly check-in sets Today's calories, protein, carbs and fat. Carbs and fat split what's left after protein the way your goals do now, with fat at least 20% of calories.")
                    }
                    if !isNew {
                        Section {
                            Button("Delete plan", role: .destructive) { confirmingDelete = true }
                        } footer: {
                            Text("Your goals stay as they are, and your weigh-ins are kept.")
                        }
                    }
                } else {
                    Text("Weigh in first.")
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
                    stored = Stored()
                    dismiss()
                }
            }
            .task { await load() }
            .onChange(of: goalWeight) { _, new in draft.goalWeightKg = new.map(BodyUnit.kg) }
        }
    }

    // MARK: You

    private var youSection: some View {
        Section {
            Picker("Sex", selection: $profile.sex) {
                Text("Male").tag(BodyProfile.Sex?.some(.male))
                Text("Female").tag(BodyProfile.Sex?.some(.female))
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("plan.sex")
            Stepper(value: age, in: 14...100) {
                LabeledContent("Age") { Text(profile.birthYear == nil ? "—" : "\(age.wrappedValue)").monospacedDigit() }
            }
            .accessibilityIdentifier("plan.age")
            heightRow
            if health.isConnected {
                Button("Fill in from Apple Health") { Task { await fillFromHealth(overwrite: true) } }
            }
        } header: {
            Text("You")
        } footer: {
            Text("For your starting estimate (Mifflin-St Jeor), and to estimate body fat from your BMI when your scale doesn't measure it (Deurenberg).")
        }
    }

    private var age: Binding<Int> {
        Binding(get: { profile.age() ?? 30 },
                set: { profile.birthYear = Calendar.current.component(.year, from: .now) - $0 })
    }

    @ViewBuilder private var heightRow: some View {
        if BodyUnit.mass == .pounds {
            let inches = Binding<Int>(get: { Int(((profile.heightCm ?? 175) / 2.54).rounded()) },
                                      set: { profile.heightCm = Double($0) * 2.54 })
            Picker("Height", selection: inches) {
                ForEach(48...90, id: \.self) { i in Text("\(i / 12)′ \(i % 12)″").tag(i) }
            }
            .accessibilityIdentifier("plan.height")
        } else {
            let cm = Binding<Int>(get: { Int((profile.heightCm ?? 175).rounded()) }, set: { profile.heightCm = Double($0) })
            Picker("Height", selection: cm) {
                ForEach(120...230, id: \.self) { c in Text("\(c) cm").tag(c) }
            }
            .accessibilityIdentifier("plan.height")
        }
    }

    // MARK: Goal

    private func goalSection(_ status: BodyStatus) -> some View {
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
            goalFooter(status)
        }
    }

    @ViewBuilder private func goalFooter(_ status: BodyStatus) -> some View {
        let o = BodyMath.outlook(draft, status: status)
        let measured = status.isBodyFatMeasured ? "" : " (estimated from your BMI; a scale reading is better)"
        switch draft.target {
        case .bodyFat:
            if let lean = status.leanKg, let goal = o.goalWeightKg, let now = status.bodyFatForMath {
                Text("At \(BodyUnit.percent(draft.goalBodyFat ?? 0)) you'd weigh about \(BodyUnit.text(goal)), keeping your \(BodyUnit.text(lean)) of lean mass. You're at \(BodyUnit.percent(now)) now\(measured).")
            } else {
                Text("Add a weigh-in with body fat, or fill in You, to work out the weight for this goal.")
                    .foregroundStyle(Theme.over)
            }
        case .weight:
            if let fat = o.goalBodyFat, let goal = o.goalWeightKg {
                Text("That's about \(BodyUnit.percent(fat)) body fat at \(BodyUnit.text(goal)) if you keep your lean mass.")
            } else {
                Text("You're at \(BodyUnit.text(status.weightKg)) now (trend weight).")
            }
        }
    }

    private func paceSection(_ status: BodyStatus) -> some View {
        let o = BodyMath.outlook(draft, status: status)
        return Section {
            Picker("Pace", selection: $draft.pace) {
                ForEach(BodyPlan.paces, id: \.self) { pace in paceRow(pace, status: status).tag(pace) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("plan.pace")
        } header: {
            Text(o.direction == .gain ? "Pace · gaining" : o.direction == .lose ? "Pace · losing" : "Pace")
        } footer: {
            let perUnit = BodyUnit.mass == .pounds ? o.energyDensity / 2.20462 : o.energyDensity
            let energy = "\(Int((perUnit / 10).rounded() * 10).formatted()) kcal per \(BodyUnit.symbol)"
            switch o.direction {
            case .lose:
                Text("0.5–1% of body weight a week keeps most of your muscle. At your body fat each \(BodyUnit.symbol) lost is about \(energy): mostly fat, plus some lean tissue and water (Forbes; Hall).")
            case .gain:
                Text("0.25% a week keeps a gain mostly lean. Each \(BodyUnit.symbol) gained takes about \(energy) at your body fat.")
            case .maintain:
                Text("You're at your goal, so the plan holds you at your expenditure.")
            }
        }
    }

    private func paceRow(_ pace: Double, status: BodyStatus) -> some View {
        var p = draft
        p.pace = pace
        let o = BodyMath.outlook(p, status: status)
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(pace.formatted(.number.precision(.fractionLength(0...2))))% a week")
            if o.direction != .maintain {
                Text("\(BodyUnit.text(abs(o.weeklyKg))) a week · \(Int((abs(o.dailyAdjust) / 10).rounded() * 10)) kcal a day")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    // MARK: Starting estimate

    private func startSection(_ status: BodyStatus) -> some View {
        let source = Binding<BodyPlan.MaintenanceSource>(
            get: { draft.usesCustomStart ? .custom : .estimate }, set: { draft.maintenanceSource = $0 })
        let resting = BodyMath.restingKcal(status: status, profile: profile)
        return Section {
            Picker("Start from", selection: source) {
                Text("Estimate").tag(BodyPlan.MaintenanceSource.estimate)
                Text("My number").tag(BodyPlan.MaintenanceSource.custom)
            }
            .pickerStyle(.segmented)
            if draft.usesCustomStart {
                HStack {
                    Text("Maintenance")
                    Spacer()
                    TextField("2500", value: $draft.customMaintenance, format: .number.precision(.fractionLength(0)))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                    Text("kcal").foregroundStyle(.secondary)
                }
            } else {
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
                LabeledContent {
                    Text("\(BodyMath.startingExpenditure(draft, status: status, profile: profile).kcalText) kcal").monospacedDigit()
                } label: {
                    Text("Starting estimate")
                    Text("\(resting.method): \(resting.kcal.kcalText) resting × \(draft.activity.factor.formatted())")
                }
            }
        } header: {
            Text("Expenditure")
        } footer: {
            Text("Only a starting point. Every week Tally compares what you ate with how your weight moved and learns what you really burn, so after a few weeks of logging food and weighing in, this guess stops mattering.")
        }
    }

    // MARK: Protein

    private func proteinSection(_ status: BodyStatus) -> some View {
        Section {
            Stepper(value: $draft.proteinPerKgLean, in: BodyPlan.proteinRange, step: 0.1) {
                LabeledContent {
                    Text("\(Int(BodyMath.protein(draft, status: status))) g").monospacedDigit()
                } label: {
                    Text("Protein")
                    Text(proteinDetail).monospacedDigit()
                }
            }
            .accessibilityIdentifier("plan.protein")
        } header: {
            Text("Protein")
        } footer: {
            Text(status.leanKg == nil
                 ? "Without body fat this assumes 20%. Add a reading or fill in You for a lean-mass target."
                 : "2.3–3.1 g per kg of lean mass helps keep muscle in a deficit (Helms et al. 2014); about 2 is plenty at maintenance or gaining.")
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
        guard status != nil else { return false }
        switch draft.target {
        case .bodyFat: return draft.goalBodyFat != nil
        case .weight: return (draft.goalWeightKg ?? 0) >= 20
        }
    }

    private func load() async {
        guard !loaded else { return }
        loaded = true
        profile = storedProfile.value ?? BodyProfile()
        if !profile.isComplete { await fillFromHealth(overwrite: false) }
        if let plan = stored.value {
            draft = plan
        } else if let status {
            // Start from where you are: 5 points of body fat down, or 5% of weight.
            draft.target = status.bodyFatForMath == nil ? .weight : .bodyFat
            draft.goalBodyFat = status.bodyFatForMath.map { max(0.08, (($0 - 0.05) * 200).rounded() / 200) }
            draft.goalWeightKg = BodyUnit.kg((BodyUnit.display(status.weightKg * 0.95)).rounded())
        }
        if draft.maintenanceSource == .health { draft.maintenanceSource = .estimate }
        goalWeight = draft.goalWeightKg.map { (BodyUnit.display($0) * 10).rounded() / 10 }
    }

    private func fillFromHealth(overwrite: Bool) async {
        let h = await health.profile()
        if overwrite || profile.sex == nil { profile.sex = h.sex ?? profile.sex }
        if overwrite || profile.birthYear == nil { profile.birthYear = h.birthYear ?? profile.birthYear }
        if overwrite || profile.heightCm == nil { profile.heightCm = h.heightCm ?? profile.heightCm }
    }

    private func save() {
        guard let status else { return }
        var plan = draft
        let old = stored.value
        // A new goal starts the progress bar again.
        if old == nil || old?.target != plan.target || old?.goalWeightKg != plan.goalWeightKg
            || old?.goalBodyFat != plan.goalBodyFat {
            plan.started = .now
            plan.startWeightKg = status.weightKg
        }
        if plan.target == .bodyFat { plan.goalBodyFat = plan.goalBodyFat ?? 0.15 }
        if plan.carbShare == nil { plan.carbShare = BodyMath.carbShare(carbs: carbsGoal, fat: fatGoal) }
        storedProfile = Stored(profile)
        stored = Stored(plan)
        // Check in again with the new settings.
        edited = Date.now.timeIntervalSinceReferenceDate
        dismiss()
    }
}
