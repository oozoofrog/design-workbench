#if os(macOS)
import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import DesignWorkbenchSwiftailKit
import Foundation
import Observation
import Swiftal

// MARK: - QR code

/// Crisp QR rendering for GPU upload: integer-scaled modules, nearest-neighbour, black on white with a quiet zone.
enum QRCodeImageGenerator {
    /// Square `size` × `size` px (or the smallest integer-scaled size that fits the symbol when `size` is smaller),
    /// containing only pure black and pure white pixels. `nil` for empty text or a non-positive size.
    static func generate(from text: String, size: Int) -> CGImage? {
        guard size > 0, !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let modulesImage = CIContext().createCGImage(output, from: output.extent) else { return nil }

        let modules = modulesImage.width
        let quietZone = 4
        let total = modules + 2 * quietZone
        let scale = max(1, size / total)
        let side = max(size, total * scale)
        let drawn = modules * scale
        let offset = (side - drawn) / 2

        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .none
        context.draw(modulesImage, in: CGRect(x: offset, y: offset, width: drawn, height: drawn))
        return context.makeImage()
    }
}

/// Human-readable remote pairing request states (moved from the deleted SwiftUI `MacRemotePairingSections`).
enum SwiftalPairingText {
    static func stateText(_ state: String) -> String {
        switch state {
        case "awaiting_consent": "RemoteSudo 승인 대기"
        case "approved": "승인됨 · 기기 수령 대기"
        case "claimed": "기기가 수령함 · 페어링 중"
        case "paired": "페어링 완료"
        default: RemotePairStatus(rawValue: state).map(RemotePairText.outcome) ?? state
        }
    }
}

// MARK: - State & actions

struct SwiftalPairingExtras: Sendable, Equatable {
    struct Approver: Sendable, Equatable, Identifiable {
        var id: String
        var name: String
        var fingerprint: String
    }

    struct FreshKit: Sendable, Equatable {
        var host: String
        var hostStableID: String
        var validUntil: Date
        var codes: [String]
        /// Texture keys of the per-code QR images, once registered.
        var qrKeys: [TextureKey]
    }

    var needsLoginURL: URL?
    /// The Mac's own Tailscale node is running with an address, so a pairing offer can be opened.
    var nodeReady: Bool
    var message: String?
    var approverCandidates: [Approver]
    var approverLookupError: String?
    var freshKit: FreshKit?

    static let empty = SwiftalPairingExtras(
        needsLoginURL: nil, nodeReady: false, message: nil, approverCandidates: [],
        approverLookupError: nil, freshKit: nil
    )
}

struct SwiftalPairingState: Sendable, Equatable {
    var snapshot: PairingSnapshot
    var extras: SwiftalPairingExtras
    var palette: DBPPalette
    /// Texture key of the one-time pairing QR (`nil` while no offer is open).
    var qrKey: TextureKey?
    var showApproverPicker: Bool
    var kitDays: Int
    var copiedLink: Bool

    static func initial(_ snapshot: PairingSnapshot, palette: DBPPalette = .dark) -> SwiftalPairingState {
        SwiftalPairingState(
            snapshot: snapshot, extras: .empty, palette: palette, qrKey: nil,
            showApproverPicker: false, kitDays: 30, copiedLink: false
        )
    }
}

struct SwiftalPairingActions: Sendable {
    var close: @Sendable () -> Void = {}
    var setHubEnabled: @Sendable (Bool) -> Void = { _ in }
    var loginTailscale: @Sendable () -> Void = {}
    var logoutTailscale: @Sendable () -> Void = {}
    var openOffer: @Sendable () -> Void = {}
    var newOffer: @Sendable () -> Void = {}
    var closeOffer: @Sendable () -> Void = {}
    var copyLink: @Sendable () -> Void = {}
    var decide: @Sendable (UUID, Bool) -> Void = { _, _ in }
    var removePeer: @Sendable (String) -> Void = { _ in }
    var openApproverPicker: @Sendable () -> Void = {}
    var closeApproverPicker: @Sendable () -> Void = {}
    var reloadApprovers: @Sendable () -> Void = {}
    var enableApprover: @Sendable (String) -> Void = { _ in }
    var disableRemote: @Sendable (Bool) -> Void = { _ in }
    var openRequestWindow: @Sendable () -> Void = {}
    var cancelRemoteRequest: @Sendable () -> Void = {}
    var copyRequestLink: @Sendable (String) -> Void = { _ in }
    var setKitDays: @Sendable (Int) -> Void = { _ in }
    var createKit: @Sendable () -> Void = {}
    var deleteKit: @Sendable () -> Void = {}
    var dismissKit: @Sendable () -> Void = {}

