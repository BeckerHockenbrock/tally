import AppIntents
import SwiftUI

/// What Siri shows under its answer, in Tally's slate look.

/// After a log: what was added, calories left, and Undo.
struct LoggedSnippet: View {
    let logged: DiaryActions.Logged
    let progress: DayProgress

    var body: some View {
        SnippetCard {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: logged.meal.icon)
                    .font(.title3)
                    .foregroundStyle(Palette.gray)
                    .frame(width: 36, height: 36)
                    .background(Palette.raised, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(logged.name).font(.headline).foregroundStyle(Palette.white).lineLimit(2)
                    Text("\(logged.meal.title) · \(Nutrition.labelKcal(logged.kcal).kcalText) kcal")
                        .font(.subheadline).foregroundStyle(Palette.gray).monospacedDigit()
                }
                Spacer(minLength: 8)
                Button(intent: UndoLogIntent(logged)) {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .tint(Palette.white)
            }
            Divider().overlay(Palette.line)
            LeftLine(progress: progress)
        }
    }
}

/// "How many calories do I have left?": a ring and what's left of each macro.
struct LeftSnippet: View {
    let progress: DayProgress

    var body: some View {
        SnippetCard {
            HStack(spacing: 18) {
                SnippetRing(progress: progress).frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 6) {
                    MacroLeftRow(name: "Protein", left: progress.proteinLeft, color: Palette.yellow)
                    MacroLeftRow(name: "Carbs", left: progress.carbsLeft, color: Palette.blue)
                    MacroLeftRow(name: "Fat", left: progress.fatLeft, color: Palette.pink)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// "What have I eaten today?": each meal's calories, then the ring line.
struct DaySnippet: View {
    let meals: [(meal: Meal, kcal: Double)]
    let progress: DayProgress

    var body: some View {
        SnippetCard {
            ForEach(meals, id: \.meal) { row in
                HStack {
                    Label(row.meal.title, systemImage: row.meal.icon).foregroundStyle(Palette.white)
                    Spacer()
                    Text(row.kcal > 0 ? "\(row.kcal.kcalText) kcal" : "–")
                        .foregroundStyle(row.kcal > 0 ? Palette.white : Palette.gray).monospacedDigit()
                }
                .font(.subheadline)
            }
            Divider().overlay(Palette.line)
            LeftLine(progress: progress)
        }
    }
}

/// Before logging a sentence's foods: each match with its amount and calories, and what wasn't found.
struct MealPreviewSnippet: View {
    let foods: [ResolvedFood]
    let missing: [String]
    let meal: Meal

    var body: some View {
        SnippetCard {
            Label(meal.title, systemImage: meal.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.gray)
            ForEach(Array(foods.enumerated()), id: \.offset) { _, food in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(food.name).foregroundStyle(Palette.white).lineLimit(2)
                        Text(food.amount).font(.caption).foregroundStyle(Palette.gray)
                    }
                    Spacer(minLength: 8)
                    Text("\(Nutrition.labelKcal(food.kcal).kcalText) kcal")
                        .foregroundStyle(Palette.white).monospacedDigit()
                }
                .font(.subheadline)
            }
            if !missing.isEmpty {
                Text("Not found: \(missing.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(Palette.orange)
            }
            Divider().overlay(Palette.line)
            HStack {
                Text("Total").foregroundStyle(Palette.gray)
                Spacer()
                Text("\(Nutrition.labelKcal(foods.reduce(0) { $0 + $1.kcal }).kcalText) kcal")
                    .foregroundStyle(Palette.white).monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}

// MARK: Pieces

private struct SnippetCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.slate)
            .environment(\.colorScheme, .dark)
    }
}

/// "650 kcal left · 40 g protein left", or "120 kcal over".
private struct LeftLine: View {
    let progress: DayProgress

    var body: some View {
        HStack(spacing: 6) {
            Text(IntentSpeech.kcalLeftShort(progress))
                .foregroundStyle(progress.kcalLeft < 0 ? Palette.orange : Palette.white)
            Text("·").foregroundStyle(Palette.gray)
            Text("\(Int(abs(progress.proteinLeft).rounded())) g protein \(progress.proteinLeft < 0 ? "over" : "left")")
                .foregroundStyle(Palette.gray)
        }
        .font(.subheadline.weight(.medium))
        .monospacedDigit()
    }
}

private struct MacroLeftRow: View {
    let name: String
    let left: Double
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).foregroundStyle(Palette.gray)
            Text("\(Int(abs(left).rounded())) g \(left < 0 ? "over" : "left")").foregroundStyle(Palette.white)
        }
        .font(.subheadline)
        .monospacedDigit()
    }
}

private struct SnippetRing: View {
    let progress: DayProgress

    private var fraction: Double {
        progress.goals.kcal > 0 ? min(1, max(0, progress.eaten.kcal / progress.goals.kcal)) : 0
    }

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: 9)
            Circle().trim(from: 0, to: fraction)
                .stroke(progress.kcalLeft < 0 ? Palette.orange : Palette.calories,
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(abs(progress.kcalLeft).kcalText).font(.title3.bold()).foregroundStyle(Palette.white)
                Text(progress.kcalLeft < 0 ? "over" : "left").font(.caption).foregroundStyle(Palette.gray)
            }
            .monospacedDigit()
        }
    }
}
