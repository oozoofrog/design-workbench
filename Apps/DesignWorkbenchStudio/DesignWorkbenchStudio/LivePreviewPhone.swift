#if os(iOS) && canImport(SwiftalPreview)
import Foundation
import SwiftalPreview
import SwiftUI
import UIKit

/// One invitation, independent of the user's paired hub and active project.
@MainActor
struct LivePreviewPhone: View {
    @Binding var offer: LiveRelayOffer?
    @State private var relay: LiveRelayClient?
    @State private var comparison: String?
    @State private var approvalTask = UIBackgroundTaskIdentifier.invalid
    @State private var relayLink = ""
    @State private var showPaste = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var sceneIsActive = false

    // The Task started by the button can retain the old View's environment
    // while RemoteSudo is in front. Read the scene's live state and UIKit.
    private var canPresentLiveView: Bool {
        sceneIsActive && UIApplication.shared.applicationState == .active
    }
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
                        if let comparison {
                            Text("Cydeck 연결 승인").font(.title2.bold())
                            Text(comparison)
                                .font(.system(size: 46, weight: .semibold, design: .monospaced))
                                .accessibilityIdentifier("studio.live.number")
                                .privacySensitive()
                            Text("RemoteSudo의 확인 번호가 같을 때만 승인하세요. 승인한 뒤 Design Studio로 돌아오세요.")
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 26)
                        } else {
                            ProgressView("Mac에 연결하는 중…")
                                .accessibilityIdentifier("studio.live.loading")
                        }
                        Button("취소") { stop() }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("studio.live.cancel")
                    }
                } else if let offer {
                    Form {
                        Section("RemoteSudo에서 받은 요청") {
                            Label("Cydeck", systemImage: "macmini")
                            LabeledContent("Mac 사설망 주소", value: offer.host)
                        }
                        Section {
                            Button("연결 요청") { requestRelay(offer) }
                                .accessibilityIdentifier("studio.live.request")
                            Button("취소", role: .cancel) { self.offer = nil }
                        } footer: {
                            Text("Mac과 같은 사설망에 연결한 뒤 요청하세요. RemoteSudo에서 승인하면 이 iPhone으로 Mac의 Cydeck 화면을 최대 15분간 보고 조작할 수 있습니다.")
                        }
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
        .onChange(of: scenePhase, initial: true) { _, phase in
            sceneIsActive = phase == .active
            guard phase == .background else { return }
            scanning = false
            // RemoteSudo may take the foreground during the one-time approval.
            // No remote image exists yet. A running view still ends on background.
            if relay != nil && comparison != nil && remote == nil { return }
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
                DisclosureGroup("RemoteSudo 연결 링크", isExpanded: $showPaste) {
                    TextField("받은 링크 붙여넣기", text: $relayLink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityIdentifier("studio.live.link")
                    Button("링크 확인") {
                        guard let url = URL(string: relayLink.trimmingCharacters(in: .whitespacesAndNewlines)),
                              let parsed = LiveRelayOffer(url: url) else {
                            message = "RemoteSudo에서 받은 Cydeck 링크를 확인해 주세요."
                            return
                        }
                        relayLink = ""
                        message = nil
                        offer = parsed
                    }
                }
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
        start(direct: invite, requested: nil)
    }

    private func requestRelay(_ value: LiveRelayOffer) {
        guard session == nil, scenePhase == .active else { return }
        offer = nil
        start(direct: nil, requested: value)
    }

    private func finishBackgroundTime() {
        if approvalTask != .invalid {
            UIApplication.shared.endBackgroundTask(approvalTask)
            approvalTask = .invalid
        }
    }

    private func start(direct: PreviewInvitation?, requested: LiveRelayOffer?) {
        key = ""
        message = nil
        let connection = PreviewLiveSession()
        session = connection
        work = Task { @MainActor [connection] in
            do {
                try Task.checkCancellation()
                let invite: PreviewInvitation
                if let requested {
                    let client = LiveRelayClient()
                    relay = client
                    invite = try await client.connect(requested, isForeground: { canPresentLiveView }) { number in
                        guard session === connection else { return }
                        comparison = number
                        approvalTask = UIApplication.shared.beginBackgroundTask(withName: "Cydeck approval") {
                            Task { @MainActor in
                                if session === connection { stop("승인 시간이 지났습니다. 새 링크로 다시 요청하세요.") }
                            }
                        }
                    }
                    try Task.checkCancellation()
                    guard session === connection else { return }
                    guard canPresentLiveView else { throw LiveRelayFailure.closed }
                    comparison = nil
                    finishBackgroundTime()
                } else if let direct { invite = direct }
                else { throw LiveRelayFailure.invalid }
                try await connection.connect(host: invite.host, port: invite.port, key: invite.key) { [weak connection] controller in
                    guard let connection, session === connection else { return }
                    guard canPresentLiveView else {
                        stop("Design Studio가 화면에서 벗어나 공유를 종료했습니다. 새 초대로 연결하세요.")
                        return
                    }
                    remote = controller
                }
                guard session === connection else { return }
                stop("공유가 끝났습니다. 다시 연결하려면 새 초대 키가 필요합니다.")
            } catch {
                guard session === connection else { return }
                if case LiveRelayFailure.deadline = error {
                    stop("연결 시간이 지났습니다. 새 초대를 승인한 뒤 Design Studio로 돌아오세요.")
                    return
                }
                if requested != nil, remote == nil {
                    stop(comparison == nil
                         ? "Mac에 연결되지 않았습니다. Mac과의 사설망 연결과 초대 만료 여부를 확인하세요."
                         : "승인이 거절됐거나 연결이 끊겼습니다. 새 초대로 다시 시도하세요.")
                    return
                }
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
        relay?.stop()
        relay = nil
        comparison = nil
        finishBackgroundTime()
        relayLink = ""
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
