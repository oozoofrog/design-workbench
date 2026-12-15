#if os(iOS)
import SwiftUI

// SwiftUI-only adapters for the framework-neutral domain layer.
// `StudioModels`, `StudioTokenMath` and `StudioAppStore` no longer import SwiftUI; views (iOS and the
// temporary macOS strangler panes) bridge through these helpers.

extension AppleFontDesign {
    var swiftUIFontDesign: Font.Design {
        switch self {
        case .default: .default
        case .rounded: .rounded
        case .monospaced: .monospaced
        case .serif: .serif
        }
    }
}

extension Color {
    init(hex: String) {
        if let rgb = StudioTokenMath.parseHex(hex) {
            self.init(
                .sRGB,
                red: rgb.red / 255.0,
                green: rgb.green / 255.0,
                blue: rgb.blue / 255.0,
                opacity: 1.0
            )
        } else {
            self = .secondary
        }
    }
}

extension StudioLifecyclePhase {
    /// Maps SwiftUI's `ScenePhase` at the iOS edge.
    init(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .active: self = .active
        case .inactive: self = .inactive
        case .background: self = .background
        @unknown default: self = .inactive
        }
    }
}
#endif
