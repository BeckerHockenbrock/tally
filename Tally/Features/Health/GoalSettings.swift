import SwiftUI

/// The settings that pick each day's calorie goal (see `CalorieGoal`), for views that show goals.
/// Health's numbers only count while Apple Health is connected.
@MainActor
struct GoalSettings: DynamicProperty {
    @AppStorage(Goals.kcalKey) var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.macroModeKey) private var macroMode = Goals.MacroMode.grams
    @AppStorage(AppleHealth.Keys.addExercise) private var addExercise = false
    @AppStorage(AppleHealth.Keys.maintenance) private var maintenance = false
    @AppStorage(AppleHealth.Keys.maintenanceAdjust) private var adjust = 0.0
    @Environment(AppleHealth.self) private var health

    var mode: CalorieGoal.Mode {
        health.isConnected ? CalorieGoal.mode(maintenance: maintenance, addExercise: addExercise, adjust: adjust) : .fixed
    }

    /// The goal for a day with these calories burned.
    func goal(_ burned: Burned?) -> Double {
        CalorieGoal.goal(fixed: kcalGoal, burned: burned, mode: mode)
    }

    /// Macros set as % of calories follow the day's calorie goal; grams stay put.
    func macroScale(goal: Double) -> Double {
        DayGoals.macroScale(percent: macroMode == .percent, goal: goal, fixed: kcalGoal)
    }

    /// Changes when Health's calories burned may have: use as a `.task` id and read `burned(on:)` again.
    var burnedKey: BurnedKey { BurnedKey(connected: health.isConnected, revision: health.activityRevision) }

    struct BurnedKey: Hashable {
        let connected: Bool
        let revision: Int
    }

    /// Calories burned on each of `days`; nothing while Health isn't connected.
    func burned(on days: [Date]) async -> [Date: Burned] {
        await health.burned(on: days)
    }
}
