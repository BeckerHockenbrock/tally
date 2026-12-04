import SwiftUI

/// Apple Health settings, opened from Goals.
struct HealthSettingsView: View {
    @Environment(AppleHealth.self) private var health
    @AppStorage(AppleHealth.Keys.addExercise) private var addExercise = false
    @AppStorage(AppleHealth.Keys.maintenance) private var maintenance = false
    @AppStorage(AppleHealth.Keys.maintenanceAdjust) private var adjust = 0.0
    @AppStorage(Goals.kcalKey) private var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @State private var confirmingRemove = false

    var body: some View {
        @Bindable var health = health
        Form {
            Section {
                Label("Apple Health", systemImage: "heart.fill")
                    .font(.title3.bold())
                    .foregroundStyle(.pink)
                Text("Send the food you log to Health, and see the calories you burn on Today.")
            }

            if !health.isAvailable {
                Section { Text("Apple Health isn't available on this device.") }
            } else if !health.isConnected {
                Section {
                    Button {
                        Task { await health.connect() }
                    } label: {
                        if health.isRequestingAccess { ProgressView() } else { Text("Connect Apple Health") }
                    }
                    .disabled(health.isRequestingAccess)
                    .accessibilityIdentifier("health.connect")
                } footer: {
                    Text("Health asks which data Tally may write and read. Turn everything on for food and calories burned to work.")
                }
            } else {
                Section {
                    Toggle("Send food to Health", isOn: $health.sendsFood)
                        .accessibilityIdentifier("health.sendFood")
                    if health.sendsFood {
                        if !health.canWriteFood {
                            Text("Tally isn't allowed to write to Health. In the Health app, open your profile → Apps → Tally and turn on the nutrition types.")
                                .font(.footnote).foregroundStyle(.orange)
                        } else if let error = health.syncError {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        } else if let last = health.lastSync {
                            Text("Up to date as of \(last.formatted(date: .omitted, time: .shortened))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Food")
                } footer: {
                    Text("Calories, protein, carbs and fat, plus fiber, sugar and sodium when a food has them. Adding, editing or deleting food in the last \(HealthFood.windowDays) days updates Health too.")
                }

                Section {
                    Toggle("Use calories burned as maintenance", isOn: $maintenance)
                        .accessibilityIdentifier("health.maintenance")
                    if maintenance {
                        Stepper(value: $adjust, in: CalorieGoal.adjustRange, step: CalorieGoal.adjustStep) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Daily goal")
                                Text(adjustText).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .accessibilityValue(adjustText)
                        .accessibilityIdentifier("health.adjust")
                    } else {
                        Toggle("Add exercise to calorie goal", isOn: $addExercise)
                            .accessibilityIdentifier("health.addExercise")
                    }
                } header: {
                    Text("Calories burned")
                } footer: {
                    if maintenance {
                        Text("Each day's calorie goal is what Health says you burned: resting calories plus active calories, moved by Daily goal: under maintenance to lose weight, over it to gain. Today counts a full day of resting calories (your average over the last week) plus the active calories so far, so the goal grows as you move. This needs resting energy in Health, which an Apple Watch records. On days without it, Tally uses your goal of \(Int(kcalGoal)) kcal.")
                    } else {
                        Text("Today shows the active calories Health recorded for the day (from your Apple Watch, iPhone or workout apps). Add exercise raises the day's goal by that amount, so exercise earns more food. Your goal already covers the calories you burn at rest.")
                    }
                }

                Section {
                    Button("Remove food Tally sent to Health", role: .destructive) { confirmingRemove = true }
                        .disabled(health.isRemoving)
                    Button("Disconnect", role: .destructive) { health.disconnect() }
                } footer: {
                    Text("Disconnect stops sending and reading. To change what Tally may access, open the Health app → your profile → Apps → Tally.")
                }
            }
        }
        .onChange(of: maintenance) { _, on in
            // People who connected before maintenance existed haven't been asked about resting energy.
            if on { Task { await health.connect() } }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove all food Tally sent to Health?", isPresented: $confirmingRemove,
                            titleVisibility: .visible) {
            Button("Remove from Health", role: .destructive) {
                health.sendsFood = false
                Task { await health.removeSentFood() }
            }
        } message: {
            Text("This also turns off Send food to Health. Your Tally diary isn't changed, and data from other apps stays.")
        }
    }

    private var adjustText: String {
        let n = Int(abs(adjust).rounded()).formatted()
        return adjust == 0 ? "Maintenance" : adjust < 0 ? "\(n) kcal under maintenance" : "\(n) kcal over maintenance"
    }
}
