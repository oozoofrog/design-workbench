#if os(iOS)
import SwiftUI

#if os(iOS)
@preconcurrency import AVFoundation

struct QRScannerSheet: View {
    let onScanned: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            Group {
                switch authorizationStatus {
                case .authorized:
                    ZStack(alignment: .bottom) {
                        QRScannerRepresentable { code in
                            onScanned(code)
                            dismiss()
                        } onError: { error in
                            scanError = error
                        }
                        .ignoresSafeArea()

                        Text(scanError ?? "화면 안에 QR 코드를 맞춰 주세요.")
                            .font(.caption)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 28)
                    }
                case .notDetermined:
                    ContentUnavailableView {
                        Label("카메라 사용 권한이 필요합니다", systemImage: "camera")
                    } description: {
                        Text("QR 코드를 스캔하려면 카메라 접근을 허용하세요.")
                    } actions: {
                        Button("카메라 허용") {
                            Task {
                                let granted = await AVCaptureDevice.requestAccess(for: .video)
                                authorizationStatus = granted ? .authorized : .denied
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                default:
                    ContentUnavailableView {
                        Label("카메라를 사용할 수 없습니다", systemImage: "camera.metering.unknown")
                    } description: {
                        Text("연결 정보를 직접 입력하거나 설정에서 카메라 접근을 허용하세요.")
                    }
                }
            }
            .navigationTitle("QR 코드 스캔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
            }
        }
    }
}

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onCode: @MainActor (String) -> Void
    let onError: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onCode = onCode
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

@MainActor
private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: (@MainActor (String) -> Void)?
    var onError: (@MainActor (String) -> Void)?

    private var captureSession: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmitCode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            session?.stopRunning()
        }
    }

    private func configureSession() {
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onError?("이 기기에서 카메라를 사용할 수 없습니다.")
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onError?("이 기기에서 QR 코드를 스캔할 수 없습니다.")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)

        self.captureSession = session
        self.previewLayer = layer

        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = readable.stringValue else {
            return
        }
        Task { @MainActor in
            guard !self.didEmitCode else { return }
            self.didEmitCode = true
            self.captureSession?.stopRunning()
            self.onCode?(code)
        }
    }
}
#else
struct QRScannerSheet: View {
    let onScanned: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "qrcode.viewfinder")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("QR scanning is available on iPhone and iPad.")
                .font(.headline)
            Text("Mac의 Design Studio에서 '기기 페어링...' QR 코드를 열고 iPhone 또는 iPad로 스캔하세요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(width: 340)
    }
}
#endif
#endif
