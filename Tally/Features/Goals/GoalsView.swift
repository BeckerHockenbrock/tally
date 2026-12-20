import SwiftUI

struct GoalsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Goals.kcalKey) private var kcal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.proteinKey) private var protein = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbs = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fat = Goals.defaults[Goals.fatKey]!
    @AppStorage(Goals.macroModeKey) private var mode = Goals.MacroMode.grams
    @AppStorage(AppleHealth.Keys.maintenance) private var maintenance = false
    @AppStorage(AppleHealth.Keys.maintenanceAdjust) private var adjust = 0.0
    @Environment(AppleHealth.self) private var health
    @AppStorage(BodyPlan.key) private var plan = Stored<BodyPlan>()

    var body: some View {
        NavigationStack {
            Form {
                if plan.value != nil {
                    Section {
                        Toggle(isOn: planSetsGoals) {
                            Text("Plan sets calories and macros")
                            Text("Updated at each weekly check-in in the Plan tab")
                        }
                        .accessibilityIdentifier("goals.planSetsGoals")
                    } footer: {
                        if plan.value?.setsGoals == true {
                            Text("Changes you make here last until the next check-in. Turn this off to set your own.")
                        }
                    }
                }
                Section {
                    if fromHealth {
                        NavigationLink {
                            HealthSettingsView()
                        } label: {
                            LabeledContent("Goal") {
                                Text(adjust == 0 ? "Maintenance" : "Maintenance \(adjust < 0 ? "−" : "+") \(abs(adjust).kcalText)")
                                    .monospacedDigit()
                            }
                        }
                        .accessibilityIdentifier("goals.fromHealth")
                        field("Fallback", value: $kcal, unit: "kcal")
                    } else {
                        field("Calories", value: $kcal, unit: "kcal")
                    }
                } header: {
                    Text("Daily calories")
                } footer: {
                    if fromHealth {
                        Text("Apple Health sets each day's goal from the calories you burn. The fallback is used on days without resting calories.")
                    }
                }
                Section {
                    Picker("Set macros in", selection: $mode) {
                        Text("Grams").tag(Goals.MacroMode.grams)
                        Text("% of calories").tag(Goals.MacroMode.percent)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("goals.mode")
                    switch mode {
                    case .grams:
                        field("Protein", value: $protein, unit: "g")
                        field("Carbs", value: $carbs, unit: "g")
                        field("Fat", value: $fat, unit: "g")
                    case .percent:
                        field("Protein", value: percent($protein, kcalPerGram: 4), unit: "%", grams: protein)
                        field("Carbs", value: percent($carbs, kcalPerGram: 4), unit: "%", grams: carbs)
                        field("Fat", value: percent($fat, kcalPerGram: 9), unit: "%", grams: fat)
                    }
                } header: {
                    Text("Macros")
                } footer: {
                    footer
                }
                Section {
                    NavigationLink {
                        HealthSettingsView()
                    } label: {
                        LabeledContent {
                            Text(health.isConnected ? "On" : "Off")
                        } label: {
                            Label {
                                Text("Apple Health")
                            } icon: {
                                Image(systemName: "heart.fill").foregroundStyle(.pink)
                            }
                        }
                    }
                    .accessibilityIdentifier("goals.health")
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        Label("Notifications", systemImage: "bell.fill")
                    }
                    .accessibilityIdentifier("goals.notifications")
                    NavigationLink {
                        SiriSettingsView()
                    } label: {
                        Label("Siri & Shortcuts", systemImage: "waveform")
                    }
                    .accessibilityIdentifier("goals.siri")
                }
            }
            .navigationTitle("Goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: kcal) { old, new in
                // In percent mode the split is what you set, so changing calories scales the grams with it.
                guard mode == .percent, old > 0, new > 0 else { return }
                let f = new / old
                protein = (protein * f).rounded(); carbs = (carbs * f).rounded(); fat = (fat * f).rounded()
            }
        }
    }

    private var planSetsGoals: Binding<Bool> {
        Binding(get: { plan.value?.setsGoals ?? false }, set: { on in
            guard var p = plan.value else { return }
            p.setsGoals = on
            plan = Stored(p)
            if on, let c = p.lastCheckIn { PlanGoals(c).apply() }
        })
    }

    private var fromHealth: Bool { health.isConnected && maintenance }

    @ViewBuilder private var footer: some View {
        let fromMacros = Goals.kcal(protein: protein, carbs: carbs, fat: fat)
        switch mode {
        case .grams:
            Text("These macros add up to \(Int(fromMacros.rounded())) kcal.")
        case .percent:
            let total = Int((fromMacros / max(1, kcal) * 100).rounded())
            if total == 100 {
                Text("Adds up to 100%.")
            } else {
                Text("Adds up to \(total)%. Aim for 100%.").foregroundStyle(.orange)
            }
        }
    }

    /// A macro's grams shown and edited as its share of the calorie goal.
    private func percent(_ grams: Binding<Double>, kcalPerGram: Double) -> Binding<Double> {
        Binding(
            get: { (Goals.percent(grams: grams.wrappedValue, kcalPerGram: kcalPerGram, of: kcal)).rounded() },
            set: { grams.wrappedValue = Goals.grams(percent: $0, kcalPerGram: kcalPerGram, of: kcal) }
        )
    }

    private func field(_ label: String, value: Binding<Double>, unit: String, grams: Double? = nil) -> some View {
        HStack {
            Text(label)
            if let grams {
                Text("\(Int(grams.rounded())) g").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            TextField(label, value: value, format: .number.precision(.fractionLength(0)))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
                .accessibilityIdentifier("goals.\(label.lowercased())")
            Text(unit).foregroundStyle(.secondary)
        }
    }
}
