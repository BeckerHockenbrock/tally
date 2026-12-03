import SwiftUI

struct GoalsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Goals.kcalKey) private var kcal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.proteinKey) private var protein = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbs = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fat = Goals.defaults[Goals.fatKey]!

    var body: some View {
        NavigationStack {
            Form {
                Section("Daily calories") {
                    field("Calories", value: $kcal, unit: "kcal")
                }
                Section {
                    field("Protein", value: $protein, unit: "g")
                    field("Carbs", value: $carbs, unit: "g")
                    field("Fat", value: $fat, unit: "g")
                } header: {
                    Text("Macros")
                } footer: {
                    let fromMacros = protein * 4 + carbs * 4 + fat * 9
                    Text("These macros add up to \(Int(fromMacros)) kcal.")
                }
            }
            .navigationTitle("Goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func field(_ label: String, value: Binding<Double>, unit: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: value, format: .number.precision(.fractionLength(0)))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}
