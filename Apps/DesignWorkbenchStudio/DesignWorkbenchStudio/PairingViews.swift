import CoreImage
import DesignWorkbenchSwiftailKit
import SwiftUI

#if os(macOS)
import AppKit

struct MacPairingSheet: View {
    @Bindable var hub: MacStudioHub
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showOAuthForm = false
    @State private var oauthClientID = ""
    @State private var oauthClientSecret = ""
    @State private var oauthTags = "tag:design-studio"
    @State private var copiedLink = false
    @State private var copiedLockCmd = false

    var body: some View {
        NavigationStack {
            Form {
                if !hub.pendingApprovals.isEmpty {
                    Section("페어링 승인 요청") {
                        ForEach(hub.pendingApprovals) { req in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(req.deviceName)
                                            .font(.headline)
                                        Text("\(req.nodeName) · \(req.loginName)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(spacedCode(req.confirmationCode))
                                        .font(.title2.monospacedDigit().bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                                }
                                Text("iPhone 또는 iPad 화면의 6자리 숫자가 위 숫자와 같은지 확인한 뒤 허용하세요. 허용할 때 Touch ID나 Mac 암호로 인증합니다.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("거부", role: .destructive) {
                                        Task { await hub.approvePairing(req.id, approve: false) }
                                    }
                                    .buttonStyle(.bordered)
                                    Spacer()
                                    Button("허용") {
                                        Task { await hub.approvePairing(req.id, approve: true) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Mac Tailscale 노드") {
                    switch hub.nodeSnapshot.state {
                    case .running:
                        LabeledContent("상태", value: "연결됨")
                        if let fqdn = hub.nodeSnapshot.fqdn {
                            LabeledContent("주소", value: fqdn)
                        }
                        LabeledContent("피어 수", value: "\(hub.nodeSnapshot.peerCount)")
                        Button("Tailscale 로그아웃", role: .destructive) {
                            Task { await hub.logOutTailnet() }
                        }
                    case .needsLogin(let url):
                        LabeledContent("상태", value: "로그인 필요")
                        Button("브라우저에서 Tailscale 로그인") {
                            openURL(url)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(hub.browserHubLogin.phase.isActive)
                    case .needsMachineAuth:
                        Label("Tailscale 관리 콘솔에서 이 Mac을 승인해 주세요.", systemImage: "exclamationmark.shield")
                    case .starting:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Tailscale 노드를 시작하는 중...")
                        }
                    case .stopped:
                        LabeledContent("상태", value: "중지됨")
                    case .failed(let msg):
                        Text(msg)
                            .foregroundStyle(.red)
                    }

                    BrowserHubLoginSection(handoff: hub.browserHubLogin, nodeState: hub.nodeSnapshot.state)

                    if let lockCmd = hub.nodeSnapshot.tailnetLockSignCommand {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Tailnet Lock 서명 필요", systemImage: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(lockCmd)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Button(copiedLockCmd ? "명령 복사됨" : "서명 명령 복사") {
                                copyToPasteboard(lockCmd)
                                copiedLockCmd = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("새 iPhone · iPad 페어링") {
                    if let offer = hub.openOffer {
                        VStack(spacing: 12) {
                            if let cgImage = offer.qrCode {
                                Image(decorative: cgImage, scale: 1.0)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 210, height: 210)
                                    .padding(14)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                            }
                            Text(offer.carriesAuthKey
                                 ? "1회용 Tailscale 인증 키가 포함된 QR입니다. 기기의 Design Studio 앱에서 QR 스캔으로만 읽으세요."
                                 : "iPhone/iPad의 Design Studio 앱에서 'QR 스캔'으로 읽거나 링크를 여세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Text("만료 시각: \(offer.expiresAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)

                            HStack {
                                if let linkURL = offer.url, !offer.carriesAuthKey {
                                    Button(copiedLink ? "링크 복사됨" : "페어링 링크 복사") {
                                        copyToPasteboard(linkURL.absoluteString)
                                        copiedLink = true
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Spacer()
                                Button("QR 닫기", role: .destructive) {
                                    Task { await hub.closeOffer() }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        HStack {
                            Button("페어링 QR 열기") {
                                copiedLink = false
                                Task { await hub.openKeylessOffer() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!hub.isNodeReadyForPairing)

                            if hub.oauthConfig != nil {
                                Button("1회용 키 포함 QR 열기") {
                                    Task { await hub.openOAuthOffer() }
                                }
                                .buttonStyle(.bordered)
                                .disabled(!hub.isNodeReadyForPairing)
                            }
                        }
                    }

                    DisclosureGroup("Tailscale OAuth 자동 합류 설정 (선택)", isExpanded: $showOAuthForm) {
                        TextField("OAuth Client ID", text: $oauthClientID)
                            .textFieldStyle(.roundedBorder)
                        SecureField("OAuth Client Secret (tskey-client-...)", text: $oauthClientSecret)
                            .textFieldStyle(.roundedBorder)
                        TextField("Tag (예: tag:design-studio)", text: $oauthTags)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Keychain에 저장") {
                                hub.saveOAuthConfig(id: oauthClientID, secret: oauthClientSecret, tagsRaw: oauthTags)
                            }
                            .buttonStyle(.bordered)
                            .disabled(oauthClientID.isEmpty || oauthClientSecret.isEmpty)
                            if hub.oauthConfig != nil {
                                Button("삭제", role: .destructive) {
                                    hub.clearOAuthConfig()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                MacRemotePairingSections(controller: hub.remotePairing, nodeReady: hub.isNodeReadyForPairing)

                if !hub.pairedPeers.isEmpty {
                    Section("페어링된 기기 (\(hub.pairedPeers.count))") {
                        ForEach(hub.pairedPeers) { peer in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.deviceName)
                                        .font(.subheadline.weight(.medium))
                                    Text("\(peer.nodeName) · \(peer.pairedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    Task { await hub.removePairedPeer(stableID: peer.stableID) }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                if let err = hub.lastError {
                    Section {
                        Text(err).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("기기 페어링")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
            .onAppear {
                if let cfg = hub.oauthConfig {
                    oauthClientID = cfg.id
                    oauthTags = cfg.tags.joined(separator: ", ")
                }
            }
        }
        .frame(minWidth: 500, minHeight: 540)
    }

    private func spacedCode(_ raw: String) -> String {
        guard raw.count == 6 else { return raw }
        return "\(raw.prefix(3)) \(raw.suffix(3))"
    }

    private func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

/// Opt-in: hand this Mac's Tailscale sign-in to the owner through BrowserHub, for example from an iPhone over SSH.
/// Studio only opens the page and asks for a person; the owner takes control, signs in and hands back.
private struct BrowserHubLoginSection: View {
    let handoff: BrowserHubLoginHandoff
    let nodeState: StudioTailnetState
    @State private var copied: String?

    var body: some View {
        switch handoff.phase {
        case .idle:
            if case .needsLogin = nodeState {
                VStack(alignment: .leading, spacing: 6) {
                    Button("BrowserHub로 원격 로그인 인계") { handoff.start() }
                        .buttonStyle(.bordered)
                        .disabled(!handoff.canStart)
                    Text("이 Mac의 새 BrowserHub 세션에 로그인 페이지를 열고 소유자를 부릅니다. 로그인과 인계는 소유자가 직접 합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .unavailable(let reason):
            finished(reason, symbol: "exclamationmark.triangle", tint: .orange)
        case .opening:
            HStack {
                ProgressView().controlSize(.small)
                Text("BrowserHub 세션에 로그인 페이지를 여는 중...")
                Spacer()
                Button("취소", role: .destructive) { handoff.cancel() }
            }
        case .awaitingOwner(let expiresAt):
            VStack(alignment: .leading, spacing: 8) {
                Label("소유자 인계 대기 중", systemImage: "person.badge.key")
                    .font(.subheadline.weight(.semibold))
                Text("Mac에 SSH로 접속해 아래 명령으로 직접 제어를 넘겨받고, Tailscale에 로그인한 뒤 h 키로 돌려주세요. 노드가 연결되면 Studio가 세션을 닫으니 TUI는 종료해도 됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                commandRow(handoff.ownerTakeoverCommand)
                Text("만료 시각: \(expiresAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button("인계 취소", role: .destructive) { handoff.cancel() }
                    .buttonStyle(.bordered)
            }
        case .verifying:
            HStack {
                ProgressView().controlSize(.small)
                Text("인계 완료. Mac Tailscale 노드 연결을 확인하는 중...")
                Spacer()
                Button("취소", role: .destructive) { handoff.cancel() }
            }
        case .ready:
            finished("Tailscale 노드가 연결되었습니다. 페어링 QR을 열 수 있습니다.", symbol: "checkmark.seal", tint: .green)
        case .expired:
            finished("인계 시간이 지났거나 로그인 링크가 바뀌었습니다. 다시 시도하세요.", symbol: "clock.badge.exclamationmark", tint: .orange)
        case .cancelled:
            finished("BrowserHub 인계를 취소했습니다.", symbol: "xmark.circle", tint: .secondary)
        case .failed(let reason):
            finished(reason, symbol: "exclamationmark.octagon", tint: .red)
        }
    }

    private func finished(_ message: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: symbol)
                .foregroundStyle(tint)
                .font(.caption)
            HStack {
                if case .needsLogin = nodeState {
                    Button("다시 시도") { handoff.start() }
                        .buttonStyle(.bordered)
                        .disabled(!handoff.canStart)
                }
                Button("닫기") { handoff.reset() }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func commandRow(_ command: String) -> some View {
        HStack {
            Text(command)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Spacer()
            Button(copied == command ? "복사됨" : "복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = command
            }
            .controlSize(.small)
        }
    }
}
#endif

#if os(iOS)
import UIKit

struct IOSPairingSheet: View {
    @Bindable var client: IOSPairedHubClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showQRScanner = false
    @State private var pastedLink = ""
    @State private var copiedLockCmd = false
    @State private var showRecoveryEntry = false

    var body: some View {
        NavigationStack {
            Form {
                if let host = client.pairedHost {
                    Section("페어링된 Mac") {
                        LabeledContent("Mac", value: host.name)
                        LabeledContent("주소", value: host.host)
                        LabeledContent("연결 상태", value: hubStreamLabel)
                        Button("이 Mac 연결 해제", role: .destructive) {
                            Task { await client.forgetPairedHost() }
                        }
                    }
                }

                Section("Tailscale 노드") {
                    LabeledContent("상태", value: tailnetStateLabel)
                    if let fqdn = client.nodeSnapshot.fqdn {
                        LabeledContent("기기 주소", value: fqdn)
                    }
                    if case .needsLogin(let url) = client.nodeSnapshot.state {
                        Button("브라우저에서 Tailscale 로그인") {
                            openURL(url)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if let lockCmd = client.nodeSnapshot.tailnetLockSignCommand {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Tailnet Lock 서명 필요", systemImage: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(lockCmd)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Button(copiedLockCmd ? "명령 복사됨" : "서명 명령 복사") {
                                UIPasteboard.general.string = lockCmd
                                copiedLockCmd = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("Mac과 페어링") {
                    switch client.pairingPhase {
                    case .confirmingOffer(let preview):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("연결할 Mac: \(preview.host)")
                                .font(.subheadline.weight(.semibold))
                            if preview.carriesAuthKey {
                                Text("1회용 Tailscale 키가 포함된 초대입니다. Mac에 이 기기가 새 노드로 합류합니다.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("취소", role: .cancel) {
                                    client.cancelPairing()
                                }
                                .buttonStyle(.bordered)
                                Spacer()
                                Button("페어링 시작") {
                                    client.confirmPendingOffer()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }

                    case .awaitingTailscaleLogin(let loginURL, _):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("먼저 Tailscale 계정에 로그인하면 페어링이 자동으로 이어집니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Tailscale 로그인 열기") {
                                openURL(loginURL)
                            }
                            .buttonStyle(.borderedProminent)
                            Button("취소", role: .cancel) {
                                client.cancelPairing()
                            }
                            .buttonStyle(.bordered)
                        }

                    case .connecting:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Mac에 페어링 연결 중...")
                            Spacer()
                            Button("취소") { client.cancelPairing() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                    case .awaitingApproval(let code, let host):
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Mac(\(host))의 승인 대기 중")
                                .font(.subheadline.weight(.medium))
                            Text(spacedCode(code))
                                .font(.largeTitle.monospacedDigit().bold())
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 8)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                            Text("Mac 화면에 표시된 6자리 숫자와 같으면 Mac에서 '허용'을 눌러주세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("취소", role: .cancel) {
                                client.cancelPairing()
                            }
                            .buttonStyle(.bordered)
                        }

                    case .paired(let host):
                        Label("페어링 완료: \(host.name)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)

                    case .failed(let msg):
                        VStack(alignment: .leading, spacing: 8) {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.red)
                            Button("닫기") { client.cancelPairing() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                    case .confirmingRemoteRequest(let host):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("원격 승인으로 Mac(\(host))에 연결을 요청할까요?")
                                .font(.subheadline.weight(.semibold))
                            Text("요청을 보내면 Mac 주인의 iPhone(RemoteSudo)에 승인 요청이 갑니다. 다음 화면에 나오는 6자리 숫자를 RemoteSudo 승인 화면에 입력해야 승인됩니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                Button("취소", role: .cancel) { client.cancelPairing() }
                                    .buttonStyle(.bordered)
                                Spacer()
                                Button("요청 보내기") { client.confirmRemoteRequest() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }

                    case .awaitingTailscaleLoginForRemote(let loginURL):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("이 기기에서 Tailscale 계정에 먼저 로그인하세요. 로그인은 tailnet에 들어가는 첫째 증명일 뿐, Mac 승인이 아닙니다. 로그인하면 요청이 이어집니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Tailscale 로그인 열기") { openURL(loginURL) }
                                .buttonStyle(.borderedProminent)
                            Button("취소", role: .cancel) { client.cancelPairing() }
                                .buttonStyle(.bordered)
                        }

                    case .remoteRequesting:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Mac에 원격 승인을 요청하는 중...")
                            Spacer()
                            Button("취소") { client.cancelPairing() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                    case .awaitingRemoteApproval(let code, let macName, let expiresAt):
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(macName)의 원격 승인 대기 중")
                                .font(.subheadline.weight(.medium))
                            Text(spacedCode(code))
                                .font(.largeTitle.monospacedDigit().bold())
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 8)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                            Text("RemoteSudo 승인 화면에 이 숫자를 직접 입력하세요. 이 숫자는 RemoteSudo로 전송되지 않으며, 다른 사람에게 알려 주지 마세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("요청 만료: \(expiresAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("요청 취소", role: .cancel) { client.cancelRemotePairing() }
                                .buttonStyle(.bordered)
                        }

                    case .remoteClaiming:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("승인됨. Mac과 페어링을 마치는 중...")
                        }

                    case .confirmingRecovery(let host):
                        VStack(alignment: .leading, spacing: 8) {
                            Label("복구 코드로 \(host)에 연결", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text("복구하면 이 Mac에 페어링된 다른 기기가 모두 해제되고, 남은 복구 코드와 원격 승인 설정도 꺼집니다. 계속할까요?")
                                .font(.caption)
                            HStack {
                                Button("취소", role: .cancel) { client.cancelPairing() }
                                    .buttonStyle(.bordered)
                                Spacer()
                                Button("복구하고 다른 기기 해제", role: .destructive) { client.confirmRecovery() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }

                    case .recovering:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("복구 코드를 확인하는 중...")
                        }

                    case .recovered(let host):
                        VStack(alignment: .leading, spacing: 6) {
                            Label("복구 완료: \(host.name)", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("집에 돌아가면 Mac에서 원격 승인 기기와 복구 코드를 다시 설정하세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                    case .idle:
                        EmptyView()
                    }

                    Button {
                        showQRScanner = true
                    } label: {
                        Label("Mac QR 코드 스캔", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(.borderedProminent)

                    HStack {
                        TextField("design-workbench://pair#...", text: $pastedLink)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("연결") {
                            let val = pastedLink
                            pastedLink = ""
                            client.receivePairingInput(val, requireUserConfirmation: true)
                        }
                        .disabled(pastedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section {
                    Button {
                        showRecoveryEntry = true
                    } label: {
                        Label("복구 코드로 연결", systemImage: "key.viewfinder")
                    }
                } footer: {
                    Text("페어링된 기기를 모두 잃었을 때, 집에서 미리 만들어 둔 복구 키트로 Mac에 다시 연결합니다.")
                }
            }
            .sheet(isPresented: $showRecoveryEntry) {
                RecoveryEntrySheet(client: client)
            }
            .navigationTitle("Mac 페어링")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { scanned in
                    client.receivePairingInput(scanned, requireUserConfirmation: false)
                }
            }
        }
    }

    private func spacedCode(_ raw: String) -> String {
        guard raw.count == 6 else { return raw }
        return "\(raw.prefix(3)) \(raw.suffix(3))"
    }

    private var tailnetStateLabel: String {
        switch client.nodeSnapshot.state {
        case .stopped: return "중지됨"
        case .starting: return "연결 준비 중"
        case .needsLogin: return "Tailscale 로그인 필요"
        case .needsMachineAuth: return "Tailscale 관리자 승인 대기"
        case .running: return "실행 중"
        case .failed(let err): return "오류: \(err)"
        }
    }

    private var hubStreamLabel: String {
        switch client.hubStreamState {
        case .unpaired: return "미연결"
        case .connecting: return "연결 중"
        case .connected: return "실시간 연동 중"
        case .reconnecting(let attempt): return "재연결 중 (\(attempt))"
        case .failed(let err): return "오류: \(err)"
        }
    }
}

/// Typed or scanned recovery code. The code stays in this view's state and the client's memory only.
struct RecoveryEntrySheet: View {
    let client: IOSPairedHubClient
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var code = ""
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label("복구 키트 QR 스캔", systemImage: "qrcode.viewfinder")
                    }
                }
                Section("직접 입력") {
                    TextField("Mac 주소 (예: my-mac.tailnet.ts.net)", text: $host)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    SecureField("복구 코드 26자리", text: $code)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    Button("다음") {
                        let enteredHost = host, enteredCode = code
                        code = ""
                        client.receiveRecoveryInput(host: enteredHost, code: enteredCode)
                        dismiss()
                    }
                    .disabled(host.isEmpty || code.isEmpty)
                }
                Section {
                    Text("먼저 이 기기에서 Tailscale에 로그인되어 있어야 합니다. 복구 코드는 한 번 쓰면 없어지고, 다음 화면에서 한 번 더 확인합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("복구 코드로 연결")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        code = ""
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { scanned in
                    client.receiveRecoveryQR(scanned)
                    dismiss()
                }
            }
        }
    }
}
#endif
