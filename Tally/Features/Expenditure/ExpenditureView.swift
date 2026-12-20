import SwiftUI
import SwiftData
import Charts

/// The Expenditure tab: how many calories you burn a day, learned from your food and weigh-ins (see
/// `Expenditure`), how it has moved, and the sum behind it.
struct ExpenditureView: View {
    let bodyData: BodyData

    @Query(sort: \BodyEntry.date) private var entries: [BodyEntry]
    @AppStorage(BodyPlan.key) private var stored = Stored<BodyPlan>()
    @AppStorage(BodyProfile.key) private var storedProfile = Stored<BodyProfile>()
    @State private var weighingIn = false

    var body: some View {
        let snapshot = Snapshot(readings: entries.map(BodyReading.init) + bodyData.healthReadings,
                                profile: storedProfile.value ?? BodyProfile(), plan: stored.value, intake: bodyData.intake)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text("Expenditure").font(.system(size: 34, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let status = snapshot.status {
                        EstimateCard(estimate: snapshot.estimate, history: snapshot.history)
                        if let block = snapshot.estimate.latest {
                            BalanceCard(block: block)
                        } else if let why = snapshot.estimate.shortfall {
                            NeedsCard(shortfall: why, isLearning: snapshot.estimate.isLearning)
                        }
                        Text(startNote(snapshot, status))
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                    } else {
                        emptyCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .tabBarSpace()
        }
        .sheet(isPresented: $weighingIn) { WeighInView(entry: nil) }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("See what you really burn").font(.headline)
            Text("Log your food and weigh in a few times a week. Tally compares the two to learn how many calories you burn a day.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Weigh in") { weighingIn = true }
                .buttonStyle(.primary)
                .accessibilityIdentifier("expenditure.weighIn")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func startNote(_ snapshot: Snapshot, _ status: BodyStatus) -> String {
        let plan = snapshot.plan ?? BodyPlan()
        let source = plan.usesCustomStart ? "the number you entered"
            : "\(BodyMath.restingKcal(status: status, profile: snapshot.profile).method) × \(plan.activity.factor.formatted()) activity"
        return "Started at \(snapshot.estimate.start.kcalText) kcal from \(source). Each 4 weeks of food and weigh-ins moves it toward what you really burn."
    }
}

/// The estimate, how sure it is, and the last 12 weeks.
private struct EstimateCard: View {
    let estimate: ExpenditureEstimate
    let history: [(date: Date, kcal: Double, plusMinus: Double)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                CardHeader(estimate.isLearning ? "Starting estimate" : "Learned from your data")
                Spacer()
                if let change {
                    Text(change == 0 ? "Steady over 4 weeks" : "\(change < 0 ? "−" : "+")\(abs(change).kcalText) in 4 weeks")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(estimate.kcal.kcalText).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("kcal a day").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text("Give or take \(tens(estimate.plusMinus).kcalText)")
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("expenditure.estimate")
            if history.count >= 2 { chart }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Change from four weeks ago, once there's an estimate that old.
    private var change: Double? {
        guard history.count >= 5 else { return nil }
        return history[history.count - 1].kcal - history[history.count - 5].kcal
    }

    private var chart: some View {
        Chart {
            ForEach(history, id: \.date) { p in
                AreaMark(x: .value("Week", p.date), yStart: .value("Low", p.kcal - p.plusMinus),
                         yEnd: .value("High", p.kcal + p.plusMinus))
                    .foregroundStyle(Theme.accent.opacity(0.12))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Week", p.date), y: .value("kcal", p.kcal))
                    .foregroundStyle(Theme.accent)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .tallyAxes()
        .frame(height: 180)
        .accessibilityLabel("Expenditure over the last \(history.count) weeks")
    }
}

/// The last four weeks as a sum: what you ate, plus or minus what your body stored, is what you burned.
private struct BalanceCard: View {
    let block: Expenditure.Block

    var body: some View {
        // Rounded so the rows add up.
        let ate = tens(block.intake), burned = tens(block.observed)
        let fromBody = burned - ate
        let weekly = BodyUnit.display(block.slopeKgPerDay * 7)
        VStack(alignment: .leading, spacing: 12) {
            CardHeader("Last 4 weeks, per day")
            row("You ate", ate.kcalText, "\(block.loggedDays) of \(Expenditure.blockDays) days logged"
                + (block.partialDays > 0 ? ", \(block.partialDays) partial left out" : ""))
            row(fromBody < 0 ? "Stored by your body" : "From your body", "\(fromBody < 0 ? "−" : "+") \(abs(fromBody).kcalText)",
                "\(weekly < 0 ? "−" : "+")\(abs(weekly).formatted(.number.precision(.fractionLength(2)))) \(BodyUnit.symbol) a week over \(block.weighInDays) weigh-ins")
            Divider().overlay(Theme.hairline)
            row("You burned", "\(burned.kcalText) kcal", "Blended with earlier weeks for the estimate above")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityIdentifier("expenditure.balance")
    }

    private func row(_ title: String, _ value: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Text(value).font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// What's missing before the last four weeks can count.
private struct NeedsCard: View {
    let shortfall: Expenditure.Shortfall
    let isLearning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(isLearning ? "To learn your real number" : "To keep learning")
            switch shortfall {
            case .food(let logged):
                need("Log your food", logged, of: Expenditure.minLoggedDays, "days in the last 4 weeks")
            case .weighIns(let days, let span):
                if days < Expenditure.minWeighInDays {
                    need("Weigh in", days, of: Expenditure.minWeighInDays, "days in the last 4 weeks")
                } else {
                    need("Keep weighing in", span, of: Expenditure.minWeighInSpan, "days from first to last")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityIdentifier("expenditure.needs")
    }

    private func need(_ title: String, _ value: Int, of total: Int, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ProgressView(value: Double(min(value, total)), total: Double(total)).tint(Theme.accent)
            Text("\(value) of \(total) \(detail)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rounded to the nearest 10 kcal.
private func tens(_ kcal: Double) -> Double { (kcal / 10).rounded() * 10 }
