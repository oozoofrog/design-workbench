#if os(macOS)
import CoreGraphics
import Foundation
import Metal
import Swiftal
import Testing
@testable import DesignWorkbenchStudio

@Suite("Swiftal Metal Runtime Integration")
struct SwiftalRuntimeSmokeTests {
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func sharedContextLoadsPrecompiledMetallibAndRendersSnapshot() throws {
        let context = try SwiftalMetalContext.shared()
        let stats = context.resourceSnapshot()
        #expect(stats.usedPrecompiledLibrary, "Swiftal_SwiftalMetal.bundle must ship SwiftalShaders.metallib inside the app bundle")

        let view = VStack(alignment: .leading, spacing: 6) {
            Text("Design Studio Pure Metal")
                .font(FontSpec(size: 14, weight: .bold))
                .foregroundColor(.white)
            RoundedRect(cornerRadius: 6, fill: ColorRGBA(hex: 0x2E5E4E))
                .frame(width: 120, height: 24)
        }
        .padding(12)

        let (image, _, _) = try SwiftalSnapshot.render(
            root: view,
            viewport: Size2D(width: 240, height: 80),
            scale: 2,
            clearColor: ColorRGBA(hex: 0x181A1B)
        )
        #expect(image.width == 480)
        #expect(image.height == 160)
    }
}
#endif
