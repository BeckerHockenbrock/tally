import SwiftUI

struct AppleHealthSettingsView: View {
    @EnvironmentObject private var health: AppleHealthStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Apple Health", systemImage: "heart.fill")
                        .font(.title2.bold()).foregroundStyle(.pink)
                    Text("See your exercise and bring in calories, protein, carbs and fat recorded by other apps.")
                    Text("Tally only reads from Apple Health. It does not write or change any Health data.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    if !health.isAvailable {
                        Text("Apple Health is unavailable on this device.")
                    } else {
                        Button(health.isEnabled ? "Review Health Access" : "Connect Apple Health") {
                            Task { await health.requestAccess() }
                        }
                        .disabled(health.isRequestingAccess)
                        if health.isRequestingAccess { ProgressView("Requesting access…") }
                        if health.isEnabled {
                            Button("Refresh Health Data") { health.refresh() }
                            Button("Disconnect from Tally", role: .destructive) { health.disconnect() }
                        }
                    }
                    if let error = health.accessError {
                        Text(error).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Choose which types Tally can read. To change a previous choice, open Health → your profile → Apps → Tally. No data can mean there are no records or read access is off.")
                }
                Section("How it works") {
                    Text("Health nutrition is added to your Tally food totals for that day. Logging the same meal in Tally and another app counts it twice.")
                    Text("Updates appear while Tally is open and whenever you return to the app. Changes and deletions in Health are reflected on refresh.")
                    Text("Exercise shows active calories, exercise minutes and workouts. Active calories already include workout activity; they do not change your food goals.")
                    Text("Health imports calories and macros only. Vitamin and mineral details cover foods logged in Tally.")
                    Text("Disconnecting removes Health data from Tally’s display. You can also revoke access in Health. Imported data is held in memory, not saved to your food diary.")
                }.font(.subheadline)
            }
            .tallyFormStyle()
            .navigationTitle("Apple Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct HealthExerciseSection: View {
    let snapshot: HealthDaySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TallySectionLabel(text: "Exercise")
            VStack(alignment: .leading, spacing: 16) {
                Label("From Apple Health", systemImage: "heart.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.pink)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { activeCalories; exerciseMinutes }
                    VStack(alignment: .leading, spacing: 16) { activeCalories; exerciseMinutes }
                }
                ForEach(snapshot.workouts) { workout in
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Label(workout.name, systemImage: "figure.run").font(.subheadline.weight(.semibold))
                        Text(workoutDetail(workout)).font(.caption).foregroundStyle(.secondary)
                        Text(workout.source + " · " + workout.date.formatted(date: .omitted, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if snapshot.workouts.isEmpty {
                    Text("No workouts available for this day.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).tallyPanel()
        }
    }

    private var activeCalories: some View {
        metric("Active calories", value: snapshot.activeCalories, unit: "kcal")
    }
    private var exerciseMinutes: some View {
        metric("Exercise", value: snapshot.exerciseMinutes, unit: "min")
    }
    private func metric(_ title: String, value: Double?, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.map { MacroTheme.formatCalories($0) + " " + unit } ?? "No data")
                .font(.title3.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func workoutDetail(_ workout: HealthWorkout) -> String {
        var text = MacroTheme.formatAmount(workout.minutes) + " min"
        if let calories = workout.calories { text += " · " + MacroTheme.formatCalories(calories) + " active kcal" }
        return text
    }
}

struct HealthNutritionSection: View {
    let entries: [HealthNutritionEntry]

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TallySectionLabel(text: "Nutrition from Apple Health")
                Text("Included in your daily totals. Edit these records in the app that created them.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(entry.source, systemImage: "heart.fill").font(.subheadline.weight(.semibold))
                        Text("Daily nutrition").font(.caption).foregroundStyle(.secondary)
                        Text(caloriesLabel(entry)).font(.subheadline.weight(.medium))
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) { macros(entry) }
                            VStack(alignment: .leading, spacing: 4) { macros(entry) }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).tallyPanel()
                }
            }
        }
    }
    private func caloriesLabel(_ entry: HealthNutritionEntry) -> String {
        MacroTheme.formatCalories(entry.calories) + " kcal" + (entry.nutrition.calories == nil ? " (estimated from macros)" : "")
    }
    @ViewBuilder private func macros(_ entry: HealthNutritionEntry) -> some View {
        Text("Protein: " + nutrientText(entry.nutrition.protein, unit: "g"))
        Text("Carbs: " + nutrientText(entry.nutrition.carbs, unit: "g"))
        Text("Fat: " + nutrientText(entry.nutrition.fat, unit: "g"))
    }
}
