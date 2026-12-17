#if os(macOS)
import AppKit
#if canImport(SwiftalPreview)
import SwiftalPreview
import UniformTypeIdentifiers
#endif

@MainActor
final class NativePreviewStage: NSViewController {
    private let projectDirectory: String

    static func supports(projectDirectory: String) -> Bool {
        #if canImport(SwiftalPreview)
        var directory: ObjCBool = false
        return projectDirectory.hasPrefix("/")
            && FileManager.default.fileExists(atPath: projectDirectory, isDirectory: &directory)
            && directory.boolValue
        #else
        return false
        #endif
    }

    static func isConfigured(projectDirectory: String) -> Bool {
        #if canImport(SwiftalPreview)
        return supports(projectDirectory: projectDirectory) && StudioPreviewService.isConfigured(projectDirectory)
        #else
        return false
        #endif
    }

    init(projectDirectory: String) {
        self.projectDirectory = projectDirectory
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.setAccessibilityIdentifier("studio.nativePreview")
        #if canImport(SwiftalPreview)
        guard Self.supports(projectDirectory: projectDirectory) else { return }
        let configured = Self.isConfigured(projectDirectory: projectDirectory)
        codeMenu.controlSize = .small
        codeMenu.addItem(withTitle: "코드 열기")
        func add(_ title: String, _ action: Selector) {
            codeMenu.menu?.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if configured {
            add("프로젝트 갱신…", #selector(refresh))
            codeMenu.menu?.addItem(.separator())
        }
        add("Swift 파일…", #selector(openFile))
        add("HTTPS…", #selector(openURL))
        codeMenu.menu?.addItem(.separator())
        add("이 Mac에서 보내기 (XPC)…", #selector(shareOnMac))
        add("이 Mac에서 받기 (XPC)…", #selector(receiveOnMac))
        codeMenu.menu?.addItem(.separator())
        add("직접 받기…", #selector(receiveFile))
        add("직접 보내기…", #selector(shareFile))
        codeMenu.menu?.addItem(.separator())
        add("전달용 텍스트 만들기…", #selector(exportText))
        add("전달용 텍스트 받기…", #selector(importText))
        liveMenu.controlSize = .small
        liveMenu.autoenablesItems = false
        liveMenu.addItem(withTitle: "실시간 뷰")
        shareItem.target = self
        shareItem.isEnabled = false
        shareItem.toolTip = "앱 시연에서 Swiftal 뷰를 연 후 공유하세요."
        liveMenu.menu?.addItem(shareItem)
        liveMenu.menu?.addItem(withTitle: "실시간 뷰 연결…", action: #selector(connectLive), keyEquivalent: "").target = self
        status.lineBreakMode = .byTruncatingTail
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        cancelButton.isHidden = true
        detailsButton.isHidden = true
        let bar = NSStackView(views: [codeMenu, liveMenu, status, detailsButton, cancelButton])
        bar.alignment = .centerY
        bar.spacing = 6
        hint.stringValue = """
        ‘코드 열기’에서 Swift 파일이나 HTTPS 주소를 열거나
        이 Mac 안에서 또는 다른 기기와 Swift 소스를 주고받을 수 있습니다.
        다른 Mac의 앱 화면을 조작하려면 ‘실시간 뷰’에서 연결하세요.

        import AppKit
        import Swiftal
        @MainActor func makePreview() throws -> NSViewController

        \(Self.warning)
        """
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        hint.isSelectable = true
        for element in [bar, canvas] as [NSView] {
            element.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(element)
        }
        hint.translatesAutoresizingMaskIntoConstraints = false
        canvas.addSubview(hint)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            bar.heightAnchor.constraint(equalToConstant: 34),
            canvas.topAnchor.constraint(equalTo: bar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hint.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: canvas.widthAnchor, constant: -24),
            hint.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        ])
        if configured { loadProject(refresh: false) }
        #endif
    }

    #if canImport(SwiftalPreview)
    private static let serviceName = "dev.oozoofrog.DesignWorkbenchStudio.PreviewExchange"
    private static let warning = "코드는 Design Studio와 같은 권한으로 파일과 네트워크에 접근할 수 있습니다. 신뢰하는 코드만 실행하세요."
    private let canvas = NSView()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let codeMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let liveMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let shareItem = NSMenuItem(title: "실시간 뷰 공유…", action: #selector(shareLive), keyEquivalent: "")
    private var liveSession: PreviewLiveSession?
    private var localPreview: NSViewController?
    private var sharing: NSAlert?
    private var activeShare: UUID?
    private lazy var cancelButton = NSButton(title: "취소", target: self, action: #selector(cancel))
    private lazy var detailsButton = NSButton(title: "오류 보기", target: self, action: #selector(showError))
    private var work: Task<Void, Never>?
    private var failure: String?

    isolated deinit {
        work?.cancel()
        liveSession?.stop()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        cancel()
    }

    @objc private func refresh() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "로컬 프로젝트를 빌드하고 실행할까요?"
        alert.informativeText = "\(projectDirectory)\n\n등록된 프로젝트의 Swift 소스만 컴파일합니다. \(Self.warning)"
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "빌드 및 실행")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        loadProject(refresh: true)
    }

    private func loadProject(refresh: Bool) {
        let directory = projectDirectory
        start(refresh ? "프로젝트 빌드 중…" : "승인한 시연 불러오는 중…") {
            try await StudioPreviewService.load(directory, refresh: refresh)
        }
    }

    private func chooseFile(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.swiftSource]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    @objc private func openFile() {
        guard let file = chooseFile(prompt: "소스 확인") else { return }
        start("Swift 파일 시연 준비 중…") {
            let source = try await NativePreviewSource.read(file: file)
            return try await Self.review(source, origin: file.path)
        }
    }

    @objc private func openURL() {
        let alert = NSAlert()
        alert.messageText = "Swift 소스 열기"
        alert.informativeText = "리디렉션 없는 HTTPS 주소에서 최대 1 MiB까지 내려받습니다. 실행 전에 소스를 확인할 수 있습니다."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        field.placeholderString = "https://…/Preview.swift"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "소스 확인")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let address = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        start("HTTPS 소스 시연 준비 중…") {
            let source = try await NativePreviewSource.download(address)
            return try await Self.review(source, origin: address)
        }
    }

    @objc private func exportText() {
        start("전달용 텍스트 만드는 중…") {
            try await PreviewTextExchange.exportSource()
            return nil
        }
    }

    @objc private func importText() {
        start("전달용 텍스트 확인 중…") {
            guard let source = try PreviewTextExchange.importSource() else { return nil }
            return try await Self.review(source, origin: "전달용 텍스트")
        }
    }

    @objc private func shareOnMac() {
        guard let file = chooseFile(prompt: "이 Mac에서 보낼 소스 확인") else { return }
        start("이 Mac에서 보내는 중…") { [weak self] in
            let source = try await NativePreviewSource.read(file: file)
            guard try Self.confirm(source, origin: file.path, action: .shareOnMac),
                  let window = self?.view.window else { return nil }
            let key = try await PreviewXPC.share(source: source, serviceName: Self.serviceName)
            try Task.checkCancellation()
            let alert = NSAlert()
            alert.messageText = "이 Mac에서 받을 일회용 키"
            alert.informativeText = "아래 키를 복사해 2분 안에 ‘이 Mac에서 받기 (XPC)’에 입력하세요. 한 번 받으면 원문이 서비스에서 삭제됩니다. 이 창을 닫아도 키는 만료 전까지 사용할 수 있습니다."
            alert.accessoryView = Self.keyLabel(key)
            alert.addButton(withTitle: "닫기")
            self?.sharing = alert
            let expiry = Task { @MainActor [weak alert] in
                try await Task.sleep(for: .seconds(120))
                guard let sheet = alert?.window else { return }
                sheet.sheetParent?.endSheet(sheet)
            }
            defer { expiry.cancel() }
            _ = await alert.beginSheetModal(for: window)
            return nil
        }
    }

    @objc private func receiveOnMac() {
        let alert = NSAlert()
        alert.messageText = "이 Mac에서 Swift 소스 받기"
        alert.informativeText = "일회용 키로 이 Mac의 XPC 서비스에서 원문을 한 번 받습니다. 실행을 취소해도 같은 키를 다시 쓸 수 없습니다."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        field.placeholderString = "이 Mac에서 발급한 일회용 키"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "소스 받기")
        alert.addButton(withTitle: "취소")
        while alert.runModal() == .alertFirstButtonReturn {
            guard let key = Self.transferKey(field) else {
                alert.informativeText = "일회용 키를 확인해 주세요."
                continue
            }
            start("이 Mac에서 받는 중…") {
                let source = try await PreviewXPC.receive(key: key, serviceName: Self.serviceName)
                return try await Self.review(source, origin: "이 Mac의 XPC 서비스")
            }
            break
        }
    }

    private static func keyLabel(_ key: String) -> NSTextField {
        let field = NSTextField(labelWithString: key)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        field.isSelectable = true
        field.sizeToFit()
        return field
    }

    private static func transferKey(_ field: NSSecureTextField) -> String? {
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.utf8.count == 44, Data(base64Encoded: key)?.count == 32 else { return nil }
        field.stringValue = ""
        return key
    }

    @objc private func shareLive() {
        guard work == nil, let localPreview, children.first === localPreview,
              let root = localPreview.viewIfLoaded, root.window != nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "지금 보이는 Swiftal 뷰의 조작을 허용할까요?"
        alert.informativeText = """
        초대 키로 연결한 상대방은 이 시연의 Swiftal 뷰 한 개와 이후 화면 변화를 봅니다. 상대방의 클릭과 스크롤은 이 Mac에서 실행 중인 앱에 그대로 적용됩니다.

        민감한 정보가 보이지 않는지 확인하고 신뢰하는 사람에게만 키를 알려 주세요. 연결 대기는 2분, 공유는 연결 후 최대 15분입니다. 상단의 ‘공유 중지’로 언제든 종료할 수 있습니다.
        """
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "화면 공유 및 조작 허용")
        guard alert.runModal() == .alertSecondButtonReturn, root.window != nil,
              children.first === localPreview, work == nil else { return }
        let session = PreviewLiveSession()
        liveSession = session
        start("실시간 뷰 공유 준비 중…", completion: "뷰 공유가 끝났습니다.") { [weak self, session] in
            try await session.share(root: root, onReady: { [weak self, weak session] port, key in
                guard let self, let session, liveSession === session else { return }
                showConnection(port: port, key: key)
            }, onConnect: { [weak self, weak session] in
                guard let self, let session, liveSession === session else { return }
                dismissInvitation()
                setLiveStatus("실시간 공유 중 · 상대방이 조작할 수 있습니다", stopTitle: "공유 중지")
            })
            return nil
        }
    }

    @objc private func connectLive() {
        guard work == nil, let (host, port, key) = promptConnection(live: true),
              view.window != nil, work == nil else { return }
        let session = PreviewLiveSession()
        liveSession = session
        start("실시간 뷰 연결 중…", completion: "실시간 뷰 연결이 끝났습니다.") { [weak self, session] in
            try await session.connect(host: host, port: port, key: key) { [weak self, weak session] remote in
                guard let self, let session, liveSession === session else { return }
                setLiveStatus("원격 조작 중 · \(host)", stopTitle: "연결 끊기")
                mount(remote)
            }
            return nil
        }
    }

    private func setLiveStatus(_ message: String, stopTitle: String) {
        status.stringValue = message
        status.textColor = .systemRed
        status.font = .systemFont(ofSize: 12, weight: .semibold)
        cancelButton.title = stopTitle
        cancelButton.hasDestructiveAction = true
    }

    @objc private func shareFile() {
        guard let file = chooseFile(prompt: "보낼 소스 확인") else { return }
        let id = UUID()
        activeShare = id
        start("직접 보내기 준비 중…", completion: "Swift 파일 1개를 전송했습니다.") { [weak self] in
            let source = try await NativePreviewSource.read(file: file)
            guard try Self.confirm(source, origin: file.path, action: .shareDirectly),
                  self?.view.window != nil else { throw CancellationError() }
            try await PreviewTransfer.share(source: source) { [weak self] port, key in
                guard self?.activeShare == id else { return }
                self?.showConnection(port: port, key: key)
            }
            return nil
        }
    }

    private func showConnection(port: UInt16, key: String) {
        guard let window = view.window, work != nil else { cancel(); return }
        let alert = NSAlert()
        let live = liveSession != nil
        alert.messageText = live ? "실시간 뷰 공유 대기 중" : "직접 연결 대기 중"
        alert.informativeText = """
        받는 사람이 네트워크에서 접속할 수 있는 이 Mac의 주소를 별도로 알려 주세요. 포트와 일회용 키는 받는 사람에게만 안전하게 전달하세요.

        첫 연결 또는 2분 후 대기가 끝납니다.
        """
        let portField = NSTextField(labelWithString: String(port))
        portField.isSelectable = true
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "포트"), portField],
            [NSTextField(labelWithString: live ? "초대 키" : "일회용 키"), Self.keyLabel(key)]
        ])
        grid.setFrameSize(grid.fittingSize)
        if live, let qr = PreviewInvitationView(port: port, key: key) {
            alert.informativeText = "iPhone에서 실시간 뷰를 열어 QR 코드를 스캔하세요. 같은 네트워크에서 접속할 수 있는 Mac 주소를 선택하세요. 초대는 첫 연결 또는 2분 후 만료됩니다."
            let size = grid.fittingSize
            let panel = NSView(frame: .init(x: 0, y: 0, width: max(qr.frame.width, size.width), height: qr.frame.height + 10 + size.height))
            qr.frame.origin = .init(x: floor((panel.frame.width - qr.frame.width) / 2), y: size.height + 10)
            grid.frame.origin = .init(x: floor((panel.frame.width - size.width) / 2), y: 0)
            panel.addSubview(grid)
            panel.addSubview(qr)
            alert.accessoryView = panel
        } else {
            alert.accessoryView = grid
        }
        alert.addButton(withTitle: live ? "공유 중지" : "전송 취소")
        sharing = alert
        alert.beginSheetModal(for: window) { [weak self, weak alert] _ in
            guard let self, let alert, sharing === alert else { return }
            sharing = nil
            cancel()
        }
    }

    @objc private func receiveFile() {
        guard let (host, port, key) = promptConnection(live: false) else { return }
        start("Swift 소스 받는 중…") {
            let source = try await PreviewTransfer.receive(host: host, port: port, key: key)
            return try await Self.review(source, origin: "\(host) · 포트 \(port)")
        }
    }

    private func promptConnection(live: Bool) -> (String, UInt16, String)? {
        let alert = NSAlert()
        alert.messageText = live ? "실시간 뷰 연결" : "Swift 소스 직접 받기"
        let notice = live
            ? "최대 15분간 상대방이 공유한 Swiftal 뷰에 연결합니다. 이 화면에서 클릭하거나 스크롤하면 상대방의 Mac에서 앱이 실제로 동작합니다."
            : "보낸 사람의 Mac에 직접 연결해 암호화된 Swift 파일 1개를 받습니다. 원문을 확인한 후 실행 여부를 결정하세요."
        alert.informativeText = notice
        let hostField = NSTextField()
        let portField = NSTextField()
        let keyField = NSSecureTextField()
        hostField.placeholderString = "호스트 이름 또는 IP 주소"
        portField.placeholderString = "1–65535"
        keyField.placeholderString = live ? "공유자가 알려 준 초대 키" : "보낸 사람이 알려 준 일회용 키"
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "주소"), hostField],
            [NSTextField(labelWithString: "포트"), portField],
            [NSTextField(labelWithString: live ? "초대 키" : "일회용 키"), keyField]
        ])
        grid.column(at: 1).width = 340
        grid.setFrameSize(grid.fittingSize)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = hostField
        alert.addButton(withTitle: live ? "연결" : "소스 받기")
        alert.addButton(withTitle: "취소")
        while alert.runModal() == .alertFirstButtonReturn {
            let host = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty, !host.contains(where: \.isWhitespace),
                  let port = UInt16(portField.stringValue.trimmingCharacters(in: .whitespaces)), port > 0,
                  let key = Self.transferKey(keyField) else {
                alert.informativeText = "\(notice)\n\n주소와 포트 번호, 키를 확인해 주세요."
                continue
            }
            return (host, port, key)
        }
        return nil
    }

    private enum SourceAction { case run, shareDirectly, shareOnMac }

    private static func confirm(_ source: String, origin: String, action: SourceAction) throws -> Bool {
        try Task.checkCancellation()
        let alert = NSAlert()
        alert.alertStyle = .warning
        let notice: String
        let button: String
        switch action {
        case .run:
            alert.messageText = "이 Swift 코드를 컴파일하고 실행할까요?"
            notice = warning
            button = "코드 실행"
        case .shareDirectly:
            alert.messageText = "이 Swift 소스를 직접 보낼까요?"
            notice = "포트를 열고 일회용 키를 가진 기기 한 대에 아래 원문만 암호화해 보냅니다. 프로젝트의 다른 파일은 포함되지 않습니다. 비밀 정보나 개인정보가 없는지 확인하세요."
            button = "전송 대기 시작"
        case .shareOnMac:
            alert.messageText = "이 Mac에서 Swift 소스를 보낼까요?"
            notice = "이 Mac의 XPC 서비스가 아래 원문만 메모리에 최대 2분간 보관합니다. 일회용 키를 가진 쪽에서 한 번 받을 수 있습니다. 비밀 정보나 개인정보가 없는지 확인하세요."
            button = "이 Mac에서 보내기"
        }
        alert.informativeText = "\(origin)\n\n\(notice)"
        guard let pane = textPane(source) else { throw CocoaError(.fileReadUnknown) }
        alert.accessoryView = pane
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: button)
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        try Task.checkCancellation()
        return true
    }

    private static func review(_ source: String, origin: String) async throws -> NSViewController? {
        guard try confirm(source, origin: origin, action: .run) else { return nil }
        return try await StudioPreviewService.run(source: source)
    }

    private static func textPane(_ string: String) -> NSScrollView? {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 580, height: 330)
        guard let text = scroll.documentView as? NSTextView else { return nil }
        text.isEditable = false
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = string
        return scroll
    }

    @objc private func showError() {
        guard let failure else { return }
        let alert = NSAlert()
        alert.messageText = "앱 시연 작업을 완료하지 못했습니다."
        alert.accessoryView = Self.textPane(failure)
        alert.runModal()
    }

    private func start(_ message: String, completion: String = "",
                       operation: @escaping @MainActor () async throws -> NSViewController?) {
        guard work == nil else { return }
        codeMenu.isEnabled = false
        liveMenu.isEnabled = false
        codeMenu.isHidden = liveSession != nil
        liveMenu.isHidden = liveSession != nil
        cancelButton.isHidden = false
        detailsButton.isHidden = true
        status.stringValue = message
        work = Task { @MainActor [weak self] in
            do {
                try Task.checkCancellation()
                let child = try await operation()
                try Task.checkCancellation()
                guard let self else { return }
                if let child {
                    localPreview = child
                    mount(child)
                }
                finish(message: completion)
            } catch is CancellationError {
                if !Task.isCancelled { self?.finish() }
            } catch {
                if !Task.isCancelled { self?.finish(error: error) }
            }
        }
    }

    @objc private func cancel() {
        work?.cancel()
        finish()
    }

    private func dismissInvitation() {
        if let alert = sharing {
            sharing = nil
            alert.window.sheetParent?.endSheet(alert.window)
            alert.accessoryView = nil
        }
    }

    private func finish(error: Error? = nil, message: String = "") {
        work = nil
        activeShare = nil
        dismissInvitation()
        if let session = liveSession {
            liveSession = nil
            session.stop()
            if children.first !== localPreview { mount(localPreview) }
        }
        codeMenu.isHidden = false
        liveMenu.isHidden = false
        codeMenu.isEnabled = true
        liveMenu.isEnabled = true
        shareItem.isEnabled = localPreview != nil
        cancelButton.isHidden = true
        cancelButton.title = "취소"
        cancelButton.hasDestructiveAction = false
        failure = error?.localizedDescription
        detailsButton.isHidden = error == nil
        status.stringValue = failure ?? message
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
    }

    private func mount(_ child: NSViewController?) {
        for previous in children {
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        hint.isHidden = child != nil
        guard let child else { return }
        addChild(child)
        child.view.frame = canvas.bounds
        child.view.autoresizingMask = [.width, .height]
        canvas.addSubview(child.view)
    }
    #endif
}
#endif
