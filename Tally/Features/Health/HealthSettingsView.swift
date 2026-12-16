import SwiftUI

/// Apple Health settings, opened from Goals.
struct HealthSettingsView: View {
    @Environment(AppleHealth.self) private var health
    @AppStorage(AppleHealth.Keys.addExercise) private var addExercise = false
    @AppStorage(AppleHealth.Keys.maintenance) private var maintenance = false
    @AppStorage(AppleHealth.Keys.maintenanceAdjust) private var adjust = 0.0
    private var goals = GoalSettings()
    /// Today's calories burned, for the "Today's goal" preview.
    @State private var today: Burned?
    @State private var confirmingRemove = false

    var body: some View {
        @Bindable var health = health
        FlatForm {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "heart.fill").font(.title2).foregroundStyle(.pink)
                    Text("Send the food you log to Health, and use the calories you burn for your goal.")
                }
                .padding(.vertical, 4)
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
                    Toggle(isOn: $maintenance) {
                        Text("Use calories burned as maintenance")
                        Text("Your goal follows what you burn each day")
                    }
                    .accessibilityIdentifier("health.maintenance")
                    if maintenance {
                        Stepper(value: $adjust, in: CalorieGoal.adjustRange, step: CalorieGoal.adjustStep) {
                            Text("Daily goal")
                            Text(adjustDetail).monospacedDigit()
                        }
                        .accessibilityValue(adjustDetail)
                        .accessibilityIdentifier("health.adjust")
                        todayRow
                    } else {
                        Toggle(isOn: $addExercise) {
                            Text("Add exercise to calorie goal")
                            Text("Active calories earn more food")
                        }
                        .accessibilityIdentifier("health.addExercise")
                    }
                } header: {
                    Text("Calorie goal")
                } footer: {
                    if maintenance {
                        Text("Maintenance is your resting plus active calories. Today counts a typical full day of resting calories, so the goal grows as you move. Resting calories come from an Apple Watch; on days without them, Tally uses your \(goals.kcalGoal.kcalText) kcal goal.")
                    } else {
                        Text("Today shows the active calories Health recorded, from your Apple Watch, iPhone or workout apps.")
                    }
                }

                Section {
                    Toggle("Send food to Health", isOn: $health.sendsFood)
                        .accessibilityIdentifier("health.sendFood")
                    if health.sendsFood {
                        if !health.canWriteFood {
                            Text("Tally isn't allowed to write to Health. In the Health app, open your profile → Apps → Tally and turn on the nutrition types.")
                                .font(.footnote).foregroundStyle(Theme.over)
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
                    Text("Calories, protein, carbs and fat, plus fiber, sugar and sodium when a food has them. Changes to the last \(HealthFood.windowDays) days update Health too.")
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
        .task(id: goals.burnedKey) {
            let day = Calendar.current.startOfDay(for: .now)
            today = await goals.burned(on: [day])[day]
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

    /// "500 kcal under maintenance · about 1 lb a week"
    private var adjustDetail: String {
        let text = CalorieGoal.describe(adjust: adjust)
        guard let change = CalorieGoal.weeklyChange(adjust: adjust) else { return text }
        // One unit with a decimal ("0.8 lb"), not personWeight's "0 lb, 12.8 oz".
        let unit: UnitMass = Locale.current.measurementSystem == .metric ? .kilograms : .pounds
        let amount = change.converted(to: unit).formatted(.measurement(
            width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))))
        return "\(text) · about \(amount) a week"
    }

    /// Today's goal from what Health has so far, so the setting's effect is visible right away.
    private var todayRow: some View {
        let goal = goals.goal(today)
        let hasResting = (today?.resting ?? 0) > 0
        return LabeledContent {
            Text("\(goal.kcalText) kcal").monospacedDigit()
        } label: {
            Text("Today's goal")
            if hasResting, let total = today?.total {
                Text(adjust == 0 ? "\(total.kcalText) burned"
                     : "\(total.kcalText) burned \(adjust < 0 ? "−" : "+") \(abs(adjust).kcalText)")
                    .monospacedDigit()
            } else {
                Text("No resting calories yet, so your usual goal")
            }
        }
        .accessibilityIdentifier("health.todayGoal")
    }
}
