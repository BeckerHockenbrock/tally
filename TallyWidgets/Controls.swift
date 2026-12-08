import AppIntents
import SwiftUI
import WidgetKit

/// Control Center, Lock Screen and Action button: open Add Food.
struct AddFoodControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "AddFood") {
            ControlWidgetButton(action: OpenTallyIntent(.addFood)) {
                Label("Add food", systemImage: "fork.knife")
            }
        }
        .displayName("Add food")
        .description("Opens Tally's Add food for the current meal.")
    }
}

/// Control Center, Lock Screen and Action button: open the barcode scanner.
struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ScanBarcode") {
            ControlWidgetButton(action: OpenTallyIntent(.scan)) {
                Label("Scan barcode", systemImage: "barcode.viewfinder")
            }
        }
        .displayName("Scan barcode")
        .description("Opens Tally's barcode scanner to log a packaged food.")
    }
}