    static let none = SwiftalPairingActions()
}

// MARK: - Views

private func dbpSpacedCode(_ raw: String) -> String {
    raw.count == 6 ? "\(raw.prefix(3)) \(raw.suffix(3))" : raw
}

private func dbpTime(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

private func dbpNodeStatus(_ snapshot: PairingSnapshot, palette: DBPPalette) -> (title: String, tint: ColorRGBA) {
    switch snapshot.statusCode {
    case "running": ("Tailnet 연결됨", palette.success)
    case "starting": ("시작하는 중", palette.warning)
    case "needs_login": ("Tailscale 로그인 필요", palette.warning)
    case "needs_machine_auth": ("기기 승인 필요", palette.warning)
    case "error": ("오류", palette.danger)
    default: ("중지됨", palette.muted)
    }
}

/// Titled card used by every pairing section.
struct DBPSection<Content: SwiftalView>: SwiftalView {
    let title: String
    let palette: DBPPalette
    let content: Content

    init(_ title: String, palette: DBPPalette, @ViewBuilder content: () -> Content) {
        self.title = title
        self.palette = palette
        self.content = content()
    }

    var body: some SwiftalView {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(FontSpec(size: 13, weight: .semibold))
                .foregroundColor(palette.text)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, cornerRadius: 10)
        .border(palette.border, width: 1, cornerRadius: 10)
    }
}

private struct DBPCaption: SwiftalView {
    let text: String
    let palette: DBPPalette
    var tint: ColorRGBA?

    var body: some SwiftalView {
        Text(text)
            .font(FontSpec(size: 11))
            .foregroundColor(tint ?? palette.muted)
    }
}

struct SwiftalPairingHeaderView: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let snapshot = state.snapshot
        let palette = state.palette
        let node = dbpNodeStatus(snapshot, palette: palette)
        let hubTitle = snapshot.hubRunning ? "허브 실행 중" : (snapshot.hubEnabled ? "허브 준비 중" : "허브 꺼짐")
        let hubTint = snapshot.hubRunning ? palette.success : (snapshot.hubEnabled ? palette.warning : palette.muted)
        let address = snapshot.tailnetAddress ?? snapshot.hostName
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Mac Studio Hub")
                    .font(FontSpec(size: 17, weight: .bold))
                    .foregroundColor(palette.text)
                DBPBadge(title: hubTitle, tint: hubTint)
                Spacer()
                Toggle(isOn: snapshot.hubEnabled, label: "Hub", accentColor: palette.accent, onChange: actions.setHubEnabled)
                    .foregroundColor(palette.text)
                DBPButton("닫기", palette: palette, identifier: "pairing.close", action: actions.close)
            }
            HStack(spacing: 8) {
                DBPBadge(title: node.title, tint: node.tint)
                Text(address.isEmpty ? "—" : address, lineLimit: 1, truncationMode: .middle)
                    .font(FontSpec(size: 12, monospaced: true))
                    .foregroundColor(palette.muted)
                Text("피어 \(snapshot.tailnetPeerCount)")
                    .font(FontSpec(size: 12))
                    .foregroundColor(palette.muted)
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bar)
    }
}

struct SwiftalPairingApprovalsSection: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let approvals = state.snapshot.pendingApprovals
        let actions = self.actions
        return DBPSection("페어링 승인 요청", palette: palette) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<approvals.count) { index in
                    let request = approvals[index]
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(request.deviceName, lineLimit: 1)
                                    .font(FontSpec(size: 14, weight: .semibold))
                                    .foregroundColor(palette.text)
                                DBPCaption(text: "\(request.nodeName) · \(request.loginName)", palette: palette)
                            }
                            Spacer()
                            Text(dbpSpacedCode(request.confirmationCode))
                                .font(FontSpec(size: 20, weight: .bold, monospaced: true, monospacedDigits: true))
                                .foregroundColor(palette.text)
                                .padding(horizontal: 12, vertical: 6)
                                .background(palette.raised, cornerRadius: 8)
                        }
                        DBPCaption(
                            text: "iPhone 또는 iPad 화면의 6자리 숫자가 위 숫자와 같은지 확인한 뒤 허용하세요. 허용할 때 Touch ID나 Mac 암호로 인증합니다.",
                            palette: palette
                        )
                        HStack(spacing: 8) {
                            DBPButton("거부", kind: .destructive, palette: palette,
                                      identifier: "pairing.deny.\(index)", action: { actions.decide(request.id, false) })
                            Spacer()
                            DBPButton("허용", kind: .primary, palette: palette,
                                      identifier: "pairing.allow.\(index)", action: { actions.decide(request.id, true) })
                        }
                    }
                }
            }
        }
    }
}

