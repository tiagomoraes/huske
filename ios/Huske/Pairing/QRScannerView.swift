// In-app QR scanner (VisionKit DataScanner, QR only). Calls `onFound` once
// with the first payload that contains a Huske pairing link.

import SwiftUI
import VisionKit

struct QRScannerSheet: View {
    var onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                if QRScannerView.isAvailable {
                    QRScannerView(onFound: { payload in
                        onFound(payload)
                        dismiss()
                    })
                    .ignoresSafeArea()
                    ScannerFrame()
                    VStack {
                        Spacer()
                        Text("Point at the code in Huske on your Mac")
                            .font(.ui(.subheadline, .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .glassCapsule(tint: Color.black.opacity(0.35))
                            .padding(.horizontal, 24)
                            .padding(.bottom, 40)
                    }
                } else {
                    unavailable
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .font(.ui(.body, .medium))
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(QRScannerView.isAvailable ? .dark : nil)
        .tint(QRScannerView.isAvailable ? .white : Brand.ink)
    }

    private var unavailable: some View {
        VStack(spacing: 14) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Brand.ink2)
            Text("Scanning isn't available here")
                .font(.ui(.title3, .semibold))
                .foregroundStyle(Brand.ink)
            Text(QRScannerView.unavailableReason)
                .font(.ui(.subheadline))
                .foregroundStyle(Brand.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.canvas)
    }
}

/// Dim surround with a crisp continuous-corner cutout around the QR target area,
/// matching Apple Code Scanner ergonomics.
private struct ScannerFrame: View {
    private let boxSize: CGFloat = 244
    private let cornerRadius: CGFloat = 28

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .frame(width: boxSize, height: boxSize)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.92), lineWidth: 2)
                .frame(width: boxSize, height: boxSize)
                .shadow(color: .black.opacity(0.35), radius: 14)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    var onFound: (String) -> Void

    @MainActor static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    @MainActor static var unavailableReason: String {
        if !DataScannerViewController.isSupported {
            return "This device can't scan codes. Copy the link on your Mac and use “Paste Pairing Link” instead."
        }
        return "Allow camera access for Huske in Settings, or copy the link on your Mac and paste it."
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: false,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onFound: (String) -> Void
        private var delivered = false

        init(onFound: @escaping (String) -> Void) {
            self.onFound = onFound
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                guard !delivered, case let .barcode(barcode) = item,
                      let payload = barcode.payloadStringValue,
                      PairingLink.containsPairingLink(payload) else { continue }
                delivered = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dataScanner.stopScanning()
                onFound(payload)
                return
            }
        }
    }
}
