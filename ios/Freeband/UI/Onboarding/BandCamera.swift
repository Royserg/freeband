import AVFoundation
import SwiftUI
import VisionKit

struct BandCamera: View {
    let scanned: (String) -> Void
    let cancel: () -> Void
    @State private var ready = false
    @State private var unavailable = false

    var body: some View {
        VStack(spacing: FBSpace.m) {
            SheetHeader(title: String(localized: "Scan band QR code"), onClose: cancel)
            if unavailable {
                Text("Camera unavailable. Allow camera access in Settings or find your band with Bluetooth.")
                    .padding(.horizontal, FBSpace.gutter)
                Button("Find with Bluetooth") { scanned("") }.buttonStyle(.fbSecondary)
                Spacer()
            } else if ready {
                Text("Point the camera at the setup code on your band.")
                    .padding(.horizontal, FBSpace.gutter)
                CameraReader(scanned: scanned, failed: { unavailable = true })
            } else {
                ProgressView()
                Spacer()
            }
        }
        .task {
            guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video),
                  DataScannerViewController.isAvailable else { unavailable = true; return }
            ready = true
        }
    }
}

private struct CameraReader: UIViewControllerRepresentable {
    let scanned: (String) -> Void
    let failed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() } catch {
            Task { @MainActor in failed() }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: DataScannerViewControllerDelegate {
        private let reader: CameraReader
        init(_ reader: CameraReader) { self.reader = reader }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let item) in items {
                guard let value = item.payloadStringValue else { continue }
                scanner.delegate = nil
                scanner.stopScanning()
                reader.scanned(value)
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            reader.failed()
        }
    }
}