struct SwiftalPairingNodeSection: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let snapshot = state.snapshot
        let needsLogin = state.extras.needsLoginURL != nil
        return DBPSection("Mac Tailscale 노드", palette: palette) {
            HStack(spacing: 8) {
                if snapshot.hubRunning {
                    DBPCaption(text: snapshot.tailnetAddress ?? "주소를 확인하는 중", palette: palette)
                    Spacer()
                    DBPButton("Tailscale 로그아웃", kind: .destructive, palette: palette,
                              identifier: "pairing.logout", action: actions.logoutTailscale)
                } else if needsLogin {
                    DBPCaption(text: "로그인이 필요합니다.", palette: palette)
                    Spacer()
                    DBPButton("브라우저에서 Tailscale 로그인", kind: .primary, palette: palette,
                              identifier: "pairing.login", action: actions.loginTailscale)
                } else {
                    DBPCaption(text: "상태: \(dbpNodeStatus(snapshot, palette: palette).title)", palette: palette)
                    Spacer()
                }
            }
        }
    }
}

struct SwiftalPairingQRSection: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let snapshot = state.snapshot
        let ready = state.extras.nodeReady
        return DBPSection("새 iPhone · iPad 페어링", palette: palette) {
            if let key = state.qrKey {
                VStack(alignment: .center, spacing: 10) {
                    ImageView(textureKey: key, contentMode: .fit, cornerRadius: 4)
                        .frame(width: 200, height: 200)
                        .padding(12)
                        .background(.white, cornerRadius: 12)
                    DBPCaption(
                        text: snapshot.offerCarriesAuthKey
                            ? "1회용 Tailscale 인증 키가 포함된 QR입니다. 기기의 Design Studio 앱에서 QR 스캔으로만 읽으세요."
                            : "iPhone/iPad의 Design Studio 앱에서 'QR 스캔'으로 읽거나 링크를 여세요.",
                        palette: palette
                    )
                    if let expires = snapshot.offerExpiresAt {
                        DBPCaption(text: "만료 시각: \(dbpTime(expires))", palette: palette)
                    }
                    HStack(spacing: 8) {
                        DBPButton("새 페어링 코드", enabled: ready, palette: palette,
                                  identifier: "pairing.newOffer", action: actions.newOffer)
                        if !snapshot.offerCarriesAuthKey {
                            DBPButton(state.copiedLink ? "링크 복사됨" : "링크 복사", palette: palette,
                                      identifier: "pairing.copyLink", action: actions.copyLink)
                        }
                        Spacer()
                        DBPButton("QR 닫기", kind: .destructive, palette: palette,
                                  identifier: "pairing.closeOffer", action: actions.closeOffer)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    DBPCaption(
                        text: ready
                            ? "QR을 열어 iPhone·iPad의 Design Studio 앱에서 스캔하세요."
                            : "Tailscale 노드가 연결되면 페어링 QR을 열 수 있습니다.",
                        palette: palette
                    )
                    DBPButton("페어링 QR 열기", kind: .primary, enabled: ready, palette: palette,
                              identifier: "pairing.openOffer", action: actions.openOffer)
                }
            }
        }
    }
}

struct SwiftalPairingDevicesSection: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let devices = state.snapshot.pairedDevices
        let actions = self.actions
        return DBPSection("페어링된 기기 (\(devices.count))", palette: palette) {
            if devices.isEmpty {
                DBPCaption(text: "아직 페어링된 기기가 없습니다.", palette: palette)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<devices.count) { index in
                    let device = devices[index]
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.deviceName, lineLimit: 1)
                                .font(FontSpec(size: 13, weight: .medium))
                                .foregroundColor(palette.text)
                            DBPCaption(
                                text: "\(device.nodeName) · \(device.pairedAt.formatted(date: .abbreviated, time: .shortened))",
                                palette: palette
                            )
                        }
                        Spacer()
                        DBPButton("연결 해제", kind: .destructive, palette: palette,
                                  identifier: "pairing.remove.\(index)", action: { actions.removePeer(device.stableID) })
                    }
                }
            }
        }
    }
}

