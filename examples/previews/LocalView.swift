import AppKit
import Swiftal

@MainActor func makePreview() throws -> NSViewController {
    let system = ProcessInfo.processInfo
    let controller = NSViewController()
    controller.view = try SwiftalHostView(
        root: VStack(spacing: 12) {
            Text("Swiftal")
            Text(system.operatingSystemVersionString)
            Text("CPU × " + String(system.activeProcessorCount))
        },
        clearColor: .clear, context: SwiftalMetalContext.shared()
    )
    return controller
}
