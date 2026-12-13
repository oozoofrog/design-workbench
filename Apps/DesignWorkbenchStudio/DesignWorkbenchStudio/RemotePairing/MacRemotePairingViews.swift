#if os(macOS)
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// "외출 중 페어링 승인" and "복구 키트" sections of the Mac pairing sheet.
struct MacRemotePairingSections: View {
    @Bindable var controller: MacRemotePairingController
    let nodeReady: Bool
    @State private var showApproverPicker = false
    @State private var kitDays = 30
    @State private var copiedLink = false

    var body: some View {
        Section {
            remoteApprovalRows
        } header: {
            Text("외출 중 페어링 승인")
        } footer: {
            Text("Mac 앞에 없을 때 새 기기 페어링을 내 iPhone의 RemoteSudo에서 Face ID로 승인합니다. 아래에서 고른 기기 한 대만 승인할 수 있습니다. Tailscale 로그인은 tailnet 소속만 정하고, 페어링 승인을 대신하지 않습니다.")
        }

        Section {
            recoveryRows
        } header: {
            Text("복구 키트")
        } footer: {
            Text("복구 코드를 쓰면 이 Mac에 페어링된 다른 기기와 원격 승인 기기가 모두 해제됩니다.")
        }

        if let message = controller.message {
            Section { Text(message).font(.caption) }
        }
    }

    // MARK: Remote approval

    @ViewBuilder
    private var remoteApprovalRows: some View {
        let status = controller.status
        LabeledContent("상태") {
            if status.remoteApprovalEnabled {
                Label("원격 승인 켜짐", systemImage: "checkmark.shield").foregroundStyle(.green)
            } else if status.approverPinned {
                Text("원격 승인 꺼짐")
            } else {
                Text("원격 승인 꺼짐 — 승인 기기가 없습니다. 원격 요청은 모두 거부됩니다.")
                    .multilineTextAlignment(.trailing)
            }
        }
        if let name = status.approverName, let fingerprint = status.approverFingerprint {
            LabeledContent("승인 기기", value: "\(name) · 지문 \(fingerprint)")
        }

        HStack {
            if status.remoteApprovalEnabled {
                Button("원격 승인 끄기") { Task { await controller.disableRemoteApproval(forgetApprover: false) } }
                Button("승인 기기 지우기", role: .destructive) { Task { await controller.disableRemoteApproval(forgetApprover: true) } }
            } else {
                Button("RemoteSudo로 원격 승인 받기…") {
                    showApproverPicker = true
                    Task { await controller.loadApproverCandidates() }
                }
                .buttonStyle(.borderedProminent)
                if status.approverPinned {
                    Button("승인 기기 지우기", role: .destructive) { Task { await controller.disableRemoteApproval(forgetApprover: true) } }
                }
            }
        }

        if showApproverPicker && !status.remoteApprovalEnabled {
            approverPicker
        }

        if status.remoteApprovalEnabled {
            windowRows(status)
        }
        if let request = status.request {
            requestRow(request)
        }
    }