struct SwiftalPairingRemoteSection: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let ready = state.extras.nodeReady
        let actions = self.actions
        return DBPSection("외출 중 페어링 승인", palette: palette) {
            if let status = state.snapshot.remotePairing {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        DBPBadge(
                            title: status.remoteApprovalEnabled ? "원격 승인 켜짐" : "원격 승인 꺼짐",
                            tint: status.remoteApprovalEnabled ? palette.success : palette.muted
                        )
                        if !status.remoteApprovalEnabled && !status.approverPinned {
                            DBPCaption(text: "승인 기기가 없어 원격 요청은 모두 거부됩니다.", palette: palette)
                        }
                    }
                    if let name = status.approverName, let fingerprint = status.approverFingerprint {
                        DBPCaption(text: "승인 기기: \(name) · 지문 \(fingerprint)", palette: palette)
                    }
                    HStack(spacing: 8) {
                        if status.remoteApprovalEnabled {
                            DBPButton("원격 승인 끄기", palette: palette, identifier: "pairing.remote.off",
                                      action: { actions.disableRemote(false) })
                            DBPButton("승인 기기 지우기", kind: .destructive, palette: palette,
                                      identifier: "pairing.remote.forget", action: { actions.disableRemote(true) })
                        } else {
                            DBPButton("원격 페어링 설정", kind: .primary, palette: palette,
                                      identifier: "pairing.remote.setup", action: actions.openApproverPicker)
                            if status.approverPinned {
                                DBPButton("승인 기기 지우기", kind: .destructive, palette: palette,
                                          identifier: "pairing.remote.forget", action: { actions.disableRemote(true) })
                            }
                        }
                        Spacer()
                    }
                    if state.showApproverPicker && !status.remoteApprovalEnabled {
                        approverPicker(palette: palette, actions: actions)
                    }
                    if status.remoteApprovalEnabled {
                        windowRows(status: status, palette: palette, ready: ready, actions: actions)
                    }
                    if let request = status.request {
                        requestRows(request: request, palette: palette, actions: actions)
                    }
                }
            } else {
                DBPCaption(text: "허브가 시작되면 원격 페어링 승인을 설정할 수 있습니다.", palette: palette)
            }
        }
    }

    @ViewBuilder
    private func approverPicker(palette: DBPPalette, actions: SwiftalPairingActions) -> some SwiftalView {
        let candidates = state.extras.approverCandidates
        VStack(alignment: .leading, spacing: 8) {
            Text("승인 기기 고르기")
                .font(FontSpec(size: 12, weight: .semibold))
                .foregroundColor(palette.text)
            if let error = state.extras.approverLookupError {
                DBPCaption(text: error, palette: palette, tint: palette.warning)
            }
            ForEach(0..<candidates.count) { index in
                let device = candidates[index]
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name, lineLimit: 1)
                            .font(FontSpec(size: 12))
                            .foregroundColor(palette.text)
                        Text("지문 \(device.fingerprint)")
                            .font(FontSpec(size: 11, monospaced: true))
                            .foregroundColor(palette.muted)
                    }
                    Spacer()
                    DBPButton("이 기기로 켜기", palette: palette, identifier: "pairing.remote.enable.\(index)",
                              action: { actions.enableApprover(device.id) })
                }
            }
            HStack(spacing: 8) {
                DBPButton("다시 불러오기", palette: palette, identifier: "pairing.remote.reload", action: actions.reloadApprovers)
                DBPButton("닫기", palette: palette, identifier: "pairing.remote.closePicker", action: actions.closeApproverPicker)
                Spacer()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.raised, cornerRadius: 8)
    }

    @ViewBuilder
    private func windowRows(
        status: RemotePairPublicStatus, palette: DBPPalette, ready: Bool, actions: SwiftalPairingActions
    ) -> some SwiftalView {
        if let window = status.window {
            VStack(alignment: .leading, spacing: 6) {
                DBPCaption(
                    text: "요청 창 열림 · \(dbpTime(window.expiresAt))까지 · 요청 \(window.requestCount)/\(RemotePairConstants.maxRequestsPerWindow)건",
                    palette: palette
                )
                HStack(spacing: 8) {
                    DBPButton("요청 링크 복사", palette: palette, identifier: "pairing.remote.copyRequest",
                              action: { actions.copyRequestLink(window.requestLink) })
                    DBPButton("요청 취소", kind: .destructive, palette: palette, identifier: "pairing.remote.cancelWindow",
                              action: actions.cancelRemoteRequest)
                    Spacer()
                }
            }
        } else {
            DBPButton("원격 페어링 요청 창 열기 (10분)", enabled: ready, palette: palette,
                      identifier: "pairing.remote.openWindow", action: actions.openRequestWindow)
        }
    }

    @ViewBuilder
    private func requestRows(
        request: RemotePairPublicStatus.Request, palette: DBPPalette, actions: SwiftalPairingActions
    ) -> some SwiftalView {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(request.deviceName, lineLimit: 1)
                    .font(FontSpec(size: 13, weight: .medium))
                    .foregroundColor(palette.text)
                Spacer()
                DBPCaption(text: SwiftalPairingText.stateText(request.state), palette: palette)
            }
            DBPCaption(text: "\(request.nodeName) · \(request.loginName)", palette: palette)
            if ["awaiting_consent", "approved", "claimed"].contains(request.state) {
                DBPButton("요청 취소", kind: .destructive, palette: palette, identifier: "pairing.remote.cancelRequest",
                          action: actions.cancelRemoteRequest)
            }
        }
    }
}

