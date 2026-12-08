import SwiftUI
import WidgetKit

@main
struct TallyWidgets: WidgetBundle {
    var body: some Widget {
        CaloriesLeftWidget()
        CaloriesMacrosWidget()
        QuickLogWidget()
        ThisWeekWidget()
        AddFoodControl()
        ScanControl()
    }
}
