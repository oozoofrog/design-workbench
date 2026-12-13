import Foundation
import Testing
@testable import DesignWorkbenchStudio

struct DraftDialBridgeTests {
    static func dials(_ d: Double = 50, _ w: Double = 50, _ b: Double = 50, _ r: Double = 50, _ m: Double = 50) -> DialSettings {
        DialSettings(density: d, warmth: w, borderClarity: b, roundness: r, motion: m)
    }

    static func script(_ dials: DialSettings, defaults: DialSettings? = nil, dark: Bool = false, hc: Bool = false, gray: Bool = false) -> String {
        DraftDialBridge.makeSyncScript(theme: nil, dials: dials, defaultDials: defaults, isDark: dark, isHighContrast: hc, grayscaleWireframe: gray)
    }

    static func payload(_ script: String) throws -> DraftDialPayload {
        let b = try #require(script.range(of: DraftDialBridge.payloadBegin))
        let e = try #require(script.range(of: DraftDialBridge.payloadEnd))
        let json = String(script[b.upperBound..<e.lowerBound])
        return try JSONDecoder().decode(DraftDialPayload.self, from: Data(json.utf8))
    }

    @Test func embedsValidJSONAndRuntimeContract() throws {
        let s = Self.script(Self.dials())
        let p = try Self.payload(s)
        #expect(p.dials == Self.dials())
        for token in ["dw-live-dials-style", "__dwDials", "dw:dials-change", "__dwBaseline", "dw-motion-preview-bar", "__dwLastMotion"] {
            #expect(s.contains(token))
        }
        for k in ["--dw-density-scale", "--dw-warmth", "--dw-border-clarity", "--dw-roundness", "--dw-motion",
                  "--dw-duration-fast", "--dw-duration-base", "--dw-duration-slow", "--dw-easing"] {
            #expect(p.cssVars[k] != nil)
        }
    }

    @Test func reflectsDarkAndContrast() throws {
        let dark = try Self.payload(Self.script(Self.dials(), dark: true, hc: true))
        #expect(dark.theme == "dark" && dark.isDark && dark.isHighContrast)
        let light = try Self.payload(Self.script(Self.dials()))
        #expect(light.theme == "light" && !light.isDark && !light.isHighContrast)
    }

    @Test func grayscaleAndWarmthCompose() throws {
        let warm = try Self.payload(Self.script(Self.dials(50, 90)))
        #expect(warm.warmthFilter.contains("sepia"))
        #expect(warm.htmlFilter == warm.warmthFilter)
        let gray = try Self.payload(Self.script(Self.dials(50, 90), gray: true))
        #expect(gray.htmlFilter == "grayscale(1)")
        #expect(gray.warmthFilter == warm.warmthFilter)
        let cool = try Self.payload(Self.script(Self.dials(50, 10)))
        #expect(cool.warmthFilter.contains("hue-rotate(-"))
        let neutral = try Self.payload(Self.script(Self.dials(50, 50)))
        #expect(neutral.htmlFilter.isEmpty)
    }

    @Test func dialsChangeOutputMonotonically() throws {
        let lo = try Self.payload(Self.script(Self.dials(10, 10, 10, 10, 10)))
        let hi = try Self.payload(Self.script(Self.dials(90, 90, 90, 90, 90)))
        #expect(lo.densityRatio < hi.densityRatio)
        #expect(lo.borderWidthFactor < hi.borderWidthFactor)
        #expect(lo.roundnessFactor < hi.roundnessFactor)
        #expect(lo.durationBase > hi.durationBase)
        #expect(lo.warmthFilter != hi.warmthFilter)
        let zero = try Self.payload(Self.script(Self.dials(50, 50, 50, 0, 50)))
        let full = try Self.payload(Self.script(Self.dials(50, 50, 50, 100, 50)))
        #expect(zero.roundnessFactor == 0)
        #expect(full.roundnessFactor == 2)
        #expect(Self.script(Self.dials(10)) != Self.script(Self.dials(90)))
    }

    @Test func defaultsAreNeutral() throws {
        let d = Self.dials(70, 30, 80, 20, 60)
        let p = try Self.payload(Self.script(d, defaults: d))
        #expect(p.densityRatio == 1 && p.borderWidthFactor == 1 && p.roundnessFactor == 1)
        #expect(p.warmthFilter.isEmpty)
    }

    @Test func specialCharactersStayInsideJSON() throws {
        var p = try Self.payload(Self.script(Self.dials()))
        p.easing = "x\"</script>'\\\u{2028}"
        let s = DraftDialBridge.makeSyncScript(payload: p)
        #expect(!s.contains("\u{2028}"))
        #expect(try Self.payload(s).easing == p.easing)
    }
}
