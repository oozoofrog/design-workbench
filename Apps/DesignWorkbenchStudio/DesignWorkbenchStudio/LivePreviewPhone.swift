#if os(iOS) && canImport(SwiftalPreview)
import Foundation
import SwiftalPreview
import SwiftUI
import UIKit

/// One invitation, independent of the user's paired hub and active project.
@MainActor
struct LivePreviewPhone: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var host = ""
    @State private var port = ""
    @State private var key = ""
    @State private var scanning = false
    @State private var showHelp = false
    @State private var message: String?
    @State private var session: PreviewLiveSession?
    @State private var work: Task<Void, Never>?
    @State private var remote: UIViewController?

    private let gestures = "한 손가락으로 탭하면 클릭하고, 쓸어 넘기면 스크롤합니다. 길게 누른 채 움직이면 드래그합니다."

    var body: some View {
        NavigationStack {
            Group {
                if let remote {
                    LiveController(controller: remote)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                        .accessibilityIdentifier("studio.live.surface")
                        .accessibilityHint(gestures)
                        .overlay {
                            if scenePhase != .active { Color(uiColor: .systemBackground) }
                        }
                } else if session != nil {
                    VStack(spacing: 20) {
                        ProgressView("Mac에 연결하는 중…")
                            .accessibilityIdentifier("studio.live.loading")
                        Button("취소") { stop() }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("studio.live.cancel")
                    }
                } else {
                    connectionForm
                }
            }
            .navigationTitle(remote == nil ? "실시간 뷰" : "원격 조작 중")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(remote == nil ? nil : .dark, for: .navigationBar)
            .toolbarBackground(remote == nil ? Color(uiColor: .systemGroupedBackground) : .black, for: .navigationBar)
            .toolbarBackground(remote == nil ? .automatic : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        stop()
                        dismiss()
                    } label: {
                        Label("뒤로", systemImage: "chevron.backward")
                    }
                    .accessibilityIdentifier("studio.live.back")
                }
                if remote != nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { showHelp = true } label: {
                            Label("조작 방법", systemImage: "questionmark.circle")
                        }
                        .accessibilityIdentifier("studio.live.help")
                        Button("연결 해제", role: .destructive) { stop() }
                            .tint(.red)
                            .accessibilityIdentifier("studio.live.disconnect")
                    }
                }
            }
            .alert("조작 방법", isPresented: $showHelp) {
                Button("확인") {}
            } message: {
                Text(gestures)
            }
        }
        .sheet(isPresented: $scanning) {
            QRScannerSheet { text in
                guard let invite = PreviewInvitation(text: text) else {
                    key = ""
                    message = "실시간 뷰 초대 QR 코드를 다시 스캔해 주세요."
                    return
                }
                host = invite.host
                port = String(invite.port)
                key = invite.key
                message = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            scanning = false
            stop(session == nil ? nil : "앱이 백그라운드로 이동해 연결을 종료했습니다. 새 초대 키로 다시 연결하세요.")
        }
        .onDisappear { stop() }
    }

    private var connectionForm: some View {
        Form {
            Section {
                Button { scanning = true } label: {
                    Label("초대 QR 코드 스캔", systemImage: "qrcode.viewfinder")
                }
                .accessibilityIdentifier("studio.live.scan")
            } footer: {
                Text("Mac에서 실시간 뷰 공유를 시작한 뒤 QR 코드를 스캔하거나 아래에 초대 정보를 입력하세요.")
            }

            Section("Mac 연결 정보") {
                TextField("Mac 주소 또는 IP", text: $host)
                    .keyboardType(.asciiCapable)
                    .accessibilityIdentifier("studio.live.host")
                TextField("포트", text: $port)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("studio.live.port")
                SecureField("일회용 초대 키", text: $key)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .accessibilityIdentifier("studio.live.key")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Section {
                if let message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("studio.live.message")
                }
                Button {
                    connect()
                } label: {
                    Text("연결").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(host.isEmpty || port.isEmpty || key.isEmpty)
                .accessibilityIdentifier("studio.live.connect")
            } header: {
                Text("공유된 화면을 조작하면 Mac에서 실행 중인 앱에 바로 반영됩니다. 주소를 확인한 뒤 연결하세요.")
                    .textCase(nil)
            } footer: {
                Text(gestures)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func connect() {
        guard session == nil, scenePhase == .active else { return }
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)),
              let invite = PreviewInvitation(host: address, port: number, key: secret) else {
            message = "Mac 주소와 포트 번호, 초대 키를 확인하세요."
            return
        }
        key = ""
        message = nil
        let connection = PreviewLiveSession()
        session = connection
        work = Task { @MainActor [connection] in
            do {
                try Task.checkCancellation()
                try await connection.connect(host: invite.host, port: invite.port, key: invite.key) { [weak connection] controller in
                    guard let connection, session === connection else { return }
                    remote = controller
                }
                guard session === connection else { return }
                stop("공유가 끝났습니다. 다시 연결하려면 새 초대 키가 필요합니다.")
            } catch {
                guard session === connection else { return }
                stop(remote == nil
                     ? "Mac에 연결할 수 없습니다. 주소와 네트워크를 확인하고 새 초대 키로 다시 시도하세요."
                     : "연결이 끊겼습니다. 새 초대 키로 다시 연결하세요.")
            }
        }
    }

    private func stop(_ notice: String? = nil) {
        let connection = session
        session = nil
        work?.cancel()
        work = nil
        connection?.stop()
        remote = nil
        showHelp = false
        key = ""
        message = notice
    }
}

private struct LiveController: UIViewControllerRepresentable {
    let controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController {
        controller.view.accessibilityIdentifier = "studio.live.surface"
        controller.view.contentMode = .scaleAspectFit
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
#endif
