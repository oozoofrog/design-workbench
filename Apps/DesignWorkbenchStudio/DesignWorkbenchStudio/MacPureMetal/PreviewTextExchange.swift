#if os(macOS) && canImport(SwiftalPreview)
import AppKit
import SwiftalPreview
import UniformTypeIdentifiers

@MainActor enum PreviewTextExchange {
    private static func area(editable: Bool) -> (NSScrollView, NSTextView) {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 530, height: 230)
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.isEditable = editable
        text.isSelectable = true
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        return (scroll, text)
    }

    static func exportSource() async throws {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.swiftSource]
        picker.prompt = "전달용 텍스트 만들기"
        guard picker.runModal() == .OK, let file = picker.url else { return }
        let source = try await NativePreviewSource.read(file: file)
        try Task.checkCancellation()
        let (body, key) = try PreviewText.encode(source: source)
        let dialog = NSAlert()
        dialog.messageText = file.lastPathComponent
        dialog.informativeText = "아래 텍스트를 복사하거나 파일로 저장하세요. 키는 받는 사람에게 별도 경로로 전하세요. 이 창을 닫으면 키는 보관되지 않습니다."
        let box = NSView(frame: .init(x: 0, y: 0, width: 530, height: 266))
        let (scroll, text) = area(editable: false)
        text.string = body
        let field = NSTextField(labelWithString: key)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        field.isSelectable = true
        field.frame = NSRect(x: 0, y: 238, width: 530, height: 22)
        field.setAccessibilityLabel("복원 키")
        box.addSubview(field)
        box.addSubview(scroll)
        dialog.accessoryView = box
        dialog.addButton(withTitle: "닫기")
        dialog.addButton(withTitle: "텍스트 저장…")
        dialog.addButton(withTitle: "본문 복사")
        while true {
            switch dialog.runModal() {
            case .alertSecondButtonReturn:
                let save = NSSavePanel()
                save.allowedContentTypes = [.plainText]
                save.nameFieldStringValue = file.lastPathComponent + ".txt"
                if save.runModal() == .OK, let url = save.url {
                    try body.write(to: url, atomically: true, encoding: .utf8)
                    dialog.messageText = "본문을 저장했습니다. 키도 따로 보관하세요."
                }
            case .alertThirdButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(body, forType: .string)
                dialog.messageText = "본문을 복사했습니다. 키도 따로 보관하세요."
            default: return
            }
        }
    }

    static func importSource() throws -> String? {
        let dialog = NSAlert()
        dialog.messageText = "전달된 뷰 복원"
        dialog.informativeText = "키를 입력하고 본문을 붙여넣거나 텍스트 파일을 여세요. 조각이 여러 개라면 줄을 나눠 모두 넣으세요. 복원한 Swift 소스를 확인한 후 실행할 수 있습니다."
        let box = NSView(frame: .init(x: 0, y: 0, width: 530, height: 270))
        let (scroll, text) = area(editable: true)
        let key = NSSecureTextField(frame: .init(x: 0, y: 238, width: 530, height: 24))
        key.placeholderString = "복원 키"
        box.addSubview(key)
        box.addSubview(scroll)
        dialog.accessoryView = box
        dialog.addButton(withTitle: "취소")
        dialog.addButton(withTitle: "원문 확인")
        dialog.addButton(withTitle: "파일 열기…")
        while true {
            switch dialog.runModal() {
            case .alertSecondButtonReturn:
                return try PreviewText.decode(text.string, key: key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            case .alertThirdButtonReturn:
                let open = NSOpenPanel()
                open.allowedContentTypes = [.plainText]
                if open.runModal() == .OK, let url = open.url {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    guard let data = try handle.read(upToCount: PreviewText.maximumTextBytes + 1),
                          data.count <= PreviewText.maximumTextBytes, let content = String(data: data, encoding: .utf8)
                    else { throw CocoaError(.fileReadCorruptFile) }
                    text.string = content
                }
            default: return nil
            }
        }
    }
}
#endif
