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
                                Text("iPhone 또는 iPad 화면의 6자리 숫자가 위 숫자와 같은지 확인한 뒤 허용하세요.")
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
                            .disabled(!hub.nodeSnapshot.state.isRunning || hub.nodeSnapshot.fqdn == nil)

                            if hub.oauthConfig != nil {
                                Button("1회용 키 포함 QR 열기") {
                                    Task { await hub.openOAuthOffer() }
                                }
                                .buttonStyle(.bordered)
                                .disabled(!hub.nodeSnapshot.state.isRunning || hub.nodeSnapshot.fqdn == nil)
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
#endif