struct SwiftalPairingRecoverySection: SwiftalView {
    static let validityOptions = [7, 30, 90]

    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    var body: some SwiftalView {
        let palette = state.palette
        let ready = state.extras.nodeReady
        let recovery = state.snapshot.recoveryKit
        let actions = self.actions
        let present = recovery?.present ?? false
        return DBPSection("복구 키트", palette: palette) {
            VStack(alignment: .leading, spacing: 10) {
                if let recovery, recovery.present, let until = recovery.validUntil {
                    DBPCaption(
                        text: "복구 코드 \(recovery.remainingCodes)개 · \(until.formatted(date: .numeric, time: .omitted))까지 유효",
                        palette: palette
                    )
                } else {
                    DBPCaption(text: "복구 키트 없음", palette: palette)
                }
                if let locked = recovery?.lockedUntil {
                    DBPCaption(text: "복구 시도가 많아 \(dbpTime(locked))까지 복구 경로를 닫았습니다.",
                               palette: palette, tint: palette.warning)
                }
                HStack(spacing: 6) {
                    DBPCaption(text: "유효 기간", palette: palette)
                    ForEach(0..<Self.validityOptions.count) { index in
                        let days = Self.validityOptions[index]
                        DBPChip(title: "\(days)일", selected: state.kitDays == days, dot: nil, palette: palette,
                                action: { actions.setKitDays(days) })
                    }
                    Spacer()
                }
                HStack(spacing: 8) {
                    DBPButton(present ? "복구 키트 다시 만들기" : "복구 키트 생성", kind: .primary, enabled: ready, palette: palette,
                              identifier: "pairing.kit.create", action: actions.createKit)
                    if present {
                        DBPButton("복구 키트 지우기", kind: .destructive, palette: palette,
                                  identifier: "pairing.kit.delete", action: actions.deleteKit)
                    }
                    Spacer()
                }
                DBPCaption(text: "복구 코드를 쓰면 이 Mac에 페어링된 다른 기기와 원격 승인 기기가 모두 해제됩니다.", palette: palette)
                if let kit = state.extras.freshKit {
                    freshKitCard(kit, palette: palette, actions: actions)
                }
                if let message = state.extras.message {
                    DBPCaption(text: message, palette: palette)
                }
            }
        }
    }

