import AppIntents

// What Siri may do in Tally from any sentence, on iOS 27.3 and later ("in Tally, I had two eggs and toast for
// breakfast"). Siri picks one of these from its title, description and parameters, so those are written for it too.
// Earlier releases, Shortcuts and Spotlight use the same intents without this, and the fixed phrases in
// `TallyShortcuts`.
//
// `LogFoodIntent` and `LogSpokenFoodIntent` are left out: they'd compete with `DescribeMealIntent`, which takes any
// foods in the person's own words.

@available(iOS 27.3, *) extension DescribeMealIntent: ToolIntent {}
@available(iOS 27.3, *) extension LogSavedMealIntent: ToolIntent {}
@available(iOS 27.3, *) extension QuickAddIntent: ToolIntent {}
@available(iOS 27.3, *) extension CopyMealIntent: ToolIntent {}
@available(iOS 27.3, *) extension LogWeightIntent: ToolIntent {}
@available(iOS 27.3, *) extension UndoLastLogIntent: ToolIntent {}
@available(iOS 27.3, *) extension CaloriesLeftIntent: ToolIntent {}
@available(iOS 27.3, *) extension DaySummaryIntent: ToolIntent {}
@available(iOS 27.3, *) extension FoodNutritionIntent: ToolIntent {}
@available(iOS 27.3, *) extension OpenTallyIntent: ToolIntent {}
