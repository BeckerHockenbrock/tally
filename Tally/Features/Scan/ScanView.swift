import SwiftUI
import SwiftData
import VisionKit

/// Scan a barcode (or type its number) and hand back the product.
struct ScanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    /// Called with the product's sourceID; the caller opens Food Detail.
    var onFound: (String) -> Void
    /// "Search by name" after a miss.
    var onSearchByName: () -> Void
    /// "Create food" after a miss, with the scanned code.
    var onCreate: (String) -> Void

    @State private var typing = !ScanView.cameraAvailable
    @State private var typed = ""
    @State private var lookingUp: String?
    @State private var message: Message?
    @FocusState private var fieldFocused: Bool

    struct Message: Equatable {
        let code: String
        let text: String
    }

    static var cameraAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if typing {
                    manualEntry
                } else {
                    ZStack(alignment: .bottom) {
                        BarcodeCamera(paused: lookingUp != nil || message != nil) { code in
                            Task { await look(up: code) }
                        }
                        .ignoresSafeArea(edges: .bottom)
                        Text("Point the camera at a barcode")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 24)
                    }
                }
                if let lookingUp {
                    ProgressView("Looking up \(lookingUp)…").padding()
                }
                if let message {
                    missView(message)
                }
            }
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if Self.cameraAvailable {
                    ToolbarItem(placement: .primaryAction) {
                        Button(typing ? "Use camera" : "Type number") {
                            typing.toggle()
                            message = nil
                        }
                    }
                }
            }
        }
    }

    private var manualEntry: some View {
        Form {
            Section {
                TextField("Barcode number", text: $typed)
                    .keyboardType(.numberPad)
                    .font(.title3.monospacedDigit())
                    .focused($fieldFocused)
                    .accessibilityIdentifier("barcodeField")
                Button("Look up") {
                    Task { await look(up: typed) }
                }
                .disabled(Barcode.normalized(typed) == nil || lookingUp != nil)
                .accessibilityIdentifier("lookUpBarcode")
            } footer: {
                Text("The digits under the barcode, usually 12 or 13 of them.")
            }
        }
        .frame(maxHeight: message == nil && lookingUp == nil ? .infinity : 230)
        .onAppear { fieldFocused = true }
    }

    private func missView(_ m: Message) -> some View {
        VStack(spacing: 12) {
            Label(m.text, systemImage: "barcode.viewfinder")
                .multilineTextAlignment(.center)
            Text(m.code).font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Button(typing ? "Try another" : "Scan again") {
                    message = nil
                    typed = ""
                }
                .buttonStyle(.bordered)
                Button("Search by name") {
                    dismiss()
                    onSearchByName()
                }
                .buttonStyle(.bordered)
            }
            Button("Create food from the label") {
                dismiss()
                onCreate(m.code)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("createFromScan")
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.background)
    }

    private func look(up code: String) async {
        guard lookingUp == nil, message == nil else { return }
        let digits = code.filter(\.isNumber)
        lookingUp = digits
        let result = await BarcodeLookup.find(digits, context: context)
        lookingUp = nil
        switch result {
        case .found(let food):
            dismiss()
            onFound(food.summary.sourceID)
        case .notFound:
            message = Message(code: digits, text: "This product isn't in the grocery pack or Open Food Facts yet.")
        case .failed(let text):
            message = Message(code: digits, text: text)
        }
    }
}

/// VisionKit's live barcode scanner. Reports the first UPC/EAN it sees; ignores codes while paused.
private struct BarcodeCamera: UIViewControllerRepresentable {
    var paused: Bool
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
            qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: BarcodeCamera
        init(parent: BarcodeCamera) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !parent.paused else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let code = barcode.payloadStringValue {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    parent.onCode(code)
                    return
                }
            }
        }
    }
}
