import Foundation
import SwiftUI

struct RGBColor: Sendable, Equatable {
    let red: Double
    let green: Double
    let blue: Double
}

struct ResolvedStudioTheme: Sendable, Equatable {
    let scheme: SemanticColorScheme
    let spacingXS: CGFloat
    let spacingSM: CGFloat
    let spacingMD: CGFloat
    let spacingLG: CGFloat
    let panelPadding: CGFloat
    let rowGap: CGFloat
    let radiusSM: CGFloat
    let radiusMD: CGFloat
    let radiusLG: CGFloat
    let borderWidth: CGFloat
    let strongBorderWidth: CGFloat
    let springResponse: Double
    let springDamping: Double
    let densityScale: CGFloat
    let warmthDelta: Double
    let borderClarityFactor: Double
    let durationFastMs: Int
    let durationBaseMs: Int
    let durationSlowMs: Int
    let motionEasing: String
    let captionSize: CGFloat
    let bodySize: CGFloat
    let calloutSize: CGFloat
    let headlineSize: CGFloat
    let titleSize: CGFloat
    let displaySize: CGFloat
    let fontDesign: Font.Design
}

enum StudioTokenMath {
    static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.max(minVal, Swift.min(maxVal, value))
    }

    static func parseHex(_ hex: String) -> RGBColor? {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") {
            clean.removeFirst()
        }
        if clean.count == 3 {
            let chars = Array(clean)
            clean = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
        }
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else {
            return nil
        }
        let r = Double((value >> 16) & 0xFF)
        let g = Double((value >> 8) & 0xFF)
        let b = Double(value & 0xFF)
        return RGBColor(red: r, green: g, blue: b)
    }

    static func rgbToHex(red: Double, green: Double, blue: Double) -> String {
        let toByte: (Double) -> String = { v in
            let clamped = Int(clamp(v.rounded(), min: 0, max: 255))
            return String(format: "%02X", clamped)
        }
        return "#\(toByte(red))\(toByte(green))\(toByte(blue))"
    }

    static func mixHex(_ hexA: String, _ hexB: String, weightB: Double) -> String {
        let w = clamp(weightB, min: 0, max: 1)
        guard let a = parseHex(hexA), let b = parseHex(hexB) else {
            return hexA.uppercased()
        }
        return rgbToHex(
            red: a.red + (b.red - a.red) * w,
            green: a.green + (b.green - a.green) * w,
            blue: a.blue + (b.blue - a.blue) * w
        )
    }

    static func applyDialAdjustments(
        base: SemanticColorScheme,
        dials: DialSettings,
        isDark: Bool
    ) -> SemanticColorScheme {
        let warmthDelta = (clamp(dials.warmth, min: 0, max: 100) - 50) / 50
        let shiftStrength = abs(warmthDelta) * 0.22
        let targetTint: String = if warmthDelta >= 0 {
            isDark ? "#2D2116" : "#F5E6CE"
        } else {
            isDark ? "#0D1829" : "#DCE8F7"
        }

        let borderFactor = clamp(dials.borderClarity, min: 0, max: 100) / 100
        let mixedBorder = mixHex(base.surface, base.borderStrong, weightB: 0.08 + borderFactor * 0.92)
        let adjustedBorder = mixHex(mixedBorder, targetTint, weightB: shiftStrength * 0.5)
        let adjustedBorderStrong = mixHex(base.borderStrong, base.textPrimary, weightB: borderFactor * 0.55)

        return SemanticColorScheme(
            canvas: mixHex(base.canvas, targetTint, weightB: shiftStrength),
            surface: mixHex(base.surface, targetTint, weightB: shiftStrength * 0.78),
            surfaceElevated: mixHex(base.surfaceElevated, targetTint, weightB: shiftStrength * 0.55),
            textPrimary: base.textPrimary.uppercased(),
            textSecondary: base.textSecondary.uppercased(),
            border: adjustedBorder,
            borderStrong: adjustedBorderStrong,
            accent: base.accent.uppercased(),
            accentForeground: base.accentForeground.uppercased(),
            danger: base.danger.uppercased(),
            success: base.success.uppercased(),
            warning: base.warning.uppercased()
        )
    }

    static func buildHighContrastScheme(
        adjusted: SemanticColorScheme,
        overrides: PartialSemanticColorScheme?,
        isDark: Bool
    ) -> SemanticColorScheme {
        let base: SemanticColorScheme = if isDark {
            SemanticColorScheme(
                canvas: "#050608",
                surface: "#0E1014",
                surfaceElevated: "#181C22",
                textPrimary: "#FFFFFF",
                textSecondary: "#E2E6EC",
                border: "#8E96A4",
                borderStrong: "#FFFFFF",
                accent: mixHex(adjusted.accent, "#FFFFFF", weightB: 0.24),
                accentForeground: "#050608",
                danger: "#FF6B6B",
                success: "#4ADE80",
                warning: "#FACC15"
            )
        } else {
            SemanticColorScheme(
                canvas: "#FFFFFF",
                surface: "#F5F6F8",
                surfaceElevated: "#FFFFFF",
                textPrimary: "#0A0A0B",
                textSecondary: "#272A30",
                border: "#4A4F59",
                borderStrong: "#0A0A0B",
                accent: mixHex(adjusted.accent, "#000000", weightB: 0.24),
                accentForeground: "#FFFFFF",
                danger: "#991B1B",
                success: "#14532D",
                warning: "#854D0E"
            )
        }

        guard let overrides else { return base }
        return SemanticColorScheme(
            canvas: overrides.canvas ?? base.canvas,
            surface: overrides.surface ?? base.surface,
            surfaceElevated: overrides.surfaceElevated ?? base.surfaceElevated,
            textPrimary: overrides.textPrimary ?? base.textPrimary,
            textSecondary: overrides.textSecondary ?? base.textSecondary,
            border: overrides.border ?? base.border,
            borderStrong: overrides.borderStrong ?? base.borderStrong,
            accent: overrides.accent ?? base.accent,
            accentForeground: overrides.accentForeground ?? base.accentForeground,
            danger: overrides.danger ?? base.danger,
            success: overrides.success ?? base.success,
            warning: overrides.warning ?? base.warning
        )
    }

    static func resolveTheme(
        candidate: CandidateDirection,
        dials: DialSettings,
        isDark: Bool,
        isHighContrast: Bool
    ) -> ResolvedStudioTheme {
        let basePalette = isDark ? candidate.palette.dark : candidate.palette.light
        let adjusted = applyDialAdjustments(base: basePalette, dials: dials, isDark: isDark)
        let scheme: SemanticColorScheme = if isHighContrast {
            buildHighContrastScheme(
                adjusted: adjusted,
                overrides: isDark ? candidate.palette.highContrastDark : candidate.palette.highContrastLight,
                isDark: isDark
            )
        } else {
            adjusted
        }

        let densityScale = 1.40 - (clamp(dials.density, min: 0, max: 100) / 100) * 0.75
        let px: (Double) -> CGFloat = { base in
            CGFloat(max(2, (base * densityScale).rounded()))
        }

        let rFactor = clamp(dials.roundness, min: 0, max: 100) / 100
        let bFactor = clamp(dials.borderClarity, min: 0, max: 100) / 100
        let mFactor = clamp(dials.motion, min: 0, max: 100) / 100

        let springResponse = ((0.08 + mFactor * 0.50) * 100).rounded() / 100
        let springDamping = ((0.98 - mFactor * 0.46) * 100).rounded() / 100

        let borderWidth = ((0.5 + bFactor * 2.0) * 4).rounded() / 4
        let strongBorderWidth = ((1.0 + bFactor * 2.0) * 4).rounded() / 4
        let easing = mFactor < 0.35
            ? "cubic-bezier(0.2, 0, 0, 1)"
            : (mFactor < 0.7 ? "cubic-bezier(0.22, 1, 0.36, 1)" : "cubic-bezier(0.34, 1.35, 0.64, 1)")

        let base = max(12, candidate.typography.baseSizePx)
        let ratio = max(1.06, candidate.typography.scaleRatio)

        return ResolvedStudioTheme(
            scheme: scheme,
            spacingXS: px(4),
            spacingSM: px(8),
            spacingMD: px(14),
            spacingLG: px(20),
            panelPadding: px(18),
            rowGap: px(10),
            radiusSM: CGFloat((rFactor * 10).rounded()),
            radiusMD: CGFloat((rFactor * 18).rounded()),
            radiusLG: CGFloat((rFactor * 28).rounded()),
            borderWidth: CGFloat(borderWidth),
            strongBorderWidth: CGFloat(strongBorderWidth),
            springResponse: springResponse,
            springDamping: springDamping,
            densityScale: CGFloat(densityScale),
            warmthDelta: (clamp(dials.warmth, min: 0, max: 100) - 50) / 50,
            borderClarityFactor: bFactor,
            durationFastMs: Int((60 + mFactor * 140).rounded()),
            durationBaseMs: Int((100 + mFactor * 260).rounded()),
            durationSlowMs: Int((160 + mFactor * 380).rounded()),
            motionEasing: easing,
            captionSize: CGFloat(max(11, (base / sqrt(ratio)).rounded())),
            bodySize: CGFloat(base.rounded()),
            calloutSize: CGFloat((base * pow(ratio, 0.5)).rounded()),
            headlineSize: CGFloat((base * ratio).rounded()),
            titleSize: CGFloat((base * ratio * ratio).rounded()),
            displaySize: CGFloat((base * ratio * ratio * ratio).rounded()),
            fontDesign: candidate.typography.appleFontDesign.swiftUIFontDesign
        )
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
