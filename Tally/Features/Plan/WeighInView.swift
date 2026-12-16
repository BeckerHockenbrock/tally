import SwiftUI
import SwiftData

/// Logs or edits a weigh-in: weight, and body fat if the scale shows it. Sent to Apple Health when connected.
struct WeighInView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppleHealth.self) private var health
    /// nil for a new weigh-in.
    let entry: BodyEntry?
    /// The last weight, shown as the placeholder.
    var lastKg: Double?

    @State private var weight: Double?
    @State private var bodyFat: Double?
    @State private var date = Date.now
    @State private var confirmingDelete = false
    @FocusState private var focused: Field?

    enum Field { case weight, bodyFat }

    var body: some View {
        NavigationStack {
            FlatForm {
                Section {
                    HStack {
                        Text("Weight")
                        Spacer()
                        TextField(lastKg.map { BodyUnit.number($0) } ?? "0", value: $weight, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused, equals: .weight)
                            .frame(maxWidth: 120)
                            .accessibilityIdentifier("weighIn.weight")
                        Text(BodyUnit.symbol).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Body fat")
                        Spacer()
                        TextField("Optional", value: $bodyFat, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused, equals: .bodyFat)
                            .frame(maxWidth: 120)
                            .accessibilityIdentifier("weighIn.bodyFat")
                        Text("%").foregroundStyle(.secondary)
                    }
                    DatePicker("When", selection: $date, in: ...Date.now)
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(Theme.over)
                    } else {
                        Text("Weigh in at the same time each day, ideally in the morning before eating. Tally follows the trend, so daily ups and downs don't move your plan.")
                    }
                }
                if entry != nil {
                    Section {
                        Button("Delete weigh-in", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            .navigationTitle(entry == nil ? "Weigh in" : "Edit weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(weightKg == nil || problem != nil)
                        .accessibilityIdentifier("weighIn.save")
                }
            }
            .confirmationDialog("Delete this weigh-in?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            } message: {
                if health.isConnected { Text("It's removed from Apple Health too.") }
            }
            .onAppear(perform: load)
        }
    }

    private var weightKg: Double? { weight.flatMap { $0 > 0 ? BodyUnit.kg($0) : nil } }

    private var problem: String? {
        if let kg = weightKg, !(20...400).contains(kg) { return "That weight doesn't look right." }
        if let bodyFat, !(2...70).contains(bodyFat) { return "Body fat is usually between 2% and 70%." }
        return nil
    }

    private func load() {
        if let entry {
            weight = (BodyUnit.display(entry.weightKg) * 10).rounded() / 10
            bodyFat = entry.bodyFat.map { ($0 * 1000).rounded() / 10 }
            date = entry.date
        } else {
            focused = .weight
        }
    }

    private func save() {
        guard let kg = weightKg else { return }
        let fat = bodyFat.map { $0 / 100 }
        let saved: BodyEntry
        if let entry {
            entry.weightKg = kg
            entry.bodyFat = fat
            entry.date = date
            saved = entry
            try? context.save()
        } else {
            guard let new = DiaryActions(context: context).logWeight(kg: kg, bodyFat: fat, date: date) else { return }
            saved = new
        }
        let (id, when) = (saved.id, saved.date)
        Task { await health.saveBody(id: id, date: when, weightKg: kg, bodyFat: fat) }
        dismiss()
    }

    private func delete() {
        guard let entry else { return }
        let id = entry.id
        context.delete(entry)
        try? context.save()
        Task { await health.deleteBody(id: id) }
        dismiss()
    }
}