    @ViewBuilder
    private func freshKitCard(
        _ kit: SwiftalPairingExtras.FreshKit, palette: DBPPalette, actions: SwiftalPairingActions
    ) -> some SwiftalView {
        VStack(alignment: .leading, spacing: 10) {
            Text("복구 키트를 만들었습니다")
                .font(FontSpec(size: 13, weight: .semibold))
                .foregroundColor(palette.text)
            DBPCaption(
                text: "복구 코드는 지금만 표시됩니다. 종이에 적어 iPhone과 따로 보관하세요.",
                palette: palette, tint: palette.warning
            )
            DBPCaption(text: "Mac 주소: \(kit.host) · \(kit.validUntil.formatted(date: .long, time: .omitted))까지 유효", palette: palette)
            ForEach(0..<kit.codes.count) { index in
                HStack(spacing: 12) {
                    if index < kit.qrKeys.count {
                        ImageView(textureKey: kit.qrKeys[index], contentMode: .fit)
                            .frame(width: 96, height: 96)
                            .padding(6)
                            .background(.white, cornerRadius: 8)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        DBPCaption(text: "코드 \(index + 1)", palette: palette)
                        Text(RecoveryCodeFormat.grouped(kit.codes[index]))
                            .font(FontSpec(size: 15, weight: .bold, monospaced: true))
                            .foregroundColor(palette.text)
                    }
                    Spacer()
                }
            }
            HStack {
                Spacer()
                DBPButton("적어 두었습니다", kind: .primary, palette: palette, identifier: "pairing.kit.dismiss",
                          action: actions.dismissKit)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.raised, cornerRadius: 8)
    }
}

/// Root of the pairing sheet: fixed Hub header above a scrolling stack of sections.
struct SwiftalPairingRootView: SwiftalView {
    let state: SwiftalPairingState
    let actions: SwiftalPairingActions

    init(state: SwiftalPairingState, actions: SwiftalPairingActions = .none) {
        self.state = state
        self.actions = actions
    }

