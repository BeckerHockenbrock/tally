import SwiftUI
import WidgetKit

@main
struct TallyWidgets: WidgetBundle {
    var body: some Widget {
        CaloriesLeftWidget()
        QuickLogWidget()
        ThisWeekWidget()
        AddFoodControl()
        ScanControl()
    }
}
