#if os(iOS)
import AVFoundation
import SwiftUI
import VisionKit

/// The camera, reading product barcodes. Each new code is handed over once.
struct FoodBarcodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    /// Whether the camera can scan on this device now. Asks for the
    /// camera the first time, when the app says why it wants it. False in
    /// the Simulator.
    @MainActor
    static func ready() async -> Bool {
        guard DataScannerViewController.isSupported else { return false }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined,
            Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
        {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        return DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        private var last: String?

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                guard case .barcode(let barcode) = item, let code = barcode.payloadStringValue, code != last else { continue }
                last = code
                onCode(code)
            }
        }
    }
}
#endif