    var body: some SwiftalView {
        let palette = state.palette
        let snapshot = state.snapshot
        return VStack(spacing: 0) {
            SwiftalPairingHeaderView(state: state, actions: actions)
            DBPDivider(color: palette.border)
            ScrollView(.vertical, id: "pairing.scroll") {
                VStack(alignment: .leading, spacing: 14) {
                    if !snapshot.pendingApprovals.isEmpty {
                        SwiftalPairingApprovalsSection(state: state, actions: actions)
                    }
                    SwiftalPairingNodeSection(state: state, actions: actions)
                    SwiftalPairingQRSection(state: state, actions: actions)
                    SwiftalPairingDevicesSection(state: state, actions: actions)
                    SwiftalPairingRemoteSection(state: state, actions: actions)
                    SwiftalPairingRecoverySection(state: state, actions: actions)
                    if let error = snapshot.lastError {
                        Text(error)
                            .font(FontSpec(size: 12))
                            .foregroundColor(palette.danger)
                    }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.ground)
    }
}

// MARK: - Sheet controller

@MainActor
private final class PairingSheetWindow: NSWindow {
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Modal pairing sheet: Hub status, one-time QR, approvals, paired devices, remote pairing and recovery kit,
/// rendered by Swiftal on the shared Metal context inside a plain AppKit sheet window.
@MainActor
final class SwiftalPairingSheetController: NSWindowController {
    static let qrPixelSize = 400

    private let store: StudioAppStore
    private let bridge: StudioViewStateBridge
    private let signal: Signal<SwiftalPairingState>
    private var state: SwiftalPairingState {
        didSet { if state != oldValue { signal.value = state } }
    }

    private(set) var hostView: SwiftalHostView?
    private(set) var qrTextureKey: TextureKey?
    /// Texture names are per controller: the registry is shared by every host on the Metal context, and a lower
    /// revision under a reused name would be ignored.
    private let textureNamespace = UUID().uuidString
    private weak var parentWindow: NSWindow?
    private var isPresented = false
    private var qrRevision: UInt64 = 0
    private var qrSource: String?
    private var kitRevision: UInt64 = 0
    private var kitSource: [String] = []
    private var kitKeys: [TextureKey] = []

    /// Pasteboard writes go through here so tests can observe them without touching the real pasteboard.
    var copyToPasteboard: (String) -> Void = { value in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        let initial = SwiftalPairingState.initial(bridge.pairing)
        self.state = initial
        self.signal = Signal(initial)

        let window = PairingSheetWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "기기 페어링"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 480)
        super.init(window: window)
        window.onCancel = { [weak self] in self?.dismiss() }

        let root = DBPAppearanceView()
        root.onAppearanceChange = { [weak self] appearance in self?.applyPalette(DBPPalette.resolve(for: appearance)) }
        let palette = DBPPalette.resolve(for: root.effectiveAppearance)
        state.palette = palette
        let signal = self.signal
        let actions = makeActions()
        hostView = DBPHost.make(clearColor: palette.ground) {
            SwiftalPairingRootView(state: signal.value, actions: actions)
        }
        if let hostView {
            hostView.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(hostView)
            NSLayoutConstraint.activate([
                hostView.topAnchor.constraint(equalTo: root.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ])
        }
        window.contentView = root
        update(bridge.pairing)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Public API

    /// Shows the sheet on `parentWindow` (no-op when it is already presented).
    func present(on parentWindow: NSWindow) {
        guard let window, !isPresented else { return }
        self.parentWindow = parentWindow
        isPresented = true
        update(bridge.pairing)
        refreshExtras()
        observeLiveExtras()
        parentWindow.beginSheet(window) { [weak self] _ in
            Task { @MainActor in self?.sheetEnded() }
        }
    }

    /// Ends the sheet and clears `store.showPairingSheet`.
    func dismiss() {
        if let window, let parentWindow, isPresented {
            parentWindow.endSheet(window)
        } else {
            sheetEnded()
        }
    }

    /// Applies a new pairing snapshot; (re)generates and uploads the QR texture when the offer changed.
    func update(_ snapshot: PairingSnapshot) {
        updateQR(for: snapshot)
        var next = state
        next.snapshot = snapshot
        next.qrKey = qrTextureKey
        if snapshot.offerURI != state.snapshot.offerURI { next.copiedLink = false }
        next.extras = mergedExtras(from: next.extras)
        state = next
    }

    // MARK: QR textures

    private func updateQR(for snapshot: PairingSnapshot) {
        guard snapshot.offerURI != qrSource || (snapshot.offerURI != nil && qrTextureKey == nil) else { return }
        qrSource = snapshot.offerURI
        guard let uri = snapshot.offerURI,
              let image = QRCodeImageGenerator.generate(from: uri, size: Self.qrPixelSize) else {
            if let key = qrTextureKey { hostView?.textures.remove(key) }
            qrTextureKey = nil
            return
        }
        qrRevision += 1
        let key = TextureKey("pairing.qr.\(textureNamespace)", revision: qrRevision)
        if (try? hostView?.registerTexture(image, for: key)) != nil {
            qrTextureKey = key
        } else {
            qrTextureKey = hostView == nil ? key : nil
        }
    }

    private func registerKitTextures(for kit: SwiftalPairingExtras.FreshKit?) -> [TextureKey] {
        guard let kit else {
            kitSource = []
            kitKeys = []
            return []
        }
        guard kit.codes != kitSource else { return kitKeys }
        kitSource = kit.codes
        kitKeys = kit.codes.enumerated().compactMap { index, code in
            let payload = RecoveryKitPayload(host: kit.host, code: code, hostStableID: kit.hostStableID)
            guard let image = QRCodeImageGenerator.generate(from: payload.qrString, size: 240) else { return nil }
            kitRevision += 1
            let key = TextureKey("pairing.kit.\(textureNamespace).\(index)", revision: kitRevision)
            return (try? hostView?.registerTexture(image, for: key)) != nil ? key : nil
        }
        return kitKeys
    }

    // MARK: Live extras (state that is not part of `PairingSnapshot`)

    private func computeExtras() -> SwiftalPairingExtras {
        guard let hub = store.macHub else { return .empty }
        let remote = hub.remotePairing
        var loginURL: URL?
        if case let .needsLogin(url) = hub.nodeSnapshot.state { loginURL = url }
        let kit = remote.freshKit.map {
            SwiftalPairingExtras.FreshKit(
                host: $0.host, hostStableID: $0.hostStableID, validUntil: $0.validUntil, codes: $0.codes, qrKeys: []
            )
        }
        return SwiftalPairingExtras(
            needsLoginURL: loginURL,
            nodeReady: hub.isNodeReadyForPairing,
            message: remote.message,
            approverCandidates: remote.approverCandidates.map {
                .init(id: $0.id, name: $0.deviceName, fingerprint: $0.shortFingerprint)
            },
            approverLookupError: remote.approverLookupError,
            freshKit: kit
        )
    }

    private func mergedExtras(from current: SwiftalPairingExtras) -> SwiftalPairingExtras {
        var extras = computeExtras()
        let kit = extras.freshKit
        extras.freshKit?.qrKeys = registerKitTextures(for: kit)
        return extras
    }

    private func refreshExtras() {
        var next = state
        next.extras = mergedExtras(from: next.extras)
        state = next
    }

    private func observeLiveExtras() {
        withObservationTracking {
            _ = computeExtras()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isPresented else { return }
                self.refreshExtras()
                self.observeLiveExtras()
            }
        }
    }

    // MARK: Appearance / lifecycle

    private func applyPalette(_ palette: DBPPalette) {
        guard palette != state.palette else { return }
        state.palette = palette
        hostView?.updateClearColor(palette.ground)
    }

    private func sheetEnded() {
        isPresented = false
        parentWindow = nil
        window?.orderOut(nil)
        if store.showPairingSheet { store.showPairingSheet = false }
    }

    // MARK: Actions

    private var hub: MacStudioHub? { store.macHub }

    private func makeActions() -> SwiftalPairingActions {
        SwiftalPairingActions(
            close: { [weak self] in dbpOnMain { self?.dismiss() } },
            setHubEnabled: { [weak self] enabled in dbpOnMain { self?.setHub(enabled: enabled) } },
            loginTailscale: { [weak self] in
                dbpOnMain { if let url = self?.state.extras.needsLoginURL { NSWorkspace.shared.open(url) } }
            },
            logoutTailscale: { [weak self] in dbpOnMain { self?.run { await $0.logOutTailnet() } } },
            openOffer: { [weak self] in dbpOnMain { self?.run { await $0.openKeylessOffer() } } },
            newOffer: { [weak self] in
                dbpOnMain {
                    self?.run {
                        await $0.closeOffer()
                        await $0.openKeylessOffer()
                    }
                }
            },
            closeOffer: { [weak self] in dbpOnMain { self?.run { await $0.closeOffer() } } },
            copyLink: { [weak self] in dbpOnMain { self?.copyOfferLink() } },
            decide: { [weak self] id, approve in dbpOnMain { self?.run { await $0.approvePairing(id, approve: approve) } } },
            removePeer: { [weak self] stableID in dbpOnMain { self?.run { await $0.removePairedPeer(stableID: stableID) } } },
            openApproverPicker: { [weak self] in dbpOnMain { self?.openApproverPicker() } },
            closeApproverPicker: { [weak self] in dbpOnMain { self?.state.showApproverPicker = false } },
            reloadApprovers: { [weak self] in dbpOnMain { self?.runRemote { await $0.loadApproverCandidates() } } },
            enableApprover: { [weak self] id in dbpOnMain { self?.enableApprover(id: id) } },
            disableRemote: { [weak self] forget in
                dbpOnMain { self?.runRemote { await $0.disableRemoteApproval(forgetApprover: forget) } }
            },
            openRequestWindow: { [weak self] in dbpOnMain { self?.runRemote { await $0.openRequestWindow() } } },
            cancelRemoteRequest: { [weak self] in dbpOnMain { self?.runRemote { await $0.cancelRemoteRequest() } } },
            copyRequestLink: { [weak self] link in dbpOnMain { self?.copyToPasteboard(link) } },
            setKitDays: { [weak self] days in dbpOnMain { self?.state.kitDays = days } },
            createKit: { [weak self] in
                dbpOnMain {
                    guard let self else { return }
                    let days = self.state.kitDays
                    self.runRemote { await $0.createRecoveryKit(days: days) }
                }
            },
            deleteKit: { [weak self] in dbpOnMain { self?.runRemote { await $0.deleteRecoveryKit() } } },
            dismissKit: { [weak self] in dbpOnMain { self?.remoteController?.dismissFreshKit() } }
        )
    }

    private var remoteController: MacRemotePairingController? { store.macHub?.remotePairing }

    private func run(_ operation: @escaping @MainActor (MacStudioHub) async -> Void) {
        guard let hub else { return }
        Task { await operation(hub) }
    }

    private func runRemote(_ operation: @escaping @MainActor (MacRemotePairingController) async -> Void) {
        guard let remote = remoteController else { return }
        Task { await operation(remote) }
    }

    private func setHub(enabled: Bool) {
        guard let hub else { return }
        let store = store
        Task {
            if enabled { await hub.start() } else { await hub.stop() }
            store.hubModeEnabled = enabled
        }
    }

    func copyOfferLink() {
        guard let uri = state.snapshot.offerURI, !state.snapshot.offerCarriesAuthKey else { return }
        copyToPasteboard(uri)
        state.copiedLink = true
    }

    private func openApproverPicker() {
        state.showApproverPicker = true
        runRemote { await $0.loadApproverCandidates() }
    }

    private func enableApprover(id: String) {
        guard let remote = remoteController,
              let device = remote.approverCandidates.first(where: { $0.id == id }) else { return }
        state.showApproverPicker = false
        Task { await remote.enableRemoteApproval(with: device) }
    }
}
#endif
