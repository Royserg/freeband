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
                    .clipShape(PixelRectangle.card)
                    .overlay(ViewfinderFrame())
                    .padding([.horizontal, .bottom], FBSpace.gutter)
            } else {
                PixelSpinner(size: 32)
                Spacer()
            }
        }
        .textStyle(.body)
        .foregroundStyle(.textPrimary)
        .task {
            guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video),
                  DataScannerViewController.isAvailable else { unavailable = true; return }
            ready = true
        }
    }
}

/// A pixel frame around the camera picture, with block corners that mark where to aim.
private struct ViewfinderFrame: View {
    var body: some View {
        ZStack {
            PixelRectangle.card.border().fill(PixelColor.line, style: FillStyle(eoFill: true))
            Canvas { context, size in
                let arm: CGFloat = 32, width: CGFloat = 6
                let side = min(size.width, size.height) * 0.7
                let box = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
                for (x, dx) in [(box.minX, CGFloat(1)), (box.maxX, CGFloat(-1))] {
                    for (y, dy) in [(box.minY, CGFloat(1)), (box.maxY, CGFloat(-1))] {
                        context.fill(Path(CGRect(x: x, y: y, width: dx * arm, height: dy * width).standardized), with: .color(.white))
                        context.fill(Path(CGRect(x: x, y: y, width: dx * width, height: dy * arm).standardized), with: .color(.white))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
