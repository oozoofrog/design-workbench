#if os(iOS)
import CoreImage
import DesignWorkbenchSwiftailKit
import SwiftUI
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