    @ViewBuilder
    private var approverPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("승인 기기 고르기").font(.subheadline.weight(.semibold))
            if let error = controller.approverLookupError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            ForEach(controller.approverCandidates) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.deviceName)
                        Text("지문 \(device.shortFingerprint)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("이 기기로 켜기") {
                        Task {
                            await controller.enableRemoteApproval(with: device)
                            showApproverPicker = false
                        }
                    }
                }
            }
            HStack {
                Button("다시 불러오기") { Task { await controller.loadApproverCandidates() } }
                Button("닫기") { showApproverPicker = false }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func windowRows(_ status: RemotePairPublicStatus) -> some View {
        if let window = status.window {
            VStack(alignment: .leading, spacing: 6) {
                Label("요청 창 열림 · \(window.expiresAt.formatted(date: .omitted, time: .shortened))까지 · 요청 \(window.requestCount)/\(RemotePairConstants.maxRequestsPerWindow)건", systemImage: "door.left.hand.open")
                    .font(.caption)
                HStack {
                    Button(copiedLink ? "요청 링크 복사됨" : "요청 링크 복사") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(window.requestLink, forType: .string)
                        copiedLink = true
                    }
                    .help("비밀 값이 없는 링크입니다. 승인은 RemoteSudo에서만 합니다.")
                    Button("요청 취소", role: .destructive) { Task { await controller.cancelRemoteRequest() } }
                }
                .controlSize(.small)
            }
        } else {
            Button("원격 페어링 요청 창 열기 (10분)") {
                copiedLink = false
                Task { await controller.openRequestWindow() }
            }
            .disabled(!nodeReady)
        }
    }

    private func requestRow(_ request: RemotePairPublicStatus.Request) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(request.deviceName).font(.subheadline.weight(.medium))
                Spacer()
                Text(Self.stateText(request.state)).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(request.nodeName) · \(request.loginName)").font(.caption).foregroundStyle(.secondary)
            if ["awaiting_consent", "approved", "claimed"].contains(request.state) {
                Button("요청 취소", role: .destructive) { Task { await controller.cancelRemoteRequest() } }
                    .controlSize(.small)
            }
        }
    }

    static func stateText(_ state: String) -> String {
        switch state {
        case "awaiting_consent": "RemoteSudo 승인 대기"
        case "approved": "승인됨 · 기기 수령 대기"
        case "claimed": "기기가 수령함 · 페어링 중"
        case "paired": "페어링 완료"
        default: RemotePairStatus(rawValue: state).map(RemotePairText.outcome) ?? state
        }
    }

    // MARK: Recovery kit

    @ViewBuilder
    private var recoveryRows: some View {
        let recovery = controller.status.recovery
        if recovery.present, let until = recovery.validUntil {
            LabeledContent("상태", value: "복구 코드 \(recovery.remainingCodes)개 · \(until.formatted(date: .numeric, time: .omitted))까지 유효")
        } else {
            LabeledContent("상태", value: "복구 키트 없음")
        }
        if let locked = recovery.lockedUntil {
            Text("복구 시도가 많아 \(locked.formatted(date: .omitted, time: .shortened))까지 복구 경로를 닫았습니다.")
                .font(.caption).foregroundStyle(.orange)
        }
        HStack {
            Picker("유효 기간", selection: $kitDays) {
                Text("7일").tag(7)
                Text("30일").tag(30)
                Text("90일").tag(90)
            }
            .fixedSize()
            Button(recovery.present ? "복구 키트 다시 만들기" : "복구 키트 만들기") {
                Task { await controller.createRecoveryKit(days: kitDays) }
            }
            .disabled(!nodeReady)
            if recovery.present {
                Button("복구 키트 지우기", role: .destructive) { Task { await controller.deleteRecoveryKit() } }
            }
        }
        .sheet(isPresented: Binding(
            get: { controller.freshKit != nil },
            set: { if !$0 { controller.dismissFreshKit() } }
        )) {
            if let kit = controller.freshKit {
                RecoveryKitSheet(codes: kit.codes, host: kit.host, hostStableID: kit.hostStableID, validUntil: kit.validUntil) {
                    controller.dismissFreshKit()
                }
            }
        }
    }
}

/// Shown once. The codes are not stored anywhere on this Mac; only their verifiers are.
private struct RecoveryKitSheet: View {
    let codes: [String]
    let host: String
    let hostStableID: String
    let validUntil: Date
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("복구 키트").font(.title2.bold())
            Text("복구 코드 2개를 만들었습니다. 지금만 표시됩니다. 인쇄하거나 종이에 적어 iPhone과 따로 보관하세요.")
            Text("복구 코드를 쓰면 이 Mac에 페어링된 다른 기기와 원격 승인 기기가 모두 해제됩니다.")
                .foregroundStyle(.orange)
            printable
            HStack {
                Button("인쇄") { print() }
                Spacer()
                Button("적어 두었습니다") { onDone() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private var printable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mac 주소: \(host)").font(.callout.monospaced())
            Text("Mac 노드 ID: \(hostStableID) (QR에 포함. iPhone이 이 Mac인지 확인하는 데 씁니다)").font(.caption.monospaced())
            Text("유효 기간: \(validUntil.formatted(date: .long, time: .omitted))까지").font(.callout)
            ForEach(Array(codes.enumerated()), id: \.offset) { index, code in
                HStack(alignment: .center, spacing: 16) {
                    if let image = Self.qr(RecoveryKitPayload(host: host, code: code, hostStableID: hostStableID).qrString) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(width: 120, height: 120)
                    }
                    VStack(alignment: .leading) {
                        Text("코드 \(index + 1)").font(.caption)
                        Text(RecoveryCodeFormat.grouped(code)).font(.title3.monospaced().bold()).textSelection(.disabled)
                    }
                }
            }
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .foregroundStyle(.black)
    }

    private func print() {
        let view = NSHostingView(rootView: printable.frame(width: 500).padding(20))
        view.frame = NSRect(x: 0, y: 0, width: 540, height: 420)
        NSPrintOperation(view: view).run()
    }

    static func qr(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
#endif
